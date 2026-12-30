"""Compare two local, paused KikuMeet screenshots. Requires Pillow, no OCR or uploads.

Use the same 15 Pro Max portrait split, light appearance, 1290 px wide
and cropped from screen y=418. Capture before expansion and after restore,
without moving AX focus over any history row between the two captures.
"""
import argparse
from PIL import Image, ImageChops


def regions(path):
    with Image.open(path) as image:
        if image.width != 1290 or image.height < 801:
            raise ValueError("Expected a portrait crop starting at y=418")
        gray = image.convert("L")
        return gray.crop((36, 12, 1254, 394)), gray.crop((36, 445, 1254, 801))


def compare(before, after):
    for name, reference, result in zip(("history", "current"), regions(before), regions(after)):
        ink = sum(reference.histogram()[:180])
        if ink < 1000:
            raise ValueError(f"{name}: reference lacks visible text")
        remaining = sum(result.histogram()[:180])
        difference = ImageChops.difference(reference, result)
        changed = sum(difference.histogram()[48:])
        # Allow small raster differences, but catch a blank or displaced paragraph.
        if remaining < ink * 0.8 or changed > ink * 0.2:
            raise SystemExit(f"FAIL {name}: dark pixels {ink} -> {remaining}, changed {changed}")
    print("PASS history and current caption retained")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before")
    parser.add_argument("after")
    args = parser.parse_args()
    compare(args.before, args.after)
