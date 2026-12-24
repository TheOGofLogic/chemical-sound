"""Unit & governance contract tests for the Liquid Signature Library (LSL-1.0)."""

from __future__ import annotations

from pathlib import Path
import tempfile
import unittest

import numpy as np

from liquid_analyzer.catalog_seed import build_100plus_catalog_entries, export_default_catalog
from liquid_analyzer.signature_library import (
    AcquisitionConfig,
    AcousticScanObservation,
    LiquidSignatureLibrary,
    VerifiedSampleRef,
    VerifiedTrainingSample,
    build_base_100plus_library,
    compile_library_from_verified_samples,
    evaluate_unknown_scan,
    sonify_analysis_result,
    synthesize_sonification_pcm,
)


def _make_config(
    config_id: str = "CONTACT_ULTRASONIC_FIXED_25C_V1",
    hardware_domain: str = "EXTERNAL_TRANSDUCER_BENCH",
    coupling_mode: str = "DIRECT_CONTACT_MODE_B",
) -> AcquisitionConfig:
    return AcquisitionConfig(
        config_id=config_id,
        hardware_domain=hardware_domain,
        coupling_mode=coupling_mode,
        sample_rate_hz=48_000,
        excitation_waveform_id="SIG_ESS_v1",
        excitation_sha256="abc123def456",
        container_spec="STANDARD_BOROSILICATE_15ML",
        geometry_bounds="FIXED_JIG_0MM_GAP",
        temperature_c_min=20.0,
        temperature_c_max=28.0,
        preprocessing_version="PREP-1.0.0",
        feature_extractor_version="FEAT-1.0.0",
    )


def _make_verified_samples(
    config: AcquisitionConfig,
    entry_id: str,
    center: dict[str, float],
    rng: np.random.Generator,
    n: int = 8,
    concentration_values: list[float] | None = None,
) -> list[VerifiedTrainingSample]:
    out: list[VerifiedTrainingSample] = []
    for i in range(n):
        conc = None if concentration_values is None else concentration_values[i]
        feats: dict[str, float] = {}
        for k, base_val in center.items():
            jitter = float(rng.normal(0.0, max(1e-3, abs(base_val) * 0.008)))
            if conc is not None and k == "sound_speed_m_s":
                # Monotonic concentration effect for quantitative estimator testing
                base_val = base_val + 8.5 * conc
            feats[k] = base_val + jitter
        out.append(
            VerifiedTrainingSample(
                entry_id=entry_id,
                sample_ref=VerifiedSampleRef(
                    sample_id=f"{entry_id}_S{i:02d}",
                    batch_id=f"{entry_id}_B{i % 2}",
                    session_id=f"SESS_{i % 2}",
                    container_id=f"CONT_{i % 3}",
                    raw_wav_sha256=f"sha256_{entry_id}_{i:02d}",
                    temperature_c=24.0 + float(rng.normal(0.0, 0.3)),
                    concentration_value=conc,
                    concentration_unit=None if conc is None else "% w/w",
                    lab_verification_note="Verified lab standard",
                ),
                acquisition_config=config,
                features=feats,
                qc_passed=True,
            )
        )
    return out


class TestLiquidSignatureLibrary(unittest.TestCase):
    def test_01_catalog_has_100plus_entries_all_unmeasured_by_default(self) -> None:
        entries = build_100plus_catalog_entries()
        self.assertGreaterEqual(len(entries), 100)
        for e in entries:
            self.assertEqual(e["validation_status"], "UNMEASURED_CATALOG_ONLY")
            self.assertIsNone(e["distribution_model"])
            self.assertEqual(e["verified_sample_refs"], [])
            self.assertIn("known_reference_description", e)
            self.assertIn("Does NOT represent a direct chemical composition measurement", e["known_reference_description"]["disclaimer"])

    def test_02_untrained_library_never_guesses_chemical_names(self) -> None:
        cfg = _make_config()
        empty_lib = build_base_100plus_library("LIB_UNMEASURED", "1.0.0", cfg)
        self.assertEqual(len(empty_lib.active_entries), 0)

        # Replay a real-world iPhone scan vector (from Nov 18 field log) -> must NEVER emit Vinegar or H2O2!
        obs = AcousticScanObservation(
            scan_id="FIELD_NOV18_SCAN2",
            acquisition_config=cfg,
            features={"dominant_peak_hz": 2546.19, "decay_db_per_s": 145.0, "hf_scatter_db": -7.70},
            qc_passed=True,
            temperature_c=23.0,
            snr_db=32.35,
        )
        res = evaluate_unknown_scan(obs, empty_lib)
        self.assertEqual(res.identity_result.status, "UNKNOWN")
        self.assertIsNone(res.identity_result.matched_entry_id)
        self.assertIsNone(res.known_reference_description)
        self.assertIsNone(res.measured_composition_estimate)
        self.assertIn("NO_VALIDATED_MODELS_IN_ACTIVE_LIBRARY", res.identity_result.reason_codes)

    def test_03_stage1_stage2_four_state_match_ambiguous_unknown_invalid(self) -> None:
        rng = np.random.default_rng(42)
        cfg = _make_config()
        feature_names = ["sound_speed_m_s", "attenuation_np_m", "impedance_mrayl"]

        samples: list[VerifiedTrainingSample] = []
        samples += _make_verified_samples(
            cfg, "H2O_DIST", {"sound_speed_m_s": 1496.0, "attenuation_np_m": 2.2, "impedance_mrayl": 1.49}, rng
        )
        samples += _make_verified_samples(
            cfg, "ETOH_PURE", {"sound_speed_m_s": 1160.0, "attenuation_np_m": 5.5, "impedance_mrayl": 0.91}, rng
        )
        samples += _make_verified_samples(
            cfg, "OIL_OLIVE", {"sound_speed_m_s": 1445.0, "attenuation_np_m": 18.0, "impedance_mrayl": 1.32}, rng
        )
        # Concentration family with verified concentrations for direct quantitative estimation
        saline_concs = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0]
        samples += _make_verified_samples(
            cfg,
            "NACL_AQ_BRINE_MED",
            {"sound_speed_m_s": 1500.0, "attenuation_np_m": 2.6, "impedance_mrayl": 1.56},
            rng,
            n=len(saline_concs),
            concentration_values=saline_concs,
        )

        lib = compile_library_from_verified_samples(
            library_id="LSL_LAB_BENCH_V1",
            library_version="1.0.0",
            acquisition_config=cfg,
            verified_samples=samples,
            feature_names=feature_names,
            min_samples_per_class=4,
            min_batches_per_class=2,
            quantitative_analyte_by_entry={"NACL_AQ_BRINE_MED": ("NaCl Salinity", "% w/w")},
        )

        self.assertGreaterEqual(len(lib.entries), 100)
        active_ids = {e.entry_id for e in lib.active_entries}
        self.assertEqual(active_ids, {"H2O_DIST", "ETOH_PURE", "OIL_OLIVE", "NACL_AQ_BRINE_MED"})

        # Round-trip save/load & SHA-256 verification
        with tempfile.TemporaryDirectory() as tmp:
            bundle_path = Path(tmp) / "lib.json"
            lib.save_json(bundle_path)
            reloaded = LiquidSignatureLibrary.load_json(bundle_path, verify_digest=True)
            self.assertEqual(reloaded.bundle_sha256, lib.bundle_sha256)

        # (A) MATCH on verified Ethanol -> Identity + Reference Description separated; NO fabricated quantitative estimate
        res_etoh = evaluate_unknown_scan(
            AcousticScanObservation(
                scan_id="UNK_ETOH",
                acquisition_config=cfg,
                features={"sound_speed_m_s": 1162.0, "attenuation_np_m": 5.52, "impedance_mrayl": 0.912},
                qc_passed=True,
                temperature_c=24.0,
            ),
            lib,
        )
        self.assertEqual(res_etoh.identity_result.status, "MATCH")
        self.assertEqual(res_etoh.identity_result.matched_entry_id, "ETOH_PURE")
        self.assertIsNotNone(res_etoh.known_reference_description)
        self.assertIsNone(res_etoh.measured_composition_estimate)

        # (B) MATCH on Saltwater family WITH validated quantitative estimator -> BOTH fields populated separately
        res_saline = evaluate_unknown_scan(
            AcousticScanObservation(
                scan_id="UNK_SALINE",
                acquisition_config=cfg,
                features={"sound_speed_m_s": 1500.0 + 8.5 * 5.0, "attenuation_np_m": 2.6, "impedance_mrayl": 1.56},
                qc_passed=True,
                temperature_c=24.0,
            ),
            lib,
        )
        self.assertEqual(res_saline.identity_result.status, "MATCH")
        self.assertEqual(res_saline.identity_result.matched_entry_id, "NACL_AQ_BRINE_MED")
        self.assertIsNotNone(res_saline.known_reference_description)
        self.assertIsNotNone(res_saline.measured_composition_estimate)
        assert res_saline.measured_composition_estimate is not None
        self.assertAlmostEqual(res_saline.measured_composition_estimate.estimated_value, 5.0, delta=1.0)

        # (C) UNKNOWN on unmeasured liquid (Glycerol ~1900 m/s) -> NEVER forced into nearest class!
        res_unk = evaluate_unknown_scan(
            AcousticScanObservation(
                scan_id="UNK_GLYCEROL",
                acquisition_config=cfg,
                features={"sound_speed_m_s": 1910.0, "attenuation_np_m": 28.0, "impedance_mrayl": 2.40},
                qc_passed=True,
                temperature_c=24.0,
            ),
            lib,
        )
        self.assertEqual(res_unk.identity_result.status, "UNKNOWN")
        self.assertIsNone(res_unk.identity_result.matched_entry_id)
        self.assertIsNone(res_unk.known_reference_description)
        self.assertIsNone(res_unk.measured_composition_estimate)
        self.assertGreater(len(res_unk.diagnostic_ranked_candidates), 0)

        # (D) INVALID on mismatched AcquisitionConfig (e.g., phone free-air scan evaluated against bench contact library)
        phone_cfg = _make_config(
            config_id="PHONE_FREE_AIR_V1",
            hardware_domain="IPHONE_NATIVE",
            coupling_mode="AIRBORNE_MODE_A",
        )
        res_wrong_cfg = evaluate_unknown_scan(
            AcousticScanObservation(
                scan_id="SCAN_PHONE_MISMATCH",
                acquisition_config=phone_cfg,
                features={"sound_speed_m_s": 1496.0, "attenuation_np_m": 2.2, "impedance_mrayl": 1.49},
                qc_passed=True,
                temperature_c=24.0,
            ),
            lib,
        )
        self.assertEqual(res_wrong_cfg.identity_result.status, "INVALID")
        self.assertTrue(any("CONFIG_ID_MISMATCH" in r for r in res_wrong_cfg.identity_result.reason_codes))

        # (E) INVALID on failed signal QC or out-of-range temperature
        res_bad_temp = evaluate_unknown_scan(
            AcousticScanObservation(
                scan_id="SCAN_HOT",
                acquisition_config=cfg,
                features={"sound_speed_m_s": 1496.0, "attenuation_np_m": 2.2, "impedance_mrayl": 1.49},
                qc_passed=True,
                temperature_c=42.0,
            ),
            lib,
        )
        self.assertEqual(res_bad_temp.identity_result.status, "INVALID")
        self.assertTrue(any("TEMPERATURE_OUT_OF_RANGE" in r for r in res_bad_temp.identity_result.reason_codes))

        # (F) Stage 3 Sonification runs strictly downstream for all outcomes
        for outcome in (res_etoh, res_saline, res_unk, res_wrong_cfg):
            plan = sonify_analysis_result(outcome)
            self.assertEqual(plan.status, outcome.identity_result.status)
            pcm = synthesize_sonification_pcm(plan, duration_sec=0.25)
            self.assertEqual(pcm.dtype, np.float32)
            self.assertTrue(np.all(np.isfinite(pcm)))

    def test_04_ambiguous_state_triggered_when_two_classes_overlap(self) -> None:
        rng = np.random.default_rng(7)
        cfg = _make_config()
        feature_names = ["dominant_peak_hz", "decay_db_per_s"]
        samples = _make_verified_samples(
            cfg, "VIN_WHITE_5PCT", {"dominant_peak_hz": 2550.0, "decay_db_per_s": 90.0}, rng, n=10
        ) + _make_verified_samples(
            cfg, "H2O_H2O2_3PCT", {"dominant_peak_hz": 2595.0, "decay_db_per_s": 92.0}, rng, n=10
        )
        lib = compile_library_from_verified_samples(
            library_id="LSL_OVERLAP_TEST",
            library_version="1.0.0",
            acquisition_config=cfg,
            verified_samples=samples,
            feature_names=feature_names,
            min_samples_per_class=4,
            min_batches_per_class=2,
            min_margin_over_runner_up=0.40,
        )
        # Midpoint scan between the two close classes -> must be AMBIGUOUS, never randomly flipping!
        res = evaluate_unknown_scan(
            AcousticScanObservation(
                scan_id="MIDPOINT_SCAN",
                acquisition_config=cfg,
                features={"dominant_peak_hz": 2572.0, "decay_db_per_s": 91.0},
                qc_passed=True,
                temperature_c=24.0,
            ),
            lib,
        )
        self.assertEqual(res.identity_result.status, "AMBIGUOUS")
        self.assertIsNone(res.identity_result.matched_entry_id)
        self.assertIsNone(res.known_reference_description)
        self.assertGreaterEqual(len(res.identity_result.plausible_candidates), 1)

    def test_05_b5_milk_holdout_blocks_compilation_and_deployment_without_inference_shortcut(self) -> None:
        cfg = _make_config()
        rng = np.random.default_rng(55)
        water_samples = _make_verified_samples(
            cfg,
            entry_id="H2O_DIST",
            center={"dominant_peak_hz": 2300.0, "decay_db_per_s": 85.0},
            rng=rng,
            n=6,
        )
        milk_samples = _make_verified_samples(
            cfg,
            entry_id="MILK_WHOLE",
            center={"dominant_peak_hz": 1900.0, "decay_db_per_s": 120.0},
            rng=rng,
            n=6,
        )
        feature_names = ["dominant_peak_hz", "decay_db_per_s"]

        with self.assertRaisesRegex(ValueError, "HOLDOUT_MILK_EXCLUDED_FROM_TRAINING"):
            compile_library_from_verified_samples(
                library_id="LSL_B5_REJECT",
                library_version="1.0.0",
                acquisition_config=cfg,
                verified_samples=water_samples + milk_samples,
                feature_names=feature_names,
            )

        lib = compile_library_from_verified_samples(
            library_id="LSL_B5_WATER_ONLY",
            library_version="1.0.0",
            acquisition_config=cfg,
            verified_samples=water_samples,
            feature_names=feature_names,
        )
        # Even if a stored catalog entry for MILK_WHOLE were marked VALIDATED_DEPLOYABLE in JSON, is_deployable_for rejects it
        from copy import deepcopy
        milk_entry = deepcopy(next(e for e in lib.entries if e.entry_id == "MILK_WHOLE"))
        milk_entry.validation_status = "VALIDATED_DEPLOYABLE"
        milk_entry.acquisition_config_id = cfg.config_id
        milk_entry.distribution_model = lib.active_entries[0].distribution_model
        milk_entry.verified_sample_refs = list(lib.active_entries[0].verified_sample_refs)
        self.assertFalse(milk_entry.is_deployable_for(cfg.config_id))
        self.assertTrue(lib.verify_integrity())

        # Blind inference uses zero name shortcuts: Milk-named scan far from Water -> UNKNOWN; near Water -> MATCH H2O_DIST
        ood_res = evaluate_unknown_scan(
            AcousticScanObservation(
                scan_id="MILK_WHOLE_CHALLENGE_OOD",
                acquisition_config=cfg,
                features={"dominant_peak_hz": 1900.0, "decay_db_per_s": 120.0},
                qc_passed=True,
                temperature_c=24.0,
            ),
            lib,
        )
        self.assertEqual(ood_res.identity_result.status, "UNKNOWN")

        near_res = evaluate_unknown_scan(
            AcousticScanObservation(
                scan_id="MILK_WHOLE_CHALLENGE_NEAR_WATER",
                acquisition_config=cfg,
                features={"dominant_peak_hz": 2300.0, "decay_db_per_s": 85.0},
                qc_passed=True,
                temperature_c=24.0,
            ),
            lib,
        )
        self.assertEqual(near_res.identity_result.status, "MATCH")
        self.assertEqual(near_res.identity_result.matched_entry_id, "H2O_DIST")


if __name__ == "__main__":
    unittest.main()
