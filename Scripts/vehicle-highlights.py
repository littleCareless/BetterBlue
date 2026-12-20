import argparse
import json
from pathlib import Path

from PIL import Image


REGIONS = {
    'hood': (0.21, 0.322, 0.301, 0.349),
    'windshield': (0.322, 0.293, 0.371, 0.316),
}


def measure(folder):
    results = {}
    for period in ('Day', 'Night'):
        with Image.open(folder / f'sunny-{period}.png') as image:
            if image.size != (1320, 2868):
                raise ValueError('Requires iPhone 16 Pro Max portrait, default home framing')
            results[period] = {}
            for name, region in REGIONS.items():
                box = tuple(round(value * size) for value, size in zip(region, image.size * 2))
                histogram = image.crop(box).convert('L').histogram()
                results[period][name] = {
                    'pixels': sum(histogram),
                    'bright_245_plus': sum(histogram[245:]),
                    'peak': max(level for level, count in enumerate(histogram) if count),
                }
    return results


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description='Visually confirm matching camera poses before comparing.')
    parser.add_argument('folder', type=Path)
    print(json.dumps(measure(parser.parse_args().folder), indent=2))
