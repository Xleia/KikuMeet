"""Device regression for KM-034-01. Use local light-mode practice crops only.

On a 2796 x 1290 iPhone 15 Pro Max capture the enlarged bilingual caption
at (158,155)-(816,1200) and both toolbar states at (2130,160)-(2600,312).
Requires Pillow. Checks for ink against the right clip and the v0.4.1
divider position. Use --legacy for the filled buttons in v0.3.5/v0.4.0.
Also review wrapping and arrow direction by eye.
"""
import argparse
from PIL import Image, ImageChops


def crop(path, size):
    with Image.open(path) as image:
        if image.size != size:
            raise ValueError(f"Expected {size}, got {image.size}")
        return image.convert("L")


def divider_matches(image, expanded):
    # 22 x 16 pt at 3x, centred at (261, 63). Sample above and below
    # the arrowhead so the shaft cannot be mistaken for the divider.
    def ink(x):
        return sum(sum(image.crop((x-3, y, x+4, y+5)).histogram()[:180])
                   for y in (48, 74))
    expected, opposite = (271, 251) if expanded else (251, 271)
    return ink(expected) >= 25 and ink(opposite) <= 10


def check(caption, normal, expanded, legacy=False):
    left = crop(caption, (658, 1045))
    # The old panel ends at x=788 on the screen (630 within this crop).
    # Check inside the edge, leaving room for the rounded background.
    text = sum(left.crop((50, 75, 620, 970)).histogram()[:180])
    edge = sum(left.crop((621, 75, 630, 970)).histogram()[:180])
    size = (470, 152)
    before, after = crop(normal, size), crop(expanded, size)
    delta = ImageChops.difference(before, after)
    changed = sum(delta.crop((196, 0, 326, 132)).histogram()[48:])
    print(f"caption ink={text}, edge ink={edge}, changed button pixels={changed}")
    if text < 1500:
        raise ValueError("Use a populated bilingual caption")
    correct = changed >= 1800 if legacy else divider_matches(before, False) and divider_matches(after, True)
    if edge or not correct:
        raise SystemExit("FAIL: inspect caption clipping or reading button state")
    print("PASS: caption right margin and toolbar states")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--legacy", action="store_true")
    for key in ("caption", "normal", "expanded"):
        parser.add_argument(key)
    check(**vars(parser.parse_args()))
