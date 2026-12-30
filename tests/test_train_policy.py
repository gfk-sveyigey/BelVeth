import tempfile
import unittest
from pathlib import Path
from scripts.train_policy import run


class Resume(unittest.TestCase):
    def test_same_as_continuous(self):
        with tempfile.TemporaryDirectory() as d:
            a, b = Path(d)/"a", Path(d)/"b"
            run("demo", 2, None, None, a)
            run("demo", 1, None, None, b)
            run("demo", 1, None, b/"checkpoint.json", b)
            self.assertEqual((a/"checkpoint.json").read_bytes(), (b/"checkpoint.json").read_bytes())
