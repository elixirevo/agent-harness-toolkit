import unittest

from calc import moving_average


class TestMovingAverage(unittest.TestCase):
    def test_window_count(self):
        self.assertEqual(len(moving_average([1, 2, 3, 4], 2)), 3)

    def test_values(self):
        self.assertEqual(moving_average([1, 2, 3, 4], 2), [1.5, 2.5, 3.5])

    def test_window_equals_length(self):
        self.assertEqual(moving_average([2, 4], 2), [3.0])


if __name__ == "__main__":
    unittest.main()
