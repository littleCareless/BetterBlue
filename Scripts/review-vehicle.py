import argparse
import json
import subprocess
import time
from pathlib import Path

from PIL import Image, ImageStat


def run(*args):
    return subprocess.check_output(args, text=True, timeout=45)


def review(device, output, optics=False, mirrors_only=False):
    output.mkdir(mode=0o700, parents=True, exist_ok=False)
    details = output / 'device.json'
    command = ('xcrun', 'devicectl', 'device')
    run(*command, 'info', 'details', '--device', device, '--json-output', details)
    info = json.loads(details.read_text())['result']
    hardware = info['hardwareProperties']
    transport = ['--native'] if info.get('connectionProperties', {}).get('transportType') == 'localNetwork' else []
    details.unlink()
    udid = hardware['udid']
    app = 'com.ning.BetterBlue'

    def require_unlocked():
        state = run(*command, 'info', 'lockState', '--device', device)
        if 'passcodeRequired: false' not in state:
            raise RuntimeError('Unlock the selected device before review')

    def launch(*flags):
        run(*command, 'process', 'launch', '--device', device, '--terminate-existing', '--', app, *flags)

    def capture(label):
        require_unlocked()
        path = output / f'{label}.png'
        run('pymobiledevice3', 'developer', 'dvt', 'screenshot', *transport, '--udid', udid, path)
        with Image.open(path) as image:
            image.load()
            if ImageStat.Stat(image.convert('L')).stddev[0] < 3:
                raise RuntimeError(f'Flat capture: {path}')
        print(path, flush=True)

    cases = [(f'{weather}-{period}', weather, period, ())
             for weather in ('sunny', 'cloudy', 'rainy', 'snowy', 'foggy')
             for period in ('Day', 'Night')]
    if optics or mirrors_only:
        cases.extend([
            ('mirrors-open', 'sunny', 'Day', ('-VehicleOpenReview',)),
            ('mirrors-folded', 'sunny', 'Day', ('-VehicleFoldedReview',)),
            ('mirrors-close-open', 'sunny', 'Day', ('-VehicleGlassReview', '-VehicleOpenReview')),
            ('mirrors-close-folded', 'sunny', 'Day', ('-VehicleGlassReview', '-VehicleFoldedReview')),
            ('mirrors-rear-open', 'sunny', 'Day', ('-VehicleRearReview', '-VehicleOpenReview')),
            ('mirrors-rear-folded', 'sunny', 'Day', ('-VehicleRearReview', '-VehicleFoldedReview')),
            ('running-day', 'sunny', 'Day', ('-VehicleRunningReview',)),
            ('running-night', 'sunny', 'Night', ('-VehicleRunningReview',)),
            ('running-rain', 'rainy', 'Day', ('-VehicleRunningReview',)),
            ('running-snow', 'snowy', 'Day', ('-VehicleRunningReview',)),
            ('running-fog', 'foggy', 'Day', ('-VehicleRunningReview',)),
            ('stopped-night', 'sunny', 'Night', ('-VehicleStoppedReview',)),
            ('rear-day', 'sunny', 'Day', ('-VehicleRearReview', '-VehicleRunningReview')),
            ('rear-night', 'sunny', 'Night', ('-VehicleRearReview', '-VehicleRunningReview')),
            ('rear-off', 'sunny', 'Night', ('-VehicleRearReview', '-VehicleStoppedReview')),
            ('rain-glass', 'rainy', 'Day', ('-VehicleGlassReview',)),
            ('midnight', 'sunny', 'Night', ('-VehicleHour', '0')),
        ])
    if mirrors_only:
        cases = [case for case in cases if case[0].startswith('mirrors-')]
    require_unlocked()
    try:
        for label, weather, period, flags in cases:
            require_unlocked()
            launch('-Vehicle' + period, '-VehicleWeather', weather, *flags)
            time.sleep(6)
            capture(label)
            if optics and label == 'rainy-Day':
                capture('rainy-Day-repeat')
    finally:
        launch()


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('device')
    parser.add_argument('output', type=Path)
    parser.add_argument('--optics', action='store_true')
    parser.add_argument('--mirrors-only', action='store_true')
    args = parser.parse_args()
    review(args.device, args.output, args.optics, args.mirrors_only)
