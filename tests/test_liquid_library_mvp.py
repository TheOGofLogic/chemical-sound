import json
import math
import sys
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
SRC_DIR = REPO_ROOT / "src"
if str(SRC_DIR) not in sys.path:
    sys.path.insert(0, str(SRC_DIR))

from liquid_analyzer.liquid_library_matcher import identify, validate_library


class TestLiquidLibraryMatcherMVP(unittest.TestCase):
    def test_bundled_schema_and_template_parse_and_validate(self):
        schema_path = REPO_ROOT / "Assets" / "liquid_library.schema.json"
        template_path = REPO_ROOT / "Assets" / "liquid_library.template.json"
        schema = json.loads(schema_path.read_text(encoding="utf-8"))
        template = json.loads(template_path.read_text(encoding="utf-8"))

        self.assertEqual(schema["properties"]["schema_version"]["const"], "1.0")
        self.assertTrue(validate_library(template))

        by_id = {e["entry_id"]: e for e in template["entries"]}
        self.assertEqual(by_id["WATER_TAP_LOCAL"]["formula_status"], "MIXTURE_DESCRIPTION")
        self.assertEqual(by_id["OIL_SOY_GREAT_VALUE"]["formula_status"], "MIXTURE_DESCRIPTION")
        self.assertEqual(by_id["WATER_DISTILLED"]["formula_status"], "PURE_COMPOUND")
        self.assertEqual(by_id["WATER_DISTILLED"]["formula"], "H2O")
        self.assertEqual(by_id["ETHANOL_PURE"]["formula_status"], "PURE_COMPOUND")
        self.assertIn("EMPTY_CONTAINER", by_id)

    def test_match_ambiguous_unknown_and_invalid_outcomes(self):
        trained_library = {
            "schema_version": "1.0",
            "library_version": "LA-LIB-1.0-TEST",
            "decision": {"accept_distance": 1.0, "minimum_margin": 0.25},
            "entries": [
                {
                    "entry_id": "EMPTY_CONTAINER",
                    "display_name": "Empty Container",
                    "formula": "Dry air-filled vessel; no liquid present",
                    "formula_status": "MIXTURE_DESCRIPTION",
                    "recitation": "Closest library match: Empty Container. Dry vessel baseline.",
                    "parameters": [
                        {"id": "dominant_peak_hz", "center": 1282.4, "tolerance": 50.0, "weight": 1.0},
                        {"id": "sub1_db", "center": 7.59, "tolerance": 0.80, "weight": 1.0},
                    ],
                },
                {
                    "entry_id": "WATER_TAP_LOCAL",
                    "display_name": "Tap Water",
                    "formula": "Predominantly H2O; dissolved constituents vary by source",
                    "formula_status": "MIXTURE_DESCRIPTION",
                    "recitation": "Closest library match: Tap Water. Library description: predominantly H2O.",
                    "parameters": [
                        {"id": "dominant_peak_hz", "center": 2503.0, "tolerance": 50.0, "weight": 1.0},
                        {"id": "sub1_db", "center": 9.37, "tolerance": 0.80, "weight": 1.0},
                    ],
                },
                {
                    "entry_id": "OIL_SOY_GREAT_VALUE",
                    "display_name": "Great Value Soybean Vegetable Oil",
                    "formula": "Mixture of triglycerides; not a single chemical formula",
                    "formula_status": "MIXTURE_DESCRIPTION",
                    "recitation": "Closest library match: Great Value Soybean Vegetable Oil. Library description: a mixture of soybean-oil triglycerides.",
                    "parameters": [
                        {"id": "dominant_peak_hz", "center": 2504.0, "tolerance": 50.0, "weight": 1.0},
                        {"id": "sub1_db", "center": 9.75, "tolerance": 0.80, "weight": 1.0},
                    ],
                },
            ],
        }
        self.assertTrue(validate_library(trained_library))

        # 1. INVALID on empty feature vector
        res_invalid = identify({}, trained_library)
        self.assertEqual(res_invalid["outcome"], "INVALID")

        # 2. MATCH on separated Empty Container
        res_empty = identify({"dominant_peak_hz": 1285.0, "sub1_db": 7.62}, trained_library)
        self.assertEqual(res_empty["outcome"], "MATCH")
        self.assertEqual(res_empty["entry_id"], "EMPTY_CONTAINER")
        self.assertLess(res_empty["distance"], 0.1)

        # 3. AMBIGUOUS when Water and Soybean Oil overlap within minimum_margin
        res_ambig = identify({"dominant_peak_hz": 2503.5, "sub1_db": 9.55}, trained_library)
        self.assertEqual(res_ambig["outcome"], "AMBIGUOUS")
        self.assertIn(res_ambig["best_candidate"]["entry_id"], {"WATER_TAP_LOCAL", "OIL_SOY_GREAT_VALUE"})
        self.assertIn(res_ambig["second_candidate"]["entry_id"], {"WATER_TAP_LOCAL", "OIL_SOY_GREAT_VALUE"})

        # 4. UNKNOWN when scan is outside all trained tolerances
        res_unknown = identify({"dominant_peak_hz": 3800.0, "sub1_db": 1.50}, trained_library)
        self.assertEqual(res_unknown["outcome"], "UNKNOWN")
        self.assertGreater(res_unknown["best_candidate"]["distance"], 1.0)


if __name__ == "__main__":
    unittest.main()
