"""Paired Shift-Invariance Blind-Test Validation Runner (Part II & Part V).

Runs Method 1 (Fixed-Position Zero-Shift Scorer) vs. Method 2 (Bounded Shift-Invariant NCC)
on identical blind scans across Conditions A–E, and prints the complete Part II audit report.
"""

from __future__ import annotations

import json
import random
import statistics
import sys
from pathlib import Path
from typing import List, Tuple

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT / "src") not in sys.path:
    sys.path.insert(0, str(ROOT / "src"))
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from liquid_analyzer.shift_invariant_engine import (
    RawAcousticMeasurement,
    RepositioningCondition,
    ShiftInvarianceValidationRunner,
)
from tests.test_shift_invariant_directive import (
    CONTROLLED_PEAKS,
    GLASS_BASE,
    _synth_spectrum,
    build_controlled_fixture,
)


def main() -> None:
    lib, _ = build_controlled_fixture()
    blind_scans: List[Tuple[RawAcousticMeasurement, str]] = []
    conditions = [
        (RepositioningCondition.CONDITION_A_STATIONARY, 0),
        (RepositioningCondition.CONDITION_B_CONTROLLED_REPLACEMENT, 1),
        (RepositioningCondition.CONDITION_C_SMALL_LATERAL, 2),
        (RepositioningCondition.CONDITION_D_SMALL_ROTATION, -2),
    ]
    seed = 500
    for cid in lib.active_class_ids:
        for cond, shift in conditions:
            seed += 1
            meas = RawAcousticMeasurement(
                scan_id=f"BLIND_{cid}_{cond.name}",
                timestamp_utc="2026-12-05T13:20:00Z",
                spectral_envelope_db=_synth_spectrum(
                    CONTROLLED_PEAKS[cid],
                    shift_bins=shift,
                    noise_seed=seed,
                    noise_std=0.18,
                    base_glass=GLASS_BASE,
                ),
                time_envelope_db=[-12.0] * 32,
                parameter_vector={"primary_peak_hz": 2575.0},
                snr_db=20.0,
                tail_snr_db=12.5,
                clipped_samples=0,
                geometry_condition="STATIONARY_3IN_FIXTURE",
                condition_tag=cond.value,
            )
            blind_scans.append((meas, cid))

    for k in range(4):
        seed += 1
        meas = RawAcousticMeasurement(
            scan_id=f"BLIND_EXCLUDED_{k}",
            timestamp_utc="2026-12-05T13:21:00Z",
            spectral_envelope_db=_synth_spectrum(
                CONTROLLED_PEAKS["GLYCEROL_EXCLUDED"],
                shift_bins=(k % 3) - 1,
                noise_seed=seed,
                noise_std=0.18,
                base_glass=GLASS_BASE,
            ),
            time_envelope_db=[-12.0] * 32,
            parameter_vector={"primary_peak_hz": 2610.0},
            snr_db=20.0,
            tail_snr_db=12.5,
            clipped_samples=0,
            geometry_condition="STATIONARY_3IN_FIXTURE",
            condition_tag=RepositioningCondition.CONDITION_E_EXCLUDED_UNKNOWN.value,
        )
        blind_scans.append((meas, "GLYCEROL_EXCLUDED"))

    random.Random(2026).shuffle(blind_scans)
    runner = ShiftInvarianceValidationRunner(app_version="0.7.0")
    report = runner.evaluate(
        library=lib,
        blind_scans=blind_scans,
        excluded_unknown_label="GLYCEROL_EXCLUDED",
    )

    print("=== PAIRED SHIFT-INVARIANCE VALIDATION REPORT (CONTROLLED FIXTURE) ===")
    print(f"Verdict: {report.prospective_verdict}")
    print(f"Method 1 (Fixed-Position) Known Accuracy:        {report.method1_known_accuracy * 100:.1f}%")
    print(f"Method 2 (Bounded Shift NCC) Known Accuracy:     {report.method2_known_accuracy * 100:.1f}%")
    print(f"Method 1 Unknown Rejection Rate (7th liquid):    {report.method1_unknown_rejection_rate * 100:.1f}%")
    print(f"Method 2 Unknown Rejection Rate (7th liquid):    {report.method2_unknown_rejection_rate * 100:.1f}%")
    print(f"Same-liquid pre-alignment median NCC:            {statistics.median(report.same_liquid_pre_scores):.3f}")
    print(f"Same-liquid post-alignment median NCC:           {statistics.median(report.same_liquid_post_scores):.3f}")
    print(f"Diff-liquid pre-alignment median NCC:            {statistics.median(report.diff_liquid_pre_scores):.3f}")
    print(f"Diff-liquid post-alignment median NCC:           {statistics.median(report.diff_liquid_post_scores):.3f}")
    print(f"Method 2 mean best-vs-second separation:         {report.method2_mean_separation:.3f}")
    print(f"Selected alignment offsets (min..max):           {min(report.selected_offsets)}..{max(report.selected_offsets)}")
    print("\nProspective Criteria Checks:")
    for k, v in report.criteria_checks.items():
        print(f"  [{'PASS' if v else 'FAIL'}] {k}")
    print("\nMethod 2 Confusion Matrix:")
    print(json.dumps(report.method2_confusion_matrix, indent=2))


if __name__ == "__main__":
    main()
