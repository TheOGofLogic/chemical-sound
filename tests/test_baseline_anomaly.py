"""Unit tests for Mode 1 Known-Baseline Anomaly Detection, Modular Library Packs, and CSV Change Test Scorer."""

from __future__ import annotations

from pathlib import Path
import tempfile
import unittest

import numpy as np

from liquid_analyzer.baseline_anomaly import (
    ChangeTestTrial,
    ModularLibraryPackManifest,
    SAFETY_NEGATIVE_DISCLAIMER,
    evaluate_baseline_comparison,
    fit_known_baseline_profile,
    load_change_test_csv,
    score_drink_change_experiment,
)


class TestBaselineAnomalyAndChangeTest(unittest.TestCase):
    def test_01_never_says_safe_and_flags_anomalies(self) -> None:
        rng = np.random.default_rng(11)
        fnames = ["primary_peak_hz", "decay_db_per_s", "hf_scatter_db"]
        base_scans = [
            {
                "primary_peak_hz": 2550.0 + float(rng.normal(0.0, 12.0)),
                "decay_db_per_s": 88.0 + float(rng.normal(0.0, 2.5)),
                "hf_scatter_db": -8.2 + float(rng.normal(0.0, 0.3)),
            }
            for _ in range(6)
        ]
        profile = fit_known_baseline_profile("DRINK_1", "PHONE_LOCAL_V1", base_scans, fnames)

        # Unchanged follow-up -> NO_ANOMALY_WITHIN_CAPABILITY (NEVER "SAFE TO DRINK")
        unchanged = evaluate_baseline_comparison(
            {"primary_peak_hz": 2554.0, "decay_db_per_s": 89.0, "hf_scatter_db": -8.1},
            scan_config_id="PHONE_LOCAL_V1",
            qc_passed=True,
            baseline=profile,
        )
        self.assertEqual(unchanged.status, "NO_ANOMALY_WITHIN_CAPABILITY")
        self.assertNotIn("SAFE TO DRINK", unchanged.user_message.upper())
        self.assertEqual(unchanged.safety_disclaimer, SAFETY_NEGATIVE_DISCLAIMER)

        # Adulterated / altered follow-up -> ANOMALY_DETECTED
        changed = evaluate_baseline_comparison(
            {"primary_peak_hz": 2380.0, "decay_db_per_s": 115.0, "hf_scatter_db": -4.5},
            scan_config_id="PHONE_LOCAL_V1",
            qc_passed=True,
            baseline=profile,
        )
        self.assertEqual(changed.status, "ANOMALY_DETECTED")
        self.assertGreater(changed.distance_score or 0.0, profile.anomaly_threshold)

        # Config mismatch or failed QC -> INVALID_SCAN
        invalid = evaluate_baseline_comparison(
            {"primary_peak_hz": 2550.0, "decay_db_per_s": 88.0, "hf_scatter_db": -8.2},
            scan_config_id="DIFFERENT_CONFIG",
            qc_passed=True,
            baseline=profile,
        )
        self.assertEqual(invalid.status, "INVALID_SCAN")

    def test_02_modular_library_pack_domains(self) -> None:
        pack = ModularLibraryPackManifest(
            pack_id="PACK_SAFETY_V1",
            pack_name="Personal Safety Anomaly Screening Pack",
            domain="PERSONAL_SAFETY",
            pack_version="1.0.0",
            acquisition_config_id="CONTACT_COASTER_V1",
            included_entry_ids=["H2O_DIST", "ETOH_40_SPIRIT"],
            validated_entry_count=0,
            characterized_lod_summary="Pending empirical bench validation",
            intended_use_warning=SAFETY_NEGATIVE_DISCLAIMER,
        )
        self.assertEqual(pack.to_dict()["domain"], "PERSONAL_SAFETY")
        with self.assertRaises(ValueError):
            ModularLibraryPackManifest(
                pack_id="BAD",
                pack_name="Bad",
                domain="UNKNOWN_DOMAIN",
                pack_version="1.0.0",
                acquisition_config_id="C1",
                included_entry_ids=[],
                validated_entry_count=0,
                characterized_lod_summary="",
                intended_use_warning="",
            )

    def test_03_csv_drink_change_feasibility_scorer_detects_lod_boundary(self) -> None:
        # Simulate a real-phone CSV where large changes are caught (DOSE_10PCT) but tiny trace (DOSE_0.25PCT) is buried in noise
        rows = [
            "scan_num,test_condition,is_changed,final_status,primary_peak_hz,container_centroid_hz,decay_db_per_s,hf_scatter_db",
            "1,BASELINE,0,NO_VALIDATED_MATCH,2550,3500,88,-8.2",
            "2,BASELINE,0,NO_VALIDATED_MATCH,2562,3520,91,-8.0",
            "3,BASELINE,0,NO_VALIDATED_MATCH,2541,3485,86,-8.5",
            "4,BASELINE,0,NO_VALIDATED_MATCH,2555,3510,89,-8.1",
            "5,BASELINE,0,NO_VALIDATED_MATCH,2548,3495,87,-8.3",
            "6,UNCHANGED_CONTROL,0,NO_VALIDATED_MATCH,2558,3512,90,-8.1",
            "7,UNCHANGED_CONTROL,0,NO_VALIDATED_MATCH,2544,3490,87,-8.4",
            "8,UNCHANGED_CONTROL,0,NO_VALIDATED_MATCH,2552,3505,89,-8.2",
            "9,DOSE_0.25PCT,1,NO_VALIDATED_MATCH,2556,3508,89,-8.1",
            "10,DOSE_0.25PCT,1,NO_VALIDATED_MATCH,2549,3498,88,-8.3",
            "11,DOSE_10PCT,1,NO_VALIDATED_MATCH,2390,3210,122,-4.8",
            "12,DOSE_10PCT,1,NO_VALIDATED_MATCH,2375,3195,126,-4.5",
            "13,DOSE_10PCT,1,NO_VALIDATED_MATCH,2382,3205,124,-4.7",
        ]
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "phone_change_test.csv"
            p.write_text("\n".join(rows) + "\n", encoding="utf-8")
            trials, feats = load_change_test_csv(p)
            report = score_drink_change_experiment(trials, feats)

        self.assertEqual(report["overall_false_alarm_rate"], 0.0)
        self.assertIn("DOSE_10PCT", report["detectable_conditions_tpr_ge_85pct"])
        self.assertIn("DOSE_0.25PCT", report["missed_conditions_tpr_lt_85pct"])
        self.assertEqual(report["per_condition"]["DOSE_10PCT"]["sensitivity_tpr"], 1.0)
        self.assertEqual(report["per_condition"]["DOSE_0.25PCT"]["false_negative_rate"], 1.0)


if __name__ == "__main__":
    unittest.main()
