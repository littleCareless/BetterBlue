import argparse
import json
import statistics
import subprocess
import time
from pathlib import Path

APP = 'com.ning.BetterBlue'


def run(*args):
    return subprocess.run(args, check=True, text=True, capture_output=True).stdout


def percentile(values, fraction):
    ordered = sorted(values)
    return ordered[min(len(ordered) - 1, int(len(ordered) * fraction))]


def capture(device, output, period, weathers):
    output.mkdir(mode=0o700, parents=True, exist_ok=False)
    base = ('xcrun', 'devicectl', 'device')

    def unlocked():
        if 'passcodeRequired: false' not in run(*base, 'info', 'lockState', '--device', device):
            raise RuntimeError('Device locked, discard interrupted run')

    launch = [*base, 'process', 'launch', '--device', device, '--terminate-existing', '--', APP]
    try:
        for weather in weathers:
            unlocked()
            for attempt in range(3):
                try:
                    run(*launch, '-Vehicle' + period, '-VehicleWeather', weather, '-VehicleFrameTiming')
                    break
                except subprocess.CalledProcessError:
                    if attempt == 2:
                        raise
                    time.sleep(4)
            time.sleep(32)
            unlocked()
            target = output / f'{weather}.json'
            run(*base, 'copy', 'from', '--device', device, '--domain-type', 'appDataContainer',
                '--domain-identifier', APP, '--source', 'Documents/vehicle-timing.json',
                '--destination', str(target))
            data = json.loads(target.read_text())
            samples = data['samples']
            fresh = [s for s in samples if s['fresh'] and s['gpuMs'] > 0]
            intervals = [s['intervalMs'] for s in samples]
            print(weather, 'enabled', data['enabled'], 'frames', len(samples), 'freshGPU', len(fresh),
                  'interval ms mean %.1f p95 %.1f' % (statistics.mean(intervals), percentile(intervals, 0.95)),
                  'cadence', sorted({s['cadence'] for s in samples}), flush=True)
            if fresh:
                gpu = [s['gpuMs'] for s in fresh]
                main = [s['mainMs'] for s in fresh]
                print('  gpu ms mean %.2f p95 %.2f | main ms mean %.2f p95 %.2f' % (
                    statistics.mean(gpu), percentile(gpu, 0.95), statistics.mean(main), percentile(main, 0.95)), flush=True)
    finally:
        run(*launch)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('device')
    parser.add_argument('output', type=Path)
    parser.add_argument('--period', default='Day', choices=('Day', 'Night'))
    parser.add_argument('--weather', nargs='+', default=['sunny', 'rainy', 'snowy'])
    args = parser.parse_args()
    capture(args.device, args.output, args.period, args.weather)
