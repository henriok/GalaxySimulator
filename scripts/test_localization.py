import json
from pathlib import Path
import unittest

from localize_app import PLACEHOLDER

ROOT = Path(__file__).resolve().parents[1]


class LocalizationTests(unittest.TestCase):
    def test_placeholder_parity(self):
        catalog = json.loads((ROOT / "mac/App/Localizable.xcstrings").read_text())
        self.assertEqual(catalog["sourceLanguage"], "sv")
        for key, entry in catalog["strings"].items():
            for language, value in entry.get("localizations", {}).items():
                with self.subTest(key=key, language=language):
                    text = value["stringUnit"]["value"]
                    self.assertEqual(sorted(PLACEHOLDER.findall(key)), sorted(PLACEHOLDER.findall(text)))

    def test_identity_is_not_localized(self):
        source = (ROOT / "mac/App/Localization.swift").read_text()
        self.assertNotIn("PlanetSeed", source)
        self.assertNotIn("catalogId", source)


if __name__ == "__main__":
    unittest.main()
