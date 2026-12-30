import unittest

from check_landscape_reading import divider_matches


class Toolbar:
    """3x crop with a full divider and short arrow strokes, without Pillow."""
    def __init__(self, *columns):
        self.columns = columns

    def getpixel(self, point):
        x, y = point
        if any(abs(x - column) <= 1 for column in self.columns):
            return 80
        return 80 if 50 <= y <= 53 or 72 <= y <= 76 or abs(y - 63) <= 1 else 255


class ReadingButtonTests(unittest.TestCase):
    def test_both_sizes_and_reversed_states(self):
        for left, right in [(250, 271), (253, 269)]:
            self.assertTrue(divider_matches(Toolbar(left), False))
            self.assertTrue(divider_matches(Toolbar(right), True))
            self.assertFalse(divider_matches(Toolbar(left), True))
            self.assertFalse(divider_matches(Toolbar(right), False))

    def test_arrow_alone_and_double_divider_fail(self):
        for expanded in [False, True]:
            self.assertFalse(divider_matches(Toolbar(), expanded))
            self.assertFalse(divider_matches(Toolbar(253, 269), expanded))
