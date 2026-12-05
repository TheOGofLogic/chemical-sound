"""Automated Tests for 5x4 Placement-Aware Robust MAD Pairing Engine (v0.7.2)."""

from __future__ import annotations

import csv
import tempfile
import unittest
from pathlib import Path

from liquid_analyzer.placement_pairing import (
    NIST_MAD_SCALE,
    PLACEMENT_CONDITIONS,
    PlacementScanRecord,
    STABLE_13_PARAMETERS,
    compute_placement_aware_pair,
    export_20scan_pair_csv,
)


def _make_20_placement_scans(
    p_offsets: dict[str, float] | None = None,
    within_offsets: list[float] | None = None,
    empty_id: str | None = "EMPTY_01",
    geometry_override_p5: str | None = None,
    invalidate_index: int | None = None,
) -> list[PlacementScanRecord]:
    p_offsets = p_offsets or {"P1": 0.0, "P2": 0.5, "P3": -0.5, "P4": 1.0, "P5": -1.0}
    within_offsets = within_offsets or [-0.1, -0.05, 0.05, 0.1]
    scans = []
    idx = 0
    for pid in ["P1", "P2", "P3", "P4", "P5"]:
        for rep in range(4):
            idx += 1
            base = 2.0 + p_offsets[pid] + within_offsets[rep]
            params = {k: base for k in STABLE_13_PARAMETERS}
            params["spectral_centroid_hz"] = 3400.0 + 20.0 * p_offsets[pid] + 4.0 * within_offsets[rep]
            scans.append(
                PlacementScanRecord(
                    scan_index=idx,
                    placement_id=pid,
                    placement_condition=PLACEMENT_CONDITIONS[pid],
                    replicate_in_placement=rep + 1,
                    timestamp_utc=f"2026-12-05T14:40:{idx:02d}Z",
                    geometry_id=geometry_override_p5 if (pid == "P5" and geometry_override_p5) else "STATIONARY_15IN_BASELINE",
                    empty_reference_scan_id=empty_id,
                    parameters=params,
                    envelope_64_db=[float(i) * 0.1 + p_offsets[pid] for i in range(64)],
                    quality_status="INVALID" if idx == invalidate_index else "VALID",
                    quality_reason="CLIPPED" if idx == invalidate_index else "",
                )
            )
    return scans


class PlacementPairingTests(unittest.TestCase):
    def test_01_exact_nist_mad_within_between_and_operating_scale(self) -> None:
        # Within offsets [-0.1, -0.05, 0.05, 0.1] -> placement median = 2.0 + p_off, withinMAD = 0.075
        # Placement centers: [1.0, 1.5, 2.0, 2.5, 3.0] -> classCenter = 2.0, betweenMAD = 0.5
        scans = _make_20_placement_scans()
        rep = compute_placement_aware_pair(
            sample_id="H2O_DIST",
            known_identity="Water",
            pair_session_id="PAIR_W_01",
            scans=scans,
            tolerance_multiplier=2.0,
        )
        self.assertTrue(rep.ready)
        self.assertEqual(rep.status_label, "READY")
        self.assertEqual(rep.valid_scan_count, 20)
        self.assertEqual(rep.valid_placement_count, 5)

        s0 = rep.parameter_stats["subband_0_db"]
        self.assertEqual(len(s0.raw_values), 20)
        self.assertAlmostEqual(s0.class_center, 2.0, places=6)
        self.assertAlmostEqual(s0.within_placement_scale, NIST_MAD_SCALE * 0.075, places=6)
        self.assertAlmostEqual(s0.between_placement_scale, NIST_MAD_SCALE * 0.5, places=6)
        # Operating scale must select the LARGER between-placement variation!
        self.assertAlmostEqual(s0.operating_scale, s0.between_placement_scale, places=6)
        self.assertAlmostEqual(s0.final_tolerance, 2.0 * s0.between_placement_scale, places=6)

        # Converts cleanly into Option 2 ClassToleranceModel
        tol_model = rep.to_tolerance_model()
        self.assertEqual(len(tol_model.reference_scan_ids), 20)

    def test_02_resolution_floor_prevents_zero_tolerance_on_identical_scans(self) -> None:
        scans = _make_20_placement_scans(
            p_offsets={"P1": 0.0, "P2": 0.0, "P3": 0.0, "P4": 0.0, "P5": 0.0},
            within_offsets=[0.0, 0.0, 0.0, 0.0],
        )
        rep = compute_placement_aware_pair("H2O_DIST", "Water", "PAIR_FLAT", scans)
        self.assertTrue(rep.ready)
        self.assertEqual(rep.parameter_stats["subband_0_db"].operating_scale, 0.0)
        self.assertAlmostEqual(rep.parameter_stats["subband_0_db"].final_tolerance, 0.25, places=6)

    def test_03_step7_gates_reject_incomplete_missing_empty_and_geometry_shift(self) -> None:
        # 19 valid scans (1 invalid in P5 -> placement P5 has only 3 valid scans)
        rep_inv = compute_placement_aware_pair("H2O_DIST", "Water", "P_INV", _make_20_placement_scans(invalidate_index=20))
        self.assertFalse(rep_inv.ready)
        self.assertEqual(rep_inv.status_label, "NOT READY")
        with self.assertRaises(ValueError):
            rep_inv.to_tolerance_model()

        # Missing Empty Cup reference
        rep_no_empty = compute_placement_aware_pair("H2O_DIST", "Water", "P_NOE", _make_20_placement_scans(empty_id=None))
        self.assertFalse(rep_no_empty.ready)
        self.assertIn("MISSING_EMPTY_CUP_REFERENCE", rep_no_empty.failure_reasons)

        # Geometry changed on P5
        rep_geom = compute_placement_aware_pair(
            "H2O_DIST", "Water", "P_GEOM", _make_20_placement_scans(geometry_override_p5="HANDHELD_GENERAL")
        )
        self.assertFalse(rep_geom.ready)
        self.assertTrue(any("GEOMETRY_CHANGED_DURING_PAIR" in r for r in rep_geom.failure_reasons))

    def test_04_csv_export_preserves_all_20_rows_and_required_columns(self) -> None:
        scans = _make_20_placement_scans()
        rep = compute_placement_aware_pair("H2O_DIST", "Water", "PAIR_CSV_01", scans)
        with tempfile.TemporaryDirectory() as td:
            out_csv = export_20scan_pair_csv(rep, Path(td) / "water_20scan_pair.csv")
            with out_csv.open("r", encoding="utf-8", newline="") as f:
                rows = list(csv.DictReader(f))
            self.assertEqual(len(rows), 20)
            self.assertEqual(rows[0]["placement_id"], "P1")
            self.assertEqual(rows[19]["placement_id"], "P5")
            self.assertEqual(rows[0]["paired_flag"], "TRUE")
            for pname in STABLE_13_PARAMETERS:
                self.assertIn(pname, rows[0])


if __name__ == "__main__":
    unittest.main()
