"""Device regression for KM-034-01. Use local light-mode practice crops only.

On a 2796 x 1290 iPhone 15 Pro Max capture the enlarged bilingual caption
at (158,155)-(816,1200) and both toolbar states at (2130,160)-(2600,312).
Requires Pillow. Checks for ink against the right clip and a state change
larger than the old pair of arrows. Also review wrapping and meaning by eye.
"""
import argparse
from PIL import Image, ImageChops


def crop(path, size):
    with Image.open(path) as image:
        if image.size != size:
            raise ValueError(f"Expected {size}, got {image.size}")
        return image.convert("L")


def check(caption, normal, expanded):
    left = crop(caption, (658, 1045))
    # The old panel ends at x=788 on the screen (630 within this crop).
    # Check inside the edge, leaving room for the rounded background.
    text = sum(left.crop((50, 75, 620, 970)).histogram()[:180])
    edge = sum(left.crop((621, 75, 630, 970)).histogram()[:180])
    size = (470, 152)
    delta = ImageChops.difference(crop(normal, size), crop(expanded, size))
    changed = sum(delta.crop((196, 0, 326, 132)).histogram()[48:])
    print(f"caption ink={text}, edge ink={edge}, changed button pixels={changed}")
    if text < 1500:
        raise ValueError("Use a populated bilingual caption")
    if edge or changed < 1800:
        raise SystemExit("FAIL: inspect clipping or insufficient button state change")
    print("PASS: caption right margin and toolbar state contrast")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("caption", "normal", "expanded"):
        parser.add_argument(key)
    check(**vars(parser.parse_args()))
