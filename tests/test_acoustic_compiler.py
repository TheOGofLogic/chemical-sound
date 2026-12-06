import json
import sys
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
SRC_DIR = REPO_ROOT / "src"
if str(SRC_DIR) not in sys.path:
    sys.path.insert(0, str(SRC_DIR))

from liquid_analyzer.acoustic_compiler import (
    compile_recognition_library,
    compute_intermediate_representation,
    load_physics_library,
    translate_to_app_features,
)
from liquid_analyzer.liquid_library_matcher import identify, validate_library


class TestAcousticCompilerArchitecture(unittest.TestCase):
    def setUp(self):
        self.physics_lib = load_physics_library(REPO_ROOT / "Assets" / "physics_properties_v1.json")
        self.iphone_apparatus = json.loads(
            (REPO_ROOT / "Assets" / "apparatus_profile_la_couple_01.json").read_text(encoding="utf-8")
        )
        self.ultrasonic_apparatus = {
            "apparatus_profile_id": "CW-APP-ULTRASONIC-225MHZ-20MM",
            "hardware_target": "ULTRASONIC_MHZ_TRANSDUCER",
            "reference_analysis_frequency_hz": 2_250_000.0,
            "vessel": {
                "material": "borosilicate_glass",
                "nominal_wall_impedance_rayl": 13_100_000.0,
                "nominal_diameter_mm": 20.0,
            },
            "environment": {"room_temperature_c": 20.0},
        }
        self.by_id = {s["substance_id"]: s for s in self.physics_lib["substances"]}

    def test_layer1_si_physics_library_has_safe_poc_materials_and_provenance(self):
        self.assertEqual(self.physics_lib["unit_system"], "SI_CANONICAL")
        for req_id in (
            "AIR_DRY_20C",
            "WATER_DISTILLED",
            "WATER_TAP_LOCAL",
            "OIL_SOY_GREAT_VALUE",
            "GLYCERIN_50PCT_WATER_AQ",
            "GLYCERIN_PURE",
            "BRINE_NACL_20PCT",
            "ISOPROPANOL_70_AQ",
        ):
            self.assertIn(req_id, self.by_id)

        self.assertEqual(self.by_id["WATER_DISTILLED"]["formula_status"], "PURE_COMPOUND")
        self.assertEqual(self.by_id["WATER_TAP_LOCAL"]["formula_status"], "MIXTURE_DESCRIPTION")
        self.assertEqual(self.by_id["OIL_SOY_GREAT_VALUE"]["formula_status"], "MIXTURE_DESCRIPTION")
        # Explicit null for unmeasured attenuation (no missing-value fabrication)
        self.assertIsNone(self.by_id["OIL_SOY_GREAT_VALUE"]["attenuation_db_per_m_at_1mhz"])

    def test_iphone_backend_declines_unestablished_audible_viscous_features(self):
        ir_oil = compute_intermediate_representation(self.by_id["OIL_SOY_GREAT_VALUE"], self.iphone_apparatus)
        translated = translate_to_app_features(self.by_id["OIL_SOY_GREAT_VALUE"], ir_oil, self.iphone_apparatus)
        self.assertEqual(translated["hardware_target"], "IPHONE_AUDIBLE_CONTACT")
        self.assertEqual(translated["features"]["viscous_damping_separation"]["status"], "DECLINED_UNESTABLISHED")
        self.assertEqual(translated["features"]["dominant_peak_hz"]["status"], "DECLINED_UNESTABLISHED")
        self.assertEqual(translated["features"]["relative_mass_loading_index"]["status"], "PREDICTED")

    def test_ultrasonic_backend_compiles_physics_seeded_signatures_that_separate_water_and_oil(self):
        compiled = compile_recognition_library(
            physics_library=self.physics_lib,
            apparatus=self.ultrasonic_apparatus,
            substance_ids=["WATER_TAP_LOCAL", "OIL_SOY_GREAT_VALUE", "GLYCERIN_50PCT_WATER_AQ"],
        )
        self.assertTrue(validate_library(compiled))
        for entry in compiled["entries"]:
            # Physics-seeded entries must NEVER silently appear as validated
            self.assertEqual(entry["provenance"], "PHYSICS_SEEDED")
            self.assertNotEqual(entry["provenance"], "VALIDATED_FOR_TEST_SCOPE")

        # Synthesize nominal ultrasonic scan for Tap Water and Soybean Oil
        water_entry = next(e for e in compiled["entries"] if e["entry_id"] == "WATER_TAP_LOCAL")
        oil_entry = next(e for e in compiled["entries"] if e["entry_id"] == "OIL_SOY_GREAT_VALUE")

        water_scan = {p["id"]: p["center"] for p in water_entry["parameters"]}
        oil_scan = {p["id"]: p["center"] for p in oil_entry["parameters"]}

        res_water = identify(water_scan, compiled)
        res_oil = identify(oil_scan, compiled)
        self.assertEqual(res_water["outcome"], "MATCH")
        self.assertEqual(res_water["entry_id"], "WATER_TAP_LOCAL")
        self.assertEqual(res_water["provenance"], "PHYSICS_SEEDED")
        self.assertEqual(res_oil["outcome"], "MATCH")
        self.assertEqual(res_oil["entry_id"], "OIL_SOY_GREAT_VALUE")
        self.assertEqual(res_oil["provenance"], "PHYSICS_SEEDED")

    def test_empirical_calibration_separates_trained_anchors_from_calibrated_held_out_entries(self):
        # Safe POC Phase P2: fit strictly on designated calibration anchors (Empty, Distilled Water, Soybean Oil)
        anchors = [
            {
                "physics_ref_id": "AIR_DRY_20C",
                "measured_features": {"dominant_peak_hz": 1282.4, "sub1_db": 7.59},
                "tolerances": {"dominant_peak_hz": 60.0, "sub1_db": 0.60},
            },
            {
                "physics_ref_id": "WATER_DISTILLED",
                "measured_features": {"dominant_peak_hz": 2503.0, "sub1_db": 9.37},
                "tolerances": {"dominant_peak_hz": 60.0, "sub1_db": 0.60},
            },
            {
                "physics_ref_id": "OIL_SOY_GREAT_VALUE",
                "measured_features": {"dominant_peak_hz": 2504.0, "sub1_db": 9.75},
                "tolerances": {"dominant_peak_hz": 60.0, "sub1_db": 0.60},
            },
        ]
        compiled = compile_recognition_library(
            physics_library=self.physics_lib,
            apparatus=self.iphone_apparatus,
            substance_ids=[
                "AIR_DRY_20C",
                "WATER_DISTILLED",
                "OIL_SOY_GREAT_VALUE",
                "WATER_TAP_LOCAL",
                "GLYCERIN_50PCT_WATER_AQ",
            ],
            calibration_anchors=anchors,
            calibrated_feature_ids=["dominant_peak_hz", "sub1_db"],
        )
        self.assertTrue(validate_library(compiled))
        by_entry = {e["entry_id"]: e for e in compiled["entries"]}
        self.assertEqual(by_entry["AIR_DRY_20C"]["provenance"], "EMPIRICALLY_TRAINED")
        self.assertEqual(by_entry["WATER_DISTILLED"]["provenance"], "EMPIRICALLY_TRAINED")
        self.assertEqual(by_entry["OIL_SOY_GREAT_VALUE"]["provenance"], "EMPIRICALLY_TRAINED")
        self.assertEqual(by_entry["WATER_TAP_LOCAL"]["provenance"], "CALIBRATED")
        self.assertEqual(by_entry["GLYCERIN_50PCT_WATER_AQ"]["provenance"], "CALIBRATED")


if __name__ == "__main__":
    unittest.main()
