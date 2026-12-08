#!/usr/bin/env python3
"""Liquid Analyzer Schema & Scientific Gate Validation Harness.

Validates JSON records against:
  1. schemas/liquid-acoustic-feature-record-1.0.json  (LA-FEATURES/1.0)
  2. schemas/liquid-analyzer-validation-record-1.0.json (LA-VALIDATION-RECORD/1.0)

Uses `jsonschema.Draft202012Validator` when available, and falls back to an embedded
strict Draft 2020-12 validator (supporting $ref/$defs, type, const, enum, required,
additionalProperties, properties, items, prefixItems, minItems/maxItems, minLength,
minimum/maximum/exclusiveMinimum, pattern, and uuid/date-time formats) so the harness
runs deterministically in offline environments without external dependencies.

Also enforces LA-MDMP-1 scientific gate rules beyond JSON Schema structure:
  - Calibrated/unsupported physical fields (soundVelocityMPerSec,
    intrinsicAttenuationDbPerM, dispersionCoefficient, nonlinearityBA,
    acousticImpedanceRayl, surfaceWaveVelocityMPerSec, capillaryWavelengthMm,
    surfaceTensionNPerM) can NEVER be marked DIRECTLY_MEASURED.
  - DERIVED_CALIBRATED fields MUST provide a non-empty calibrationID.
  - referenceProperties MUST carry status == REFERENCE_ONLY and non-empty sourceCitation.
  - LA-VALIDATION-RECORD/1.0 records MUST preserve individual acquisitions (with placement_id),
    carry a valid 64-hex prediction_sha256 matching the frozen classifier result, and must not
    silently collapse AMBIGUOUS / NO_MATCH / INSUFFICIENT_DATA decisions into FAIL.

Usage:
  python scripts/validate_feature_schema.py
  python scripts/validate_feature_schema.py --feature-json path/to/record.json
  python scripts/validate_feature_schema.py --validation-json path/to/validation.json
"""

from __future__ import annotations

import argparse
import copy
import datetime
import hashlib
import json
import pathlib
import re
import sys
import uuid
from typing import Any, Dict, List, Tuple

try:
    import jsonschema  # type: ignore
    from jsonschema import Draft202012Validator, FormatChecker  # type: ignore

    HAS_JSONSCHEMA = True
except ImportError:
    HAS_JSONSCHEMA = False


REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
FEATURE_SCHEMA_PATH = REPO_ROOT / "schemas" / "liquid-acoustic-feature-record-1.0.json"
VALIDATION_SCHEMA_PATH = REPO_ROOT / "schemas" / "liquid-analyzer-validation-record-1.0.json"

CALIBRATION_GATED_PATHS: List[Tuple[str, str]] = [
    ("attenuationAndDecay", "intrinsicAttenuationDbPerM"),
    ("propagation", "soundVelocityMPerSec"),
    ("dispersion", "dispersionCoefficient"),
    ("nonlinearity", "nonlinearityBA"),
    ("impedanceAndReflection", "acousticImpedanceRayl"),
    ("surfaceAndInterface", "surfaceWaveVelocityMPerSec"),
    ("surfaceAndInterface", "capillaryWavelengthMm"),
    ("surfaceAndInterface", "surfaceTensionNPerM"),
]

UUID_RE = re.compile(
    r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"
)
DATETIME_RE = re.compile(
    r"^\d{4}-\d{2}-\d{2}[Tt ]\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:[Zz]|[+-]\d{2}:\d{2})$"
)


# ---------------------------------------------------------------------------
# Built-in Strict Draft 2020-12 JSON Schema Validator (Zero-Dependency Fallback)
# ---------------------------------------------------------------------------
def _resolve_ref(root_schema: Dict[str, Any], ref: str) -> Dict[str, Any]:
    if not ref.startswith("#/"):
        raise ValueError(f"Unsupported external $ref: {ref}")
    node: Any = root_schema
    for part in ref[2:].split("/"):
        part = part.replace("~1", "/").replace("~0", "~")
        node = node[part]
    return node


def _check_type(value: Any, expected: Any) -> bool:
    types = expected if isinstance(expected, list) else [expected]
    for t in types:
        if t == "null" and value is None:
            return True
        if t == "boolean" and isinstance(value, bool):
            return True
        if t == "integer" and isinstance(value, int) and not isinstance(value, bool):
            return True
        if t == "number" and isinstance(value, (int, float)) and not isinstance(value, bool):
            return True
        if t == "string" and isinstance(value, str):
            return True
        if t == "array" and isinstance(value, list):
            return True
        if t == "object" and isinstance(value, dict):
            return True
    return False


def _validate_node(
    instance: Any,
    schema: Dict[str, Any],
    root_schema: Dict[str, Any],
    path: str,
    errors: List[str],
) -> None:
    if "$ref" in schema:
        target = _resolve_ref(root_schema, schema["$ref"])
        _validate_node(instance, target, root_schema, path, errors)
        return

    if "const" in schema and instance != schema["const"]:
        errors.append(f"{path}: expected const {schema['const']!r}, got {instance!r}")
        return

    if "type" in schema and not _check_type(instance, schema["type"]):
        errors.append(f"{path}: expected type {schema['type']!r}, got {type(instance).__name__}")
        return

    if "enum" in schema and instance not in schema["enum"]:
        errors.append(f"{path}: value {instance!r} not in enum {schema['enum']!r}")

    if isinstance(instance, str):
        if "minLength" in schema and len(instance) < schema["minLength"]:
            errors.append(f"{path}: string length {len(instance)} < minLength {schema['minLength']}")
        if "pattern" in schema and not re.search(schema["pattern"], instance):
            errors.append(f"{path}: string {instance!r} does not match pattern {schema['pattern']!r}")
        fmt = schema.get("format")
        if fmt == "uuid" and not UUID_RE.match(instance):
            errors.append(f"{path}: invalid uuid format {instance!r}")
        elif fmt == "date-time":
            if not DATETIME_RE.match(instance):
                errors.append(f"{path}: invalid date-time format {instance!r}")
            else:
                try:
                    datetime.datetime.fromisoformat(instance.replace("Z", "+00:00"))
                except ValueError:
                    errors.append(f"{path}: unparseable ISO-8601 date-time {instance!r}")

    if isinstance(instance, (int, float)) and not isinstance(instance, bool):
        if "minimum" in schema and instance < schema["minimum"]:
            errors.append(f"{path}: value {instance} < minimum {schema['minimum']}")
        if "exclusiveMinimum" in schema and instance <= schema["exclusiveMinimum"]:
            errors.append(f"{path}: value {instance} <= exclusiveMinimum {schema['exclusiveMinimum']}")
        if "maximum" in schema and instance > schema["maximum"]:
            errors.append(f"{path}: value {instance} > maximum {schema['maximum']}")

    if isinstance(instance, list):
        if "minItems" in schema and len(instance) < schema["minItems"]:
            errors.append(f"{path}: array length {len(instance)} < minItems {schema['minItems']}")
        if "maxItems" in schema and len(instance) > schema["maxItems"]:
            errors.append(f"{path}: array length {len(instance)} > maxItems {schema['maxItems']}")
        if "prefixItems" in schema:
            for idx, subschema in enumerate(schema["prefixItems"]):
                if idx < len(instance):
                    _validate_node(instance[idx], subschema, root_schema, f"{path}[{idx}]", errors)
        if "items" in schema and isinstance(schema["items"], dict):
            for idx, item in enumerate(instance):
                _validate_node(item, schema["items"], root_schema, f"{path}[{idx}]", errors)

    if isinstance(instance, dict):
        for req in schema.get("required", []):
            if req not in instance:
                errors.append(f"{path}: missing required property {req!r}")
        props = schema.get("properties", {})
        addl = schema.get("additionalProperties", True)
        for key, val in instance.items():
            if key in props:
                _validate_node(val, props[key], root_schema, f"{path}.{key}", errors)
            elif addl is False:
                errors.append(f"{path}: unexpected additional property {key!r}")


def validate_against_schema(instance: Dict[str, Any], schema: Dict[str, Any]) -> Tuple[List[str], str]:
    """Validate instance against Draft 2020-12 JSON Schema, returning (errors, engine_name)."""
    if HAS_JSONSCHEMA:
        validator = Draft202012Validator(schema, format_checker=FormatChecker())
        errs = [
            f"${'.' + '.'.join(str(p) for p in e.absolute_path) if e.absolute_path else ''}: {e.message}"
            for e in sorted(validator.iter_errors(instance), key=lambda x: list(x.absolute_path))
        ]
        return errs, f"jsonschema {jsonschema.__version__} (Draft202012Validator)"

    errs: List[str] = []
    _validate_node(instance, schema, schema, "$", errs)
    return errs, "builtin-strict-draft2020-12"


# ---------------------------------------------------------------------------
# Scientific Gate Rules (LA-MDMP-1 Section 9 + Blind Validation Record Rules)
# ---------------------------------------------------------------------------
def compute_prediction_sha256(classifier_result: Dict[str, Any]) -> str:
    """Canonical SHA-256 over the frozen prediction fields (excluding prediction_sha256 itself)."""
    payload = {
        "predicted_sample_id": classifier_result.get("predicted_sample_id"),
        "decision": classifier_result.get("decision"),
        "best_match_score": classifier_result.get("best_match_score"),
        "second_best_sample_id": classifier_result.get("second_best_sample_id"),
        "second_best_score": classifier_result.get("second_best_score"),
        "confidence_margin": classifier_result.get("confidence_margin"),
        "frozen_at_utc": classifier_result.get("frozen_at_utc"),
    }
    canonical = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(canonical).hexdigest()


def validate_feature_gate_rules(record: Dict[str, Any]) -> List[str]:
    errors: List[str] = []
    domains = record.get("featureDomains", {})
    for domain_key, field_key in CALIBRATION_GATED_PATHS:
        domain = domains.get(domain_key, {})
        feat = domain.get(field_key)
        if not isinstance(feat, dict):
            continue
        status = feat.get("status")
        if status == "DIRECTLY_MEASURED":
            errors.append(
                f"GATE_VIOLATION: {domain_key}.{field_key} cannot have status DIRECTLY_MEASURED"
            )
        if status == "DERIVED_CALIBRATED":
            cal_id = feat.get("calibrationID")
            if not isinstance(cal_id, str) or not cal_id.strip():
                errors.append(
                    f"GATE_VIOLATION: {domain_key}.{field_key} with DERIVED_CALIBRATED requires non-empty calibrationID"
                )

    for idx, ref in enumerate(record.get("referenceProperties") or []):
        if ref.get("status") != "REFERENCE_ONLY":
            errors.append(f"GATE_VIOLATION: referenceProperties[{idx}] must have status REFERENCE_ONLY")
        cit = ref.get("sourceCitation")
        if not isinstance(cit, str) or not cit.strip():
            errors.append(f"GATE_VIOLATION: referenceProperties[{idx}] missing non-empty sourceCitation")

    return errors


def validate_validation_record_rules(record: Dict[str, Any], allow_abstention_as_fail: bool = False) -> List[str]:
    errors: List[str] = []
    cr = record.get("classifier_result")
    if isinstance(cr, dict):
        expected_hash = compute_prediction_sha256(cr)
        actual_hash = cr.get("prediction_sha256", "")
        if actual_hash != expected_hash:
            errors.append(
                f"FREEZE_INTEGRITY_VIOLATION: prediction_sha256 mismatch (got {actual_hash}, expected {expected_hash})"
            )

        reveal = record.get("ground_truth_reveal")
        if isinstance(reveal, dict):
            decision = cr.get("decision")
            vstatus = reveal.get("validation_status")
            if (
                not allow_abstention_as_fail
                and decision in {"AMBIGUOUS", "NO_MATCH", "INSUFFICIENT_DATA"}
                and vstatus == "FAIL"
            ):
                errors.append(
                    f"VALIDATION_RULE_VIOLATION: decision={decision} must not be automatically converted into FAIL"
                )
            frozen_ts = cr.get("frozen_at_utc")
            revealed_ts = reveal.get("revealed_at_utc")
            if isinstance(frozen_ts, str) and isinstance(revealed_ts, str):
                try:
                    t_f = datetime.datetime.fromisoformat(frozen_ts.replace("Z", "+00:00"))
                    t_r = datetime.datetime.fromisoformat(revealed_ts.replace("Z", "+00:00"))
                    if t_r < t_f:
                        errors.append(
                            "BLIND_ORDER_VIOLATION: revealed_at_utc precedes frozen_at_utc"
                        )
                except ValueError:
                    pass
    return errors


# ---------------------------------------------------------------------------
# Sample Positive & Negative Test Vectors (Self-Test)
# ---------------------------------------------------------------------------
def build_valid_feature_record() -> Dict[str, Any]:
    cfg_digest = hashlib.sha256(b"LA-MDMP-1::v1.0::48kHz").hexdigest()
    return {
        "schemaVersion": "LA-FEATURES/1.0",
        "recordID": str(uuid.uuid4()),
        "sessionID": "LA-MDMP1-20261207",
        "placementID": "P1",
        "sweepID": "SCAN_0021_rep01",
        "classLabel": "WATER",
        "groundTruthStatus": "LABELED_CONTROL",
        "acquisition": {
            "timestamp": "2026-12-07T22:45:00Z",
            "deviceModel": "iPhone16,2",
            "appBuild": "0.9.0-b43",
            "sampleRateHz": 48000.0,
            "channelCount": 1,
            "containerID": "GLASS_BEAKER_250ML_A",
            "geometryID": "SIDE_COUPLED_MARKED_150ML",
            "temperatureC": 21.4,
            "fillVolumeMl": 150.0,
            "fillHeightMm": 52.0,
            "settlingTimeSec": 65.0,
            "sourceProductID": "DISTILLED_WATER_LOT_A",
            "bubbleCondition": "NONE_VISIBLE",
        },
        "quality": {
            "attemptedBursts": 20,
            "acceptedBursts": 18,
            "clippedSamples": 0,
            "activeSNRDb": 28.4,
            "alignmentCorrelation": 0.996,
            "phaseConcentration": 0.91,
            "acquisitionValidity": "VALID",
            "rejectionReasons": [],
        },
        "featureDomains": {
            "attenuationAndDecay": {
                "temporalDecayDbPerSec": {
                    "name": "temporalDecayDbPerSec",
                    "value": -41.2,
                    "unit": "dB/s",
                    "status": "DIRECTLY_MEASURED",
                    "validity": "VALID",
                    "fitRSquared": 0.94,
                    "method": "schroeder_backward_integration",
                },
                "tailEnergyRatio": {
                    "name": "tailEnergyRatio",
                    "value": 0.184,
                    "unit": "ratio",
                    "status": "DIRECTLY_MEASURED",
                    "validity": "VALID",
                },
                "spectralAttenuationSlopeDbPerKhz": {
                    "name": "spectralAttenuationSlopeDbPerKhz",
                    "value": -2.35,
                    "unit": "dB/kHz",
                    "status": "EXPERIMENTAL_PROXY",
                    "validity": "VALID",
                    "frequencyBandHz": [1000.0, 8000.0],
                },
                "lowMidEnergyRatioDb": {
                    "name": "lowMidEnergyRatioDb",
                    "value": -4.1,
                    "unit": "dB",
                    "status": "DIRECTLY_MEASURED",
                    "validity": "VALID",
                },
                "highLowEnergyRatioDb": {
                    "name": "highLowEnergyRatioDb",
                    "value": -9.6,
                    "unit": "dB",
                    "status": "DIRECTLY_MEASURED",
                    "validity": "VALID",
                },
                "intrinsicAttenuationDbPerM": {
                    "name": "intrinsicAttenuationDbPerM",
                    "value": None,
                    "unit": "dB/m",
                    "status": "UNAVAILABLE",
                    "validity": "CALIBRATION_REQUIRED",
                    "notes": "Requires calibrated acoustic path-length transfer function",
                },
            },
            "propagation": {
                "relativeDelayMs": {
                    "name": "relativeDelayMs",
                    "value": 0.412,
                    "unit": "ms",
                    "status": "DIRECTLY_MEASURED",
                    "validity": "VALID",
                },
                "fractionalDelaySamples": {
                    "name": "fractionalDelaySamples",
                    "value": 0.18,
                    "unit": "samples",
                    "status": "DIRECTLY_MEASURED",
                    "validity": "VALID",
                },
                "groupDelayMs": {
                    "name": "groupDelayMs",
                    "value": 0.435,
                    "unit": "ms",
                    "status": "EXPERIMENTAL_PROXY",
                    "validity": "VALID",
                },
                "soundVelocityMPerSec": {
                    "name": "soundVelocityMPerSec",
                    "value": None,
                    "unit": "m/s",
                    "status": "UNAVAILABLE",
                    "validity": "CALIBRATION_REQUIRED",
                },
            },
            "dispersion": {
                "groupDelaySlopeUsPerKhz": {
                    "name": "groupDelaySlopeUsPerKhz",
                    "value": 1.2,
                    "unit": "us/kHz",
                    "status": "EXPERIMENTAL_PROXY",
                    "validity": "VALID",
                },
                "phaseSlopeRadPerKhz": {
                    "name": "phaseSlopeRadPerKhz",
                    "value": -0.84,
                    "unit": "rad/kHz",
                    "status": "EXPERIMENTAL_PROXY",
                    "validity": "VALID",
                },
                "dispersionCoefficient": {
                    "name": "dispersionCoefficient",
                    "value": None,
                    "unit": "m/(s*kHz)",
                    "status": "UNAVAILABLE",
                    "validity": "CALIBRATION_REQUIRED",
                },
                "frequencyDelayCurve": [
                    {"frequencyHz": 1250.0, "relativeDelayUs": 12.4, "validity": "VALID"},
                    {"frequencyHz": 2556.0, "relativeDelayUs": 14.1, "validity": "VALID"},
                ],
            },
            "resonance": {
                "dominantDetectedPeakHz": {
                    "name": "dominantDetectedPeakHz",
                    "value": 2556.43,
                    "unit": "Hz",
                    "status": "DIRECTLY_MEASURED",
                    "validity": "VALID",
                    "uncertainty": 9.07,
                    "uncertaintyUnit": "Hz",
                },
                "detectedPeaks": [
                    {
                        "peakID": "F1",
                        "familyID": "FUNDAMENTAL_VESSEL_LIQUID",
                        "frequencyHz": 2556.43,
                        "qFactor": 34.2,
                        "bandwidthHz": 74.7,
                        "prominenceDb": 18.5,
                        "amplitudeDb": -14.2,
                        "decayDbPerSec": -41.2,
                        "fitRSquared": 0.96,
                        "validity": "VALID",
                    }
                ],
                "peakCount": 1,
            },
            "nonlinearity": {
                "secondHarmonicRatioDb": {
                    "name": "secondHarmonicRatioDb",
                    "value": -26.4,
                    "unit": "dB",
                    "status": "EXPERIMENTAL_PROXY",
                    "validity": "VALID",
                },
                "thirdHarmonicRatioDb": {
                    "name": "thirdHarmonicRatioDb",
                    "value": -34.1,
                    "unit": "dB",
                    "status": "EXPERIMENTAL_PROXY",
                    "validity": "VALID",
                },
                "totalHarmonicDistortion": {
                    "name": "totalHarmonicDistortion",
                    "value": 0.052,
                    "unit": "ratio",
                    "status": "EXPERIMENTAL_PROXY",
                    "validity": "VALID",
                },
                "amplitudeDependenceSlope": {
                    "name": "amplitudeDependenceSlope",
                    "value": None,
                    "unit": "Hz/dB",
                    "status": "UNAVAILABLE",
                    "validity": "NOT_MEASURED",
                },
                "nonlinearityBA": {
                    "name": "nonlinearityBA",
                    "value": None,
                    "unit": "dimensionless",
                    "status": "UNAVAILABLE",
                    "validity": "CALIBRATION_REQUIRED",
                },
            },
            "impedanceAndReflection": {
                "normalizedEchoEnergy": {
                    "name": "normalizedEchoEnergy",
                    "value": 0.642,
                    "unit": "ratio",
                    "status": "DIRECTLY_MEASURED",
                    "validity": "VALID",
                },
                "reflectionAmplitudeRatio": {
                    "name": "reflectionAmplitudeRatio",
                    "value": 0.415,
                    "unit": "ratio",
                    "status": "EXPERIMENTAL_PROXY",
                    "validity": "VALID",
                },
                "reflectionLossDb": {
                    "name": "reflectionLossDb",
                    "value": -7.64,
                    "unit": "dB",
                    "status": "EXPERIMENTAL_PROXY",
                    "validity": "VALID",
                },
                "acousticImpedanceRayl": {
                    "name": "acousticImpedanceRayl",
                    "value": None,
                    "unit": "Pa*s/m",
                    "status": "UNAVAILABLE",
                    "validity": "CALIBRATION_REQUIRED",
                },
            },
            "surfaceAndInterface": {
                "interfaceResponseProxy": {
                    "name": "interfaceResponseProxy",
                    "value": None,
                    "unit": "dB",
                    "status": "UNAVAILABLE",
                    "validity": "NOT_MEASURED",
                },
                "meniscusSensitivityProxy": {
                    "name": "meniscusSensitivityProxy",
                    "value": None,
                    "unit": "Hz/mm",
                    "status": "UNAVAILABLE",
                    "validity": "NOT_MEASURED",
                },
                "surfaceWaveVelocityMPerSec": {
                    "name": "surfaceWaveVelocityMPerSec",
                    "value": None,
                    "unit": "m/s",
                    "status": "UNAVAILABLE",
                    "validity": "NOT_MEASURED",
                },
                "capillaryWavelengthMm": {
                    "name": "capillaryWavelengthMm",
                    "value": None,
                    "unit": "mm",
                    "status": "UNAVAILABLE",
                    "validity": "NOT_MEASURED",
                },
                "surfaceTensionNPerM": {
                    "name": "surfaceTensionNPerM",
                    "value": None,
                    "unit": "N/m",
                    "status": "UNAVAILABLE",
                    "validity": "NOT_MEASURED",
                },
            },
            "spectralShape": {
                "spectralCentroidHz": {
                    "name": "spectralCentroidHz",
                    "value": 2814.5,
                    "unit": "Hz",
                    "status": "DIRECTLY_MEASURED",
                    "validity": "VALID",
                },
                "spectralFlatness": {
                    "name": "spectralFlatness",
                    "value": 0.142,
                    "unit": "ratio",
                    "status": "DIRECTLY_MEASURED",
                    "validity": "VALID",
                },
                "highFrequencyScatterDb": {
                    "name": "highFrequencyScatterDb",
                    "value": -18.2,
                    "unit": "dB",
                    "status": "DIRECTLY_MEASURED",
                    "validity": "VALID",
                },
                "midToHighBandDb": {
                    "name": "midToHighBandDb",
                    "value": 6.4,
                    "unit": "dB",
                    "status": "DIRECTLY_MEASURED",
                    "validity": "VALID",
                },
                "spectralEnvelopeDb": [-22.1, -18.4, -14.2, -16.8, -21.0, -24.5],
                "subBandShapeDb": [-4.2, 2.8, 5.1, -1.9, -6.3],
            },
        },
        "referenceProperties": [
            {
                "propertyName": "speedOfSound",
                "value": 1482.34,
                "unit": "m/s",
                "temperatureC": 20.0,
                "pressureKPa": 101.325,
                "sourceCitation": "IAPWS-95 / NIST Chemistry WebBook (Wagner & Pruss 2002)",
                "status": "REFERENCE_ONLY",
            },
            {
                "propertyName": "acousticImpedance",
                "value": 1479678.0,
                "unit": "Rayl",
                "temperatureC": 20.0,
                "pressureKPa": 101.325,
                "sourceCitation": "IAPWS-95 / NIST Chemistry WebBook (rho * c at 20 C)",
                "status": "REFERENCE_ONLY",
            },
        ],
        "processing": {
            "pipelineVersion": "la-mdmp1-v1.0",
            "referenceKernelID": "chirp_1k_10k_48k_f32",
            "configurationDigest": cfg_digest,
            "waveformSHA256": hashlib.sha256(b"sample_wav_bytes").hexdigest(),
            "featureRecordSHA256": None,
        },
    }


def build_valid_validation_record(decision: str = "AMBIGUOUS", reveal: bool = True) -> Dict[str, Any]:
    cr: Dict[str, Any] = {
        "predicted_sample_id": None if decision in {"AMBIGUOUS", "NO_MATCH", "INSUFFICIENT_DATA"} else "WATER",
        "decision": decision,
        "best_match_score": 0.78 if decision != "NO_MATCH" else 0.31,
        "second_best_sample_id": "WHOLE_MILK",
        "second_best_score": 0.74 if decision == "AMBIGUOUS" else 0.42,
        "confidence_margin": 0.04 if decision == "AMBIGUOUS" else 0.36,
        "frozen_at_utc": "2026-12-07T23:00:00Z",
    }
    cr["prediction_sha256"] = compute_prediction_sha256(cr)

    gt = None
    if reveal:
        if decision == "AMBIGUOUS":
            gt = {
                "true_sample_id": "WATER",
                "prediction_correct": None,
                "validation_status": "AMBIGUOUS",
                "revealed_at_utc": "2026-12-07T23:05:00Z",
                "notes": "Margin 0.04 < preregistered threshold; preserved as AMBIGUOUS (not FAIL).",
            }
        else:
            gt = {
                "true_sample_id": "WATER",
                "prediction_correct": True,
                "validation_status": "PASS",
                "revealed_at_utc": "2026-12-07T23:05:00Z",
                "notes": "Frozen prediction matched blind ground truth.",
            }

    return {
        "schema_version": "LA-VALIDATION-RECORD/1.0",
        "test_identification": {
            "validation_test_id": "VAL-LA-MDMP1-P5-001",
            "protocol_version": "LA-MDMP-1/1.0",
            "library_version": "LSL-2.0-MDMP1-FOLD5",
            "blind_test": True,
        },
        "unknown_acquisition": {
            "test_sample_code": "BLIND_CODE_B15_P5",
            "acquisitions": [
                {
                    "acquisition_id": "SCAN_0281_rep01",
                    "training_group_id": None,
                    "run_number": 1,
                    "device_model": "iPhone16,2",
                    "placement_id": "P5",
                    "setup_type": "SIDE_COUPLED_GLASS_BEAKER_250ML",
                    "temperature_f": 70.5,
                    "reference_status": "blind",
                    "measured_features": [
                        {"feature_id": "dominantDetectedPeakHz", "feature_value": 2558.2, "unit": "Hz"},
                        {"feature_id": "temporalDecayDbPerSec", "feature_value": -40.8, "unit": "dB/s"},
                    ],
                },
                {
                    "acquisition_id": "SCAN_0282_rep02",
                    "training_group_id": None,
                    "run_number": 2,
                    "device_model": "iPhone16,2",
                    "placement_id": "P5",
                    "setup_type": "SIDE_COUPLED_GLASS_BEAKER_250ML",
                    "temperature_f": 70.5,
                    "reference_status": "blind",
                    "measured_features": [
                        {"feature_id": "dominantDetectedPeakHz", "feature_value": 2554.9, "unit": "Hz"},
                        {"feature_id": "temporalDecayDbPerSec", "feature_value": -41.5, "unit": "dB/s"},
                    ],
                },
            ],
        },
        "candidate_comparisons": [
            {
                "candidate_sample_id": "WATER",
                "sample_name": "Distilled Water",
                "chemical_formula": "H2O",
                "library_class": "Aqueous",
                "usable_feature_count": 2,
                "feature_comparisons": [
                    {
                        "feature_id": "dominantDetectedPeakHz",
                        "unit": "Hz",
                        "feature_min": 2530.0,
                        "feature_max": 2585.0,
                        "feature_center": 2556.4,
                        "feature_spread": 9.1,
                        "feature_weight": 1.0,
                        "query_value": 2556.55,
                        "difference": 0.15,
                        "normalized_difference": 0.016,
                        "tolerance_level": 2.0,
                        "within_tolerance": True,
                        "feature_match_score": 0.99,
                    },
                    {
                        "feature_id": "temporalDecayDbPerSec",
                        "unit": "dB/s",
                        "feature_min": -48.0,
                        "feature_max": -35.0,
                        "feature_center": -41.0,
                        "feature_spread": 2.4,
                        "feature_weight": 1.0,
                        "query_value": -41.15,
                        "difference": -0.15,
                        "normalized_difference": 0.0625,
                        "tolerance_level": 2.0,
                        "within_tolerance": True,
                        "feature_match_score": 0.96,
                    },
                ],
                "matched_feature_count": 2,
                "overall_match_score": 0.78,
                "candidate_rank": 1,
            },
            {
                "candidate_sample_id": "WHOLE_MILK",
                "sample_name": "Whole Milk (3.25% fat)",
                "chemical_formula": None,
                "library_class": "Colloidal Emulsion",
                "usable_feature_count": 2,
                "feature_comparisons": [
                    {
                        "feature_id": "dominantDetectedPeakHz",
                        "unit": "Hz",
                        "feature_center": 2575.0,
                        "query_value": 2556.55,
                        "difference": -18.45,
                        "normalized_difference": 1.15,
                        "tolerance_level": 2.0,
                        "within_tolerance": True,
                        "feature_match_score": 0.72,
                    },
                    {
                        "feature_id": "temporalDecayDbPerSec",
                        "unit": "dB/s",
                        "feature_center": -54.0,
                        "query_value": -41.15,
                        "difference": 12.85,
                        "normalized_difference": 2.45,
                        "tolerance_level": 2.0,
                        "within_tolerance": False,
                        "feature_match_score": 0.35,
                    },
                ],
                "matched_feature_count": 1,
                "overall_match_score": 0.74 if decision == "AMBIGUOUS" else 0.42,
                "candidate_rank": 2,
            },
        ],
        "classifier_result": cr,
        "ground_truth_reveal": gt,
    }


def run_self_test(feature_schema: Dict[str, Any], validation_schema: Dict[str, Any]) -> int:
    passed = 0
    failed = 0

    def check(label: str, cond: bool, detail: str = "") -> None:
        nonlocal passed, failed
        if cond:
            passed += 1
            print(f"  [PASS] {label}")
        else:
            failed += 1
            print(f"  [FAIL] {label}: {detail}")

    # Positive LA-FEATURES/1.0
    valid_feat = build_valid_feature_record()
    s_errs, engine = validate_against_schema(valid_feat, feature_schema)
    g_errs = validate_feature_gate_rules(valid_feat)
    print(f"Validator engine: {engine}")
    check("LA-FEATURES/1.0 positive record passes schema + gate rules", not s_errs and not g_errs, f"schema={s_errs} gate={g_errs}")

    # Negative F1: Invalid status enum
    bad_enum = copy.deepcopy(valid_feat)
    bad_enum["featureDomains"]["resonance"]["dominantDetectedPeakHz"]["status"] = "ESTIMATED_MAGIC"
    s_errs, _ = validate_against_schema(bad_enum, feature_schema)
    check("LA-FEATURES/1.0 rejects invalid measurementStatus enum", len(s_errs) > 0, "expected schema error")

    # Negative F2: Unexpected additional property
    bad_extra = copy.deepcopy(valid_feat)
    bad_extra["unauthorizedExtraField"] = 123
    s_errs, _ = validate_against_schema(bad_extra, feature_schema)
    check("LA-FEATURES/1.0 rejects unexpected additionalProperties", len(s_errs) > 0, "expected schema error")

    # Negative F3: Gate violation — soundVelocityMPerSec marked DIRECTLY_MEASURED
    bad_vel = copy.deepcopy(valid_feat)
    bad_vel["featureDomains"]["propagation"]["soundVelocityMPerSec"]["status"] = "DIRECTLY_MEASURED"
    bad_vel["featureDomains"]["propagation"]["soundVelocityMPerSec"]["value"] = 1482.0
    g_errs = validate_feature_gate_rules(bad_vel)
    check("LA-FEATURES/1.0 gate rejects soundVelocityMPerSec as DIRECTLY_MEASURED", len(g_errs) > 0, "expected gate violation")

    # Negative F4: DERIVED_CALIBRATED without calibrationID
    bad_cal = copy.deepcopy(valid_feat)
    bad_cal["featureDomains"]["impedanceAndReflection"]["acousticImpedanceRayl"]["status"] = "DERIVED_CALIBRATED"
    bad_cal["featureDomains"]["impedanceAndReflection"]["acousticImpedanceRayl"]["value"] = 1.48e6
    g_errs = validate_feature_gate_rules(bad_cal)
    check("LA-FEATURES/1.0 gate rejects DERIVED_CALIBRATED missing calibrationID", len(g_errs) > 0, "expected gate violation")

    # Negative F5: Empty sourceCitation on referenceProperties
    bad_ref = copy.deepcopy(valid_feat)
    bad_ref["referenceProperties"][0]["sourceCitation"] = ""
    s_errs, _ = validate_against_schema(bad_ref, feature_schema)
    g_errs = validate_feature_gate_rules(bad_ref)
    check("LA-FEATURES/1.0 rejects empty referenceProperties sourceCitation", len(s_errs) > 0 and len(g_errs) > 0, "expected schema + gate error")

    # Positive LA-VALIDATION-RECORD/1.0 (pre-reveal, AMBIGUOUS post-reveal, PASS post-reveal)
    v_pre = build_valid_validation_record(decision="MATCH", reveal=False)
    s_errs, _ = validate_against_schema(v_pre, validation_schema)
    r_errs = validate_validation_record_rules(v_pre)
    check("LA-VALIDATION-RECORD/1.0 pre-reveal frozen blind record passes", not s_errs and not r_errs, f"schema={s_errs} rules={r_errs}")

    v_amb = build_valid_validation_record(decision="AMBIGUOUS", reveal=True)
    s_errs, _ = validate_against_schema(v_amb, validation_schema)
    r_errs = validate_validation_record_rules(v_amb)
    check("LA-VALIDATION-RECORD/1.0 preserves AMBIGUOUS distinct from FAIL", not s_errs and not r_errs, f"schema={s_errs} rules={r_errs}")

    v_pass = build_valid_validation_record(decision="MATCH", reveal=True)
    s_errs, _ = validate_against_schema(v_pass, validation_schema)
    r_errs = validate_validation_record_rules(v_pass)
    check("LA-VALIDATION-RECORD/1.0 PASS post-freeze reveal passes", not s_errs and not r_errs, f"schema={s_errs} rules={r_errs}")

    # Negative V1: Missing placement_id
    bad_v1 = copy.deepcopy(v_pass)
    del bad_v1["unknown_acquisition"]["acquisitions"][0]["placement_id"]
    s_errs, _ = validate_against_schema(bad_v1, validation_schema)
    check("LA-VALIDATION-RECORD/1.0 rejects acquisition missing placement_id", len(s_errs) > 0, "expected schema error")

    # Negative V2: Tampered prediction_sha256
    bad_v2 = copy.deepcopy(v_pass)
    bad_v2["classifier_result"]["predicted_sample_id"] = "WHOLE_MILK"
    r_errs = validate_validation_record_rules(bad_v2)
    check("LA-VALIDATION-RECORD/1.0 detects post-freeze prediction tampering", len(r_errs) > 0, "expected freeze integrity error")

    # Negative V3: Collapsing AMBIGUOUS into FAIL
    bad_v3 = copy.deepcopy(v_amb)
    bad_v3["ground_truth_reveal"]["validation_status"] = "FAIL"
    r_errs = validate_validation_record_rules(bad_v3)
    check("LA-VALIDATION-RECORD/1.0 blocks collapsing AMBIGUOUS into FAIL", len(r_errs) > 0, "expected validation rule violation")

    # Negative V4: Revealed timestamp before frozen timestamp
    bad_v4 = copy.deepcopy(v_pass)
    bad_v4["ground_truth_reveal"]["revealed_at_utc"] = "2026-12-07T22:55:00Z"
    r_errs = validate_validation_record_rules(bad_v4)
    check("LA-VALIDATION-RECORD/1.0 rejects reveal preceding prediction freeze", len(r_errs) > 0, "expected blind order violation")

    print(f"\nSelf-test summary: {passed} passed, {failed} failed.")
    return 0 if failed == 0 else 1


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate Liquid Analyzer Feature & Validation Record JSONs.")
    parser.add_argument("--feature-json", type=pathlib.Path, action="append", default=[], help="Validate LA-FEATURES/1.0 JSON file(s)")
    parser.add_argument("--validation-json", type=pathlib.Path, action="append", default=[], help="Validate LA-VALIDATION-RECORD/1.0 JSON file(s)")
    parser.add_argument("--self-test", action="store_true", help="Run built-in positive & negative test vector suite")
    args = parser.parse_args()

    feature_schema = json.loads(FEATURE_SCHEMA_PATH.read_text(encoding="utf-8"))
    validation_schema = json.loads(VALIDATION_SCHEMA_PATH.read_text(encoding="utf-8"))

    run_tests = args.self_test or (not args.feature_json and not args.validation_json)
    rc = 0

    if run_tests:
        rc |= run_self_test(feature_schema, validation_schema)

    for path in args.feature_json:
        data = json.loads(path.read_text(encoding="utf-8"))
        records = data if isinstance(data, list) else [data]
        for idx, rec in enumerate(records):
            s_errs, _ = validate_against_schema(rec, feature_schema)
            g_errs = validate_feature_gate_rules(rec)
            all_errs = s_errs + g_errs
            if all_errs:
                print(f"[FAIL] {path}[{idx}]:")
                for e in all_errs:
                    print(f"  - {e}")
                rc = 1
            else:
                print(f"[PASS] {path}[{idx}] (LA-FEATURES/1.0)")

    for path in args.validation_json:
        data = json.loads(path.read_text(encoding="utf-8"))
        records = data if isinstance(data, list) else [data]
        for idx, rec in enumerate(records):
            s_errs, _ = validate_against_schema(rec, validation_schema)
            r_errs = validate_validation_record_rules(rec)
            all_errs = s_errs + r_errs
            if all_errs:
                print(f"[FAIL] {path}[{idx}]:")
                for e in all_errs:
                    print(f"  - {e}")
                rc = 1
            else:
                print(f"[PASS] {path}[{idx}] (LA-VALIDATION-RECORD/1.0)")

    return rc


if __name__ == "__main__":
    sys.exit(main())
