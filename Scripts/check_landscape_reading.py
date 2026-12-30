"""Device regression for KM-034-01. Use local light-mode practice crops only.

On a 2796 x 1290 iPhone 15 Pro Max capture the enlarged bilingual caption
at (158,155)-(816,1200) and both toolbar states at (2130,160)-(2600,312).
Requires Pillow. Checks for ink against the right clip and the v0.4.1
divider position. Use --legacy for the filled buttons in v0.3.5/v0.4.0.
Also review wrapping and arrow direction by eye.
"""
import argparse


def crop(path, size):
    from PIL import Image
    with Image.open(path) as image:
        if image.size != size:
            raise ValueError(f"Expected {size}, got {image.size}")
        return image.convert("L")


def divider_matches(image, expanded):
    # Both 0.4.1 builds have a continuous divider. The arrowhead can hit
    # either end of the old sample windows, but never spans the full column.
    def continuous(cx):
        return any(all(image.getpixel((x, y)) < 180 for y in range(50, 76))
                   for x in range(cx - 3, cx + 4))
    left, right = continuous(252), continuous(270)
    return (left, right) == (not expanded, expanded)


def check(caption, normal, expanded, legacy=False):
    from PIL import ImageChops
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
