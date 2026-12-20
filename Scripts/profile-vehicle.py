import argparse
import json
import os
import signal
import statistics
import subprocess
import time

from pathlib import Path


def sample(device, output):
    output.mkdir(parents=True, exist_ok=False, mode=0o700)
    info = ('xcrun', 'devicectl', 'device', 'info')
    details = output / 'details.json'
    subprocess.run([*info, 'details', '--device', device, '--json-output', details], check=True, stdout=subprocess.DEVNULL)
    udid = json.loads(details.read_text())['result']['hardwareProperties']['udid']
    details.unlink()
    launch = ['xcrun', 'devicectl', 'device', 'process', 'launch', '--device', device,
              '--terminate-existing', '--', 'com.ning.BetterBlue']
    dvt = ['pymobiledevice3', 'developer', 'dvt']

    def unlocked():
        state = subprocess.check_output([*info, 'lockState', '--device', device], text=True)
        if 'passcodeRequired: false' not in state:
            raise RuntimeError('Device locked, discard interrupted run')

    unlocked()
    try:
        for weather in ('sunny', 'rainy', 'snowy'):
            unlocked()
            subprocess.run([*launch, '-VehicleDay', '-VehicleWeather', weather], check=True)
            time.sleep(8)
            path = output / f'{weather}.jsonl'
            with path.open('w') as stream:
                process = subprocess.Popen([*dvt, 'graphics', '--udid', udid], stdout=stream,
                                           env=dict(os.environ, PYTHONUNBUFFERED='1'))
                try:
                    process.wait(timeout=22)
                except subprocess.TimeoutExpired:
                    process.send_signal(signal.SIGINT)
                finally:
                    if process.poll() is None:
                        try:
                            process.wait(timeout=5)
                        except subprocess.TimeoutExpired:
                            process.kill()
                            process.wait()
            unlocked()
            memory = subprocess.check_output([*dvt, 'sysmon', 'process', 'single', '--udid', udid,
                                              '-f', 'name=BetterBlue', '-k', 'name', '-k', 'pid', '-k', 'memResidentSize'], text=True)
            (output / f'{weather}-process.json').write_text(memory)
            values = [json.loads(line)['Device Utilization %'] for line in path.read_text().splitlines() if line.strip()]
            if len(values) < 10 or len(json.loads(memory)) != 1:
                raise RuntimeError('Insufficient graphics samples or missing app process')
            print(weather, len(values), 'device-wide GPU mean %', statistics.mean(values), flush=True)
    finally:
        subprocess.run(launch, check=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('device')
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    sample(args.device, args.output)
