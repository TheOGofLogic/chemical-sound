"""Deterministic Python tests for Slice 3 Read-Only Library Readiness & Label Provenance."""

from __future__ import annotations

import unittest

from liquid_analyzer.library_comparator import (
    GaussianFeatureDistribution,
    LiquidProfile,
    LiquidProfileLibrary,
)
from liquid_analyzer.library_readiness import (
    EXPECTED_MILK_HOLDOUT_POLICY_SHA256,
    FROZEN_MILK_HOLDOUT_IDS_V1,
    HOLDOUT_MILK_REJECTION_CODE,
    MILK_HOLDOUT_EXCLUSION_SET_ID,
    MILK_HOLDOUT_POLICY_VERSION,
    ReferenceObservationContext,
    ReferenceProfileProvenance,
    ScannerProvenanceMetadata,
    attach_manual_label,
    attach_scanner_provenance,
    compute_milk_holdout_policy_sha256,
    create_unidentified_pending_record,
    evaluate_admission_review_eligibility,
    evaluate_library_readiness,
    evaluate_profile_eligibility,
    is_milk_holdout_excluded,
    revoke_provenance,
)
from liquid_analyzer.temperature_insignia import ThermalCompensationModel, ThermalFeatureCurve


def make_test_library(requires_temp: bool = False) -> tuple[LiquidProfileLibrary, LiquidProfile]:
    t_model = (
        ThermalCompensationModel(
            is_calibrated=True,
            calibration_id="CAL_SLICE3",
            calibration_anchor_id="ANCHOR_SLICE3",
            anchor_stable=True,
            reference_temperature_c=20.0,
            validated_min_temp_c=15.0,
            validated_max_temp_c=30.0,
            calibration_sample_count=20,
            feature_curves={"peak_frequency_hz": ThermalFeatureCurve(linear_coeff_per_c=1.5)},
        )
        if requires_temp
        else None
    )
    profile = LiquidProfile(
        profile_id="WATER_SLICE3_V1",
        version="1.2.0",
        liquid_label="Reference Water",
        geometry_condition="FIXED_JIG_V1",
        coupling_mode="AIR_COUPLED_FIXED",
        feature_distributions={
            "peak_frequency_hz": GaussianFeatureDistribution(mean=2314.5, standard_deviation=80.0, weight=0.5, critical=False, minimum_similarity=0.60),
            "normalized_amplitude": GaussianFeatureDistribution(mean=0.500, standard_deviation=0.03, weight=0.5, critical=True, minimum_similarity=0.70),
        },
        thermal_model=t_model,
        requires_temperature_validation=requires_temp,
    )
    library = LiquidProfileLibrary(library_id="SLICE3_LIB", library_version="3.0.0", profiles=[profile])
    return library, profile


class TestSlice3LibraryReadinessAndProvenance(unittest.TestCase):
    def test_01_compatible_vs_channel_geometry_coupling_thermal_and_revocation(self) -> None:
        lib, prof = make_test_library(requires_temp=True)
        before_hash = lib.library_hash_sha256

        prov_a = ReferenceProfileProvenance.from_profile(
            prof,
            lib,
            supported_channel="CHANNEL_A_AIRBORNE",
            is_channel_experimentally_validated=True,
            supported_container_specs=("GLASS_250ML",),
        )
        ok_obs = ReferenceObservationContext(
            channel="CHANNEL_A_AIRBORNE",
            is_channel_experimentally_validated=True,
            geometry_condition="FIXED_JIG_V1",
            container_spec="GLASS_250ML",
            coupling_mode="AIR_COUPLED_FIXED",
            coupling_quality_state="QUALIFIED",
            temperature_c=22.0,
            secondary_temperature_c=22.0,
            temperature_anchor_stable=True,
            thermal_evidence_conflicting=False,
        )

        readiness = evaluate_library_readiness(lib, [prov_a], ok_obs)
        self.assertEqual(readiness.store_b_hash_before, before_hash)
        self.assertEqual(readiness.store_b_hash_after, before_hash)
        self.assertEqual(readiness.eligible_profile_ids, ("WATER_SLICE3_V1",))
        self.assertEqual(readiness.ineligible_profile_ids, ())
        self.assertIsNone(readiness.decisions[0].recommended_abstention_rule)

        # Channel B mismatch + unvalidated block
        prov_b = ReferenceProfileProvenance.from_profile(
            prof,
            lib,
            supported_channel="CHANNEL_B_STRUCTURAL_CONTACT",
            is_channel_experimentally_validated=False,
        )
        dec_b = evaluate_profile_eligibility(prov_b, ok_obs)
        self.assertFalse(dec_b.is_eligible_for_comparison)
        self.assertIn("CHANNEL_MISMATCH", dec_b.ineligibility_reasons)
        self.assertIn("UNVALIDATED_CHANNEL_BLOCKED", dec_b.ineligibility_reasons)
        self.assertEqual(dec_b.recommended_abstention_rule, "A8_UNVALIDATED_SOURCE_BLOCK")

        # Geometry, container, coupling quality mismatch
        bad_geom_obs = ReferenceObservationContext(
            geometry_condition="HANDHELD_FREE_AIR",
            container_spec="PLASTIC_500ML",
            coupling_mode="UNKNOWN_COUPLING",
            coupling_quality_state="UNRESOLVED",
            temperature_c=22.0,
        )
        dec_geom = evaluate_profile_eligibility(prov_a, bad_geom_obs)
        self.assertFalse(dec_geom.is_eligible_for_comparison)
        self.assertIn("GEOMETRY_MISMATCH", dec_geom.ineligibility_reasons)
        self.assertIn("CONTAINER_MISMATCH", dec_geom.ineligibility_reasons)
        self.assertIn("COUPLING_MODE_MISMATCH", dec_geom.ineligibility_reasons)
        self.assertIn("COUPLING_QUALITY_NOT_QUALIFIED", dec_geom.ineligibility_reasons)
        self.assertEqual(dec_geom.recommended_abstention_rule, "A3_CONTEXT_UNRESOLVED")

        # Thermal mismatch / unstable anchor / conflict
        bad_temp_obs = ReferenceObservationContext(
            geometry_condition="FIXED_JIG_V1",
            container_spec="GLASS_250ML",
            coupling_mode="AIR_COUPLED_FIXED",
            temperature_c=4.0,
            temperature_anchor_stable=False,
            thermal_evidence_conflicting=True,
        )
        dec_temp = evaluate_profile_eligibility(prov_a, bad_temp_obs)
        self.assertFalse(dec_temp.is_eligible_for_comparison)
        self.assertIn("THERMAL_CONFLICTING", dec_temp.ineligibility_reasons)
        self.assertIn("THERMAL_ANCHOR_UNSTABLE", dec_temp.ineligibility_reasons)
        self.assertIn("THERMAL_MISSING_OR_OUT_OF_RANGE", dec_temp.ineligibility_reasons)
        self.assertEqual(dec_temp.recommended_abstention_rule, "A5_CRITICAL_MODALITY_OR_PHYSICS_CONTRADICTION")

        # Revoked reference
        prov_rev = ReferenceProfileProvenance.from_profile(
            prof,
            lib,
            supported_container_specs=("GLASS_250ML",),
            is_revoked=True,
            revocation_reason="Audit revocation",
        )
        dec_rev = evaluate_profile_eligibility(prov_rev, ok_obs)
        self.assertFalse(dec_rev.is_eligible_for_comparison)
        self.assertIn("REFERENCE_REVOKED", dec_rev.ineligibility_reasons)
        self.assertEqual(lib.library_hash_sha256, before_hash)

    def test_02_authoritative_scanner_vs_ordinary_user_and_decanted_restraint(self) -> None:
        cap_id = "11111111-1111-1111-1111-111111111111"
        digest = "a" * 64
        base = create_unidentified_pending_record(
            sample_id="SAMPLE_PY_001",
            capture_id=cap_id,
            original_interpretation_state="UNKNOWN",
            original_evidence_state="VALID",
            measurement_digest=digest,
            geometry_condition="BOTTLE_PET_500ML",
        )
        self.assertEqual(base.label_status, "UNLABELED")
        self.assertIsNone(base.admission_authority_id)

        scan_meta = ScannerProvenanceMetadata(
            scanner_symbology="QR",
            raw_payload_digest_sha256="b" * 64,
            source_identifier="GTIN:00123456789012",
            source_issuer_or_catalog="GS1_VERIFIED_REGISTRY",
            resolved_product_label="Sugar Water Standard 10%",
            expected_container_spec="BOTTLE_PET_500ML",
            resolver_status="RESOLVED_VERIFIED",
            capture_link_id=cap_id,
        )
        self.assertFalse(scan_meta.is_container_content_verified)
        self.assertIn("does not establish chemical composition", scan_meta.package_boundary_statement)

        scan_pending = attach_scanner_provenance(base, scan_meta)
        self.assertEqual(scan_pending.original_interpretation_state, "UNKNOWN")
        self.assertEqual(scan_pending.measurement_digest, digest)
        self.assertEqual(scan_pending.label_authority_type, "AUTHORITATIVE_SCANNED_SOURCE")
        self.assertEqual(scan_pending.label_status, "SOURCE_VERIFIED_PENDING")
        self.assertIsNone(scan_pending.admission_authority_id)

        review_ready = evaluate_admission_review_eligibility(scan_pending, has_gate_5a_authority_verified=True)
        self.assertEqual(review_ready.label_status, "ELIGIBLE_FOR_ADMISSION_REVIEW")
        self.assertNotEqual(review_ready.label_status, "ADMITTED")
        self.assertIsNone(review_ready.admission_authority_id)
        self.assertEqual(review_ready.original_interpretation_state, "UNKNOWN")

        user_rec = attach_manual_label(base, proposed_label="Sugar Water", authority_type="ORDINARY_USER")
        self.assertEqual(user_rec.label_status, "USER_PROPOSED")
        blocked = evaluate_admission_review_eligibility(user_rec, has_gate_5a_authority_verified=True)
        self.assertEqual(blocked.label_status, "USER_PROPOSED")
        self.assertIsNone(blocked.admission_authority_id)
        self.assertIn(
            "ORDINARY_OR_UNVERIFIED_LABEL_CANNOT_ENTER_ADMISSION_REVIEW",
            blocked.quarantine_or_rejection_reasons,
        )

    def test_03_scanner_failures_conflicts_and_revocation_preserve_unknown(self) -> None:
        cap_id = "22222222-2222-2222-2222-222222222222"
        base = create_unidentified_pending_record(
            sample_id="SAMPLE_PY_FAIL",
            capture_id=cap_id,
            original_interpretation_state="UNKNOWN",
            original_evidence_state="VALID",
            measurement_digest="c" * 64,
            geometry_condition="GLASS_250ML",
        )

        for status, expected in (
            ("MALFORMED_PAYLOAD", "SCAN_MALFORMED_OR_MISSING_DIGEST"),
            ("RESOLVED_CATALOG_MISS", "SCAN_CATALOG_MISS"),
            ("OFFLINE_UNRESOLVED", "SCAN_OFFLINE_UNRESOLVED"),
        ):
            bad = ScannerProvenanceMetadata(
                scanner_symbology="EAN_UPC",
                raw_payload_digest_sha256="d" * 64,
                source_identifier="UPC:000",
                source_issuer_or_catalog="CATALOG_A",
                resolver_status=status,
                capture_link_id=cap_id,
            )
            res = attach_scanner_provenance(base, bad)
            self.assertEqual(res.label_status, "UNLABELED")
            self.assertIn(expected, res.quarantine_or_rejection_reasons)
            self.assertEqual(res.original_interpretation_state, "UNKNOWN")

        manual_first = attach_manual_label(
            base,
            proposed_label="Distilled Water",
            authority_type="KNOWN_SOURCE_MANUAL",
            source_identifier="LAB_PREP_01",
        )
        conflict_scan = ScannerProvenanceMetadata(
            scanner_symbology="QR",
            raw_payload_digest_sha256="e" * 64,
            source_identifier="SKU:APPLE",
            source_issuer_or_catalog="REGISTRY_B",
            resolved_product_label="Apple Juice",
            expected_container_spec="GLASS_250ML",
            resolver_status="RESOLVED_VERIFIED",
            capture_link_id=cap_id,
        )
        conflicted = attach_scanner_provenance(manual_first, conflict_scan)
        self.assertEqual(conflicted.label_status, "QUARANTINED")
        self.assertIn("CONFLICTING_LABEL_PROVENANCE", conflicted.quarantine_or_rejection_reasons)
        self.assertEqual(conflicted.original_interpretation_state, "UNKNOWN")

        revoked = revoke_provenance(manual_first, reason="Lot recalled")
        self.assertEqual(revoked.label_status, "REVOKED")
        self.assertEqual(revoked.original_interpretation_state, "UNKNOWN")
        self.assertIsNone(revoked.admission_authority_id)

    def test_b1_canonical_five_class_registry_and_role_separation(self) -> None:
        from liquid_analyzer.library_readiness import (
            CanonicalReferenceRegistry,
            CanonicalReferenceResolutionStatus,
            ReferenceClassRole,
        )

        entries = CanonicalReferenceRegistry.AUTHORIZED_FIVE_CLASS_ENTRIES
        self.assertEqual(
            [e.id for e in entries],
            [
                "EMPTY_CONTAINER",
                "H2O_DIST",
                "OIL_VEG_SOY",
                "H2O_H2O2_3PCT",
                "SUC_SIMPLE_SYRUP",
            ],
        )
        roles = {e.id: e.role for e in entries}
        self.assertEqual(roles["EMPTY_CONTAINER"], ReferenceClassRole.CONTROL)
        for liquid_id in ("H2O_DIST", "OIL_VEG_SOY", "H2O_H2O2_3PCT", "SUC_SIMPLE_SYRUP"):
            self.assertEqual(roles[liquid_id], ReferenceClassRole.LIQUID)

        # Equivalent empty-container alias maps to EMPTY_CONTAINER control role.
        alias_empty = CanonicalReferenceRegistry.resolve_canonical_reference_id("EMPTY_VESSEL_CTRL")
        self.assertEqual(alias_empty.canonical_id, "EMPTY_CONTAINER")
        self.assertEqual(alias_empty.role, ReferenceClassRole.CONTROL)
        self.assertEqual(alias_empty.status, CanonicalReferenceResolutionStatus.RESOLVED_CANONICAL)

        # Non-conflation of distinct formulations (B1-2).
        frozen_five = {e.id for e in entries}
        for distinct_id in ("H2O_TAP", "WATER_TAP_LOCAL", "H2O_H2O2_10PCT", "CORN_SYRUP", "MAPLE_SYRUP", "SUC_AQ"):
            res = CanonicalReferenceRegistry.resolve_canonical_reference_id(distinct_id)
            self.assertEqual(res.canonical_id, distinct_id)
            self.assertNotIn(res.canonical_id, frozen_five)
            self.assertEqual(res.role, ReferenceClassRole.LIQUID)
            self.assertEqual(res.status, CanonicalReferenceResolutionStatus.DISTINCT_FORMULATION)

    def test_b1_provenance_safeguards_for_h2o2_and_vegetable_oil(self) -> None:
        from liquid_analyzer.library_readiness import (
            CanonicalReferenceRegistry,
            CanonicalReferenceResolutionStatus,
            ReferenceClassRole,
        )

        # B1-P1: H2O2_AQ without verified 3% concentration stays unresolved.
        unverified_h2o2 = CanonicalReferenceRegistry.resolve_canonical_reference_id("H2O2_AQ")
        self.assertIsNone(unverified_h2o2.canonical_id)
        self.assertEqual(unverified_h2o2.role, ReferenceClassRole.LIQUID)
        self.assertEqual(
            unverified_h2o2.status,
            CanonicalReferenceResolutionStatus.UNRESOLVED_MISSING_CONCENTRATION,
        )

        wrong_h2o2 = CanonicalReferenceRegistry.resolve_canonical_reference_id(
            "H2O2_AQ", verified_concentration_note="10% food grade"
        )
        self.assertIsNone(wrong_h2o2.canonical_id)
        self.assertEqual(
            wrong_h2o2.status,
            CanonicalReferenceResolutionStatus.UNRESOLVED_MISSING_CONCENTRATION,
        )

        verified_h2o2 = CanonicalReferenceRegistry.resolve_canonical_reference_id(
            "H2O2_AQ", verified_concentration_note="USP 3% aqueous solution"
        )
        self.assertEqual(verified_h2o2.canonical_id, "H2O_H2O2_3PCT")
        self.assertEqual(verified_h2o2.role, ReferenceClassRole.LIQUID)
        self.assertEqual(verified_h2o2.status, CanonicalReferenceResolutionStatus.RESOLVED_CANONICAL)

        # B1-P2: OIL_VEG without verified soybean formulation stays unresolved.
        unverified_oil = CanonicalReferenceRegistry.resolve_canonical_reference_id("OIL_VEG")
        self.assertIsNone(unverified_oil.canonical_id)
        self.assertEqual(unverified_oil.role, ReferenceClassRole.LIQUID)
        self.assertEqual(
            unverified_oil.status,
            CanonicalReferenceResolutionStatus.UNRESOLVED_AMBIGUOUS_FORMULATION,
        )

        verified_oil = CanonicalReferenceRegistry.resolve_canonical_reference_id(
            "OIL_VEG", verified_formulation_note="100% soybean vegetable oil"
        )
        self.assertEqual(verified_oil.canonical_id, "OIL_VEG_SOY")
        self.assertEqual(verified_oil.role, ReferenceClassRole.LIQUID)
        self.assertEqual(verified_oil.status, CanonicalReferenceResolutionStatus.RESOLVED_CANONICAL)

    def test_b1_premature_admission_blocked_for_new_bench_entries(self) -> None:
        from liquid_analyzer.library_readiness import CanonicalReferenceRegistry

        # B1-P3: New B1 bench entries must remain admission-blocked until B2-B5 close.
        for blocked_id in ("OIL_VEG_SOY", "H2O_H2O2_3PCT", "SUC_SIMPLE_SYRUP"):
            entry = CanonicalReferenceRegistry.entry(blocked_id)
            self.assertIsNotNone(entry)
            assert entry is not None
            self.assertTrue(entry.is_premature_admission_blocked)

    def test_b2_single_scan_duplicate_hash_and_leakage_fail_closed(self) -> None:
        from liquid_analyzer.library_readiness import (
            B2AcousticValidationEvidence,
            is_local_prototype_deployable,
        )

        sha_t = "a" * 64
        sha_v = "b" * 64
        valid_ev = B2AcousticValidationEvidence(
            is_independently_validated=True,
            training_capture_ids=("cap-t1",),
            training_raw_wav_sha256s=(sha_t,),
            training_session_ids=("SES_T1",),
            training_physical_sample_ids=("PHY_T1",),
            held_out_validation_capture_ids=("cap-v1",),
            held_out_validation_raw_wav_sha256s=(sha_v,),
            held_out_validation_session_ids=("SES_V1",),
            held_out_validation_physical_sample_ids=("PHY_V1",),
            negative_control_passed=True,
        )
        self.assertTrue(valid_ev.is_qualified_and_leakage_free)
        self.assertTrue(
            is_local_prototype_deployable(
                sweep_count=2,
                raw_wav_sha256s=(sha_t, sha_v),
                validation_evidence=valid_ev,
                requested_min_samples=1,
            )
        )
        # Single sweep, duplicate SHA-256, short feature checksum masquerading as SHA-256, or leaked session fail closed
        self.assertFalse(
            is_local_prototype_deployable(
                sweep_count=1,
                raw_wav_sha256s=(sha_t, sha_v),
                validation_evidence=valid_ev,
                requested_min_samples=1,
            )
        )
        self.assertFalse(
            is_local_prototype_deployable(
                sweep_count=18,
                raw_wav_sha256s=(sha_t, sha_t),
                validation_evidence=valid_ev,
                requested_min_samples=2,
            )
        )
        self.assertFalse(
            is_local_prototype_deployable(
                sweep_count=18,
                raw_wav_sha256s=("89aac5dc", "2c7192f1"),
                validation_evidence=valid_ev,
                requested_min_samples=2,
            )
        )
        leaked_ev = B2AcousticValidationEvidence(
            is_independently_validated=True,
            training_capture_ids=("cap-t1",),
            training_raw_wav_sha256s=(sha_t,),
            training_session_ids=("SES_SHARED",),
            training_physical_sample_ids=("PHY_T1",),
            held_out_validation_capture_ids=("cap-v1",),
            held_out_validation_raw_wav_sha256s=(sha_v,),
            held_out_validation_session_ids=("SES_SHARED",),
            held_out_validation_physical_sample_ids=("PHY_V1",),
            negative_control_passed=True,
        )
        self.assertTrue(leaked_ev.has_data_leakage)
        self.assertFalse(leaked_ev.is_qualified_and_leakage_free)

    def test_b2_three_gate_separation_and_missing_contradictory_invalid_distinction(self) -> None:
        from liquid_analyzer.library_readiness import (
            B2AcousticValidationEvidence,
            B2MultimodalEvidenceEnvelope,
            B2OpticalSensorProvenance,
            B2ThermalProvenance,
            ScannerProvenanceMetadata,
            evaluate_b2_three_gate,
        )

        valid_ev = B2AcousticValidationEvidence(
            is_independently_validated=True,
            training_capture_ids=("cap-t1",),
            training_raw_wav_sha256s=("a" * 64,),
            training_session_ids=("SES_T1",),
            training_physical_sample_ids=("PHY_T1",),
            held_out_validation_capture_ids=("cap-v1",),
            held_out_validation_raw_wav_sha256s=("b" * 64,),
            held_out_validation_session_ids=("SES_V1",),
            held_out_validation_physical_sample_ids=("PHY_V1",),
            negative_control_passed=True,
        )
        barcode = ScannerProvenanceMetadata(
            scanner_symbology="QR",
            raw_payload_digest_sha256="d" * 64,
            source_identifier="GTIN:001",
            source_issuer_or_catalog="GS1",
            resolved_product_label="Distilled Water",
            expected_container_spec="CUP_100ML",
            resolver_status="RESOLVED_VERIFIED",
            capture_link_id="cap-live",
        )
        missing_res = evaluate_b2_three_gate(
            candidate_target_id="H2O_DIST",
            acoustic_validation=valid_ev,
            multimodal_envelope=B2MultimodalEvidenceEnvelope(
                capture_id="cap-live",
                raw_wav_sha256="c" * 64,
                measurement_session_id="LIVE_1",
                physical_sample_id="PHY_LIVE_1",
                container_id="CUP_100ML",
                optical_provenance=None,
                barcode_provenance=barcode,
                thermal_provenance=None,
            ),
        )
        self.assertTrue(missing_res.gate1_acoustic_reference_validated)
        self.assertFalse(missing_res.gate2_multimodal_evidence_validated)
        self.assertFalse(missing_res.gate3_final_identification_authorized)
        self.assertFalse(missing_res.barcode_container_content_verified)
        self.assertEqual(missing_res.final_disposition, "UNKNOWN")
        self.assertIn("EVIDENCE_MISSING_OPTICAL_SENSOR", missing_res.missing_reasons)
        self.assertIn("EVIDENCE_MISSING_THERMAL_MEASUREMENT", missing_res.missing_reasons)
        self.assertEqual(missing_res.contradictory_reasons, ())
        self.assertEqual(missing_res.invalid_reasons, ())
        self.assertIsNone(missing_res.admission_authority_id)

        conflict_res = evaluate_b2_three_gate(
            candidate_target_id="OIL_VEG_SOY",
            acoustic_validation=valid_ev,
            multimodal_envelope=B2MultimodalEvidenceEnvelope(
                capture_id="cap-live",
                raw_wav_sha256="c" * 64,
                measurement_session_id="LIVE_2",
                physical_sample_id="PHY_LIVE_2",
                container_id="CUP_100ML",
                optical_provenance=B2OpticalSensorProvenance(
                    optical_center_brightness=0.72,
                    optical_interior_contrast=0.14,
                    optical_rim_contrast=0.45,
                    optics_locked=True,
                ),
                barcode_provenance=barcode,
                thermal_provenance=B2ThermalProvenance(
                    measured_liquid_temp_c=21.0,
                    measured_ambient_temp_c=21.5,
                    temperature_state="VALID",
                    thermal_evidence_conflicting=False,
                    temperature_anchor_stable=False,
                ),
            ),
            barcode_matches_acoustic_candidate=False,
            optical_agrees_with_acoustic_candidate=True,
        )
        self.assertEqual(conflict_res.final_disposition, "UNKNOWN")
        self.assertIn("EVIDENCE_CONTRADICTION_BARCODE_VS_ACOUSTIC", conflict_res.contradictory_reasons)
        self.assertIn("EVIDENCE_INVALID_THERMAL_CALIBRATION", conflict_res.invalid_reasons)
        self.assertEqual(conflict_res.missing_reasons, ())
        self.assertIsNone(conflict_res.admission_authority_id)

    def test_b2_session_id_preserves_nonempty_and_rejects_empty_sessions(self) -> None:
        from liquid_analyzer.library_readiness import (
            B2AcousticValidationEvidence,
            normalized_session_id,
        )

        self.assertEqual(normalized_session_id("R1_20X_20261223_130000"), "R1_20X_20261223_130000")
        self.assertEqual(normalized_session_id("  SINGLE_20261223_130001  "), "SINGLE_20261223_130001")
        self.assertIsNone(normalized_session_id(None))
        self.assertIsNone(normalized_session_id(""))
        self.assertIsNone(normalized_session_id("   \n\t  "))

        missing_session_ev = B2AcousticValidationEvidence(
            is_independently_validated=True,
            training_capture_ids=("cap-t1",),
            training_raw_wav_sha256s=("a" * 64,),
            training_session_ids=("",),
            training_physical_sample_ids=("PHY_1",),
            held_out_validation_capture_ids=("cap-v1",),
            held_out_validation_raw_wav_sha256s=("b" * 64,),
            held_out_validation_session_ids=("",),
            held_out_validation_physical_sample_ids=("PHY_2",),
            negative_control_passed=True,
        )
        self.assertFalse(missing_session_ev.has_non_empty_session_ids)
        self.assertFalse(missing_session_ev.is_qualified_and_leakage_free)

    def test_b3_missing_features_omitted_and_conditional_slope_frozen_schema(self) -> None:
        from liquid_analyzer.library_readiness import (
            CONDITIONAL_SLOPE_FEATURE,
            CORE_REQUIRED_ACOUSTIC_FEATURES,
            B3FrozenFeatureSchema,
            evaluate_b3_required_schema,
            extract_raw_canonical_feature_map_b3,
        )

        # Incomplete/non-finite inputs omit missing dimensions (never substitute 0.0)
        incomplete = extract_raw_canonical_feature_map_b3(
            has_valid_acoustic_measurement=True,
            spectral_centroid_hz=2900.0,
            decay_slope_db_per_s=-5.0,
            attenuation_slope_db_khz=None,
            intra_scan_persistence=float("inf"),
            peak_dbfs=float("nan"),
            hf_scatter_db=-7.5,
            sub_band_shape_db=(1.0, 2.0, 3.0),
        )
        self.assertNotIn(CONDITIONAL_SLOPE_FEATURE, incomplete.values)
        self.assertNotIn("log_decay_db_per_s", incomplete.values)
        self.assertNotIn("peak_dbfs", incomplete.values)
        self.assertNotIn("cepstral_1", incomplete.values)
        self.assertIn(CONDITIONAL_SLOPE_FEATURE, incomplete.missing_optional_features)
        self.assertIn("log_decay_db_per_s", incomplete.missing_required_features)

        # Empty recording placeholder strictly yields empty values and fails schema check
        empty_extract = extract_raw_canonical_feature_map_b3(
            has_valid_acoustic_measurement=False,
            spectral_centroid_hz=0.0,
            decay_slope_db_per_s=0.0,
            peak_dbfs=-120.0,
        )
        self.assertEqual(empty_extract.values, {})
        self.assertIn("EMPTY_OR_INVALID_ACOUSTIC_MEASUREMENT", empty_extract.invalid_features)

        valid_no_slope = extract_raw_canonical_feature_map_b3(
            has_valid_acoustic_measurement=True,
            spectral_centroid_hz=2900.0,
            decay_slope_db_per_s=320.0,
            attenuation_slope_db_khz=None,
            intra_scan_persistence=0.85,
            peak_dbfs=-42.0,
            hf_scatter_db=-7.5,
            sub_band_shape_db=(1.0, 1.0, 1.0, 1.0, 1.0, 1.0),
        )
        schema_with_slope = B3FrozenFeatureSchema.create(
            required_feature_names=CORE_REQUIRED_ACOUSTIC_FEATURES + (CONDITIONAL_SLOPE_FEATURE,),
        )
        ok_slope, err_slope = evaluate_b3_required_schema(schema=schema_with_slope, extracted=valid_no_slope)
        self.assertFalse(ok_slope)
        self.assertEqual(err_slope, "MISSING_OR_NONFINITE_REQUIRED_FEATURES")

        schema_without_slope = B3FrozenFeatureSchema.create(
            required_feature_names=CORE_REQUIRED_ACOUSTIC_FEATURES,
            optional_feature_names=(CONDITIONAL_SLOPE_FEATURE,),
        )
        ok_no_slope, err_no_slope = evaluate_b3_required_schema(schema=schema_without_slope, extracted=valid_no_slope)
        self.assertTrue(ok_no_slope)
        self.assertIsNone(err_no_slope)

        # Legacy unmigrated model schema without model_schema_sha256 fails closed
        legacy_schema = B3FrozenFeatureSchema.from_legacy_dict({"feature_names": ["spectral_centroid_hz"]})
        self.assertFalse(legacy_schema.has_explicit_frozen_schema)
        ok_legacy, err_legacy = evaluate_b3_required_schema(schema=legacy_schema, extracted=valid_no_slope)
        self.assertFalse(ok_legacy)
        self.assertEqual(err_legacy, "UNMIGRATED_LEGACY_MODEL_SCHEMA")

    def test_b5_frozen_milk_holdout_policy_sha256_and_secondary_guard(self) -> None:
        self.assertEqual(MILK_HOLDOUT_EXCLUSION_SET_ID, "LA_B5_MILK_HOLDOUT_V1")
        self.assertEqual(MILK_HOLDOUT_POLICY_VERSION, "1.0.0")
        self.assertEqual(HOLDOUT_MILK_REJECTION_CODE, "HOLDOUT_MILK_EXCLUDED_FROM_TRAINING")
        self.assertEqual(len(FROZEN_MILK_HOLDOUT_IDS_V1), 13)
        self.assertEqual(
            FROZEN_MILK_HOLDOUT_IDS_V1,
            (
                "BUTTERMILK_KEFIR",
                "CREAM_HALF_HALF",
                "CREAM_HEAVY",
                "MILK",
                "MILK_2PCT",
                "MILK_ALMOND",
                "MILK_COCONUT",
                "MILK_DAIRY",
                "MILK_OAT",
                "MILK_SKIM",
                "MILK_SOY",
                "MILK_WHOLE",
                "WHOLE_MILK",
            ),
        )
        digest = compute_milk_holdout_policy_sha256()
        self.assertEqual(digest, "09b585c066f689cb2dbfd2d1b26d0a7a79a410a6b2cc42c59bfddb725d7a3261")
        self.assertEqual(digest, EXPECTED_MILK_HOLDOUT_POLICY_SHA256)

        for eid in FROZEN_MILK_HOLDOUT_IDS_V1:
            excluded, code, _ = is_milk_holdout_excluded(eid)
            self.assertTrue(excluded, f"Expected {eid} to be excluded")
            self.assertEqual(code, HOLDOUT_MILK_REJECTION_CODE)

        # Secondary dairy/prefix guard blocks without altering frozen list/hash
        sec_excluded, sec_code, _ = is_milk_holdout_excluded("MILK_TEST_NEW", family_id="DAIRY_AND_EMULSIONS")
        self.assertTrue(sec_excluded)
        self.assertEqual(sec_code, HOLDOUT_MILK_REJECTION_CODE)
        self.assertEqual(compute_milk_holdout_policy_sha256(), EXPECTED_MILK_HOLDOUT_POLICY_SHA256)

        allowed, allow_code, _ = is_milk_holdout_excluded("H2O_DIST")
        self.assertFalse(allowed)
        self.assertIsNone(allow_code)


if __name__ == "__main__":
    unittest.main()
