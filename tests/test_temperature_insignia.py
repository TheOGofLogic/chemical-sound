import json
import math
from pathlib import Path
import tempfile
import unittest

from liquid_analyzer.signature_library import (
    AcquisitionConfig,
    AcousticScanObservation,
    ClassDistributionModel,
    KnownReferenceDescription,
    LiquidLibraryEntry,
    LiquidSignatureLibrary,
    VerifiedSampleRef,
    evaluate_unknown_scan,
)
from liquid_analyzer.temperature_insignia import (
    TEMP_INSIGNIA_COMPENSATED,
    TEMP_INSIGNIA_NOT_CALIBRATED,
    TEMP_INSIGNIA_OUT_OF_RANGE,
    TEMP_INSIGNIA_STATES,
    TEMP_INSIGNIA_UNRESOLVED,
    TEMP_INSIGNIA_VALID,
    ThermalCompensationModel,
    ThermalEvidenceInput,
    ThermalFeatureCurve,
    assess_temperature_insignia,
    evaluate_guard_mode_comparison,
    insignia_allows_classification,
    insignia_fails_closed,
)


def _sample_config() -> AcquisitionConfig:
    return AcquisitionConfig(
        config_id="PHONE_BENCH_TEMP_V1",
        hardware_domain="IPHONE_NATIVE",
        coupling_mode="AIRBORNE_MODE_A",
        sample_rate_hz=48_000,
        excitation_waveform_id="SIG_ESS_v1",
        excitation_sha256="sha256-ess-v1",
        container_spec="BOROSILICATE_15ML",
        geometry_bounds="30CM_FIXED_JIG",
        temperature_c_min=10.0,
        temperature_c_max=35.0,
    )


def _calibrated_water_thermal_model(anchor_stable: bool = True) -> ThermalCompensationModel:
    return ThermalCompensationModel(
        is_calibrated=True,
        calibration_id="THERM_CAL_H2O_2026",
        calibration_anchor_id="ANCHOR_FIXED_30CM_REF",
        anchor_stable=anchor_stable,
        reference_temperature_c=20.0,
        validated_min_temp_c=15.0,
        validated_max_temp_c=30.0,
        max_conflict_delta_c=2.0,
        compensation_deadband_c=0.25,
        calibration_sample_count=20,
        feature_curves={
            # Thermal slope e.g. +3.0 m/s per C on sound_speed, -0.05 Np/m per C on attenuation
            "sound_speed_m_s": ThermalFeatureCurve(linear_coeff_per_c=3.0),
            "attenuation_np_m": ThermalFeatureCurve(linear_coeff_per_c=-0.05),
        },
    )


def _thermal_library(
    water_thermal: ThermalCompensationModel | None = None,
    enforce_insignia: bool = True,
) -> LiquidSignatureLibrary:
    cfg = _sample_config()
    water_model = ClassDistributionModel(
        feature_names=["sound_speed_m_s", "attenuation_np_m"],
        mean_vector=[1482.0, 2.5],
        inv_cov_matrix=[[1.0 / 25.0, 0.0], [0.0, 1.0 / 0.16]],
        within_class_dispersion=0.5,
        match_threshold=1.35,
        ambiguous_threshold=2.0,
        min_margin_over_runner_up=0.25,
        training_sample_count=12,
        training_batch_count=2,
    )
    oil_model = ClassDistributionModel(
        feature_names=["sound_speed_m_s", "attenuation_np_m"],
        mean_vector=[1450.0, 6.2],
        inv_cov_matrix=[[1.0 / 25.0, 0.0], [0.0, 1.0 / 0.16]],
        within_class_dispersion=0.5,
        match_threshold=1.35,
        ambiguous_threshold=2.0,
        min_margin_over_runner_up=0.25,
        training_sample_count=12,
        training_batch_count=2,
    )
    refs = [
        VerifiedSampleRef(
            sample_id="S1",
            batch_id="B1",
            session_id="SES1",
            container_id="C1",
            raw_wav_sha256="wav1",
            temperature_c=20.0,
        ),
        VerifiedSampleRef(
            sample_id="S2",
            batch_id="B2",
            session_id="SES2",
            container_id="C1",
            raw_wav_sha256="wav2",
            temperature_c=25.0,
        ),
    ]
    return LiquidSignatureLibrary(
        library_id="LSL_THERMAL_TEST",
        library_version="1.0.0",
        acquisition_config=cfg,
        entries=[
            LiquidLibraryEntry(
                entry_id="H2O_DIST",
                display_name="Water",
                family_id="AQUEOUS",
                entry_kind="PURE_SUBSTANCE",
                known_reference_description=KnownReferenceDescription(
                    typical_formula="H2O",
                    typical_constituents=[{"name": "Water"}],
                    nominal_concentration_note="Distilled water reference",
                ),
                concentration_range="Reference",
                known_variants_and_mixtures=[],
                known_interferents=[],
                temperature_c_range=(15.0, 30.0),
                acquisition_config_id=cfg.config_id,
                validation_status="VALIDATED_DEPLOYABLE",
                verified_sample_refs=refs,
                distribution_model=water_model,
                thermal_compensation_model=water_thermal,
            ),
            LiquidLibraryEntry(
                entry_id="OIL_VEG",
                display_name="Vegetable Oil",
                family_id="LIPID",
                entry_kind="MIXTURE_FAMILY",
                known_reference_description=KnownReferenceDescription(
                    typical_formula="Triglycerides",
                    typical_constituents=[{"name": "Vegetable Oil"}],
                    nominal_concentration_note="Reference oil",
                ),
                concentration_range="Reference",
                known_variants_and_mixtures=[],
                known_interferents=[],
                temperature_c_range=(15.0, 30.0),
                acquisition_config_id=cfg.config_id,
                validation_status="VALIDATED_DEPLOYABLE",
                verified_sample_refs=refs,
                distribution_model=oil_model,
                thermal_compensation_model=water_thermal,
            ),
        ],
        enforce_temperature_insignia=enforce_insignia,
    )


class TestTemperatureInsignia(unittest.TestCase):
    def test_01_five_insignia_states_and_fail_closed_contract(self) -> None:
        self.assertEqual(
            TEMP_INSIGNIA_STATES,
            ("VALID", "COMPENSATED", "OUT OF RANGE", "UNRESOLVED", "NOT CALIBRATED"),
        )
        self.assertTrue(insignia_allows_classification(TEMP_INSIGNIA_VALID))
        self.assertTrue(insignia_allows_classification(TEMP_INSIGNIA_COMPENSATED))
        self.assertTrue(insignia_fails_closed(TEMP_INSIGNIA_OUT_OF_RANGE))
        self.assertTrue(insignia_fails_closed(TEMP_INSIGNIA_UNRESOLVED))
        self.assertTrue(insignia_fails_closed(TEMP_INSIGNIA_NOT_CALIBRATED))

    def test_02_valid_and_compensated_classification_preserve_raw_features(self) -> None:
        model = _calibrated_water_thermal_model(anchor_stable=True)
        lib = _thermal_library(water_thermal=model, enforce_insignia=True)
        cfg = _sample_config()

        # At reference T=20.0 C (within deadband) -> VALID
        valid_obs = AcousticScanObservation(
            scan_id="SCAN_VALID_20C",
            acquisition_config=cfg,
            features={"sound_speed_m_s": 1482.0, "attenuation_np_m": 2.5},
            qc_passed=True,
            temperature_c=20.0,
        )
        valid_res = evaluate_unknown_scan(valid_obs, lib)
        self.assertEqual(valid_res.identity_result.status, "MATCH")
        self.assertEqual(valid_res.identity_result.matched_entry_id, "H2O_DIST")
        assert valid_res.temperature_insignia is not None
        self.assertEqual(valid_res.temperature_insignia.state, TEMP_INSIGNIA_VALID)
        self.assertFalse(valid_res.temperature_insignia.fails_closed)

        # At T=28.0 C (+8.0 C above T_ref): sound_speed shifted by +24 m/s (1506), atten shifted by -0.4 (2.1).
        # Without compensation: (1506 - 1482)/5 = 4.8 SD -> would miss MATCH and return UNKNOWN.
        # With validated COMPENSATED curve -> accurately matches H2O_DIST while leaving measured_features raw!
        comp_obs = AcousticScanObservation(
            scan_id="SCAN_COMP_28C",
            acquisition_config=cfg,
            features={"sound_speed_m_s": 1506.0, "attenuation_np_m": 2.1},
            qc_passed=True,
            temperature_c=28.0,
        )
        comp_res = evaluate_unknown_scan(comp_obs, lib)
        self.assertEqual(comp_res.identity_result.status, "MATCH")
        self.assertEqual(comp_res.identity_result.matched_entry_id, "H2O_DIST")
        self.assertEqual(comp_res.measured_features["sound_speed_m_s"], 1506.0)
        assert comp_res.temperature_insignia is not None
        self.assertEqual(comp_res.temperature_insignia.state, TEMP_INSIGNIA_COMPENSATED)
        self.assertAlmostEqual(comp_res.temperature_insignia.applied_corrections_by_feature["sound_speed_m_s"], 24.0)
        self.assertAlmostEqual(comp_res.temperature_insignia.applied_corrections_by_feature["attenuation_np_m"], -0.4)

    def test_03_out_of_range_fails_closed_without_extrapolation(self) -> None:
        model = _calibrated_water_thermal_model(anchor_stable=True)
        lib = _thermal_library(water_thermal=model, enforce_insignia=True)
        cfg = _sample_config()

        # T=34.0 C is within AcquisitionConfig [10, 35] but outside profile [15, 30] -> MUST fail closed!
        out_obs = AcousticScanObservation(
            scan_id="SCAN_OOR_34C",
            acquisition_config=cfg,
            features={"sound_speed_m_s": 1524.0, "attenuation_np_m": 1.8},
            qc_passed=True,
            temperature_c=34.0,
        )
        res = evaluate_unknown_scan(out_obs, lib)
        self.assertEqual(res.identity_result.status, "INVALID")
        self.assertIsNone(res.identity_result.matched_entry_id)
        assert res.temperature_insignia is not None
        self.assertEqual(res.temperature_insignia.state, TEMP_INSIGNIA_OUT_OF_RANGE)
        self.assertTrue(res.temperature_insignia.fails_closed)
        self.assertEqual(res.temperature_insignia.applied_corrections_by_feature, {})

    def test_04_unresolved_on_missing_conflicting_nonfinite_or_unstable_anchor(self) -> None:
        stable_model = _calibrated_water_thermal_model(anchor_stable=True)
        lib = _thermal_library(water_thermal=stable_model, enforce_insignia=True)
        cfg = _sample_config()

        # Case A: missing temperature
        res_missing = evaluate_unknown_scan(
            AcousticScanObservation(
                scan_id="MISS",
                acquisition_config=cfg,
                features={"sound_speed_m_s": 1482.0, "attenuation_np_m": 2.5},
                qc_passed=True,
                temperature_c=None,
            ),
            lib,
        )
        self.assertEqual(res_missing.identity_result.status, "INVALID")
        self.assertEqual(res_missing.temperature_insignia.state, TEMP_INSIGNIA_UNRESOLVED)

        # Case B: non-finite temperature
        res_nan = evaluate_unknown_scan(
            AcousticScanObservation(
                scan_id="NAN",
                acquisition_config=cfg,
                features={"sound_speed_m_s": 1482.0, "attenuation_np_m": 2.5},
                qc_passed=True,
                temperature_c=math.nan,
            ),
            lib,
        )
        self.assertEqual(res_nan.identity_result.status, "INVALID")
        self.assertEqual(res_nan.temperature_insignia.state, TEMP_INSIGNIA_UNRESOLVED)

        # Case C: conflicting primary vs secondary thermometer readings
        res_conflict = evaluate_unknown_scan(
            AcousticScanObservation(
                scan_id="CONFLICT",
                acquisition_config=cfg,
                features={"sound_speed_m_s": 1482.0, "attenuation_np_m": 2.5},
                qc_passed=True,
                temperature_c=20.0,
                secondary_temperature_c=24.5,
            ),
            lib,
        )
        self.assertEqual(res_conflict.identity_result.status, "INVALID")
        self.assertEqual(res_conflict.temperature_insignia.state, TEMP_INSIGNIA_UNRESOLVED)

        # Case D: Build 12 style unstable calibration anchor MUST fail closed even with nominal T
        unstable_lib = _thermal_library(
            water_thermal=_calibrated_water_thermal_model(anchor_stable=False),
            enforce_insignia=True,
        )
        res_anchor = evaluate_unknown_scan(
            AcousticScanObservation(
                scan_id="ANCHOR_BAD",
                acquisition_config=cfg,
                features={"sound_speed_m_s": 1482.0, "attenuation_np_m": 2.5},
                qc_passed=True,
                temperature_c=20.0,
            ),
            unstable_lib,
        )
        self.assertEqual(res_anchor.identity_result.status, "INVALID")
        self.assertEqual(res_anchor.temperature_insignia.state, TEMP_INSIGNIA_UNRESOLVED)
        self.assertIn("TEMPERATURE_ANCHOR_UNSTABLE", res_anchor.identity_result.reason_codes)

    def test_05_not_calibrated_fails_closed(self) -> None:
        uncal_model = ThermalCompensationModel(is_calibrated=False, calibration_sample_count=0)
        lib = _thermal_library(water_thermal=uncal_model, enforce_insignia=True)
        cfg = _sample_config()
        res = evaluate_unknown_scan(
            AcousticScanObservation(
                scan_id="NOT_CAL",
                acquisition_config=cfg,
                features={"sound_speed_m_s": 1482.0, "attenuation_np_m": 2.5},
                qc_passed=True,
                temperature_c=20.0,
            ),
            lib,
        )
        self.assertEqual(res.identity_result.status, "INVALID")
        self.assertEqual(res.temperature_insignia.state, TEMP_INSIGNIA_NOT_CALIBRATED)
        self.assertTrue(res.temperature_insignia.fails_closed)

    def test_06_json_roundtrip_and_guard_mode_temperature_gate(self) -> None:
        model = _calibrated_water_thermal_model(anchor_stable=True)
        lib = _thermal_library(water_thermal=model, enforce_insignia=True)
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "thermal_lib.json"
            lib.save_json(p)
            reloaded = LiquidSignatureLibrary.load_json(p, verify_digest=True)
            self.assertTrue(reloaded.enforce_temperature_insignia)
            self.assertIsNotNone(reloaded.entries[0].thermal_compensation_model)

        fail_closed_insignia = assess_temperature_insignia(
            ThermalEvidenceInput(primary_temperature_c=35.0), model
        )
        guard_blocked = evaluate_guard_mode_comparison(
            distance_to_reference=0.2,
            temperature_insignia=fail_closed_insignia,
        )
        self.assertEqual(guard_blocked["status"], "INCONCLUSIVE")

        comp_insignia = assess_temperature_insignia(
            ThermalEvidenceInput(primary_temperature_c=25.0), model
        )
        guard_ok = evaluate_guard_mode_comparison(
            distance_to_reference=0.4,
            temperature_insignia=comp_insignia,
        )
        self.assertEqual(guard_ok["status"], "CONSISTENT_WITH_REFERENCE")


if __name__ == "__main__":
    unittest.main()
