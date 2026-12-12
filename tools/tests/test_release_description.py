import unittest
from pathlib import Path
from tools.release_description import description


class ReleaseDescriptionTests(unittest.TestCase):
    def test_bilingual(self):
        notes = (Path(__file__).resolve().parents[2] / ".github/RELEASE_NOTES_v1.2.28.md").read_text(encoding="utf-8")
        result = description("1.2.28", notes)
        for phrase in ("本圈", "per lap"):
            self.assertIn(phrase, result)
        self.assertNotIn("\n", result)
        for invalid in (notes.replace("1.2.28", "1.2.27"), notes.split("## English")[0],
                        notes.replace("## English", "## English\n\n## English")):
            with self.assertRaises(ValueError):
                description("1.2.28", invalid)
