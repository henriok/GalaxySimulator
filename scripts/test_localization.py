import json
from pathlib import Path
import unittest

from localize_app import PLACEHOLDER

ROOT = Path(__file__).resolve().parents[1]


class LocalizationTests(unittest.TestCase):
    def test_escaped_percent_is_not_a_placeholder(self):
        self.assertEqual(PLACEHOLDER.findall("%lld %% långsammare"), ["%lld"])
        self.assertEqual(PLACEHOLDER.findall("%@ / %1$lld"), ["%@", "%1$lld"])

    def test_placeholder_parity(self):
        catalog = json.loads((ROOT / "mac/App/Localizable.xcstrings").read_text())
        self.assertEqual(catalog["sourceLanguage"], "sv")
        for key, entry in catalog["strings"].items():
            for language, value in entry.get("localizations", {}).items():
                with self.subTest(key=key, language=language):
                    text = value["stringUnit"]["value"]
                    self.assertEqual(sorted(PLACEHOLDER.findall(key)), sorted(PLACEHOLDER.findall(text)))

    def test_english_coverage_and_fragment_whitespace(self):
        catalog = json.loads((ROOT / "mac/App/Localizable.xcstrings").read_text())
        for key, entry in catalog["strings"].items():
            with self.subTest(key=key):
                self.assertIn("en", entry.get("localizations", {}))
                text = entry["localizations"]["en"]["stringUnit"]["value"]
                self.assertNotIn("__PH", text)
                self.assertEqual(key[:len(key) - len(key.lstrip())], text[:len(text) - len(text.lstrip())])
                self.assertEqual(key[len(key.rstrip()):], text[len(text.rstrip()):])

    def test_dynamic_presentation_is_localized(self):
        library = (ROOT / "mac/App/StarLibraryViews.swift").read_text()
        self.assertIn("Text(localized(row.summary))", library)
        self.assertIn("Text(localized(description))", library)
        sky = (ROOT / "mac/App/WorldSkyOverlay.swift").read_text()
        self.assertIn('String(localized: "Avstånd från \\(here)")', sky)

    def test_reviewed_astronomy_terminology(self):
        catalog = json.loads((ROOT / "mac/App/Localizable.xcstrings").read_text())
        english = {key: value["localizations"]["en"]["stringUnit"]["value"] for key, value in catalog["strings"].items()}
        self.assertEqual(english["Massakälla"], "Mass source")
        self.assertEqual(english["Luminositetskälla"], "Luminosity source")
        for key, text in english.items():
            with self.subTest(key=key):
                if "Södra kron" in key:
                    self.assertIn("Corona Australis", text)
                if "Ett stjärnbildningsområde i Enhörningen" in key:
                    self.assertIn("Monoceros", text)
                    self.assertIn("Cone Nebula", text)
                if "Ett stort molekylmoln i Passaren" in key:
                    self.assertIn("Circinus", text)
                if not any(character.isalnum() for character in key):
                    self.assertEqual(text, key)

    def test_english_help_images(self):
        images = ROOT / "mac/App/Help/Images"
        for image in images.glob("help-*.jpg"):
            if not image.stem.endswith("-en"):
                with self.subTest(image=image.name):
                    english = image.with_name(image.stem + "-en.jpg")
                    self.assertTrue(english.is_file())
                    self.assertGreater(english.stat().st_size, 1000)

    def test_public_pack_prose_is_presentation_only(self):
        source = (ROOT / "mac/App/GalaxySimulatorApp.swift").read_text()
        self.assertIn('tag.description.map { localized($0) }', source)
        self.assertNotIn('localized(metadata.name)', source)
        self.assertNotIn('localized(nebula.id)', source)

    def test_identity_is_not_localized(self):
        source = (ROOT / "mac/App/Localization.swift").read_text()
        self.assertNotIn("PlanetSeed", source)
        self.assertNotIn("catalogId", source)


if __name__ == "__main__":
    unittest.main()
