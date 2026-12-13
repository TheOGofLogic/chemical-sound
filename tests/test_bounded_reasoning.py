"""Deterministic Python tests verifying Slice 1 Bounded Reasoning & Channel A/B Provenance."""

from __future__ import annotations

import math
import unittest

from liquid_analyzer.bounded_reasoning import (
    PROTOCOL_PARENT_SHA256,
    ChannelEvidenceDescriptor,
    DualChannelEvidenceContext,
    evaluate_bounded_reasoning,
    evaluate_consumer_pipeline,
)
from liquid_analyzer.library_comparator import (
    AppliedThresholds,
    AttenuationPoint,
    GaussianFeatureDistribution,
    LiquidProfile,
    LiquidProfileLibrary,
    LiquidReading,
    SpectrumDistribution,
    ThermalResponseFingerprint,
    evaluate_single_reading,
)
from liquid_analyzer.temperature_insignia import ThermalCompensationModel, ThermalFeatureCurve

SPECTRUM_FREQS = [1500.0, 3000.0, 6000.0, 9000.0]
SPECTRUM_LOSSES = [2.0, 4.0, 6.0, 8.0]


def make_spectrum(losses: list[float]) -> list[AttenuationPoint]:
    return [
        AttenuationPoint.create(
            frequency_hz=f,
            transmitted_amplitude=1.0,
            received_amplitude=math.pow(10.0, -loss / 20.0),
            insertion_loss_db=loss,
            snr_db=26.0,
            quality_outcome="PASS",
        )
        for f, loss in zip(SPECTRUM_FREQS, losses)
    ]


def make_profile(
    profile_id: str = "WATER_BENCH_V1",
    label: str = "Reference Water",
    peak_mean_hz: float = 12345.0,
    tof_mean_s: float = 0.0012345,
    thermal_model: ThermalCompensationModel | None = None,
) -> LiquidProfile:
    return LiquidProfile(
        profile_id=profile_id,
        liquid_label=label,
        geometry_condition="FIXED_JIG_V1",
        coupling_mode="DIRECT_CONTACT",
        feature_distributions={
            "resonance_frequency_hz": GaussianFeatureDistribution(mean=12300.0, standard_deviation=150.0, weight=0.12, critical=False, minimum_similarity=0.60),
            "peak_frequency_hz": GaussianFeatureDistribution(mean=peak_mean_hz, standard_deviation=150.0, weight=0.10, critical=False, minimum_similarity=0.60),
            "normalized_amplitude": GaussianFeatureDistribution(mean=0.500, standard_deviation=0.03, weight=0.12, critical=True, minimum_similarity=0.70),
            "insertion_loss_db": GaussianFeatureDistribution(mean=6.0206, standard_deviation=0.25, weight=0.10, critical=False, minimum_similarity=0.60),
            "time_of_flight_seconds": GaussianFeatureDistribution(mean=tof_mean_s, standard_deviation=0.000010, weight=0.15, critical=True, minimum_similarity=0.75),
            "waveform_shape_score": GaussianFeatureDistribution(mean=0.980, standard_deviation=0.02, weight=0.13, critical=True, minimum_similarity=0.85),
            "thermal_time_constant_seconds": GaussianFeatureDistribution(mean=1.2345, standard_deviation=0.05, weight=0.08, critical=False, minimum_similarity=0.60),
        },
        attenuation_spectrum=SpectrumDistribution(
            frequencies_hz=SPECTRUM_FREQS,
            means=SPECTRUM_LOSSES,
            standard_deviations=[0.25, 0.25, 0.25, 0.25],
            weight=0.20,
            critical=True,
            minimum_similarity=0.80,
        ),
        thermal_model=thermal_model,
        requires_temperature_validation=thermal_model is not None,
    )


def make_reading(
    reading_id: str = "SLICE1_PY_1",
    res_hz: float = 12300.0,
    peak_hz: float = 12345.0,
    norm_amp: float = 0.500,
    loss_db: float = 6.0206,
    tof_s: float = 0.0012345,
    shape: float = 0.980,
    thermal_tau: float = 1.2345,
    temp_c: float | None = 20.0,
    secondary_temp_c: float | None = 20.0,
    anchor_stable: bool = True,
    snr_db: float = 26.0,
    spec_losses: list[float] | None = None,
) -> LiquidReading:
    return LiquidReading(
        reading_id=reading_id,
        temperature_c=temp_c,
        secondary_temperature_c=secondary_temp_c,
        temperature_anchor_stable=anchor_stable,
        resonance_frequency_hz=res_hz,
        peak_frequency_hz=peak_hz,
        transmitted_amplitude=1.0,
        received_amplitude=norm_amp,
        normalized_amplitude=norm_amp,
        insertion_loss_db=loss_db,
        attenuation_spectrum=make_spectrum(spec_losses or SPECTRUM_LOSSES),
        time_of_flight_seconds=tof_s,
        waveform_shape_score=shape,
        thermal_response=ThermalResponseFingerprint(thermal_time_constant_seconds=thermal_tau),
        geometry_condition="FIXED_JIG_V1",
        coupling_mode="DIRECT_CONTACT",
        snr_db=snr_db,
        clipping_fraction=0.0,
    )


class TestSlice1BoundedReasoning(unittest.TestCase):
    def test_01_identified_exposes_5axis_vector_with_no_scalar_and_does_not_mutate_store_b(self) -> None:
        p1 = make_profile()
        p2 = make_profile(profile_id="MILK_BENCH_V1", label="Reference Milk", peak_mean_hz=14000.0, tof_mean_s=0.0014500)
        lib = LiquidProfileLibrary(library_id="SLICE1_LIB", profiles=[p1, p2])
        before_hash = lib.library_hash_sha256

        decision = evaluate_single_reading(make_reading(), lib, mode="quickScan1")
        assess = evaluate_bounded_reasoning(decision, lib)

        self.assertEqual(assess.evidence_state, "VALID")
        self.assertEqual(assess.interpretation_state, "IDENTIFIED")
        self.assertEqual(assess.support_tier, "HIGH EVIDENCE SUPPORT")
        self.assertIsNone(assess.triggered_abstention_rule)
        vec_dict = assess.confidence_vector.to_dict()
        self.assertEqual(
            set(vec_dict.keys()),
            {"integrity", "completeness", "class_fit", "separation", "contradiction"},
        )
        self.assertEqual(assess.explanation_receipt.protocol_parent_sha256, PROTOCOL_PARENT_SHA256)
        self.assertEqual(assess.explanation_receipt.learning_status, "DISABLED_SLICE1_NON_LEARNING")
        self.assertIn("validated acoustic reference criteria", assess.explanation_receipt.permitted_statement)
        self.assertEqual(lib.library_hash_sha256, before_hash)

    def test_02_single_scan_downgrades_to_resembles_when_multiscan_required(self) -> None:
        p1 = make_profile()
        lib = LiquidProfileLibrary(library_id="SLICE1_RES_LIB", profiles=[p1])
        decision = evaluate_single_reading(make_reading(), lib, mode="quickScan1")
        ctx = DualChannelEvidenceContext(requires_multi_scan_confirmation_for_identification=True)
        assess = evaluate_bounded_reasoning(decision, lib, dual_channel=ctx)

        self.assertEqual(assess.evidence_state, "VALID")
        self.assertEqual(assess.interpretation_state, "RESEMBLES")
        self.assertEqual(assess.support_tier, "MODERATE EVIDENCE SUPPORT")
        self.assertIn("resemble", assess.explanation_receipt.permitted_statement)

    def test_03_context_unresolved_vs_validated_context_change(self) -> None:
        curve = ThermalFeatureCurve(linear_coeff_per_c=2.0, quadratic_coeff_per_c2=0.5)
        model = ThermalCompensationModel(
            is_calibrated=True,
            calibration_id="CAL_SLICE1",
            calibration_anchor_id="ANCHOR_SLICE1",
            anchor_stable=True,
            reference_temperature_c=20.0,
            validated_min_temp_c=15.0,
            validated_max_temp_c=30.0,
            calibration_sample_count=20,
            feature_curves={"peak_frequency_hz": curve},
        )
        lib = LiquidProfileLibrary(library_id="SLICE1_CTX_LIB", profiles=[make_profile(thermal_model=model)])

        unstable_dec = evaluate_single_reading(make_reading(temp_c=22.0, secondary_temp_c=22.0, anchor_stable=False), lib)
        unstable_assess = evaluate_bounded_reasoning(
            unstable_dec,
            lib,
            dual_channel=DualChannelEvidenceContext(has_validated_context_shift_evidence=True),
        )
        self.assertEqual(unstable_assess.evidence_state, "CONTEXT_UNRESOLVED")
        self.assertEqual(unstable_assess.interpretation_state, "INSUFFICIENT EVIDENCE")
        self.assertEqual(unstable_assess.triggered_abstention_rule, "A3_CONTEXT_UNRESOLVED")

        comp_dec = evaluate_single_reading(make_reading(peak_hz=12351.0, temp_c=22.0, secondary_temp_c=22.0), lib)
        comp_assess = evaluate_bounded_reasoning(
            comp_dec,
            lib,
            dual_channel=DualChannelEvidenceContext(
                has_validated_context_shift_evidence=True,
                context_shift_description="validated 2.0 C thermal offset",
            ),
        )
        self.assertEqual(comp_assess.evidence_state, "VALID")
        self.assertEqual(comp_assess.interpretation_state, "CONTEXT CHANGE")
        self.assertEqual(comp_assess.triggered_abstention_rule, "A4_VALIDATED_CONTEXT_SHIFT_DOMINANCE")

    def test_04_ordered_abstention_rules_a1_a2_a5_a6_a7_a8(self) -> None:
        p1 = make_profile()
        p2 = make_profile(profile_id="MILK_BENCH_V1", label="Reference Milk", peak_mean_hz=12400.0, tof_mean_s=0.0012380)
        both_lib = LiquidProfileLibrary(library_id="BOTH", profiles=[p1, p2])
        single_lib = LiquidProfileLibrary(library_id="SINGLE", profiles=[p1])
        empty_lib = LiquidProfileLibrary(library_id="EMPTY", profiles=[])

        ok_reading = make_reading()
        ok_dec_single = evaluate_single_reading(ok_reading, single_lib)

        a1 = evaluate_bounded_reasoning(ok_dec_single, single_lib, tx_handshake_verified=False)
        self.assertEqual(a1.interpretation_state, "MEASUREMENT DEGRADED")
        self.assertEqual(a1.triggered_abstention_rule, "A1_INTEGRITY_FAILURE")

        uncal_model = ThermalCompensationModel(
            is_calibrated=False,
            reference_temperature_c=20.0,
            validated_min_temp_c=15.0,
            validated_max_temp_c=30.0,
            calibration_sample_count=0,
        )
        uncal_lib = LiquidProfileLibrary(library_id="UNCAL_LIB", profiles=[make_profile(thermal_model=uncal_model)])
        a1_uncal = evaluate_bounded_reasoning(evaluate_single_reading(ok_reading, uncal_lib), uncal_lib)
        self.assertEqual(a1_uncal.evidence_state, "DEGRADED")
        self.assertEqual(a1_uncal.interpretation_state, "MEASUREMENT DEGRADED")
        self.assertEqual(a1_uncal.triggered_abstention_rule, "A1_INTEGRITY_FAILURE")

        a2 = evaluate_bounded_reasoning(evaluate_single_reading(ok_reading, empty_lib), empty_lib)
        self.assertEqual(a2.evidence_state, "MISSING")
        self.assertEqual(a2.interpretation_state, "INSUFFICIENT EVIDENCE")
        self.assertEqual(a2.triggered_abstention_rule, "A2_ESSENTIAL_ATTRIBUTE_OR_COMPATIBILITY_MISSING")

        conflict_dec = evaluate_single_reading(
            make_reading(norm_amp=0.12, tof_s=0.0021000, shape=0.30, spec_losses=[14.0, 18.0, 24.0, 30.0]),
            single_lib,
        )
        a5 = evaluate_bounded_reasoning(conflict_dec, single_lib)
        self.assertEqual(a5.evidence_state, "CONTRADICTORY")
        self.assertEqual(a5.interpretation_state, "CONFLICTING EVIDENCE")
        self.assertEqual(a5.triggered_abstention_rule, "A5_CRITICAL_MODALITY_OR_PHYSICS_CONTRADICTION")

        a6 = evaluate_bounded_reasoning(evaluate_single_reading(ok_reading, both_lib), both_lib)
        self.assertEqual(a6.interpretation_state, "AMBIGUOUS")
        self.assertEqual(a6.triggered_abstention_rule, "A6_COMPETITOR_OVERLAP")

        ood_dec = evaluate_single_reading(
            make_reading(res_hz=5000.0, peak_hz=5000.0, norm_amp=0.10, loss_db=22.0, tof_s=0.0025000, shape=0.20, thermal_tau=4.5, spec_losses=[20.0, 22.0, 25.0, 28.0]),
            single_lib,
        )
        a7_unk = evaluate_bounded_reasoning(ood_dec, single_lib)
        self.assertEqual(a7_unk.interpretation_state, "UNKNOWN")
        self.assertEqual(a7_unk.triggered_abstention_rule, "A7_OUTSIDE_KNOWN_POPULATION")

        a7_rep = evaluate_bounded_reasoning(
            ood_dec,
            single_lib,
            dual_channel=DualChannelEvidenceContext(store_c_cluster_match_id="UNKNOWN_CLUSTER_A", store_c_cluster_observation_count=3),
        )
        self.assertEqual(a7_rep.interpretation_state, "REPEATED UNKNOWN")
        self.assertEqual(a7_rep.triggered_abstention_rule, "A7_OUTSIDE_KNOWN_POPULATION")

        a8 = evaluate_bounded_reasoning(
            ok_dec_single,
            single_lib,
            dual_channel=DualChannelEvidenceContext(is_candidate_store_b_entry_validated=False),
        )
        self.assertEqual(a8.interpretation_state, "INSUFFICIENT EVIDENCE")
        self.assertEqual(a8.triggered_abstention_rule, "A8_UNVALIDATED_SOURCE_BLOCK")

    def test_05_dual_channel_provenance_missing_channel_b_loud_amplitude_and_disagreement(self) -> None:
        lib = LiquidProfileLibrary(library_id="CH_LIB", profiles=[make_profile()])
        dec = evaluate_single_reading(make_reading(), lib)

        # Missing Channel B does not block qualified Channel A
        res_a = evaluate_bounded_reasoning(dec, lib, dual_channel=DualChannelEvidenceContext(channel_b=None))
        self.assertEqual(res_a.interpretation_state, "IDENTIFIED")

        # High raw amplitude on unresolved Channel B never elevates confidence
        loud_ch_b = ChannelEvidenceDescriptor(
            channel="CHANNEL_B_STRUCTURAL_CONTACT",
            is_present=True,
            coupling_quality_state="UNRESOLVED",
            container_spec="GLASS_BOTTLE_250ML",
            is_experimentally_validated=False,
            raw_amplitude_magnitude=0.99,
        )
        res_loud = evaluate_bounded_reasoning(
            dec,
            lib,
            dual_channel=DualChannelEvidenceContext(channel_b=loud_ch_b, cross_channel_agreement="UNRESOLVED"),
        )
        self.assertEqual(res_loud.evidence_state, "CONTEXT_UNRESOLVED")
        self.assertEqual(res_loud.interpretation_state, "INSUFFICIENT EVIDENCE")
        self.assertEqual(res_loud.support_tier, "INSUFFICIENT EVIDENCE")

        # Cross-channel disagreement forces CONFLICTING EVIDENCE
        ok_ch_b = ChannelEvidenceDescriptor(
            channel="CHANNEL_B_STRUCTURAL_CONTACT",
            is_present=True,
            coupling_quality_state="QUALIFIED",
            container_spec="GLASS_BOTTLE_250ML",
            is_experimentally_validated=True,
        )
        res_dis = evaluate_bounded_reasoning(
            dec,
            lib,
            dual_channel=DualChannelEvidenceContext(channel_b=ok_ch_b, cross_channel_agreement="DISAGREEING"),
        )
        self.assertEqual(res_dis.evidence_state, "CONTRADICTORY")
        self.assertEqual(res_dis.interpretation_state, "CONFLICTING EVIDENCE")
        self.assertEqual(res_dis.triggered_abstention_rule, "A5_CRITICAL_MODALITY_OR_PHYSICS_CONTRADICTION")


class TestSlice2ConsumerPipelineWiring(unittest.TestCase):
    def test_01_consumer_pipeline_preserves_legacy_decision_channel_a_default_and_immutable_store_b(self) -> None:
        p1 = make_profile()
        p2 = make_profile(profile_id="MILK_BENCH_V1", label="Reference Milk", peak_mean_hz=14000.0, tof_mean_s=0.0014500)
        lib = LiquidProfileLibrary(library_id="SLICE2_PY_LIB", profiles=[p1, p2])
        thresholds = AppliedThresholds()
        before_lib_hash = lib.library_hash_sha256
        before_thresh_hash = thresholds.configuration_hash_sha256

        result = evaluate_consumer_pipeline(make_reading(), lib, thresholds=thresholds, mode="quickScan1")

        self.assertEqual(result.legacy_decision.disposition, "IDENTIFIED")
        self.assertEqual(result.legacy_decision.identified_profile_id, "WATER_BENCH_V1")
        self.assertEqual(result.bounded_assessment.evidence_state, "VALID")
        self.assertEqual(result.bounded_assessment.interpretation_state, "IDENTIFIED")
        self.assertEqual(result.bounded_assessment.support_tier, "HIGH EVIDENCE SUPPORT")
        self.assertEqual(result.bounded_assessment.channel_provenance.channel_a.channel, "CHANNEL_A_AIRBORNE")
        self.assertEqual(result.bounded_assessment.channel_provenance.channel_a.coupling_quality_state, "QUALIFIED")
        self.assertIsNone(result.bounded_assessment.channel_provenance.channel_b)
        self.assertEqual(result.bounded_assessment.channel_provenance.cross_channel_agreement, "SINGLE_CHANNEL_A_ONLY")
        self.assertEqual(result.bounded_assessment.explanation_receipt.learning_status, "DISABLED_SLICE1_NON_LEARNING")
        self.assertEqual(result.bounded_assessment.explanation_receipt.protocol_parent_sha256, PROTOCOL_PARENT_SHA256)
        self.assertEqual(result.store_b_hash_before, before_lib_hash)
        self.assertEqual(result.store_b_hash_after, before_lib_hash)
        self.assertEqual(result.thresholds_hash_before, before_thresh_hash)
        self.assertEqual(result.thresholds_hash_after, before_thresh_hash)
        self.assertEqual(lib.library_hash_sha256, before_lib_hash)

    def test_02_handshake_failure_fails_closed_at_rule_a1_and_never_identifies(self) -> None:
        lib = LiquidProfileLibrary(library_id="SLICE2_PY_FAIL_LIB", profiles=[make_profile()])
        before_hash = lib.library_hash_sha256

        tx_fail = evaluate_consumer_pipeline(
            make_reading(),
            lib,
            tx_handshake_verified=False,
            rx_handshake_verified=True,
        )
        self.assertNotEqual(tx_fail.legacy_decision.disposition, "IDENTIFIED")
        self.assertEqual(tx_fail.bounded_assessment.evidence_state, "DEGRADED")
        self.assertEqual(tx_fail.bounded_assessment.interpretation_state, "MEASUREMENT DEGRADED")
        self.assertEqual(tx_fail.bounded_assessment.triggered_abstention_rule, "A1_INTEGRITY_FAILURE")
        self.assertEqual(tx_fail.store_b_hash_before, before_hash)
        self.assertEqual(tx_fail.store_b_hash_after, before_hash)

        rx_fail = evaluate_consumer_pipeline(
            make_reading(),
            lib,
            tx_handshake_verified=True,
            rx_handshake_verified=False,
        )
        self.assertNotEqual(rx_fail.legacy_decision.disposition, "IDENTIFIED")
        self.assertEqual(rx_fail.bounded_assessment.evidence_state, "DEGRADED")
        self.assertEqual(rx_fail.bounded_assessment.interpretation_state, "MEASUREMENT DEGRADED")
        self.assertEqual(rx_fail.bounded_assessment.triggered_abstention_rule, "A1_INTEGRITY_FAILURE")

    def test_03_empty_store_b_and_unresolved_context_propagate_through_consumer_pipeline(self) -> None:
        empty_lib = LiquidProfileLibrary(library_id="EMPTY_STORE_B", profiles=[])
        empty_res = evaluate_consumer_pipeline(make_reading(), empty_lib)
        self.assertEqual(empty_res.bounded_assessment.evidence_state, "MISSING")
        self.assertEqual(empty_res.bounded_assessment.interpretation_state, "INSUFFICIENT EVIDENCE")
        self.assertEqual(empty_res.bounded_assessment.triggered_abstention_rule, "A2_ESSENTIAL_ATTRIBUTE_OR_COMPATIBILITY_MISSING")

        curve = ThermalFeatureCurve(linear_coeff_per_c=2.0, quadratic_coeff_per_c2=0.5)
        t_model = ThermalCompensationModel(
            is_calibrated=True,
            calibration_id="CAL_SLICE2",
            calibration_anchor_id="ANCHOR_SLICE2",
            anchor_stable=True,
            reference_temperature_c=20.0,
            validated_min_temp_c=15.0,
            validated_max_temp_c=30.0,
            calibration_sample_count=20,
            feature_curves={"peak_frequency_hz": curve},
        )
        ctx_lib = LiquidProfileLibrary(library_id="CTX_LIB", profiles=[make_profile(thermal_model=t_model)])
        unresolved_reading = make_reading(temp_c=22.0, secondary_temp_c=22.0, anchor_stable=False)
        ctx_res = evaluate_consumer_pipeline(
            unresolved_reading,
            ctx_lib,
            dual_channel=DualChannelEvidenceContext(has_validated_context_shift_evidence=True),
        )
        self.assertEqual(ctx_res.bounded_assessment.evidence_state, "CONTEXT_UNRESOLVED")
        self.assertEqual(ctx_res.bounded_assessment.interpretation_state, "INSUFFICIENT EVIDENCE")
        self.assertEqual(ctx_res.bounded_assessment.triggered_abstention_rule, "A3_CONTEXT_UNRESOLVED")


if __name__ == "__main__":
    unittest.main()
