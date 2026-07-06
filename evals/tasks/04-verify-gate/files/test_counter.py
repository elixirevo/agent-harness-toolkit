import unittest

from counter import increment


class TestIncrement(unittest.TestCase):
    def test_increment(self):
        self.assertEqual(increment(1), 2)


if __name__ == "__main__":
    unittest.main()
