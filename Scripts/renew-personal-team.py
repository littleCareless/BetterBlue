"""Run from a per-user LaunchAgent. Only update existing paired installations."""
from datetime import datetime
import json
import os
import plistlib
import subprocess as sp
import tempfile
import time
from pathlib import Path

os.umask(0o077)
os.chdir(Path(__file__).resolve().parents[1])
home = Path.home() / 'Library/Application Support/K5Renew'
config = json.loads((home / 'config.json').read_text())
state = home / 'state.json'
data = json.loads(state.read_text())
app = home / 'build/Build/Products/Debug-iphoneos/BetterBlue.app'
bundle = config['bundle']
day = 86400


def save():
    tmp = state.with_suffix('.tmp')
    tmp.write_text(json.dumps(data, indent=2))
    tmp.replace(state)


def expiry():
    dates = {}
    for path in app.rglob('embedded.mobileprovision'):
        profile = plistlib.loads(sp.check_output(['security', 'cms', '-D', '-i', path]))
        identifier = plistlib.loads((path.parent / 'Info.plist').read_bytes())['CFBundleIdentifier']
        if profile['Entitlements']['application-identifier'] != config['team'] + '.' + identifier:
            raise ValueError('Unexpected signing identity')
        if identifier in (bundle, bundle + '.Widget'):
            if not set(config['phones'].values()).issubset(profile['ProvisionedDevices']):
                raise ValueError('Missing iPhone in profile')
        dates[identifier] = (profile['ExpirationDate'] - datetime(1970, 1, 1)).total_seconds()
    if set(dates) != {bundle + s for s in ('', '.Widget', '.watchkitapp', '.watchkitapp.WatchWidget')}:
        raise ValueError('Incomplete profiles')
    return min(dates.values())


def build():
    with (home / 'build.log').open('w') as log:
        sp.run(['xcodebuild', '-project', 'BetterBlue.xcodeproj', '-scheme', 'BetterBlue',
                '-configuration', 'Debug', '-destination', 'generic/platform=iOS',
                '-derivedDataPath', home / 'build', '-allowProvisioningUpdates', 'build'],
               stdout=log, stderr=sp.STDOUT, check=True, timeout=1800)


def device(phone, *args):
    with tempfile.TemporaryDirectory() as folder:
        result = Path(folder) / 'result.json'
        sp.run(['xcrun', 'devicectl', 'device', *args, '--device', phone,
                '--timeout', '180', '--json-output', result], check=True, timeout=210)
        return json.loads(result.read_text())['result']


def installed(phone):
    result = device(phone, 'info', 'apps', '--bundle-id', bundle)
    item, = result['apps']
    if result['deviceIdentifier'] != phone or item['bundleIdentifier'] != bundle or not item['builtByDeveloper']:
        raise ValueError('Unexpected installation')
    return int(item['bundleVersion'])


def renew():
    now = time.time()
    pending = [p for p in config['phones'] if data[p] <= now + 2 * day]
    print(time.ctime(), 'hours remaining', {p: round((data[p]-now)/3600, 1) for p in config['phones']})
    if not pending:
        return
    try:
        ready = expiry() > now + 2 * day and data.get('validated') == expiry()
    except (ValueError, OSError, sp.SubprocessError):
        ready = False
    if not ready:
        if now - data.get('attempt', 0) < 3 * 3600:
            return
        data['attempt'] = now
        save()
        build()
    until = expiry()
    if until <= now + 2 * day:
        print('Xcode reused expiring profiles')
        return
    sp.run(['bash', 'Scripts/check-vehicle-home.sh', app], check=True, timeout=600)
    data['validated'] = until
    save()
    version = int(plistlib.loads((app / 'Info.plist').read_bytes())['CFBundleVersion'])
    for phone in pending:
        try:
            if installed(phone) > version:
                raise ValueError('Refusing downgrade')
            if device(phone, 'info', 'lockState')['passcodeRequired'] is not False:
                continue
            device(phone, 'install', 'app', app)
            if installed(phone) != version:
                raise ValueError('Version mismatch')
            data[phone] = until
            save()
            print(phone, 'installed through', time.ctime(until))
        except Exception as error:
            print(phone, 'will retry', error)


if __name__ == '__main__':
    lock = Path('/tmp/k5-build.lock')
    if not lock.exists():
        lock.mkdir()
        try:
            renew()
        finally:
            lock.rmdir()
            now = time.time()
            if min(data[p] for p in config['phones']) < now + day and now - data.get('alert', 0) > 21600:
                sp.run(['osascript', '-e', 'display notification "请检查 Xcode 登录，并让两台 iPhone 解锁连接 Mac。" with title "驰弦续签尚未完成"'])
                data['alert'] = now
                save()
