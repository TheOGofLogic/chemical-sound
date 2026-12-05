"""All 14 Required Automated Tests for Liquid Analyzer v0.7.1 (Build 31) Option 2.

Verifies:
  1. All six classes are evaluated independently.
  2. Parameter-specific tolerances are used.
  3. Normalized miss is calculated accurately (|x - c| / t).
  4. Boundary values (0.25, 0.50, 1.00, 1.50, 2.50) receive the exact right level.
  5. Exact miss distance outside tolerance is preserved.
  6. Critical Level 6 failures remain visible and block acceptance.
  7. Class ordering does not affect the result.
  8. Nearest class still returns UNKNOWN when criteria fail.
  9. Near-tied candidates return AMBIGUOUS.
 10. Invalid acquisition returns INVALID (never a liquid identity).
 11. Option 1 (Bounded Shift NCC) remains unchanged and independent.
 12. Both matchers process the exact same scan identifier and raw measurement.
 13. Blind truth remains unavailable (`actualClassId: null`) until unblinding.
 14. Exported bundle validates cleanly against `schemas/liquid-analyzer.schema.json`.
"""

from __future__ import annotations

import random
import unittest
from pathlib import Path

from liquid_analyzer.shift_invariant_engine import (
    BoundedNCCMatcher,
    RawAcousticMeasurement,
    Stage1Outcome,
)
from liquid_analyzer.tolerance_matcher import (
    ClassToleranceModel,
    FrozenToleranceRule,
    ParameterSpec,
    ParameterToleranceMatcher,
    ToleranceLevel,
    classify_tolerance_level,
    evaluate_dual_matchers_side_by_side,
    export_schema_compliant_bundle,
    validate_against_liquid_analyzer_schema,
)
from tests.test_shift_invariant_directive import (
    CONTROLLED_PEAKS,
    GLASS_BASE,
    _synth_spectrum,
    build_controlled_fixture,
)


SCHEMA_PATH = Path(__file__).resolve().parents[1] / "schemas" / "liquid-analyzer.schema.json"


def _make_six_class_tolerance_models() -> list[ClassToleranceModel]:
    # 6 distinct parameter-by-parameter centers with individual tolerances & weights
    specs_by_class = {
        "H2O_DIST":          ("Water",         [4.1, 2.9, 7.2, 1.5, 5.0, 3.8]),
        "MILK_WHOLE":        ("Milk",          [2.0, 5.5, 4.0, 3.5, 2.2, 6.0]),
        "OIL_VEG_SOY":       ("Cooking Oil",   [1.2, 1.8, 2.0, 6.2, 1.1, 8.5]),
        "VIN_WHITE_5PCT":    ("Vinegar",       [3.5, 2.1, 6.5, 2.8, 4.2, 4.9]),
        "NACL_AQ_BRINE_MED": ("Salt Water",    [1.8, 3.8, 8.8, 1.9, 6.4, 2.5]),
        "ETOH_PURE":         ("Ethanol",       [6.2, 0.9, 3.1, 4.8, 3.0, 1.2]),
    }
    tols = [0.4, 0.5, 0.3, 0.7, 0.2, 0.4]
    weights = [1.5, 1.5, 1.2, 1.0, 1.5, 1.0]
    crit = [True, True, False, False, True, False]

    models = []
    for cid, (name, centers) in specs_by_class.items():
        params = [
            ParameterSpec(
                name=f"P{i + 1}",
                center=centers[i],
                tolerance=tols[i],
                weight=weights[i],
                is_critical=crit[i],
            )
            for i in range(6)
        ]
        models.append(
            ClassToleranceModel(
                class_id=cid,
                display_name=name,
                reference_scan_ids=[f"TR_{cid}_0", f"TR_{cid}_1"],
                parameters=params,
            )
        )
    return models


def _make_scan(
    scan_id: str,
    pvals: list[float],
    peaks_key: str = "H2O_DIST",
    shift: int = 0,
    snr: float = 20.0,
    tail_snr: float = 12.0,
    clipped: int = 0,
    true_label: str | None = None,
) -> RawAcousticMeasurement:
    return RawAcousticMeasurement(
        scan_id=scan_id,
        timestamp_utc="2026-12-05T14:00:00Z",
        spectral_envelope_db=_synth_spectrum(
            CONTROLLED_PEAKS[peaks_key],
            shift_bins=shift,
            noise_seed=11,
            noise_std=0.08,
            base_glass=GLASS_BASE,
        ),
        time_envelope_db=[-12.0] * 32,
        parameter_vector={f"P{i + 1}": pvals[i] for i in range(len(pvals))},
        snr_db=snr,
        tail_snr_db=tail_snr,
        clipped_samples=clipped,
        geometry_condition="STATIONARY_3IN_FIXTURE",
        empty_reference_id="EMPTY_REF_01",
        true_label_audit_only=true_label,
    )


class ToleranceMatcherV071Tests(unittest.TestCase):
    def setUp(self) -> None:
        self.models = _make_six_class_tolerance_models()
        self.matcher = ParameterToleranceMatcher(FrozenToleranceRule())
        self.ncc_lib, _ = build_controlled_fixture()

    def test_01_boundary_values_map_to_exact_six_tolerance_levels(self) -> None:
        self.assertEqual(classify_tolerance_level(0.00), ToleranceLevel.EXACT)
        self.assertEqual(classify_tolerance_level(0.25), ToleranceLevel.EXACT)
        self.assertEqual(classify_tolerance_level(0.2501), ToleranceLevel.STRONG)
        self.assertEqual(classify_tolerance_level(0.50), ToleranceLevel.STRONG)
        self.assertEqual(classify_tolerance_level(0.5001), ToleranceLevel.ACCEPTABLE)
        self.assertEqual(classify_tolerance_level(1.00), ToleranceLevel.ACCEPTABLE)
        self.assertEqual(classify_tolerance_level(1.0001), ToleranceLevel.BORDERLINE)
        self.assertEqual(classify_tolerance_level(1.50), ToleranceLevel.BORDERLINE)
        self.assertEqual(classify_tolerance_level(1.5001), ToleranceLevel.OUTSIDE)
        self.assertEqual(classify_tolerance_level(2.50), ToleranceLevel.OUTSIDE)
        self.assertEqual(classify_tolerance_level(2.5001), ToleranceLevel.INCOMPATIBLE)

    def test_02_all_six_classes_evaluated_normalized_miss_and_exact_miss_distance(self) -> None:
        # P1..P5 in tolerance for Water; P6 = 5.0 vs center 3.8, tol 0.4 -> absDiff=1.2, nm=3.0, outside=0.8
        scan = _make_scan("S_WATER_P6MISS", [4.2, 3.0, 7.3, 2.0, 5.1, 5.0])
        res = self.matcher.classify(scan, self.models)
        self.assertEqual(len(res.ranked_candidates), 6)
        self.assertEqual(res.outcome, Stage1Outcome.MATCH)
        self.assertEqual(res.matched_class_id, "H2O_DIST")

        water_eval = res.ranked_candidates[0]
        self.assertEqual(water_eval.matched_count, 5)
        self.assertEqual(water_eval.total_count, 6)
        self.assertEqual(len(water_eval.failed_parameters), 1)
        p6 = water_eval.failed_parameters[0]
        self.assertEqual(p6.parameter_name, "P6")
        self.assertAlmostEqual(p6.absolute_difference, 1.2, places=6)
        self.assertAlmostEqual(p6.normalized_miss, 3.0, places=6)
        self.assertAlmostEqual(p6.distance_outside_tolerance, 0.8, places=6)
        self.assertEqual(p6.level, ToleranceLevel.INCOMPATIBLE)
        self.assertAlmostEqual(p6.weighted_penalty, 2.0, places=6)  # 1.0 * (3.0 - 1.0)

    def test_03_critical_level6_failure_is_visible_and_blocks_acceptance(self) -> None:
        # P1 is CRITICAL for Water (center 4.1, tol 0.4). Setting P1 = 5.5 -> nm = 3.5 (Level 6!)
        scan = _make_scan("S_CRIT_FAIL", [5.5, 2.9, 7.2, 1.5, 5.0, 3.8])
        res = self.matcher.classify(scan, self.models)
        self.assertNotEqual(res.outcome, Stage1Outcome.MATCH)
        water_eval = next(e for e in res.ranked_candidates if e.class_id == "H2O_DIST")
        self.assertEqual(water_eval.critical_level6_failures, ["P1"])
        self.assertFalse(water_eval.accepted)

    def test_04_class_order_randomization_does_not_change_result(self) -> None:
        scan = _make_scan("S_ORDER", [1.25, 1.85, 2.05, 6.1, 1.12, 8.4], peaks_key="OIL_VEG_SOY")
        ref = self.matcher.classify(scan, self.models)
        rng = random.Random(99)
        for _ in range(5):
            shuffled = list(self.models)
            rng.shuffle(shuffled)
            got = self.matcher.classify(scan, shuffled)
            self.assertEqual(got.outcome, ref.outcome)
            self.assertEqual(got.matched_class_id, ref.matched_class_id)
            self.assertAlmostEqual(got.best_penalty or 0.0, ref.best_penalty or 0.0, places=9)

    def test_05_nearest_class_still_returns_unknown_for_excluded_7th_liquid(self) -> None:
        # Completely outside all 6 classes
        scan = _make_scan("S_EXCLUDED_7TH", [9.5, 9.5, 0.1, 9.5, 9.5, 0.1], peaks_key="GLYCEROL_EXCLUDED")
        res = self.matcher.classify(scan, self.models)
        self.assertEqual(res.outcome, Stage1Outcome.UNKNOWN)
        self.assertIsNone(res.matched_class_id)
        self.assertIsNotNone(res.best_class_id)  # Nearest recorded for audit only!

    def test_06_near_tied_candidates_return_ambiguous(self) -> None:
        # Two very close classes sharing overlapping tolerances
        m_a = ClassToleranceModel(
            class_id="CLASS_A",
            display_name="Class A",
            reference_scan_ids=["A1"],
            parameters=[ParameterSpec(f"P{i+1}", 5.0, 0.5, 1.0, False) for i in range(6)],
        )
        m_b = ClassToleranceModel(
            class_id="CLASS_B",
            display_name="Class B",
            reference_scan_ids=["B1"],
            parameters=[ParameterSpec(f"P{i+1}", 5.1, 0.5, 1.0, False) for i in range(6)],
        )
        scan = _make_scan("S_TIED", [5.05] * 6)
        res = self.matcher.classify(scan, [m_a, m_b])
        self.assertEqual(res.outcome, Stage1Outcome.AMBIGUOUS)
        self.assertIsNone(res.matched_class_id)

    def test_07_invalid_acquisition_cannot_return_liquid_identity(self) -> None:
        bad = _make_scan("S_BAD", [4.1, 2.9, 7.2, 1.5, 5.0, 3.8], snr=1.5, clipped=20)
        res = self.matcher.classify(bad, self.models)
        self.assertEqual(res.outcome, Stage1Outcome.INVALID)
        self.assertIsNone(res.matched_class_id)

    def test_08_dual_side_by_side_disagreement_independence_blinding_and_schema(self) -> None:
        # Option 1 sees shifted Water (+2 bins -> MATCH H2O_DIST); Option 2 sees Milk parameters -> MATCH MILK_WHOLE
        # Proves: (a) Option 1 untouched, (b) identical scan_id & raw_sha256, (c) explicit DISAGREE banner!
        scan = _make_scan(
            "S_DUAL_01",
            [2.0, 5.5, 4.0, 3.5, 2.2, 6.0],  # Milk params
            peaks_key="H2O_DIST",            # Water 64-bin spectrum shifted +2
            shift=2,
            true_label="H2O_DIST",
        )
        direct_opt1 = BoundedNCCMatcher(app_version="0.7.1").classify(scan, self.ncc_lib)
        dual = evaluate_dual_matchers_side_by_side(scan, self.ncc_lib, self.models)

        self.assertEqual(dual.option1_ncc.final_outcome, direct_opt1.final_outcome)
        self.assertEqual(dual.option1_ncc.matched_class_id, direct_opt1.matched_class_id)
        self.assertEqual(dual.option1_ncc.scan_id, dual.option2_tolerance.scan_id)
        self.assertEqual(dual.option1_ncc.raw_measurement_ref, dual.option2_tolerance.raw_measurement_ref)
        self.assertTrue(dual.matchers_disagree)
        self.assertEqual(dual.disagreement_banner, "MATCHERS DISAGREE: REVIEW EVIDENCE")

        # Blind export must hide actualClassId until unblinding & validate against Draft 2020-12 JSON Schema
        blind_doc = export_schema_compliant_bundle(self.ncc_lib, [(scan, dual)], include_unblinded_truth=False)
        self.assertIsNone(blind_doc["scanRecords"][0]["actualClassId"])
        self.assertEqual(blind_doc["constituentReferences"], [])
        self.assertEqual(blind_doc["scanRecords"][0]["constituentFindings"], [])
        errors = validate_against_liquid_analyzer_schema(blind_doc, SCHEMA_PATH)
        self.assertEqual(errors, [])

        # Unblinded export reveals truth only when explicitly requested
        unblind_doc = export_schema_compliant_bundle(self.ncc_lib, [(scan, dual)], include_unblinded_truth=True)
        self.assertEqual(unblind_doc["scanRecords"][0]["actualClassId"], "H2O_DIST")


if __name__ == "__main__":
    unittest.main()
