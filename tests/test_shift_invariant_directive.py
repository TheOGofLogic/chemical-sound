"""Part IV Automated Tests for the Antigravity Implementation Directive.

Verifies all 15 mandatory architectural, scientific, and epistemic invariants:
  1. Every liquid identity has paired measured signatures.
  2. Label-only library entries are rejected.
  3. Class order randomization does not change results.
  4. New scans are compared against every active class.
  5. Bounded alignment records the selected offset.
  6. Out-of-range alignment is rejected.
  7. Nearest-class scoring does not override UNKNOWN.
  8. Insufficient best-versus-second-best separation returns AMBIGUOUS.
  9. Invalid acquisition returns INVALID SCAN (never NO TARGET).
 10. Excluded 7th liquid returns UNKNOWN in the controlled fixture.
 11. Constituent results remain separate from whole-liquid identity.
 12. Composition knowledge is never represented as directly measured composition.
 13. Unexplained residual can coexist with recognized constituents.
 14. Musical output cannot alter classification.
 15. Raw measurements, pre/post scores, offsets, and thresholds remain preserved.
"""

from __future__ import annotations

import math
import random
import unittest
from typing import Dict, List, Tuple

from liquid_analyzer.shift_invariant_engine import (
    BoundedNCCMatcher,
    ConstituentDetectionState,
    ConstituentReferenceRecord,
    FrozenMatcherThresholds,
    PairedSignatureLibrary,
    RawAcousticMeasurement,
    RepositioningCondition,
    SampleClassificationKind,
    ShiftInvarianceValidationRunner,
    Stage1Outcome,
    Stage2ConstituentAnalyzer,
    VERIFIED_REFERENCE_CHEMISTRY,
    ValidationState,
    WholeLiquidClassRecord,
    build_downstream_sonification,
    build_paired_class_record,
)


def _synth_spectrum(
    peaks: List[Tuple[float, float, float]],
    n_bins: int = 64,
    shift_bins: int = 0,
    noise_seed: int = 0,
    noise_std: float = 0.08,
    base_glass: List[float] | None = None,
) -> List[float]:
    rng = random.Random(noise_seed)
    out = []
    for i in range(n_bins):
        pos = i - shift_bins
        val = 0.0
        for center, amp, width in peaks:
            val += amp * math.exp(-0.5 * ((pos - center) / width) ** 2)
        if base_glass is not None:
            val += base_glass[i]
        val += rng.gauss(0.0, noise_std)
        out.append(val)
    return out


# 6 distinct controlled liquid signatures + Empty Glass + 7th excluded liquid (Glycerol/Syrup)
GLASS_BASE = [4.0 * math.sin(i * 0.25) - 0.05 * i for i in range(64)]

CONTROLLED_PEAKS: Dict[str, List[Tuple[float, float, float]]] = {
    "H2O_DIST":          [(14.0, 6.0, 2.2), (34.0, 4.5, 2.5), (50.0, -3.5, 3.0)],
    "MILK_WHOLE":        [(18.0, 5.2, 3.2), (38.0, 3.8, 3.0), (54.0, 2.6, 2.8)],
    "OIL_VEG_SOY":       [(10.0, 7.5, 2.8), (26.0, -5.0, 2.5), (46.0, 3.2, 3.5)],
    "VIN_WHITE_5PCT":    [(15.0, 4.0, 2.0), (28.0, 6.2, 2.0), (44.0, -4.5, 2.5)],
    "NACL_AQ_BRINE_MED": [(22.0, 6.8, 2.2), (42.0, 5.5, 2.2), (12.0, -4.0, 2.5)],
    "ETOH_PURE":         [(8.0, 5.8, 2.0), (30.0, -4.5, 2.2), (52.0, 6.8, 2.4)],
    # 7th excluded unknown control liquid (never enrolled in training!)
    "GLYCEROL_EXCLUDED": [(20.0, -7.0, 2.5), (36.0, -6.5, 2.5), (56.0, 8.0, 2.0)],
}


def build_controlled_fixture() -> Tuple[PairedSignatureLibrary, RawAcousticMeasurement]:
    empty_ref = RawAcousticMeasurement(
        scan_id="EMPTY_REF_01",
        timestamp_utc="2026-12-05T13:00:00Z",
        spectral_envelope_db=list(GLASS_BASE),
        time_envelope_db=[-10.0 - 0.5 * i for i in range(32)],
        parameter_vector={"primary_peak_hz": 2585.0, "sub0": 2.95, "sub2": 2.77},
        snr_db=22.0,
        tail_snr_db=14.0,
        clipped_samples=0,
        geometry_condition="STATIONARY_3IN_FIXTURE",
    )
    thr = FrozenMatcherThresholds(
        allowed_shift_min=-3,
        allowed_shift_max=3,
        match_threshold=0.86,
        ambiguity_threshold=0.78,
        unknown_rejection_boundary=0.78,
        min_separation=0.06,
        derivation_source="FROZEN_TRAINING_FIXTURE",
    )
    lib = PairedSignatureLibrary(
        library_id="SIX_LIQUID_FIXTURE_V1",
        library_version="2.0.0",
        geometry_condition="STATIONARY_3IN_FIXTURE",
        empty_glass_reference=empty_ref,
        thresholds=thr,
    )
    six_ids = [
        "H2O_DIST",
        "MILK_WHOLE",
        "OIL_VEG_SOY",
        "VIN_WHITE_5PCT",
        "NACL_AQ_BRINE_MED",
        "ETOH_PURE",
    ]
    for idx, cid in enumerate(six_ids):
        train_scans = [
            RawAcousticMeasurement(
                scan_id=f"TR_{cid}_{k}",
                timestamp_utc="2026-12-05T13:01:00Z",
                spectral_envelope_db=_synth_spectrum(
                    CONTROLLED_PEAKS[cid],
                    shift_bins=0,
                    noise_seed=100 * idx + k,
                    noise_std=0.12,
                    base_glass=GLASS_BASE,
                ),
                time_envelope_db=[-12.0 - 0.6 * i for i in range(32)],
                parameter_vector={"primary_peak_hz": 2550.0 + idx * 10.0},
                snr_db=21.0,
                tail_snr_db=13.5,
                clipped_samples=0,
                geometry_condition="STATIONARY_3IN_FIXTURE",
                empty_reference_id=empty_ref.scan_id,
            )
            for k in range(5)
        ]
        rec = build_paired_class_record(
            entry_id=cid,
            display_name=VERIFIED_REFERENCE_CHEMISTRY[cid].display_name,
            measurements=train_scans,
            empty_reference=empty_ref,
            thresholds=thr,
        )
        lib.add_verified_class(rec)
    lib.freeze()
    return lib, empty_ref


class ShiftInvariantDirectiveTests(unittest.TestCase):
    def setUp(self) -> None:
        self.lib, self.empty_ref = build_controlled_fixture()
        self.matcher = BoundedNCCMatcher(app_version="0.7.0")

    def test_01_every_active_liquid_has_paired_measured_signatures(self) -> None:
        self.assertEqual(len(self.lib.active_class_ids), 6)
        for cid in self.lib.active_class_ids:
            rec = self.lib.classes[cid]
            self.assertTrue(rec.is_functional_library_entry())
            self.assertGreaterEqual(len(rec.raw_measurements), 5)
            self.assertEqual(len(rec.frequency_response_template), 64)

    def test_02_label_only_library_entry_is_rejected(self) -> None:
        unfrozen = PairedSignatureLibrary(
            library_id="TEST_REJECT",
            library_version="2.0.0",
            geometry_condition="STATIONARY_3IN_FIXTURE",
            empty_glass_reference=self.empty_ref,
            thresholds=FrozenMatcherThresholds(),
        )
        label_only = WholeLiquidClassRecord(
            entry_id="ACETONE_LABEL_ONLY",
            display_name="Acetone (Label Only)",
            sample_type="PURE_LIQUID",
            known_composition=VERIFIED_REFERENCE_CHEMISTRY["ETOH_PURE"],
            classification_kind=SampleClassificationKind.PURE_LIQUID,
            library_version="2.0.0",
            validation_status=ValidationState.UNMEASURED_LABEL_ONLY,
        )
        self.assertFalse(label_only.is_functional_library_entry())
        with self.assertRaises(ValueError):
            unfrozen.add_verified_class(label_only)

    def test_03_class_order_randomization_does_not_change_results(self) -> None:
        scan = RawAcousticMeasurement(
            scan_id="ORD_TEST_01",
            timestamp_utc="2026-12-05T13:10:00Z",
            spectral_envelope_db=_synth_spectrum(
                CONTROLLED_PEAKS["VIN_WHITE_5PCT"], shift_bins=2, noise_seed=77, base_glass=GLASS_BASE
            ),
            time_envelope_db=[-12.0] * 32,
            parameter_vector={"primary_peak_hz": 2560.0},
            snr_db=20.0,
            tail_snr_db=12.0,
            clipped_samples=0,
            geometry_condition="STATIONARY_3IN_FIXTURE",
        )
        r_ref = self.matcher.classify(scan, self.lib)
        keys = list(self.lib.classes.keys())
        rng = random.Random(42)
        for _ in range(5):
            rng.shuffle(keys)
            shuffled_lib = PairedSignatureLibrary(
                library_id=self.lib.library_id,
                library_version=self.lib.library_version,
                geometry_condition=self.lib.geometry_condition,
                empty_glass_reference=self.lib.empty_glass_reference,
                thresholds=self.lib.thresholds,
                classes={k: self.lib.classes[k] for k in keys},
                frozen=True,
            )
            r_shuf = self.matcher.classify(scan, shuffled_lib)
            self.assertEqual(r_shuf.final_outcome, r_ref.final_outcome)
            self.assertEqual(r_shuf.matched_class_id, r_ref.matched_class_id)
            self.assertEqual(r_shuf.selected_alignment_offset, r_ref.selected_alignment_offset)
            self.assertAlmostEqual(r_shuf.best_score or 0.0, r_ref.best_score or 0.0, places=9)

    def test_04_new_scan_is_compared_against_every_active_class(self) -> None:
        scan = RawAcousticMeasurement(
            scan_id="ALL_CLASS_01",
            timestamp_utc="2026-12-05T13:10:00Z",
            spectral_envelope_db=_synth_spectrum(
                CONTROLLED_PEAKS["OIL_VEG_SOY"], shift_bins=-1, noise_seed=12, base_glass=GLASS_BASE
            ),
            time_envelope_db=[-12.0] * 32,
            parameter_vector={"primary_peak_hz": 2570.0},
            snr_db=20.0,
            tail_snr_db=12.0,
            clipped_samples=0,
            geometry_condition="STATIONARY_3IN_FIXTURE",
        )
        res = self.matcher.classify(scan, self.lib)
        self.assertEqual(set(res.per_class_scores.keys()), set(self.lib.active_class_ids))
        self.assertEqual(res.final_outcome, Stage1Outcome.MATCH)
        self.assertEqual(res.matched_class_id, "OIL_VEG_SOY")

    def test_05_bounded_alignment_records_exact_selected_offset(self) -> None:
        scan = RawAcousticMeasurement(
            scan_id="SHIFT_POS2",
            timestamp_utc="2026-12-05T13:11:00Z",
            spectral_envelope_db=_synth_spectrum(
                CONTROLLED_PEAKS["H2O_DIST"], shift_bins=2, noise_seed=5, noise_std=0.05, base_glass=GLASS_BASE
            ),
            time_envelope_db=[-12.0] * 32,
            parameter_vector={"primary_peak_hz": 2580.0},
            snr_db=21.0,
            tail_snr_db=13.0,
            clipped_samples=0,
            geometry_condition="STATIONARY_3IN_FIXTURE",
        )
        res = self.matcher.classify(scan, self.lib)
        self.assertEqual(res.final_outcome, Stage1Outcome.MATCH)
        self.assertEqual(res.matched_class_id, "H2O_DIST")
        self.assertEqual(res.selected_alignment_offset, 2)
        h2o_score = res.per_class_scores["H2O_DIST"]
        self.assertGreater(h2o_score.post_alignment_score, h2o_score.pre_alignment_score)

    def test_06_out_of_range_alignment_is_rejected(self) -> None:
        # Shifted by +9 bins (well outside frozen [-3, +3] range!)
        scan = RawAcousticMeasurement(
            scan_id="SHIFT_OUT_OF_RANGE",
            timestamp_utc="2026-12-05T13:12:00Z",
            spectral_envelope_db=_synth_spectrum(
                CONTROLLED_PEAKS["H2O_DIST"], shift_bins=9, noise_seed=9, noise_std=0.05, base_glass=GLASS_BASE
            ),
            time_envelope_db=[-12.0] * 32,
            parameter_vector={"primary_peak_hz": 2580.0},
            snr_db=21.0,
            tail_snr_db=13.0,
            clipped_samples=0,
            geometry_condition="STATIONARY_3IN_FIXTURE",
        )
        res = self.matcher.classify(scan, self.lib)
        self.assertEqual(res.final_outcome, Stage1Outcome.UNKNOWN)
        self.assertIsNone(res.matched_class_id)
        self.assertTrue(res.per_class_scores["H2O_DIST"].out_of_range_optimum_detected)
        self.assertIn("ALIGNMENT_OUT_OF_PERMITTED_RANGE", res.rejection_reason or "")

    def test_07_nearest_class_does_not_override_unknown_for_excluded_liquid(self) -> None:
        scan = RawAcousticMeasurement(
            scan_id="EXCLUDED_7TH_01",
            timestamp_utc="2026-12-05T13:13:00Z",
            spectral_envelope_db=_synth_spectrum(
                CONTROLLED_PEAKS["GLYCEROL_EXCLUDED"], shift_bins=1, noise_seed=33, base_glass=GLASS_BASE
            ),
            time_envelope_db=[-12.0] * 32,
            parameter_vector={"primary_peak_hz": 2610.0},
            snr_db=20.0,
            tail_snr_db=12.0,
            clipped_samples=0,
            geometry_condition="STATIONARY_3IN_FIXTURE",
        )
        res = self.matcher.classify(scan, self.lib)
        self.assertEqual(res.final_outcome, Stage1Outcome.UNKNOWN)
        self.assertIsNone(res.matched_class_id)
        self.assertIsNotNone(res.best_class_id)  # Nearest recorded for audit, NEVER forced to MATCH

    def test_08_insufficient_separation_returns_ambiguous(self) -> None:
        # Equal unit-norm 50/50 blend midway between Water and Milk -> both plausible, zero separation -> AMBIGUOUS
        w_sig = self.lib.classes["H2O_DIST"].frequency_response_template
        m_sig = self.lib.classes["MILK_WHOLE"].frequency_response_template
        w_norm = math.sqrt(sum(v * v for v in w_sig))
        m_norm = math.sqrt(sum(v * v for v in m_sig))
        blend = [
            4.0 * (a / w_norm + b / m_norm) + g
            for a, b, g in zip(w_sig, m_sig, GLASS_BASE)
        ]
        scan = RawAcousticMeasurement(
            scan_id="AMBIG_BLEND",
            timestamp_utc="2026-12-05T13:14:00Z",
            spectral_envelope_db=blend,
            time_envelope_db=[-12.0] * 32,
            parameter_vector={"primary_peak_hz": 2575.0},
            snr_db=20.0,
            tail_snr_db=12.0,
            clipped_samples=0,
            geometry_condition="STATIONARY_3IN_FIXTURE",
        )
        res = self.matcher.classify(scan, self.lib)
        self.assertEqual(res.final_outcome, Stage1Outcome.AMBIGUOUS)
        self.assertIsNone(res.matched_class_id)

    def test_09_invalid_acquisition_returns_invalid_never_no_target(self) -> None:
        bad_scan = RawAcousticMeasurement(
            scan_id="CLIPPED_BAD",
            timestamp_utc="2026-12-05T13:15:00Z",
            spectral_envelope_db=_synth_spectrum(CONTROLLED_PEAKS["H2O_DIST"], base_glass=GLASS_BASE),
            time_envelope_db=[-12.0] * 32,
            parameter_vector={"primary_peak_hz": 2575.0},
            snr_db=1.0,
            tail_snr_db=0.5,
            clipped_samples=25,
            geometry_condition="STATIONARY_3IN_FIXTURE",
        )
        res = self.matcher.classify(bad_scan, self.lib)
        self.assertEqual(res.final_outcome, Stage1Outcome.INVALID)
        self.assertNotIn("NO TARGET", res.final_outcome.value)
        self.assertIn("CLIPPING", res.qc_status)

    def test_10_paired_blind_validation_runner_and_prospective_criteria(self) -> None:
        # Build randomized blind test set across Conditions A–E (6 known liquids + 7th excluded liquid)
        blind_scans: List[Tuple[RawAcousticMeasurement, str]] = []
        known_ids = self.lib.active_class_ids
        conditions = [
            (RepositioningCondition.CONDITION_A_STATIONARY, 0),
            (RepositioningCondition.CONDITION_B_CONTROLLED_REPLACEMENT, 1),
            (RepositioningCondition.CONDITION_C_SMALL_LATERAL, 2),
            (RepositioningCondition.CONDITION_D_SMALL_ROTATION, -2),
        ]
        seed = 500
        for cid in known_ids:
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

        # Condition E: Excluded 7th unknown liquid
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
            library=self.lib,
            blind_scans=blind_scans,
            excluded_unknown_label="GLYCEROL_EXCLUDED",
        )
        self.assertEqual(report.method2_known_accuracy, 1.0)
        self.assertEqual(report.method2_unknown_rejection_rate, 1.0)
        self.assertGreater(report.method2_known_accuracy, report.method1_known_accuracy)
        self.assertTrue(all(report.criteria_checks.values()))
        self.assertIn("PASS", report.prospective_verdict)

    def test_11_constituent_model_separation_residual_and_chemistry_accuracy(self) -> None:
        # Verify chemistry accuracy: Water=H2O, Ethanol=C2H5OH/C2H6O, Peroxide=H2O2 (not ethanol!)
        self.assertEqual(VERIFIED_REFERENCE_CHEMISTRY["H2O_DIST"].molecular_formula, "H2O")
        self.assertIn("C2H5OH", VERIFIED_REFERENCE_CHEMISTRY["ETOH_PURE"].molecular_formula)
        self.assertIn("H2O2", VERIFIED_REFERENCE_CHEMISTRY["H2O2_3PCT"].molecular_formula)
        self.assertFalse(VERIFIED_REFERENCE_CHEMISTRY["H2O_DIST"].is_direct_measurement)

        # Cannot validate a constituent record without controlled mixture + negative-control provenance
        with self.assertRaises(ValueError):
            ConstituentReferenceRecord(
                constituent_id="BAD_PURE_COPY",
                display_name="Water",
                precise_chemical_identity="H2O",
                molecular_formula="H2O",
                target_feature_definition="Copy of pure water",
                physical_sample_sources=["Pure water"],
                raw_mixture_measurements=[],  # Missing!
                pure_constituent_measurements=["W1"],
                negative_control_measurements=[],  # Missing!
                tested_concentration_range="100%",
                tested_sample_matrices=["Pure"],
                temperature_range_c=(20.0, 24.0),
                container_and_geometry="3IN_FIXTURE",
                feature_extraction_version="2.0",
                expected_feature_direction="positive",
                variability_distribution={"sd": 0.1},
                detection_threshold=0.82,
                ambiguity_range=(0.65, 0.82),
                interference_list=[],
                known_confounders=[],
                validation_status=ValidationState.VALIDATED_DEPLOYABLE,
                false_positive_findings=[],
                false_negative_findings=[],
                provenance_and_approval="INVALID",
            )

        # Validated experimental water-associated sub-band feature in bins [8:24]
        water_band_template = list(self.lib.classes["H2O_DIST"].frequency_response_template[8:24])
        water_const = ConstituentReferenceRecord(
            constituent_id="CONST_H2O_BAND1",
            display_name="Water",
            precise_chemical_identity="Water (H2O)",
            molecular_formula="H2O",
            target_feature_definition="Empty-normalized bins 8..24 shape",
            physical_sample_sources=["Controlled H2O-EtOH & H2O-NaCl mixtures"],
            raw_mixture_measurements=["MIX_H2O_ETOH_50", "MIX_H2O_NACL_10"],
            pure_constituent_measurements=["TR_H2O_DIST_0"],
            negative_control_measurements=["OIL_VEG_SOY", "ETOH_PURE"],
            tested_concentration_range="20–100% H2O",
            tested_sample_matrices=["Aqueous ethanol", "Brine"],
            temperature_range_c=(20.0, 25.0),
            container_and_geometry="STATIONARY_3IN_FIXTURE",
            feature_extraction_version="2.0",
            expected_feature_direction="positive NCC in bins 8..24",
            variability_distribution={"sd": 0.06},
            detection_threshold=0.82,
            ambiguity_range=(0.65, 0.82),
            interference_list=["Dilute acids"],
            known_confounders=["Temperature > 30C"],
            validation_status=ValidationState.VALIDATED_DEPLOYABLE,
            false_positive_findings=[],
            false_negative_findings=[],
            provenance_and_approval="CONTROLLED_MIXTURE_TEST_V1",
            band_start_idx=8,
            band_end_idx=24,
            subsignature_template=water_band_template,
        )

        # Build an UNKNOWN sample that contains the water-associated sub-band [8:24] PLUS a huge unexplained residual in [32:64]
        unknown_with_water_and_residual = list(GLASS_BASE)
        for i in range(8, 24):
            unknown_with_water_and_residual[i] += self.lib.classes["H2O_DIST"].frequency_response_template[i]
        for i in range(32, 60):
            unknown_with_water_and_residual[i] += 7.5 * math.cos((i - 32) * 0.45)

        scan = RawAcousticMeasurement(
            scan_id="UNK_WITH_WATER_RESIDUAL",
            timestamp_utc="2026-12-05T13:25:00Z",
            spectral_envelope_db=unknown_with_water_and_residual,
            time_envelope_db=[-12.0] * 32,
            parameter_vector={"primary_peak_hz": 2590.0},
            snr_db=20.0,
            tail_snr_db=12.0,
            clipped_samples=0,
            geometry_condition="STATIONARY_3IN_FIXTURE",
        )
        s1 = self.matcher.classify(scan, self.lib)
        self.assertEqual(s1.final_outcome, Stage1Outcome.UNKNOWN)
        self.assertIsNone(s1.matched_class_id)

        s2 = Stage2ConstituentAnalyzer().analyze(s1, [water_const])
        self.assertIsNotNone(s2)
        assert s2 is not None
        self.assertEqual(s2.composite_interpretation_label, "UNKNOWN LIQUID WITH KNOWN ASSOCIATED FEATURES")
        self.assertEqual(s2.findings[0].status, ConstituentDetectionState.DETECTED)
        self.assertIn("associated signature", s2.findings[0].label_text)
        self.assertTrue(s2.unexplained_residual_present)
        self.assertFalse(s2.linear_decomposition_assumed)

        # Stage 3: Pure downstream musical sonification cannot mutate Stage 1 or Stage 2 outputs
        s1_before = s1.final_outcome
        son = build_downstream_sonification(s1, s2)
        self.assertEqual(s1.final_outcome, s1_before)
        self.assertIsNotNone(son.residual_warning_tone_hz)
        self.assertEqual(son.derived_from_scan_id, s1.scan_id)


if __name__ == "__main__":
    unittest.main()
