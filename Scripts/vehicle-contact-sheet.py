import argparse
from pathlib import Path

from PIL import Image, ImageDraw, ImageStat


def compose(source, destination, vehicle_only=False):
    sheet = Image.new('RGB', (1600, 520), '#141820')
    draw = ImageDraw.Draw(sheet)
    dimensions = set()
    seen = set()
    for column, weather in enumerate(('sunny', 'cloudy', 'rainy', 'snowy', 'foggy')):
        for row, period in enumerate(('Day', 'Night')):
            label = f'{weather}-{period}'
            with Image.open(source / f'{label}.png') as image:
                dimensions.add(image.size)
                width, height = image.size
                top_fraction = 0.20 if vehicle_only else 0.14
                crop = image.crop((0, round(height * top_fraction), width, round(height * 0.46))).convert('RGB')
                if len(dimensions) > 1 or ImageStat.Stat(crop.convert('L')).stddev[0] < 3:
                    raise ValueError(f'{label}: unexpected frame size or blank vehicle region')
                crop.thumbnail((318, 230), Image.Resampling.LANCZOS)
                pixels = crop.tobytes()
                if pixels in seen:
                    raise ValueError(f'{label}: duplicate capture')
                seen.add(pixels)
                left = column * 320
                top = row * 260
                draw.text((left + 8, top + 6), label, fill='white')
                sheet.paste(crop, (left + 1, top + 26))
    sheet.save(destination)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('source', type=Path)
    parser.add_argument('destination', type=Path)
    parser.add_argument('--vehicle-only', action='store_true', help='Exclude the upper sky for vehicle-only review')
    args = parser.parse_args()
    compose(args.source, args.destination, args.vehicle_only)
