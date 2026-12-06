"""Liquid Analyzer Acoustic Compiler (Modules A-G).

Translates canonical SI fluid physical-property records (Layer 1) through an
apparatus-specific intermediate representation and optional empirical anchor
correction into bounded, provenance-tagged LA-LIB-1.0 recognition libraries.

Core scientific guarantee:
- A PHYSICS_SEEDED entry is a testable hypothesis, NEVER silently promoted to
  VALIDATED_FOR_TEST_SCOPE.
- Missing physical values are never silently invented.
- When a target hardware backend lacks an established physical relationship for
  a feature, the translator explicitly declines to predict that feature.
"""

from __future__ import annotations

import json
import math
from pathlib import Path
from typing import Any

from .liquid_library_matcher import validate_library

WATER_REF_DENSITY_KG_M3 = 998.2
NP_TO_DB = 8.685889638065035


def load_physics_library(path: str | Path) -> dict[str, Any]:
    data = json.loads(Path(path).read_text(encoding="utf-8"))
    validate_physics_library(data)
    return data


def validate_physics_library(library: dict[str, Any]) -> bool:
    """Modules A & B validation: canonical SI units, traceable citations, zero fabricated values."""
    if library.get("schema_version") != "1.0":
        raise ValueError("physics_properties schema_version must be '1.0'")
    if library.get("unit_system") != "SI_CANONICAL":
        raise ValueError("physics_properties unit_system must be 'SI_CANONICAL'")
    substances = library.get("substances")
    if not isinstance(substances, list) or not substances:
        raise ValueError("substances must be a non-empty list")

    seen_ids: set[str] = set()
    for s in substances:
        sid = s.get("substance_id")
        if not sid or sid in seen_ids:
            raise ValueError(f"Invalid or duplicate substance_id: {sid}")
        seen_ids.add(sid)

        for req in (
            "display_name",
            "material_kind",
            "formula",
            "formula_status",
            "phase",
            "temperature_c",
            "temperature_k",
            "pressure_kpa",
            "density_kg_m3",
            "sound_speed_m_s",
            "dynamic_viscosity_pa_s",
            "acoustic_impedance_rayl",
            "source_citation",
            "measurement_method",
        ):
            if req not in s or s[req] is None:
                raise ValueError(f"Substance '{sid}' missing required field '{req}'")

        t_c = float(s["temperature_c"])
        t_k = float(s["temperature_k"])
        if abs((t_c + 273.15) - t_k) > 0.05:
            raise ValueError(f"Substance '{sid}' temperature_k ({t_k}) inconsistent with temperature_c ({t_c})")

        rho = float(s["density_kg_m3"])
        c = float(s["sound_speed_m_s"])
        mu = float(s["dynamic_viscosity_pa_s"])
        z = float(s["acoustic_impedance_rayl"])
        if rho <= 0 or c <= 0 or mu <= 0 or z <= 0:
            raise ValueError(f"Substance '{sid}' physical quantities must be strictly positive")

        z_calc = rho * c
        if abs(z - z_calc) / z_calc > 0.01:
            raise ValueError(f"Substance '{sid}' impedance ({z}) inconsistent with rho*c ({z_calc:.2f})")

        if not str(s["source_citation"]).strip():
            raise ValueError(f"Substance '{sid}' missing source_citation")
    return True


def compute_intermediate_representation(
    substance: dict[str, Any],
    apparatus: dict[str, Any],
) -> dict[str, Any]:
    """Module D: Physics-derived Intermediate Representation (IR) in canonical SI units."""
    rho = float(substance["density_kg_m3"])
    c = float(substance["sound_speed_m_s"])
    mu = float(substance["dynamic_viscosity_pa_s"])
    z_fluid = rho * c

    f_ref_hz = float(apparatus.get("reference_analysis_frequency_hz", 2500.0))
    vessel = apparatus.get("vessel", {})
    z_wall = float(vessel.get("nominal_wall_impedance_rayl", 2_900_000.0))
    path_mm = float(vessel.get("nominal_diameter_mm", 20.0))
    path_m = path_mm * 1e-3

    compressibility = 1.0 / (rho * c * c)
    wavelength_m = c / max(f_ref_hz, 1.0)
    prop_delay_us = (path_m / c) * 1e6
    r_wall = (z_fluid - z_wall) / (z_fluid + z_wall)
    t_power = max(0.0, 1.0 - r_wall * r_wall)

    # Classical Stokes viscous acoustic attenuation: alpha_Np/m = (8 * pi^2 * f^2 * mu) / (3 * rho * c^3)
    alpha_np_per_m = (8.0 * (math.pi ** 2) * (f_ref_hz ** 2) * mu) / (3.0 * rho * (c ** 3))
    alpha_db_per_m = alpha_np_per_m * NP_TO_DB
    rel_mass_loading = rho / WATER_REF_DENSITY_KG_M3

    return {
        "substance_id": substance["substance_id"],
        "reference_frequency_hz": f_ref_hz,
        "path_length_mm": path_mm,
        "acoustic_impedance_rayl": z_fluid,
        "adiabatic_compressibility_pa_inv": compressibility,
        "wavelength_m": wavelength_m,
        "propagation_delay_us": prop_delay_us,
        "wall_reflection_coeff": r_wall,
        "wall_reflection_abs": abs(r_wall),
        "wall_power_transmission_coeff": t_power,
        "stokes_viscous_attenuation_db_per_m": alpha_db_per_m,
        "relative_mass_loading_index": rel_mass_loading,
    }


def translate_to_app_features(
    substance: dict[str, Any],
    ir: dict[str, Any],
    apparatus: dict[str, Any],
) -> dict[str, Any]:
    """Module E: Hardware-target Instrument-Response Translator.

    Explicitly declines features whose physical relationship to the chosen target
    hardware is not established (Section 8 of Acoustic Compiler specification).
    """
    target = str(apparatus.get("hardware_target", "IPHONE_AUDIBLE_CONTACT")).upper()
    predictions: dict[str, dict[str, Any]] = {}

    if target == "ULTRASONIC_MHZ_TRANSDUCER":
        tof_us = ir["propagation_delay_us"]
        r_abs = ir["wall_reflection_abs"]
        atten_db_cm = ir["stokes_viscous_attenuation_db_per_m"] / 100.0
        predictions["tof_us"] = {
            "status": "PREDICTED",
            "predicted_value": tof_us,
            "tolerance": max(0.25, 0.015 * tof_us),
            "uncertainty": max(0.15, 0.01 * tof_us),
            "source_properties": ["sound_speed_m_s", "path_length_mm"],
            "confidence_status": "PHYSICS_SEEDED",
            "unreliable_reasons": ["Sensitive to liquid temperature (~0.2%/C) and transducer alignment"],
        }
        predictions["wall_reflection_abs"] = {
            "status": "PREDICTED",
            "predicted_value": r_abs,
            "tolerance": 0.035,
            "uncertainty": 0.02,
            "source_properties": ["density_kg_m3", "sound_speed_m_s", "nominal_wall_impedance_rayl"],
            "confidence_status": "PHYSICS_SEEDED",
            "unreliable_reasons": ["Coupling film thickness and wall roughness affect reflection amplitude"],
        }
        predictions["attenuation_db_cm"] = {
            "status": "PREDICTED",
            "predicted_value": atten_db_cm,
            "tolerance": max(0.08, 0.20 * atten_db_cm),
            "uncertainty": max(0.05, 0.12 * atten_db_cm),
            "source_properties": ["dynamic_viscosity_pa_s", "density_kg_m3", "sound_speed_m_s", "reference_frequency_hz"],
            "confidence_status": "PHYSICS_SEEDED",
            "unreliable_reasons": ["Classical Stokes estimate omits thermal/relaxation absorption"],
        }
        return {"hardware_target": target, "features": predictions}

    # Default backend: IPHONE_AUDIBLE_CONTACT
    # Honor LA-COUPLE-01 findings: bulk mass loading (air vs liquid) couples strongly to
    # structural wall modes, whereas fine liquid-vs-liquid viscous separation in 1-6 kHz is unestablished.
    predictions["relative_mass_loading_index"] = {
        "status": "PREDICTED",
        "predicted_value": ir["relative_mass_loading_index"],
        "tolerance": 0.18,
        "uncertainty": 0.12,
        "source_properties": ["density_kg_m3"],
        "confidence_status": "PHYSICS_SEEDED",
        "unreliable_reasons": ["Resolves empty vs liquid loading; closely matched liquid densities overlap"],
    }
    predictions["dominant_peak_hz"] = {
        "status": "DECLINED_UNESTABLISHED",
        "predicted_value": None,
        "tolerance": None,
        "uncertainty": None,
        "source_properties": ["density_kg_m3", "acoustic_impedance_rayl"],
        "confidence_status": "RESEARCH_ONLY",
        "unreliable_reasons": [
            "Container wall mode frequency requires empirical apparatus calibration (Module F)",
            "LA-COUPLE-01 showed Water vs Soybean Oil collapsed to 2503 vs 2504 Hz in audible band",
        ],
    }
    predictions["viscous_damping_separation"] = {
        "status": "DECLINED_UNESTABLISHED",
        "predicted_value": None,
        "tolerance": None,
        "uncertainty": None,
        "source_properties": ["dynamic_viscosity_pa_s"],
        "confidence_status": "RESEARCH_ONLY",
        "unreliable_reasons": [
            f"Classical Stokes attenuation at {ir['reference_frequency_hz']:.0f} Hz is negligible "
            f"({ir['stokes_viscous_attenuation_db_per_m']:.3e} dB/m)"
        ],
    }
    return {"hardware_target": target, "features": predictions}


def fit_empirical_correction(
    calibration_anchors: list[dict[str, Any]],
    physics_by_id: dict[str, dict[str, Any]],
    apparatus: dict[str, Any],
    feature_ids: list[str],
) -> dict[str, dict[str, float]]:
    """Module F: Learns bounded linear apparatus mapping strictly from designated calibration anchors.

    Each anchor dict must contain:
      - `physics_ref_id`: Layer 1 substance_id
      - `measured_features`: dict of observed feature centers (from frozen training placements only)
      - `tolerances`: optional dict of observed robust tolerances

    Models each target feature y as a bounded linear function of relative_mass_loading_index x:
      y_hat = intercept + slope * x
    """
    if len(calibration_anchors) < 2:
        raise ValueError("Empirical correction requires at least 2 designated calibration anchors")

    xs: list[float] = []
    for anchor in calibration_anchors:
        sid = anchor["physics_ref_id"]
        if sid not in physics_by_id:
            raise ValueError(f"Unknown physics_ref_id in calibration anchor: {sid}")
        ir = compute_intermediate_representation(physics_by_id[sid], apparatus)
        xs.append(ir["relative_mass_loading_index"])

    x_mean = sum(xs) / len(xs)
    x_var = sum((x - x_mean) ** 2 for x in xs)
    if x_var <= 1e-12:
        raise ValueError("Calibration anchors lack physical density spread to fit apparatus slope")

    coefficients: dict[str, dict[str, float]] = {}
    for fid in feature_ids:
        ys: list[float] = []
        tols: list[float] = []
        for anchor in calibration_anchors:
            if fid not in anchor["measured_features"]:
                raise ValueError(f"Calibration anchor '{anchor['physics_ref_id']}' missing feature '{fid}'")
            ys.append(float(anchor["measured_features"][fid]))
            if "tolerances" in anchor and fid in anchor["tolerances"]:
                tols.append(float(anchor["tolerances"][fid]))

        y_mean = sum(ys) / len(ys)
        slope = sum((x - x_mean) * (y - y_mean) for x, y in zip(xs, ys)) / x_var
        intercept = y_mean - slope * x_mean
        residuals = [abs(y - (intercept + slope * x)) for x, y in zip(xs, ys)]
        rmse = math.sqrt(sum(r * r for r in residuals) / len(residuals))
        base_tol = max(tols) if tols else max(1.0, rmse * 2.0)

        coefficients[fid] = {
            "intercept": intercept,
            "slope_per_mass_loading": slope,
            "anchor_rmse": rmse,
            "operating_tolerance": max(base_tol, rmse * 1.5, 1e-3),
        }
    return coefficients


def _build_recitation(substance: dict[str, Any]) -> str:
    name = substance["display_name"]
    formula = substance["formula"]
    if substance["formula_status"] == "PURE_COMPOUND":
        return (
            f"Closest research-library match under the recorded apparatus conditions: {name}. "
            f"Stored molecular formula: {formula}."
        )
    return (
        f"Closest research-library match under the recorded apparatus conditions: {name}. "
        f"Library description: {formula}."
    )


def compile_recognition_library(
    physics_library: dict[str, Any],
    apparatus: dict[str, Any],
    substance_ids: list[str] | None = None,
    calibration_anchors: list[dict[str, Any]] | None = None,
    calibrated_feature_ids: list[str] | None = None,
    accept_distance: float = 1.0,
    minimum_margin: float = 0.25,
) -> dict[str, Any]:
    """Module G: Compiles Layer 1 + Apparatus Profile (+ optional Module F anchors) into LA-LIB-1.0 JSON."""
    validate_physics_library(physics_library)
    physics_by_id = {s["substance_id"]: s for s in physics_library["substances"]}
    selected_ids = substance_ids or list(physics_by_id.keys())

    anchor_by_id = {a["physics_ref_id"]: a for a in (calibration_anchors or [])}
    correction_coeffs: dict[str, dict[str, float]] | None = None
    if calibration_anchors and calibrated_feature_ids:
        correction_coeffs = fit_empirical_correction(
            calibration_anchors=calibration_anchors,
            physics_by_id=physics_by_id,
            apparatus=apparatus,
            feature_ids=calibrated_feature_ids,
        )

    t_c = float(apparatus.get("environment", {}).get("room_temperature_c", 20.0))
    temp_range = [round(t_c - 3.0, 2), round(t_c + 3.0, 2)]

    entries: list[dict[str, Any]] = []
    for sid in selected_ids:
        if sid not in physics_by_id:
            raise ValueError(f"Unknown substance_id: {sid}")
        substance = physics_by_id[sid]
        ir = compute_intermediate_representation(substance, apparatus)
        translated = translate_to_app_features(substance, ir, apparatus)

        params: list[dict[str, Any]] = []
        if sid in anchor_by_id and calibrated_feature_ids:
            anchor = anchor_by_id[sid]
            for fid in calibrated_feature_ids:
                tol = float(anchor.get("tolerances", {}).get(fid, correction_coeffs[fid]["operating_tolerance"]))  # type: ignore[index]
                params.append(
                    {
                        "id": fid,
                        "center": round(float(anchor["measured_features"][fid]), 4),
                        "tolerance": round(max(tol, 1e-6), 4),
                        "weight": 1.0,
                    }
                )
            provenance = "EMPIRICALLY_TRAINED"
        elif correction_coeffs is not None and calibrated_feature_ids:
            x = ir["relative_mass_loading_index"]
            for fid in calibrated_feature_ids:
                c_mod = correction_coeffs[fid]
                pred = c_mod["intercept"] + c_mod["slope_per_mass_loading"] * x
                params.append(
                    {
                        "id": fid,
                        "center": round(pred, 4),
                        "tolerance": round(c_mod["operating_tolerance"], 4),
                        "weight": 1.0,
                    }
                )
            provenance = "CALIBRATED"
        else:
            for fid, fmeta in translated["features"].items():
                if fmeta["status"] == "PREDICTED" and fmeta["predicted_value"] is not None:
                    params.append(
                        {
                            "id": fid,
                            "center": round(float(fmeta["predicted_value"]), 6),
                            "tolerance": round(max(float(fmeta["tolerance"]), 1e-6), 6),
                            "weight": 1.0,
                        }
                    )
            provenance = "PHYSICS_SEEDED"

        entries.append(
            {
                "entry_id": sid,
                "display_name": substance["display_name"],
                "formula": substance["formula"],
                "formula_status": substance["formula_status"],
                "provenance": provenance,
                "physics_ref_id": sid,
                "temperature_c_range": temp_range,
                "recitation": _build_recitation(substance),
                "parameters": params,
            }
        )

    compiled = {
        "schema_version": "1.0",
        "library_version": f"LA-LIB-1.0-COMPILED-{apparatus.get('hardware_target', 'GENERIC')}",
        "hardware_target": apparatus.get("hardware_target", "IPHONE_AUDIBLE_CONTACT"),
        "apparatus_profile_id": apparatus.get("apparatus_profile_id", "UNSPECIFIED"),
        "decision": {
            "accept_distance": accept_distance,
            "minimum_margin": minimum_margin,
        },
        "entries": entries,
    }
    validate_library(compiled)
    return compiled
