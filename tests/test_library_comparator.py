import json
import math
from pathlib import Path
import unittest

from liquid_analyzer.library_comparator import (
    AppliedThresholds,
    AttenuationPoint,
    ConfirmationBlockInput,
    GaussianFeatureDistribution,
    LabeledValidationReading,
    LibraryComparatorError,
    LiquidProfile,
    LiquidProfileLibrary,
    LiquidReading,
    PersonalDrinkReferenceProfile,
    PROHIBITED_RESULT_PHRASES,
    SpectrumDistribution,
    ThermalResponseFingerprint,
    assert_training_cannot_report_accuracy,
    attempt_library_mutation,
    compare_guard_reference,
    evaluate_blind_set,
    evaluate_run,
    evaluate_single_reading,
    evaluate_six_blocks,
    train_profile,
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
)


def _spec_points(losses: list[float], freqs: list[float] | None = None, path_cal: bool = False) -> list[AttenuationPoint]:
    fs = freqs or [1000.0 * (i + 1) for i in range(len(losses))]
    return [
        AttenuationPoint.create(
            frequency_hz=f,
            transmitted_amplitude=1.0,
            received_amplitude=max(0.05, 1.0 - 0.1 * loss),
            insertion_loss_db=loss,
            attenuation_db_per_meter=(loss / 0.30 if path_cal else None),
            path_calibrated=path_cal,
            snr_db=22.0,
        )
        for f, loss in zip(fs, losses)
    ]


def _water_profile(require_temp: bool = False, anchor_stable: bool = True) -> LiquidProfile:
    tm = ThermalCompensationModel(
        is_calibrated=True,
        anchor_stable=anchor_stable,
        reference_temperature_c=20.0,
        validated_min_temp_c=15.0,
        validated_max_temp_c=30.0,
        calibration_sample_count=20,
        feature_curves={"time_of_flight_seconds": ThermalFeatureCurve(linear_coeff_per_c=-0.000001)},
    )
    return LiquidProfile(
        profile_id="WATER_REF",
        liquid_label="Water",
        feature_distributions={
            "resonance_frequency_hz": GaussianFeatureDistribution(40100.0, 500.0, 0.15, critical=False, minimum_similarity=0.50),
            "peak_frequency_hz": GaussianFeatureDistribution(40000.0, 500.0, 0.10, critical=False, minimum_similarity=0.50),
            "normalized_amplitude": GaussianFeatureDistribution(1.0, 0.08, 0.10, critical=False, minimum_similarity=0.50),
            "insertion_loss_db": GaussianFeatureDistribution(0.40, 0.10, 0.10, critical=False, minimum_similarity=0.50),
            "time_of_flight_seconds": GaussianFeatureDistribution(0.000590, 0.000003, 0.15, critical=True, minimum_similarity=0.50),
            "waveform_shape_score": GaussianFeatureDistribution(0.95, 0.04, 0.15, critical=True, minimum_similarity=0.85),
            "thermal_time_constant_seconds": GaussianFeatureDistribution(1.0, 0.10, 0.10, critical=False, minimum_similarity=0.50),
        },
        attenuation_spectrum=SpectrumDistribution(
            frequencies_hz=[1000.0, 2000.0, 3000.0, 4000.0, 5000.0],
            means=[0.20, 0.40, 0.60, 0.80, 1.00],
            standard_deviations=[0.08, 0.08, 0.08, 0.08, 0.08],
            weight=0.15,
            critical=True,
            minimum_similarity=0.80,
        ),
        thermal_model=tm if require_temp else None,
        requires_temperature_validation=require_temp,
    )


def _milk_profile() -> LiquidProfile:
    return LiquidProfile(
        profile_id="MILK_REF",
        liquid_label="Milk",
        feature_distributions={
            "resonance_frequency_hz": GaussianFeatureDistribution(38000.0, 500.0, 0.15, critical=False, minimum_similarity=0.50),
            "peak_frequency_hz": GaussianFeatureDistribution(37900.0, 500.0, 0.10, critical=False, minimum_similarity=0.50),
            "normalized_amplitude": GaussianFeatureDistribution(0.55, 0.08, 0.10, critical=False, minimum_similarity=0.50),
            "insertion_loss_db": GaussianFeatureDistribution(1.20, 0.12, 0.10, critical=False, minimum_similarity=0.50),
            "time_of_flight_seconds": GaussianFeatureDistribution(0.000575, 0.000003, 0.15, critical=True, minimum_similarity=0.50),
            "waveform_shape_score": GaussianFeatureDistribution(0.80, 0.04, 0.15, critical=True, minimum_similarity=0.85),
            "thermal_time_constant_seconds": GaussianFeatureDistribution(1.45, 0.10, 0.10, critical=False, minimum_similarity=0.50),
        },
        attenuation_spectrum=SpectrumDistribution(
            frequencies_hz=[1000.0, 2000.0, 3000.0, 4000.0, 5000.0],
            means=[0.50, 0.90, 1.30, 1.70, 2.10],
            standard_deviations=[0.08, 0.08, 0.08, 0.08, 0.08],
            weight=0.15,
            critical=True,
            minimum_similarity=0.80,
        ),
    )


def _water_reading(reading_id: str = "W1", partition: str = "BLIND_VALIDATION", temp: float = 20.0, tof: float = 0.000590, peak: float = 40000.0) -> LiquidReading:
    return LiquidReading(
        reading_id=reading_id,
        dataset_partition=partition,
        temperature_c=temp,
        resonance_frequency_hz=40100.0,
        peak_frequency_hz=peak,
        transmitted_amplitude=1.0,
        received_amplitude=1.0,
        reference_frequency_hz=2000.0,
        insertion_loss_db=0.40,
        attenuation_spectrum=_spec_points([0.20, 0.40, 0.60, 0.80, 1.00]),
        time_of_flight_seconds=tof,
        waveform_shape_score=0.95,
        spectral_shape=[0.20, 0.40, 0.60, 0.80, 1.00],
        thermal_response=ThermalResponseFingerprint(thermal_time_constant_seconds=1.0),
        snr_db=22.0,
        clipping_fraction=0.0,
    )


class TestLibraryComparatorAcceptanceSuite(unittest.TestCase):
    def test_AT001_anti_peak_only_fool_the_peak_blocks_water_identification(self) -> None:
        """AT-001 (Release Blocker): Peak + resonance match Water (~1.0), while amplitude, attenuation spectrum,
        ToF, spectral shape, and thermal response are NOT Water -> MUST NOT return IDENTIFIED: Water."""
        lib = LiquidProfileLibrary("L_AT001", [_water_profile(), _milk_profile()])
        fooled_reading = LiquidReading(
            reading_id="AT001_FOOL_PEAK",
            temperature_c=20.0,
            resonance_frequency_hz=40100.0,  # Exact Water resonance match
            peak_frequency_hz=40000.0,       # Exact Water peak match
            transmitted_amplitude=1.0,
            received_amplitude=0.45,         # NOT Water
            insertion_loss_db=1.35,          # NOT Water
            attenuation_spectrum=_spec_points([0.85, 1.25, 1.65, 2.05, 2.45]),  # NOT Water
            time_of_flight_seconds=0.000635, # NOT Water
            waveform_shape_score=0.52,       # NOT Water
            thermal_response=ThermalResponseFingerprint(thermal_time_constant_seconds=1.70),  # NOT Water
            snr_db=22.0,
        )
        dec = evaluate_single_reading(fooled_reading, lib, thresholds=AppliedThresholds(), mode="quickScan1")
        self.assertNotEqual(dec.disposition, "IDENTIFIED")
        self.assertIsNone(dec.identified_label)
        self.assertIn(dec.disposition, ("UNKNOWN", "AMBIGUOUS"))
        water_score = next(c for c in dec.candidate_scores if c.profile_id == "WATER_REF")
        self.assertGreater(water_score.feature_scores["peak_frequency_hz"], 0.99)
        self.assertTrue(any("ATTENUATION_SPECTRUM" in f or "TOF" in f for f in water_score.critical_failures))

    def test_AT002_peak_and_resonance_cannot_overpower_other_modalities(self) -> None:
        """AT-002: Peak + resonance match Water, while amplitude/attenuation/shape/ToF/thermal match Milk."""
        lib = LiquidProfileLibrary("L_AT002", [_water_profile(), _milk_profile()])
        milk_with_water_peak = LiquidReading(
            reading_id="AT002_MILK_WITH_WATER_PEAK",
            temperature_c=20.0,
            resonance_frequency_hz=40100.0,  # Water-like
            peak_frequency_hz=40000.0,       # Water-like
            transmitted_amplitude=1.0,
            received_amplitude=0.55,         # Milk
            insertion_loss_db=1.20,          # Milk
            attenuation_spectrum=_spec_points([0.50, 0.90, 1.30, 1.70, 2.10]),  # Milk
            time_of_flight_seconds=0.000575, # Milk
            waveform_shape_score=0.80,       # Milk
            thermal_response=ThermalResponseFingerprint(thermal_time_constant_seconds=1.45),  # Milk
            snr_db=22.0,
        )
        dec = evaluate_single_reading(milk_with_water_peak, lib, thresholds=AppliedThresholds(), mode="quickScan1")
        self.assertNotEqual(dec.identified_profile_id, "WATER_REF")
        self.assertEqual(dec.candidate_scores[0].profile_id, "MILK_REF")
        self.assertTrue(len(dec.candidate_scores) == 2)

    def test_AT003_missing_noncritical_peak_follows_frozen_missing_policy(self) -> None:
        """AT-003: Missing peak frequency does not collapse classification when remaining modalities agree."""
        lib = LiquidProfileLibrary("L_AT003", [_water_profile(), _milk_profile()])
        no_peak_water = _water_reading(reading_id="AT003_NO_PEAK")
        data = no_peak_water.to_dict()
        data["peak_frequency_hz"] = None
        reading = LiquidReading.from_dict(data)
        dec = evaluate_single_reading(reading, lib, thresholds=AppliedThresholds(), mode="quickScan1")
        self.assertEqual(dec.disposition, "IDENTIFIED")
        self.assertEqual(dec.identified_label, "Water")
        self.assertIn("peak_frequency_hz", dec.candidate_scores[0].missing_features)

    def test_AT004_AT005_AT011_cross_language_json_parity_and_raw_preservation(self) -> None:
        """AT-004, AT-005, AT-011: Verify cross-language JSON fixture schema, SHA-256 hash, and raw immutability."""
        fixture_path = Path("tests/fixtures/library_comparator_fixture.json")
        self.assertTrue(fixture_path.exists())
        raw = json.loads(fixture_path.read_text(encoding="utf-8"))
        th = AppliedThresholds.from_dict(raw["thresholds"])
        self.assertEqual(th.configuration_hash_sha256, th.compute_hash())
        lib = LiquidProfileLibrary.from_dict(raw["library"])
        r = LiquidReading.from_dict(raw["reading"])
        dec = evaluate_single_reading(r, lib, thresholds=th, mode="quickScan1")
        self.assertEqual(dec.disposition, raw["expected_decision"]["disposition"])
        self.assertEqual(dec.to_dict()["applied_thresholds"]["configuration_hash_sha256"], th.configuration_hash_sha256)

        # AT-005: Thermal compensation shifts expected ToF at T=26 C without altering raw reading
        r_26 = _water_reading(reading_id="RAW_26C", temp=26.0, tof=0.000584)
        dec_26 = evaluate_single_reading(r_26, lib, thresholds=th, mode="quickScan1")
        self.assertEqual(dec_26.disposition, "IDENTIFIED")
        self.assertEqual(dec_26.temperature_insignia.state, TEMP_INSIGNIA_COMPENSATED)
        self.assertEqual(dec_26.reading_snapshot.time_of_flight_seconds, 0.000584)

        # AT-011: All 5 states verified
        self.assertEqual(
            TEMP_INSIGNIA_STATES,
            ("VALID", "COMPENSATED", "OUT OF RANGE", "UNRESOLVED", "NOT CALIBRATED"),
        )

    def test_AT006_outlier_preservation_without_raw_deletion(self) -> None:
        """AT-006 & RTM-015: Extreme outlier in 20-scan run is flagged and preserved, never deleted."""
        lib = LiquidProfileLibrary("L_AT006", [_water_profile(), _milk_profile()])
        readings = [_water_reading(reading_id=f"R_{i}", tof=0.000590) for i in range(19)]
        readings.append(_water_reading(reading_id="R_OUTLIER", tof=0.000790))
        run_dec = evaluate_run("RUN_AT006", readings, lib)
        self.assertEqual(len(run_dec.retained_raw_readings), 20)
        self.assertEqual(run_dec.excluded_outlier_reading_ids, ["R_OUTLIER"])
        flagged = next(r for r in run_dec.retained_raw_readings if r.reading_id == "R_OUTLIER")
        self.assertTrue(flagged.outlier_flag)
        self.assertIsNotNone(flagged.outlier_reason)
        self.assertEqual(run_dec.disposition, "IDENTIFIED")
        self.assertEqual(run_dec.confirmation_tier, "MULTI_SCAN_CONFIRMED")

    def test_AT007_AT008_AT009_AT010_attenuation_spectrum_alignment_weight_and_calibration(self) -> None:
        """AT-007..010: Alignment/missing/duplicate bins, fixed family weight (5 vs 20 vs 100 bins),
        critical veto even if total >= 0.85, and reference path separation."""
        # AT-007: Duplicate or misaligned frequencies must fail cleanly instead of silent pairing
        spec = _water_profile().attenuation_spectrum
        assert spec is not None
        reordered = _spec_points([1.00, 0.80, 0.60, 0.40, 0.20], [5000.0, 4000.0, 3000.0, 2000.0, 1000.0])
        sim_reordered, _, err_reordered = spec.evaluate_alignment(reordered)
        self.assertIsNone(err_reordered)
        self.assertAlmostEqual(sim_reordered or 0.0, 1.0, places=6)

        dup = _spec_points([0.20, 0.20], [1000.0, 1000.0])
        sim_dup, _, err_dup = spec.evaluate_alignment(dup)
        self.assertIsNone(sim_dup)
        self.assertEqual(err_dup, "ATTENUATION_SPECTRUM_DUPLICATE_FREQUENCY")

        # AT-008: Equivalent curve at 5, 20, 100 bins contributes the exact same family weight -> identical totalScore
        scores_by_bins = []
        for n_bins in (5, 20, 100):
            freqs = [1000.0 + 4000.0 * i / (n_bins - 1) for i in range(n_bins)]
            means = [0.50] * n_bins
            sds = [0.08] * n_bins
            obs_losses = [0.54] * n_bins
            prof = LiquidProfile(
                profile_id=f"SPEC_{n_bins}",
                liquid_label="Test",
                feature_distributions={"resonance_frequency_hz": GaussianFeatureDistribution(40000.0, 500.0, 0.85)},
                attenuation_spectrum=SpectrumDistribution(freqs, means, sds, weight=0.15, critical=True, minimum_similarity=0.50),
            )
            r = LiquidReading(
                reading_id=f"BINS_{n_bins}",
                resonance_frequency_hz=40000.0,
                attenuation_spectrum=_spec_points(obs_losses, freqs),
                snr_db=22.0,
            )
            dec = evaluate_single_reading(r, LiquidProfileLibrary(f"L_{n_bins}", [prof]), thresholds=AppliedThresholds(minimum_independent_modalities_required=1))
            scores_by_bins.append(dec.candidate_scores[0].total_score)
        self.assertAlmostEqual(scores_by_bins[0], scores_by_bins[1], places=6)
        self.assertAlmostEqual(scores_by_bins[1], scores_by_bins[2], places=6)

        # AT-009: Total score >= 0.85 yet attenuation spectrum < 0.80 critical minimum -> NOT IDENTIFIED
        heavy_peak_prof = LiquidProfile(
            profile_id="HEAVY_OTHER",
            liquid_label="Water",
            feature_distributions={
                "resonance_frequency_hz": GaussianFeatureDistribution(40100.0, 500.0, 0.40, critical=False, minimum_similarity=0.50),
                "time_of_flight_seconds": GaussianFeatureDistribution(0.000590, 0.000003, 0.30, critical=True, minimum_similarity=0.50),
                "waveform_shape_score": GaussianFeatureDistribution(0.95, 0.04, 0.20, critical=True, minimum_similarity=0.85),
            },
            attenuation_spectrum=SpectrumDistribution(
                [1000.0, 2000.0, 3000.0], [0.20, 0.40, 0.60], [0.08, 0.08, 0.08], weight=0.10, critical=True, minimum_similarity=0.80
            ),
        )
        r_bad_spec = _water_reading(reading_id="AT009_BAD_SPEC")
        d = r_bad_spec.to_dict()
        d["attenuation_spectrum"] = [
            p.to_dict() for p in _spec_points([0.45, 0.65, 0.85], [1000.0, 2000.0, 3000.0])
        ]
        dec_at009 = evaluate_single_reading(
            LiquidReading.from_dict(d),
            LiquidProfileLibrary("L_AT009", [heavy_peak_prof]),
            thresholds=AppliedThresholds(minimum_independent_modalities_required=2),
        )
        self.assertNotEqual(dec_at009.disposition, "IDENTIFIED")
        self.assertIn("CRITICAL_ATTENUATION_SPECTRUM_MISMATCH", dec_at009.candidate_scores[0].critical_failures)

        # AT-010: Uncalibrated data forbidden from populating attenuation_db_per_meter
        with self.assertRaises(LibraryComparatorError):
            AttenuationPoint.create(1000.0, 1.0, 0.8, 0.2, attenuation_db_per_meter=0.67, path_calibrated=False)

    def test_AT012_AT013_temperature_fail_closed_and_anchor_instability(self) -> None:
        lib = LiquidProfileLibrary("L_TEMP", [_water_profile(require_temp=True)])
        for t, expected_state in [
            (35.0, TEMP_INSIGNIA_OUT_OF_RANGE),
            (None, TEMP_INSIGNIA_UNRESOLVED),
            (math.nan, TEMP_INSIGNIA_UNRESOLVED),
        ]:
            r = LiquidReading(
                reading_id="TEMP_FAIL",
                temperature_c=t,
                resonance_frequency_hz=40100.0,
                peak_frequency_hz=40000.0,
                attenuation_spectrum=_spec_points([0.20, 0.40, 0.60, 0.80, 1.00]),
                time_of_flight_seconds=0.000590,
                waveform_shape_score=0.95,
                snr_db=22.0,
            )
            dec = evaluate_single_reading(r, lib)
            self.assertEqual(dec.disposition, "INVALID_MEASUREMENT")
            self.assertIsNone(dec.identified_label)
            self.assertEqual(dec.temperature_insignia.state, expected_state)

        # AT-013: anchor_stable = False forces UNRESOLVED even at T = 20.0 C
        unstable_lib = LiquidProfileLibrary("L_UNSTAB", [_water_profile(require_temp=True, anchor_stable=False)])
        dec_anc = evaluate_single_reading(_water_reading(temp=20.0), unstable_lib)
        self.assertEqual(dec_anc.disposition, "INVALID_MEASUREMENT")
        self.assertEqual(dec_anc.temperature_insignia.state, TEMP_INSIGNIA_UNRESOLVED)

        ins = assess_temperature_insignia(ThermalEvidenceInput(primary_temperature_c=20.0), None)
        self.assertEqual(ins.state, TEMP_INSIGNIA_NOT_CALIBRATED)

    def test_AT014_AT015_AT016_AT017_mode_policies_and_readonly_locks(self) -> None:
        dev_scans = [_water_reading(reading_id=f"TR_{i}", partition="DEVELOPMENT") for i in range(20)]
        trained = train_profile(
            "H2O_TRAINED",
            "Water",
            dev_scans,
            base_weights={"resonance_frequency_hz": 0.15, "peak_frequency_hz": 0.10, "normalized_amplitude": 0.10, "insertion_loss_db": 0.10, "time_of_flight_seconds": 0.15, "waveform_shape_score": 0.15, "thermal_time_constant_seconds": 0.10},
        )
        self.assertFalse(trained.validation_accuracy_claim_permitted)
        with self.assertRaises(LibraryComparatorError):
            assert_training_cannot_report_accuracy("train20")

        lib = LiquidProfileLibrary("L_MODES", [trained.profile])
        hash_before = lib.library_hash_sha256

        # AT-017: measure20 & quickScan1 forbid mutation; hash stays unchanged
        for ro_mode in ("measure20", "quickScan1"):
            with self.assertRaises(LibraryComparatorError):
                attempt_library_mutation(lib, _milk_profile(), mode=ro_mode)
        self.assertEqual(lib.library_hash_sha256, hash_before)

        # AT-016: quickScan1 evaluates a single scan validly without multi-scan confirmation
        single_dec = evaluate_single_reading(_water_reading(), lib, mode="quickScan1")
        self.assertEqual(single_dec.disposition, "IDENTIFIED")
        self.assertEqual(single_dec.confirmation_tier, "SINGLE_SCAN_SCREENED")

        # AT-015: measure20 rejects hidden unstable repeatability across 20 scans
        unstable_20 = [
            _water_reading(reading_id=f"U_{i}", tof=0.000590 if i % 2 == 0 else 0.000720)
            for i in range(20)
        ]
        run_unstable = evaluate_run("RUN_UNSTABLE", unstable_20, lib)
        self.assertNotEqual(run_unstable.disposition, "IDENTIFIED")

    def test_AT018_AT019_AT020_AT021_AT022_decision_boundaries_and_replay(self) -> None:
        th = AppliedThresholds()
        p1 = LiquidProfile("P1", "Water", {"peak_frequency_hz": GaussianFeatureDistribution(1000.0, 1.0, 1.0)})
        # Adjust exact scores by feeding Gaussian distances giving 0.85 vs 0.70, 0.85 vs 0.80, 0.60
        z_085 = math.sqrt(-2.0 * math.log(0.85))
        z_070 = math.sqrt(-2.0 * math.log(0.70))
        z_080 = math.sqrt(-2.0 * math.log(0.80))
        z_060 = math.sqrt(-2.0 * math.log(0.60))

        th1 = AppliedThresholds(minimum_independent_modalities_required=1)
        p2_sep15 = LiquidProfile("P2", "Ethanol", {"peak_frequency_hz": GaussianFeatureDistribution(1000.0 + z_085 - z_070, 1.0, 1.0)})
        dec_18 = evaluate_single_reading(
            LiquidReading("R18", peak_frequency_hz=1000.0 + z_085, snr_db=20.0),
            LiquidProfileLibrary("L18", [p1, p2_sep15]),
            thresholds=th1,
        )
        # p1 distance gives similarity=0.85; compute p2 around reading value directly:
        r_18 = LiquidReading("R18B", peak_frequency_hz=1000.0 + z_085, snr_db=20.0)
        p2_exact = LiquidProfile("P2", "Ethanol", {"peak_frequency_hz": GaussianFeatureDistribution(r_18.peak_frequency_hz + z_070, 1.0, 1.0)})
        dec_18b = evaluate_single_reading(r_18, LiquidProfileLibrary("L18B", [p1, p2_exact]), thresholds=th1)
        self.assertEqual(dec_18b.disposition, "IDENTIFIED")
        self.assertTrue(dec_18b.applied_thresholds.is_provisional)

        # AT-019: top=0.85, second=0.80 -> separation=0.05 < 0.15 -> AMBIGUOUS
        p2_tight = LiquidProfile("P2", "Ethanol", {"peak_frequency_hz": GaussianFeatureDistribution(r_18.peak_frequency_hz + z_080, 1.0, 1.0)})
        dec_19 = evaluate_single_reading(r_18, LiquidProfileLibrary("L19", [p1, p2_tight]), thresholds=th1)
        self.assertEqual(dec_19.disposition, "AMBIGUOUS")

        # AT-020: top=0.60 < 0.65 -> UNKNOWN
        r_20 = LiquidReading("R20", peak_frequency_hz=1000.0 + z_060, snr_db=20.0)
        dec_20 = evaluate_single_reading(r_20, LiquidProfileLibrary("L20", [p1]), thresholds=th1)
        self.assertEqual(dec_20.disposition, "UNKNOWN")

        # AT-021: Quality gate failure -> INVALID_MEASUREMENT
        r_21 = LiquidReading("R21", peak_frequency_hz=1000.0, snr_db=5.0)
        dec_21 = evaluate_single_reading(r_21, LiquidProfileLibrary("L21", [p1]), thresholds=th)
        self.assertEqual(dec_21.disposition, "INVALID_MEASUREMENT")

        # AT-022: Deterministic replay from serialized reading & thresholds
        replay = evaluate_single_reading(
            LiquidReading.from_dict(dec_18b.reading_snapshot.to_dict()),
            LiquidProfileLibrary("L18B", [p1, p2_exact]),
            thresholds=AppliedThresholds.from_dict(dec_18b.applied_thresholds.to_dict()),
        )
        self.assertEqual(replay.disposition, dec_18b.disposition)
        self.assertEqual(replay.reason_codes, dec_18b.reason_codes)

    def test_AT023_to_AT030_guard_mode_observational_language_and_six_blocks(self) -> None:
        th = AppliedThresholds(minimum_independent_modalities_required=1)
        base_water = _water_profile(require_temp=False)
        # Tonight/immediate reference has immediate_priority over long-term baseline (RTM-036)
        tonight = LiquidProfile(
            "TONIGHT_REF",
            "Water (With Ice)",
            {"peak_frequency_hz": GaussianFeatureDistribution(40500.0, 500.0, 1.0)},
        )
        drink = PersonalDrinkReferenceProfile(
            profile_id="DRINK_1",
            display_name="Water",
            preparation_notes="Chilled glass",
            long_term_baseline=base_water,
            immediate_reference=tonight,
            immediate_reference_captured_at_iso="2026-12-11T20:00:00Z",
        )
        # AT-023: Similarity >= 0.90 -> CONSISTENT WITH REFERENCE
        g_ok = compare_guard_reference(LiquidReading("G1", peak_frequency_hz=40520.0, snr_db=22.0), drink, thresholds=th)
        self.assertEqual(g_ok.status, "CONSISTENT WITH REFERENCE")
        self.assertEqual(g_ok.reference_source_used, "IMMEDIATE_REFERENCE")

        # AT-024: Inconclusive band (0.75 <= sim < 0.90)
        z_082 = math.sqrt(-2.0 * math.log(0.82)) * 500.0
        g_inc = compare_guard_reference(LiquidReading("G2", peak_frequency_hz=40500.0 + z_082, snr_db=22.0), drink, thresholds=th)
        self.assertEqual(g_inc.status, "INCONCLUSIVE")

        # AT-025: Significant change (< 0.75) without causal tampering claim
        z_040 = math.sqrt(-2.0 * math.log(0.40)) * 500.0
        g_chg = compare_guard_reference(LiquidReading("G3", peak_frequency_hz=40500.0 + z_040, snr_db=22.0), drink, thresholds=th)
        self.assertEqual(g_chg.status, "SIGNIFICANT CHANGE DETECTED")
        self.assertIn("does not determine the cause", g_chg.explanation_text)

        # AT-026: Prohibited language check on Guard outputs & comparator codebase
        for txt in (g_ok.headline_text, g_ok.explanation_text, g_chg.headline_text, g_chg.explanation_text, g_chg.disclaimer_text):
            low = txt.lower()
            for banned in PROHIBITED_RESULT_PHRASES:
                self.assertNotIn(banned, low)

        # AT-027..AT-030: 6-block verification (blocks must remain 6; never flatten to 120 votes)
        consistent_blk = lambda idx: ConfirmationBlockInput(
            idx, [LiquidReading(f"B{idx}_{k}", peak_frequency_hz=40500.0, snr_db=22.0) for k in range(20)]
        )
        changed_blk = lambda idx: ConfirmationBlockInput(
            idx, [LiquidReading(f"B{idx}_{k}", peak_frequency_hz=40500.0 + z_040, snr_db=22.0) for k in range(20)]
        )
        with self.assertRaises(LibraryComparatorError):
            evaluate_six_blocks([consistent_blk(1)], drink, thresholds=th)

        res_mixed = evaluate_six_blocks(
            [consistent_blk(1), changed_blk(2), consistent_blk(3), changed_blk(4), changed_blk(5), consistent_blk(6)],
            drink,
            thresholds=th,
        )
        self.assertEqual(res_mixed.summary_status, "MIXED RESULT")
        self.assertEqual(len(res_mixed.blocks), 6)

        res_repeated = evaluate_six_blocks(
            [changed_blk(1), changed_blk(2), changed_blk(3), changed_blk(4), consistent_blk(5), changed_blk(6)],
            drink,
            thresholds=th,
        )
        self.assertEqual(res_repeated.summary_status, "REPEATED CHANGE DETECTED")

        res_all6 = evaluate_six_blocks([changed_blk(i) for i in range(1, 7)], drink, thresholds=th)
        self.assertEqual(res_all6.summary_status, "HIGHLY REPEATABLE CHANGE DETECTED")
        self.assertNotIn("tampering proven", res_all6.explanation_text.lower())

    def test_AT031_AT032_AT033_partition_isolation_and_blind_validation_report(self) -> None:
        lib = LiquidProfileLibrary("L_BLIND", [_water_profile(), _milk_profile()])
        th = AppliedThresholds()

        # AT-031: Leakage rejection in both training & blind validation
        with self.assertRaises(LibraryComparatorError):
            train_profile(
                "LEAK", "Water", [_water_reading(partition="BLIND_VALIDATION") for _ in range(10)], {"peak_frequency_hz": 1.0}
            )
        with self.assertRaises(LibraryComparatorError):
            evaluate_blind_set([LabeledValidationReading("Water", _water_reading(partition="DEVELOPMENT"))], lib, th)

        # AT-032 & AT-033: Blind validation summary report with confusion matrix, per-class metrics, temp breakdown
        samples = [
            LabeledValidationReading("Water", _water_reading("BV1", "BLIND_VALIDATION", temp=20.0)),
            LabeledValidationReading("Water", _water_reading("BV2", "BLIND_VALIDATION", temp=24.0)),
            LabeledValidationReading("UnknownLiquid", _water_reading("BV3", "BLIND_VALIDATION", tof=0.000680)),
        ]
        report = evaluate_blind_set(samples, lib, th)
        self.assertEqual(report.total_count, 3)
        self.assertEqual(report.identified_count, 2)
        self.assertIn("Water", report.confusion_matrix)
        self.assertIn("20-25C", report.performance_by_temperature)
        self.assertEqual(report.threshold_hash_sha256, th.configuration_hash_sha256)


if __name__ == "__main__":
    unittest.main()
