#!/usr/bin/env python3
"""Liquid Analyzer Schema & Scientific / Semantic Gate Validation Harness.

Validates JSON records against:
  1. schemas/liquid-acoustic-feature-record-1.0.json  (LA-FEATURES/1.0)
  2. schemas/liquid-analyzer-validation-record-1.0.json (LA-VALIDATION-RECORD/1.0)
  3. schemas/blind-validation-record.schema.json (Strict Blind Validation Record, STRICT_V1)

Uses `jsonschema.Draft202012Validator` when installed, and falls back to an embedded
strict Draft 2020-12 validator (supporting $ref/$defs, allOf, if/then/else, type, const,
enum, required, additionalProperties, properties, items, prefixItems, minItems/maxItems,
uniqueItems, minLength/maxLength, minimum/maximum/exclusiveMinimum, pattern, and
uuid/date-time formats) so validation runs deterministically in offline environments.

Explicitly separates:
  - Structural Schema Pass (JSON Schema conformance)
  - Semantic Validation Pass (independent recalculation of all 17 derived quantities with
    EPSILON = 1e-6 strict rejection: absolute_difference, normalized_difference,
    within_tolerance, hard_failure, feature_match_score, matched_feature_count,
    usable_feature_count, feature_coverage, match_ratio, hard_feature_failures,
    critical_feature_failure, overall_match_score, candidate ranking, confidence_margin,
    threshold_checks, mutually exclusive decision chain, chronological freeze-before-reveal,
    and validation_result)
  - Scientific Identification Pass (validation_status == PASS and whole-study acceptance gates)

Usage:
  python scripts/validate_feature_schema.py --self-test
  python scripts/validate_feature_schema.py --feature-json path/to/features.json
  python scripts/validate_feature_schema.py --validation-json path/to/validation.json
  python scripts/validate_feature_schema.py --blind-json schemas/examples/WATER_BLIND_001.json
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
from typing import Any, Dict, List, Optional, Sequence, Tuple

try:
    import jsonschema  # type: ignore
    from jsonschema import Draft202012Validator, FormatChecker  # type: ignore

    HAS_JSONSCHEMA = True
except ImportError:
    HAS_JSONSCHEMA = False


REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
FEATURE_SCHEMA_PATH = REPO_ROOT / "schemas" / "liquid-acoustic-feature-record-1.0.json"
VALIDATION_SCHEMA_PATH = REPO_ROOT / "schemas" / "liquid-analyzer-validation-record-1.0.json"
BLIND_SCHEMA_PATH = REPO_ROOT / "schemas" / "blind-validation-record.schema.json"
WATER_BLIND_FIXTURE_PATH = REPO_ROOT / "schemas" / "examples" / "WATER_BLIND_001.json"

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

EPSILON = 1e-6
HARD_FAILURE_NORM_THRESHOLD = 2.0
NO_MATCH_RATIO_FLOOR = 0.65


def exceeds_epsilon(stored_value: float, recalculated_value: float, eps: float = EPSILON) -> bool:
    """Reject immediately when discrepancy > EPSILON (1e-6).

    Rounds discrepancy to 12 decimal places before comparing against EPSILON so that exact
    decimal 1e-6 boundaries (e.g. 0.957201 vs 0.957200) are handled identically across Python
    and Swift without IEEE-754 ~2.8e-17 ULP drift.
    """
    discrepancy = round(abs(float(stored_value) - float(recalculated_value)), 12)
    return discrepancy > eps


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

    if "const" in schema:
        if (type(instance) is bool) != (type(schema["const"]) is bool) or instance != schema["const"]:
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
        if "maxLength" in schema and len(instance) > schema["maxLength"]:
            errors.append(f"{path}: string length {len(instance)} > maxLength {schema['maxLength']}")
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
        if schema.get("uniqueItems"):
            seen = set()
            for idx, item in enumerate(instance):
                key = json.dumps(item, sort_keys=True, separators=(",", ":"))
                if key in seen:
                    errors.append(f"{path}[{idx}]: duplicate item violates uniqueItems")
                seen.add(key)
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

    if "if" in schema:
        cond_errs: List[str] = []
        _validate_node(instance, schema["if"], root_schema, path, cond_errs)
        if not cond_errs:
            if "then" in schema:
                _validate_node(instance, schema["then"], root_schema, path, errors)
        else:
            if "else" in schema:
                _validate_node(instance, schema["else"], root_schema, path, errors)

    if "allOf" in schema:
        for sub in schema["allOf"]:
            _validate_node(instance, sub, root_schema, path, errors)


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
# LA-FEATURES/1.0 & LA-VALIDATION-RECORD/1.0 Gate Rules
# ---------------------------------------------------------------------------
def compute_prediction_sha256(classifier_result: Dict[str, Any]) -> str:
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
                        errors.append("BLIND_ORDER_VIOLATION: revealed_at_utc precedes frozen_at_utc")
                except ValueError:
                    pass
    return errors


# ---------------------------------------------------------------------------
# Strict Blind Validation Decision Engine, 1e-6 Semantic Validator & Study Gates
# ---------------------------------------------------------------------------
STRICT_V1_THRESHOLDS: Dict[str, Any] = {
    "threshold_profile": "STRICT_V1",
    "minimum_usable_features": 6,
    "minimum_feature_coverage": 0.75,
    "minimum_match_ratio": 0.80,
    "minimum_possible_match_score": 0.75,
    "minimum_match_score": 0.85,
    "minimum_confidence_margin": 0.08,
    "maximum_hard_feature_failures": 1,
    "critical_feature_failure_allowed": False,
}


def evaluate_blind_decision(
    usable_feature_count: int,
    feature_coverage: float,
    match_ratio: float,
    best_match_score: float,
    confidence_margin: float,
    hard_feature_failures: int,
    critical_feature_failure: bool,
    thresholds: Dict[str, Any],
) -> Tuple[str, Dict[str, bool]]:
    """Deterministic, mutually exclusive fail-safe decision chain.

    Once INSUFFICIENT_DATA or NO_MATCH is selected, later checks cannot overwrite it.
    """
    min_usable = int(thresholds["minimum_usable_features"])
    min_cov = float(thresholds["minimum_feature_coverage"])
    min_match_ratio = float(thresholds["minimum_match_ratio"])
    min_possible_score = float(thresholds["minimum_possible_match_score"])
    min_match_score = float(thresholds["minimum_match_score"])
    min_margin = float(thresholds["minimum_confidence_margin"])
    max_hard_fail = int(thresholds["maximum_hard_feature_failures"])
    crit_allowed = bool(thresholds["critical_feature_failure_allowed"])

    crit_pass = True if crit_allowed else (not critical_feature_failure)
    checks = {
        "usable_features_pass": usable_feature_count >= min_usable,
        "feature_coverage_pass": feature_coverage >= min_cov - 1e-12,
        "match_ratio_pass": match_ratio >= min_match_ratio - 1e-12,
        "match_score_pass": best_match_score >= min_match_score - 1e-12,
        "confidence_margin_pass": confidence_margin >= min_margin - 1e-12,
        "hard_failure_limit_pass": hard_feature_failures <= max_hard_fail,
        "critical_feature_check_pass": crit_pass,
    }

    insufficient_data_condition = (
        usable_feature_count < min_usable or feature_coverage < min_cov - 1e-12
    )
    hard_rejection_condition = (
        best_match_score < min_possible_score - 1e-12 or match_ratio < NO_MATCH_RATIO_FLOOR - 1e-12
    )
    strict_match_conditions_pass = (
        best_match_score >= min_match_score - 1e-12
        and match_ratio >= min_match_ratio - 1e-12
        and hard_feature_failures <= max_hard_fail
        and crit_pass
    )

    if insufficient_data_condition:
        decision = "INSUFFICIENT_DATA"
    elif hard_rejection_condition:
        decision = "NO_MATCH"
    elif strict_match_conditions_pass and confidence_margin < min_margin - 1e-12:
        decision = "AMBIGUOUS"
    elif strict_match_conditions_pass and confidence_margin >= min_margin - 1e-12:
        decision = "MATCH"
    else:
        decision = "POSSIBLE_MATCH"

    return decision, checks


def derive_blind_validation_result(
    decision: str,
    best_candidate_sample_id: Optional[str],
    library_membership: str,
    true_sample_id: Optional[str],
) -> Dict[str, Any]:
    """Derive exact blind validation_result from frozen prediction and post-freeze ground truth."""
    if decision == "AMBIGUOUS":
        return {
            "prediction_correct": None,
            "validation_status": "INCONCLUSIVE_AMBIGUOUS",
            "counts_as_success": False,
            "counts_as_failure": False,
        }
    if decision == "INSUFFICIENT_DATA":
        return {
            "prediction_correct": None,
            "validation_status": "INCONCLUSIVE_INSUFFICIENT_DATA",
            "counts_as_success": False,
            "counts_as_failure": False,
        }
    if decision == "POSSIBLE_MATCH":
        return {
            "prediction_correct": None,
            "validation_status": "INCONCLUSIVE_POSSIBLE_MATCH",
            "counts_as_success": False,
            "counts_as_failure": False,
        }

    if library_membership == "OUT_OF_LIBRARY":
        if decision == "MATCH":
            return {
                "prediction_correct": False,
                "validation_status": "FAIL_FALSE_MATCH",
                "counts_as_success": False,
                "counts_as_failure": True,
            }
        return {
            "prediction_correct": True,
            "validation_status": "PASS",
            "counts_as_success": True,
            "counts_as_failure": False,
        }

    if decision == "NO_MATCH":
        return {
            "prediction_correct": False,
            "validation_status": "FAIL_MISSED_IDENTIFICATION",
            "counts_as_success": False,
            "counts_as_failure": True,
        }
    if best_candidate_sample_id == true_sample_id:
        return {
            "prediction_correct": True,
            "validation_status": "PASS",
            "counts_as_success": True,
            "counts_as_failure": False,
        }
    return {
        "prediction_correct": False,
        "validation_status": "FAIL_WRONG_IDENTIFICATION",
        "counts_as_success": False,
        "counts_as_failure": True,
    }


def validate_blind_record_semantics(record: Dict[str, Any]) -> Dict[str, Any]:
    """Independent semantic validator executed AFTER JSON Schema structural validation.

    Recalculates every derived quantity rather than trusting stored values, rejecting
    immediately whenever discrepancy > EPSILON (1e-6):
      - absolute_difference = abs(query_value - library_center)
      - normalized_difference = absolute_difference / applied_tolerance
      - within_tolerance = (normalized_difference <= 1.0)
      - hard_failure = (normalized_difference > 2.0)
      - feature_match_score = max(0.0, 1.0 - normalized_difference)
      - matched_feature_count, usable_feature_count, feature_coverage, match_ratio
      - hard_feature_failures, critical_feature_failure
      - overall_match_score = sum(feature_weight * feature_match_score) / sum(feature_weight)
      - candidate_rank ordering
      - confidence_margin = best_match_score - second_best_score
      - threshold_checks, mutually exclusive decision chain, chronological freeze order,
        and validation_result
    """
    errors: List[str] = []
    thresholds = record["thresholds"]
    candidates = record["candidate_results"]
    fp = record["frozen_prediction"]
    gt = record["ground_truth"]
    vr = record["validation_result"]

    # Collect usable feature IDs reported in unknown_sample.acquisitions
    usable_acq_feature_ids = set()
    for acq in record["unknown_sample"]["acquisitions"]:
        for mf in acq["features"]:
            if mf["quality_status"] == "USABLE":
                usable_acq_feature_ids.add(mf["feature_id"])

    recalc_candidates: List[Dict[str, Any]] = []
    seen_ids = set()

    for idx, cand in enumerate(candidates):
        cid = cand["candidate_sample_id"]
        if cid in seen_ids:
            errors.append(f"SEMANTIC: duplicate candidate_sample_id {cid!r}")
        seen_ids.add(cid)

        f_results = cand["feature_results"]
        recalc_usable = len(f_results)
        recalc_matched = 0
        recalc_hard_fail = 0
        recalc_crit_fail = False
        weighted_score_sum = 0.0
        weight_sum = 0.0
        seen_feature_ids = set()

        for f_idx, fr in enumerate(f_results):
            fid = fr["feature_id"]
            if fid in seen_feature_ids:
                errors.append(f"SEMANTIC: candidate[{idx}].feature_results[{f_idx}] duplicate feature_id {fid!r}")
            seen_feature_ids.add(fid)
            if usable_acq_feature_ids and fid not in usable_acq_feature_ids:
                errors.append(
                    f"SEMANTIC: candidate[{idx}].feature_results[{f_idx}] ({fid}) not present as USABLE in unknown_sample.acquisitions"
                )
            q_val = float(fr["query_value"])
            l_min = float(fr["library_min"])
            l_ctr = float(fr["library_center"])
            l_max = float(fr["library_max"])
            tol = float(fr["applied_tolerance"])
            w = float(fr["feature_weight"])
            if not all(abs(v) < float("inf") and v == v for v in (q_val, l_min, l_ctr, l_max, tol, w)):
                errors.append(f"SEMANTIC: candidate[{idx}].feature_results[{f_idx}] contains non-finite number")
                continue
            if l_min > l_ctr or l_ctr > l_max:
                errors.append(f"SEMANTIC: candidate[{idx}].feature_results[{f_idx}] violates library_min <= library_center <= library_max")
            if tol <= 0.0:
                errors.append(f"SEMANTIC: candidate[{idx}].feature_results[{f_idx}] applied_tolerance <= 0")
                continue
            if w <= 0.0:
                errors.append(f"SEMANTIC: candidate[{idx}].feature_results[{f_idx}] feature_weight <= 0")
                continue

            recalc_abs = abs(q_val - l_ctr)
            if exceeds_epsilon(fr["absolute_difference"], recalc_abs):
                errors.append(
                    f"SEMANTIC: {cid}.{fid} absolute_difference={fr['absolute_difference']} != {recalc_abs:.9f} (> {EPSILON})"
                )

            recalc_norm = recalc_abs / tol
            if exceeds_epsilon(fr["normalized_difference"], recalc_norm):
                errors.append(
                    f"SEMANTIC: {cid}.{fid} normalized_difference={fr['normalized_difference']} != {recalc_norm:.9f} (> {EPSILON})"
                )

            recalc_within = recalc_abs <= tol + 1e-12
            if fr["within_tolerance"] != recalc_within:
                errors.append(
                    f"SEMANTIC: {cid}.{fid} within_tolerance={fr['within_tolerance']} != recalculated {recalc_within}"
                )

            recalc_hard = recalc_norm > HARD_FAILURE_NORM_THRESHOLD + 1e-12
            if fr["hard_failure"] != recalc_hard:
                errors.append(
                    f"SEMANTIC: {cid}.{fid} hard_failure={fr['hard_failure']} != recalculated {recalc_hard}"
                )

            recalc_fscore = max(0.0, 1.0 - recalc_norm)
            if exceeds_epsilon(fr["feature_match_score"], recalc_fscore):
                errors.append(
                    f"SEMANTIC: {cid}.{fid} feature_match_score={fr['feature_match_score']} != {recalc_fscore:.9f} (> {EPSILON})"
                )

            if recalc_within:
                recalc_matched += 1
            if recalc_hard:
                recalc_hard_fail += 1
            if fr["critical_feature"] and (not recalc_within):
                recalc_crit_fail = True

            weighted_score_sum += w * recalc_fscore
            weight_sum += w

        tot_exp = int(cand["total_expected_features"])
        if cand["usable_feature_count"] != recalc_usable:
            errors.append(
                f"SEMANTIC: {cid} usable_feature_count={cand['usable_feature_count']} != recalculated {recalc_usable}"
            )
        if recalc_usable > tot_exp:
            errors.append(f"SEMANTIC: {cid} usable_feature_count ({recalc_usable}) > total_expected_features ({tot_exp})")

        recalc_cov = recalc_usable / float(tot_exp)
        if exceeds_epsilon(cand["feature_coverage"], recalc_cov):
            errors.append(
                f"SEMANTIC: {cid} feature_coverage={cand['feature_coverage']} != {recalc_cov:.9f} (> {EPSILON})"
            )

        if cand["matched_feature_count"] != recalc_matched:
            errors.append(
                f"SEMANTIC: {cid} matched_feature_count={cand['matched_feature_count']} != recalculated {recalc_matched}"
            )

        recalc_ratio = (recalc_matched / float(recalc_usable)) if recalc_usable > 0 else 0.0
        if exceeds_epsilon(cand["match_ratio"], recalc_ratio):
            errors.append(
                f"SEMANTIC: {cid} match_ratio={cand['match_ratio']} != {recalc_ratio:.9f} (> {EPSILON})"
            )

        if cand["hard_feature_failures"] != recalc_hard_fail:
            errors.append(
                f"SEMANTIC: {cid} hard_feature_failures={cand['hard_feature_failures']} != recalculated {recalc_hard_fail}"
            )

        if cand["critical_feature_failure"] != recalc_crit_fail:
            errors.append(
                f"SEMANTIC: {cid} critical_feature_failure={cand['critical_feature_failure']} != recalculated {recalc_crit_fail}"
            )

        recalc_overall = (weighted_score_sum / weight_sum) if weight_sum > 0.0 else 0.0
        if exceeds_epsilon(cand["overall_match_score"], recalc_overall):
            errors.append(
                f"SEMANTIC: {cid} overall_match_score={cand['overall_match_score']} != {recalc_overall:.9f} (> {EPSILON})"
            )

        recalc_candidates.append(
            {
                "candidate_sample_id": cid,
                "stored_rank": int(cand["candidate_rank"]),
                "usable_feature_count": recalc_usable,
                "feature_coverage": recalc_cov,
                "matched_feature_count": recalc_matched,
                "match_ratio": recalc_ratio,
                "hard_feature_failures": recalc_hard_fail,
                "critical_feature_failure": recalc_crit_fail,
                "overall_match_score": recalc_overall,
            }
        )

    # Recalculate candidate ranking with deterministic tie-breakers
    sorted_recalc = sorted(
        recalc_candidates,
        key=lambda c: (
            -round(c["overall_match_score"], 6),
            -round(c["match_ratio"], 6),
            c["hard_feature_failures"],
            c["candidate_sample_id"],
        ),
    )
    for expected_rank, rc in enumerate(sorted_recalc, start=1):
        if rc["stored_rank"] != expected_rank:
            errors.append(
                f"SEMANTIC: {rc['candidate_sample_id']} candidate_rank={rc['stored_rank']} != expected {expected_rank}"
            )

    top = sorted_recalc[0]
    runner_up = sorted_recalc[1] if len(sorted_recalc) > 1 else None
    recalc_best_score = top["overall_match_score"]
    recalc_second_score = runner_up["overall_match_score"] if runner_up else 0.0
    recalc_margin = max(0.0, recalc_best_score - recalc_second_score)

    if exceeds_epsilon(fp["best_match_score"], recalc_best_score):
        errors.append(
            f"SEMANTIC: frozen_prediction.best_match_score={fp['best_match_score']} != {recalc_best_score:.9f} (> {EPSILON})"
        )
    if exceeds_epsilon(fp["second_best_score"], recalc_second_score):
        errors.append(
            f"SEMANTIC: frozen_prediction.second_best_score={fp['second_best_score']} != {recalc_second_score:.9f} (> {EPSILON})"
        )
    if exceeds_epsilon(fp["confidence_margin"], recalc_margin):
        errors.append(
            f"SEMANTIC: frozen_prediction.confidence_margin={fp['confidence_margin']} != {recalc_margin:.9f} (> {EPSILON})"
        )
    if fp["usable_feature_count"] != top["usable_feature_count"]:
        errors.append("SEMANTIC: frozen_prediction.usable_feature_count != rank-1 recalculated value")
    if exceeds_epsilon(fp["feature_coverage"], top["feature_coverage"]):
        errors.append("SEMANTIC: frozen_prediction.feature_coverage != rank-1 recalculated value")
    if exceeds_epsilon(fp["match_ratio"], top["match_ratio"]):
        errors.append("SEMANTIC: frozen_prediction.match_ratio != rank-1 recalculated value")
    if fp["hard_feature_failures"] != top["hard_feature_failures"]:
        errors.append("SEMANTIC: frozen_prediction.hard_feature_failures != rank-1 recalculated value")
    if fp["critical_feature_failure"] != top["critical_feature_failure"]:
        errors.append("SEMANTIC: frozen_prediction.critical_feature_failure != rank-1 recalculated value")

    recalc_decision, recalc_checks = evaluate_blind_decision(
        usable_feature_count=top["usable_feature_count"],
        feature_coverage=top["feature_coverage"],
        match_ratio=top["match_ratio"],
        best_match_score=recalc_best_score,
        confidence_margin=recalc_margin,
        hard_feature_failures=top["hard_feature_failures"],
        critical_feature_failure=top["critical_feature_failure"],
        thresholds=thresholds,
    )
    if fp["decision"] != recalc_decision:
        errors.append(
            f"SEMANTIC: frozen_prediction.decision={fp['decision']!r} != recalculated {recalc_decision!r}"
        )
    if fp["threshold_checks"] != recalc_checks:
        errors.append(
            f"SEMANTIC: frozen_prediction.threshold_checks mismatch: got {fp['threshold_checks']}, expected {recalc_checks}"
        )
    if recalc_decision == "MATCH" and fp["best_candidate_sample_id"] != top["candidate_sample_id"]:
        errors.append(
            f"SEMANTIC: MATCH best_candidate_sample_id ({fp['best_candidate_sample_id']!r}) != rank-1 ({top['candidate_sample_id']!r})"
        )

    try:
        t_frozen = datetime.datetime.fromisoformat(record["prediction_frozen_at"].replace("Z", "+00:00"))
        t_revealed = datetime.datetime.fromisoformat(gt["revealed_at"].replace("Z", "+00:00"))
        if t_revealed < t_frozen:
            errors.append(
                f"SEMANTIC: ground_truth.revealed_at ({gt['revealed_at']}) precedes prediction_frozen_at ({record['prediction_frozen_at']})"
            )
    except ValueError as exc:
        errors.append(f"SEMANTIC: timestamp parse error: {exc}")

    expected_vr = derive_blind_validation_result(
        decision=recalc_decision,
        best_candidate_sample_id=fp["best_candidate_sample_id"],
        library_membership=gt["library_membership"],
        true_sample_id=gt["true_sample_id"],
    )
    if vr != expected_vr:
        errors.append(f"SEMANTIC: validation_result mismatch: got {vr}, expected {expected_vr}")

    return {
        "semantic_pass": len(errors) == 0,
        "errors": errors,
        "recalculated_candidates": {c["candidate_sample_id"]: c for c in sorted_recalc},
        "recalculated_best_score": recalc_best_score,
        "recalculated_second_score": recalc_second_score,
        "recalculated_confidence_margin": recalc_margin,
        "recalculated_decision": recalc_decision,
        "recalculated_validation_result": expected_vr,
        "scientific_identification_pass": (len(errors) == 0 and expected_vr["validation_status"] == "PASS"),
    }


def evaluate_whole_study_acceptance(
    records: Sequence[Dict[str, Any]],
    expected_library_samples: Sequence[str],
    training_acquisition_ids: Optional[Sequence[str]] = None,
) -> Dict[str, Any]:
    """Evaluate all 8 Section 4 whole-study acceptance gates across a blind-validation set."""
    if not records:
        return {"study_pass": False, "failed_gates": ["EMPTY_STUDY_RECORDS"]}

    train_id_set = set(training_acquisition_ids or [])
    in_lib_records = [r for r in records if r["ground_truth"]["library_membership"] == "IN_LIBRARY"]
    ool_records = [r for r in records if r["ground_truth"]["library_membership"] == "OUT_OF_LIBRARY"]

    n_total = len(records)
    n_in = len(in_lib_records)
    n_ool = len(ool_records)

    correct_in = sum(1 for r in in_lib_records if r["validation_result"]["validation_status"] == "PASS")
    wrong_in = sum(
        1 for r in in_lib_records if r["validation_result"]["validation_status"] == "FAIL_WRONG_IDENTIFICATION"
    )
    false_match_ool = sum(
        1 for r in ool_records if r["validation_result"]["validation_status"] == "FAIL_FALSE_MATCH"
    )
    inconclusive = sum(
        1
        for r in records
        if r["validation_result"]["validation_status"]
        in {"INCONCLUSIVE_AMBIGUOUS", "INCONCLUSIVE_INSUFFICIENT_DATA", "INCONCLUSIVE_POSSIBLE_MATCH"}
    )

    correct_rate = (correct_in / float(n_in)) if n_in > 0 else 0.0
    wrong_rate = (wrong_in / float(n_in)) if n_in > 0 else 0.0
    ool_false_match_rate = (false_match_ool / float(n_ool)) if n_ool > 0 else 0.0
    inconclusive_rate = inconclusive / float(n_total)

    present_in_lib = {
        r["ground_truth"]["true_sample_id"]
        for r in in_lib_records
        if r["ground_truth"]["true_sample_id"] is not None
    }
    missing_library_liquids = sorted(set(expected_library_samples) - present_in_lib)

    leaked_acqs: List[str] = []
    if train_id_set:
        for r in records:
            for acq in r["unknown_sample"]["acquisitions"]:
                if acq["acquisition_id"] in train_id_set:
                    leaked_acqs.append(acq["acquisition_id"])

    threshold_fingerprints = {
        json.dumps(r["thresholds"], sort_keys=True, separators=(",", ":")) for r in records
    }
    thresholds_unchanged = len(threshold_fingerprints) == 1

    all_frozen_before_reveal = True
    for r in records:
        t_f = datetime.datetime.fromisoformat(r["prediction_frozen_at"].replace("Z", "+00:00"))
        t_r = datetime.datetime.fromisoformat(r["ground_truth"]["revealed_at"].replace("Z", "+00:00"))
        if t_r < t_f or not r["ground_truth"].get("revealed_after_prediction_freeze", False):
            all_frozen_before_reveal = False
            break

    gates = {
        "correct_identification_rate_ge_0.90": correct_rate >= 0.90 - 1e-12,
        "wrong_identification_rate_le_0.05": wrong_rate <= 0.05 + 1e-12,
        "out_of_library_false_match_rate_le_0.05": ool_false_match_rate <= 0.05 + 1e-12,
        "inconclusive_rate_le_0.15": inconclusive_rate <= 0.15 + 1e-12,
        "every_library_liquid_present": len(missing_library_liquids) == 0,
        "zero_train_test_acquisition_leakage": len(leaked_acqs) == 0,
        "thresholds_unchanged_across_study": thresholds_unchanged,
        "every_prediction_frozen_before_reveal": all_frozen_before_reveal,
    }
    failed_gates = [k for k, ok in gates.items() if not ok]

    return {
        "study_pass": len(failed_gates) == 0,
        "metrics": {
            "total_records": n_total,
            "in_library_records": n_in,
            "out_of_library_records": n_ool,
            "correct_identification_rate": round(correct_rate, 4),
            "wrong_identification_rate": round(wrong_rate, 4),
            "out_of_library_false_match_rate": round(ool_false_match_rate, 4),
            "inconclusive_rate": round(inconclusive_rate, 4),
            "missing_library_liquids": missing_library_liquids,
            "leaked_acquisition_ids": leaked_acqs,
        },
        "gates": gates,
        "failed_gates": failed_gates,
    }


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
                "temporalDecayDbPerSec": {"name": "temporalDecayDbPerSec", "value": -41.2, "unit": "dB/s", "status": "DIRECTLY_MEASURED", "validity": "VALID", "fitRSquared": 0.94},
                "tailEnergyRatio": {"name": "tailEnergyRatio", "value": 0.184, "unit": "ratio", "status": "DIRECTLY_MEASURED", "validity": "VALID"},
                "spectralAttenuationSlopeDbPerKhz": {"name": "spectralAttenuationSlopeDbPerKhz", "value": -2.35, "unit": "dB/kHz", "status": "EXPERIMENTAL_PROXY", "validity": "VALID", "frequencyBandHz": [1000.0, 8000.0]},
                "lowMidEnergyRatioDb": {"name": "lowMidEnergyRatioDb", "value": -4.1, "unit": "dB", "status": "DIRECTLY_MEASURED", "validity": "VALID"},
                "highLowEnergyRatioDb": {"name": "highLowEnergyRatioDb", "value": -9.6, "unit": "dB", "status": "DIRECTLY_MEASURED", "validity": "VALID"},
                "intrinsicAttenuationDbPerM": {"name": "intrinsicAttenuationDbPerM", "value": None, "unit": "dB/m", "status": "UNAVAILABLE", "validity": "CALIBRATION_REQUIRED"},
            },
            "propagation": {
                "relativeDelayMs": {"name": "relativeDelayMs", "value": 0.412, "unit": "ms", "status": "DIRECTLY_MEASURED", "validity": "VALID"},
                "fractionalDelaySamples": {"name": "fractionalDelaySamples", "value": 0.18, "unit": "samples", "status": "DIRECTLY_MEASURED", "validity": "VALID"},
                "groupDelayMs": {"name": "groupDelayMs", "value": 0.435, "unit": "ms", "status": "EXPERIMENTAL_PROXY", "validity": "VALID"},
                "soundVelocityMPerSec": {"name": "soundVelocityMPerSec", "value": None, "unit": "m/s", "status": "UNAVAILABLE", "validity": "CALIBRATION_REQUIRED"},
            },
            "dispersion": {
                "groupDelaySlopeUsPerKhz": {"name": "groupDelaySlopeUsPerKhz", "value": 1.2, "unit": "us/kHz", "status": "EXPERIMENTAL_PROXY", "validity": "VALID"},
                "phaseSlopeRadPerKhz": {"name": "phaseSlopeRadPerKhz", "value": -0.84, "unit": "rad/kHz", "status": "EXPERIMENTAL_PROXY", "validity": "VALID"},
                "dispersionCoefficient": {"name": "dispersionCoefficient", "value": None, "unit": "m/(s*kHz)", "status": "UNAVAILABLE", "validity": "CALIBRATION_REQUIRED"},
                "frequencyDelayCurve": [{"frequencyHz": 2556.0, "relativeDelayUs": 14.1, "validity": "VALID"}],
            },
            "resonance": {
                "dominantDetectedPeakHz": {"name": "dominantDetectedPeakHz", "value": 2556.43, "unit": "Hz", "status": "DIRECTLY_MEASURED", "validity": "VALID", "uncertainty": 9.07, "uncertaintyUnit": "Hz"},
                "detectedPeaks": [{"peakID": "F1", "familyID": "FUNDAMENTAL", "frequencyHz": 2556.43, "qFactor": 34.2, "bandwidthHz": 74.7, "prominenceDb": 18.5, "amplitudeDb": -14.2, "decayDbPerSec": -41.2, "fitRSquared": 0.96, "validity": "VALID"}],
                "peakCount": 1,
            },
            "nonlinearity": {
                "secondHarmonicRatioDb": {"name": "secondHarmonicRatioDb", "value": -26.4, "unit": "dB", "status": "EXPERIMENTAL_PROXY", "validity": "VALID"},
                "thirdHarmonicRatioDb": {"name": "thirdHarmonicRatioDb", "value": -34.1, "unit": "dB", "status": "EXPERIMENTAL_PROXY", "validity": "VALID"},
                "totalHarmonicDistortion": {"name": "totalHarmonicDistortion", "value": 0.052, "unit": "ratio", "status": "EXPERIMENTAL_PROXY", "validity": "VALID"},
                "amplitudeDependenceSlope": {"name": "amplitudeDependenceSlope", "value": None, "unit": "Hz/dB", "status": "UNAVAILABLE", "validity": "NOT_MEASURED"},
                "nonlinearityBA": {"name": "nonlinearityBA", "value": None, "unit": "dimensionless", "status": "UNAVAILABLE", "validity": "CALIBRATION_REQUIRED"},
            },
            "impedanceAndReflection": {
                "normalizedEchoEnergy": {"name": "normalizedEchoEnergy", "value": 0.642, "unit": "ratio", "status": "DIRECTLY_MEASURED", "validity": "VALID"},
                "reflectionAmplitudeRatio": {"name": "reflectionAmplitudeRatio", "value": 0.415, "unit": "ratio", "status": "EXPERIMENTAL_PROXY", "validity": "VALID"},
                "reflectionLossDb": {"name": "reflectionLossDb", "value": -7.64, "unit": "dB", "status": "EXPERIMENTAL_PROXY", "validity": "VALID"},
                "acousticImpedanceRayl": {"name": "acousticImpedanceRayl", "value": None, "unit": "Pa*s/m", "status": "UNAVAILABLE", "validity": "CALIBRATION_REQUIRED"},
            },
            "surfaceAndInterface": {
                "interfaceResponseProxy": {"name": "interfaceResponseProxy", "value": None, "unit": "dB", "status": "UNAVAILABLE", "validity": "NOT_MEASURED"},
                "meniscusSensitivityProxy": {"name": "meniscusSensitivityProxy", "value": None, "unit": "Hz/mm", "status": "UNAVAILABLE", "validity": "NOT_MEASURED"},
                "surfaceWaveVelocityMPerSec": {"name": "surfaceWaveVelocityMPerSec", "value": None, "unit": "m/s", "status": "UNAVAILABLE", "validity": "NOT_MEASURED"},
                "capillaryWavelengthMm": {"name": "capillaryWavelengthMm", "value": None, "unit": "mm", "status": "UNAVAILABLE", "validity": "NOT_MEASURED"},
                "surfaceTensionNPerM": {"name": "surfaceTensionNPerM", "value": None, "unit": "N/m", "status": "UNAVAILABLE", "validity": "NOT_MEASURED"},
            },
            "spectralShape": {
                "spectralCentroidHz": {"name": "spectralCentroidHz", "value": 2814.5, "unit": "Hz", "status": "DIRECTLY_MEASURED", "validity": "VALID"},
                "spectralFlatness": {"name": "spectralFlatness", "value": 0.142, "unit": "ratio", "status": "DIRECTLY_MEASURED", "validity": "VALID"},
                "highFrequencyScatterDb": {"name": "highFrequencyScatterDb", "value": -18.2, "unit": "dB", "status": "DIRECTLY_MEASURED", "validity": "VALID"},
                "midToHighBandDb": {"name": "midToHighBandDb", "value": 6.4, "unit": "dB", "status": "DIRECTLY_MEASURED", "validity": "VALID"},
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
            }
        ],
        "processing": {
            "pipelineVersion": "la-mdmp1-v1.0",
            "referenceKernelID": "chirp_1k_10k_48k_f32",
            "configurationDigest": cfg_digest,
            "waveformSHA256": hashlib.sha256(b"sample_wav_bytes").hexdigest(),
            "featureRecordSHA256": None,
        },
    }


def _make_candidate_from_norms(
    sample_id: str,
    rank: int,
    total_expected: int,
    norm_diffs: Sequence[float],
    critical_index: int = 0,
) -> Dict[str, Any]:
    """Construct an algebraically exact candidateResult from per-feature normalized differences."""
    tol = 10.0
    usable = len(norm_diffs)
    f_results: List[Dict[str, Any]] = []
    matched = 0
    hard_fails = 0
    crit_fail = False
    w_sum = 0.0
    ws_sum = 0.0
    for i, nd in enumerate(norm_diffs):
        center = 100.0 + i * 20.0
        abs_diff = round(nd * tol, 12)
        qval = round(center + abs_diff, 12)
        actual_abs = abs(qval - center)
        actual_norm = actual_abs / tol
        within = actual_norm <= 1.0 + 1e-12
        hard = actual_norm > HARD_FAILURE_NORM_THRESHOLD + 1e-12
        fscore = max(0.0, 1.0 - actual_norm)
        is_crit = (i == critical_index)
        if within:
            matched += 1
        if hard:
            hard_fails += 1
        if is_crit and not within:
            crit_fail = True
        w = 1.0
        w_sum += w
        ws_sum += w * fscore
        f_results.append(
            {
                "feature_id": f"feat_{i + 1}",
                "critical_feature": is_crit,
                "library_center": center,
                "library_min": center - tol,
                "library_max": center + tol,
                "query_value": qval,
                "unit": "Hz",
                "absolute_difference": round(actual_abs, 9),
                "normalized_difference": round(actual_norm, 9),
                "applied_tolerance": tol,
                "within_tolerance": within,
                "hard_failure": hard,
                "feature_match_score": round(fscore, 9),
                "feature_weight": w,
            }
        )
    overall = round(ws_sum / w_sum, 9) if w_sum > 0 else 0.0
    cov = round(usable / float(total_expected), 9)
    ratio = round(matched / float(usable), 9) if usable > 0 else 0.0
    return {
        "candidate_sample_id": sample_id,
        "candidate_rank": rank,
        "total_expected_features": total_expected,
        "usable_feature_count": usable,
        "feature_coverage": cov,
        "matched_feature_count": matched,
        "match_ratio": ratio,
        "hard_feature_failures": hard_fails,
        "critical_feature_failure": crit_fail,
        "overall_match_score": overall,
        "feature_results": f_results,
    }


def build_exact_blind_record(
    test_id: str,
    top_norms: Sequence[float],
    second_norms: Sequence[float],
    total_expected: int = 8,
    best_id: str = "WATER",
    second_id: str = "WHOLE_MILK",
    library_membership: str = "IN_LIBRARY",
    true_sample_id: Optional[str] = "WATER",
    thresholds: Optional[Dict[str, Any]] = None,
) -> Dict[str, Any]:
    thr = copy.deepcopy(thresholds or STRICT_V1_THRESHOLDS)
    c1 = _make_candidate_from_norms(best_id, 1, total_expected, top_norms)
    c2 = _make_candidate_from_norms(second_id, 2, total_expected, second_norms)
    cands = sorted([c1, c2], key=lambda c: (-c["overall_match_score"], c["candidate_sample_id"]))
    for r_idx, c in enumerate(cands, start=1):
        c["candidate_rank"] = r_idx

    top, second = cands[0], cands[1]
    margin = round(max(0.0, top["overall_match_score"] - second["overall_match_score"]), 9)
    decision, checks = evaluate_blind_decision(
        usable_feature_count=top["usable_feature_count"],
        feature_coverage=top["feature_coverage"],
        match_ratio=top["match_ratio"],
        best_match_score=top["overall_match_score"],
        confidence_margin=margin,
        hard_feature_failures=top["hard_feature_failures"],
        critical_feature_failure=top["critical_feature_failure"],
        thresholds=thr,
    )
    best_out: Optional[str] = top["candidate_sample_id"] if decision in {"MATCH", "POSSIBLE_MATCH", "AMBIGUOUS"} else None
    vr = derive_blind_validation_result(
        decision=decision,
        best_candidate_sample_id=best_out,
        library_membership=library_membership,
        true_sample_id=true_sample_id,
    )
    return {
        "validation_test_id": test_id,
        "protocol_version": "1.0.0",
        "library_version": "LSL-2.0-MDMP1",
        "classifier_version": "la-mdmp1-v1.0",
        "blind_test": True,
        "thresholds": thr,
        "unknown_sample": {
            "test_sample_code": f"SAMPLE_{test_id}",
            "expected_library_membership": "HIDDEN",
            "acquisitions": [
                {
                    "acquisition_id": f"{test_id}_ACQ_01",
                    "run_number": 1,
                    "placement_id": "P5",
                    "setup_type": "direct_contact",
                    "temperature_f": 70.2,
                    "features": [
                        {
                            "feature_id": fr["feature_id"],
                            "feature_value": fr["query_value"],
                            "unit": fr["unit"],
                            "quality_status": "USABLE",
                        }
                        for fr in top["feature_results"]
                    ],
                }
            ],
        },
        "candidate_results": cands,
        "frozen_prediction": {
            "decision": decision,
            "best_candidate_sample_id": best_out,
            "second_best_candidate_sample_id": second["candidate_sample_id"],
            "best_match_score": top["overall_match_score"],
            "second_best_score": second["overall_match_score"],
            "confidence_margin": margin,
            "usable_feature_count": top["usable_feature_count"],
            "feature_coverage": top["feature_coverage"],
            "match_ratio": top["match_ratio"],
            "hard_feature_failures": top["hard_feature_failures"],
            "critical_feature_failure": top["critical_feature_failure"],
            "threshold_checks": checks,
        },
        "prediction_frozen_at": "2026-12-08T07:15:00.000Z",
        "ground_truth": {
            "revealed_after_prediction_freeze": True,
            "library_membership": library_membership,
            "true_sample_id": true_sample_id,
            "revealed_at": "2026-12-08T08:00:00.000Z",
        },
        "validation_result": vr,
    }


def run_self_test(
    feature_schema: Dict[str, Any],
    blind_schema: Dict[str, Any],
) -> int:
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

    # --- 1. LA-FEATURES/1.0 tests ---
    valid_feat = build_valid_feature_record()
    s_errs, engine = validate_against_schema(valid_feat, feature_schema)
    g_errs = validate_feature_gate_rules(valid_feat)
    print(f"Validator engine: {engine}")
    check("LA-FEATURES/1.0 positive record passes schema + gate rules", not s_errs and not g_errs, f"schema={s_errs} gate={g_errs}")

    bad_vel = copy.deepcopy(valid_feat)
    bad_vel["featureDomains"]["propagation"]["soundVelocityMPerSec"]["status"] = "DIRECTLY_MEASURED"
    bad_vel["featureDomains"]["propagation"]["soundVelocityMPerSec"]["value"] = 1482.0
    check("LA-FEATURES/1.0 gate rejects soundVelocityMPerSec as DIRECTLY_MEASURED", len(validate_feature_gate_rules(bad_vel)) > 0)

    # --- 2. Corrected WATER_BLIND_001.json Fixture Verification ---
    water_fixture = json.loads(WATER_BLIND_FIXTURE_PATH.read_text(encoding="utf-8"))
    se_fix, _ = validate_against_schema(water_fixture, blind_schema)
    sem_fix = validate_blind_record_semantics(water_fixture)
    rc_w = sem_fix["recalculated_candidates"]["SAMPLE_WATER_TAP"]
    rc_o = sem_fix["recalculated_candidates"]["SAMPLE_OIL_VEG"]
    check(
        "WATER_BLIND_001.json passes JSON Schema + Python semantic validation",
        not se_fix and sem_fix["semantic_pass"] and sem_fix["scientific_identification_pass"],
        f"schema={se_fix} sem={sem_fix['errors']}",
    )
    check(
        "WATER_BLIND_001.json exact recalculated outputs (water=0.957200, oil=0.105000, oil_hard=3, margin=0.852200, MATCH)",
        (not exceeds_epsilon(rc_w["overall_match_score"], 0.957200))
        and (not exceeds_epsilon(rc_o["overall_match_score"], 0.105000))
        and rc_o["hard_feature_failures"] == 3
        and (not exceeds_epsilon(sem_fix["recalculated_confidence_margin"], 0.852200))
        and sem_fix["recalculated_decision"] == "MATCH",
        f"water={rc_w['overall_match_score']} oil={rc_o['overall_match_score']} hard={rc_o['hard_feature_failures']} margin={sem_fix['recalculated_confidence_margin']} dec={sem_fix['recalculated_decision']}",
    )

    # --- 3. Metadata round-trip preservation test ---
    reencoded = json.loads(json.dumps(water_fixture))
    acq0 = reencoded["unknown_sample"]["acquisitions"][0]
    check(
        "WATER_BLIND_001.json placement & environmental metadata survive round-trip without loss",
        acq0["acquisition_id"] == "ACQ_20261208_001"
        and acq0["run_number"] == 1
        and acq0["placement_id"] == "P1"
        and acq0["setup_type"] == "direct_contact"
        and acq0["temperature_f"] == 70.5
        and len(acq0["features"]) == 6,
        str(acq0),
    )

    # --- 4. Verification Matrix TC-SEM-01..TC-SEM-08 + Full Derived-Field Mutations ---
    mutations: List[Tuple[str, Any]] = [
        ("TC-SEM-02: alter overall_match_score 0.9572 -> 0.9425", lambda d: d["candidate_results"][0].__setitem__("overall_match_score", 0.9425)),
        ("TC-SEM-03: set applied_tolerance to 0.0", lambda d: d["candidate_results"][0]["feature_results"][0].__setitem__("applied_tolerance", 0.0)),
        ("TC-SEM-04: mutate oil hard_feature_failures 3 -> 2", lambda d: d["candidate_results"][1].__setitem__("hard_feature_failures", 2)),
        ("TC-SEM-05: invert candidate ranks (1 <-> 2)", lambda d: (d["candidate_results"][0].__setitem__("candidate_rank", 2), d["candidate_results"][1].__setitem__("candidate_rank", 1))),
        ("TC-SEM-07: modify confidence_margin by +0.0001 (> 1e-6)", lambda d: d["frozen_prediction"].__setitem__("confidence_margin", 0.8523)),
        ("absolute_difference (+2e-6)", lambda d: d["candidate_results"][0]["feature_results"][0].__setitem__("absolute_difference", 0.6 + 2e-6)),
        ("normalized_difference (+2e-6)", lambda d: d["candidate_results"][0]["feature_results"][0].__setitem__("normalized_difference", 0.024 + 2e-6)),
        ("feature_match_score (+2e-6)", lambda d: d["candidate_results"][0]["feature_results"][0].__setitem__("feature_match_score", 0.976 + 2e-6)),
        ("overall_match_score (+1.1e-6)", lambda d: d["candidate_results"][0].__setitem__("overall_match_score", 0.9572 + 1.1e-6)),
        ("confidence_margin (+1.1e-6)", lambda d: d["frozen_prediction"].__setitem__("confidence_margin", 0.8522 + 1.1e-6)),
        ("feature_coverage (-2e-6)", lambda d: d["candidate_results"][0].__setitem__("feature_coverage", 1.0 - 2e-6)),
        ("match_ratio (-2e-6)", lambda d: d["candidate_results"][0].__setitem__("match_ratio", 1.0 - 2e-6)),
        ("within_tolerance flipped", lambda d: d["candidate_results"][0]["feature_results"][0].__setitem__("within_tolerance", False)),
        ("library_center outside [library_min, library_max]", lambda d: d["candidate_results"][0]["feature_results"][0].__setitem__("library_min", 2555.0)),
        ("revealed_at precedes prediction_frozen_at", lambda d: d["ground_truth"].__setitem__("revealed_at", "2026-12-08T07:10:00.000Z")),
    ]
    for label, mutate_fn in mutations:
        mut = copy.deepcopy(water_fixture)
        mutate_fn(mut)
        sem_m = validate_blind_record_semantics(mut)
        check(f"Mutation rejected immediately: {label}", not sem_m["semantic_pass"], "expected semantic rejection")

    # TC-SEM-06: decision="AMBIGUOUS" when score < 0.70 must be rejected (NO_MATCH precedence)
    bad_tc06 = build_exact_blind_record("LA-VAL-TCSEM06", top_norms=[0.40] * 8, second_norms=[0.42] * 8)
    bad_tc06["frozen_prediction"]["decision"] = "AMBIGUOUS"
    check("TC-SEM-06: decision=AMBIGUOUS when score < 0.70 rejected immediately", not validate_blind_record_semantics(bad_tc06)["semantic_pass"])

    # --- 5. TC-SEM-08 Boundary Tests (exact 1e-6 accepted; 1.000001e-6 rejected) ---
    b_exact = copy.deepcopy(water_fixture)
    b_exact["candidate_results"][0]["overall_match_score"] = 0.957201  # exact +1e-6
    b_exact["frozen_prediction"]["best_match_score"] = 0.957201
    b_exact["frozen_prediction"]["confidence_margin"] = 0.852201
    sem_b_ok = validate_blind_record_semantics(b_exact)
    check("TC-SEM-08 Boundary test: exact 1e-6 delta is ACCEPTED (discrepancy <= EPSILON)", sem_b_ok["semantic_pass"], str(sem_b_ok["errors"]))

    b_over = copy.deepcopy(water_fixture)
    b_over["candidate_results"][0]["overall_match_score"] = 0.957201000001  # 1.000001e-6 > EPSILON
    sem_b_bad = validate_blind_record_semantics(b_over)
    check("Boundary test: 1.000001e-6 delta is REJECTED (discrepancy > EPSILON)", not sem_b_bad["semantic_pass"], "expected rejection above 1e-6")

    # --- 6. Decision-Overwrite Regression Tests ---
    # Hard rejection (score 0.60 < 0.75) with tiny margin (0.02 < 0.08) MUST stay NO_MATCH (never AMBIGUOUS)
    rec_nomatch_tiny_margin = build_exact_blind_record(
        test_id="LA-VAL-OVERWRITE-NM",
        top_norms=[0.40] * 8,     # score = 0.60 (< 0.75 -> NO_MATCH)
        second_norms=[0.42] * 8,  # score = 0.58 (margin = 0.02 < 0.08)
    )
    se_nm, _ = validate_against_schema(rec_nomatch_tiny_margin, blind_schema)
    sem_nm = validate_blind_record_semantics(rec_nomatch_tiny_margin)
    check(
        "Decision-overwrite regression: hard rejection with margin=0.02 remains NO_MATCH (never AMBIGUOUS)",
        not se_nm and sem_nm["semantic_pass"] and sem_nm["recalculated_decision"] == "NO_MATCH",
        f"se={se_nm} sem={sem_nm}",
    )

    # Insufficient data (usable=5 < 6) with tiny margin (0.01 < 0.08) MUST stay INSUFFICIENT_DATA
    rec_insuf_tiny_margin = build_exact_blind_record(
        test_id="LA-VAL-OVERWRITE-ID",
        top_norms=[0.05] * 5,
        second_norms=[0.06] * 5,
        total_expected=8,
    )
    se_id, _ = validate_against_schema(rec_insuf_tiny_margin, blind_schema)
    sem_id = validate_blind_record_semantics(rec_insuf_tiny_margin)
    check(
        "Decision-overwrite regression: usable=5 with margin=0.01 remains INSUFFICIENT_DATA",
        not se_id and sem_id["semantic_pass"] and sem_id["recalculated_decision"] == "INSUFFICIENT_DATA",
        f"se={se_id} sem={sem_id}",
    )

    # --- 7. Remaining decision branches & OUT_OF_LIBRARY ---
    rec_amb = build_exact_blind_record("LA-VAL-AMB-01", top_norms=[0.08] * 8, second_norms=[0.12] * 8)  # 0.92 vs 0.88 -> margin 0.04
    check("Blind AMBIGUOUS -> INCONCLUSIVE_AMBIGUOUS passes schema + semantic", not validate_against_schema(rec_amb, blind_schema)[0] and validate_blind_record_semantics(rec_amb)["semantic_pass"] and rec_amb["validation_result"]["validation_status"] == "INCONCLUSIVE_AMBIGUOUS")

    rec_poss = build_exact_blind_record("LA-VAL-POSS-01", top_norms=[0.18] * 8, second_norms=[0.40] * 8)  # 0.82 -> POSSIBLE_MATCH
    check("Blind POSSIBLE_MATCH -> INCONCLUSIVE_POSSIBLE_MATCH passes schema + semantic", not validate_against_schema(rec_poss, blind_schema)[0] and validate_blind_record_semantics(rec_poss)["semantic_pass"] and rec_poss["frozen_prediction"]["decision"] == "POSSIBLE_MATCH")

    rec_ool_fail = build_exact_blind_record("LA-VAL-OOL-FAIL", top_norms=[0.08] * 8, second_norms=[0.30] * 8, library_membership="OUT_OF_LIBRARY", true_sample_id=None)
    check("Blind OUT_OF_LIBRARY MATCH -> FAIL_FALSE_MATCH passes schema + semantic", not validate_against_schema(rec_ool_fail, blind_schema)[0] and validate_blind_record_semantics(rec_ool_fail)["semantic_pass"] and rec_ool_fail["validation_result"]["validation_status"] == "FAIL_FALSE_MATCH")

    rec_ool_pass = build_exact_blind_record("LA-VAL-OOL-PASS", top_norms=[0.40] * 8, second_norms=[0.50] * 8, library_membership="OUT_OF_LIBRARY", true_sample_id=None)
    check("Blind OUT_OF_LIBRARY NO_MATCH -> PASS passes schema + semantic", not validate_against_schema(rec_ool_pass, blind_schema)[0] and validate_blind_record_semantics(rec_ool_pass)["semantic_pass"] and rec_ool_pass["validation_result"]["validation_status"] == "PASS")

    # --- 8. Whole-Study Acceptance Gate tests ---
    passing_study = [
        build_exact_blind_record(f"LA-VAL-W{i}", top_norms=[0.08] * 8, second_norms=[0.30] * 8, best_id="WATER", second_id="WHOLE_MILK", true_sample_id="WATER")
        for i in range(1, 11)
    ] + [
        build_exact_blind_record(f"LA-VAL-M{i}", top_norms=[0.08] * 8, second_norms=[0.30] * 8, best_id="WHOLE_MILK", second_id="WATER", true_sample_id="WHOLE_MILK")
        for i in range(1, 11)
    ] + [rec_ool_pass]
    study_ok = evaluate_whole_study_acceptance(passing_study, expected_library_samples=["WATER", "WHOLE_MILK"])
    check("Whole-study acceptance PASSES when all 8 Section 4 gates satisfied", study_ok["study_pass"], str(study_ok))

    failing_study = copy.deepcopy(passing_study)
    failing_study[0]["thresholds"]["minimum_match_score"] = 0.80
    study_bad = evaluate_whole_study_acceptance(failing_study, expected_library_samples=["WATER", "WHOLE_MILK"])
    check("Whole-study acceptance FAILS on mid-study threshold mutation", (not study_bad["study_pass"]) and "thresholds_unchanged_across_study" in study_bad["failed_gates"], str(study_bad))

    print(f"\nSelf-test summary: {passed} passed, {failed} failed.")
    return 0 if failed == 0 else 1


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate Liquid Analyzer Feature & Blind Validation JSONs.")
    parser.add_argument("--feature-json", type=pathlib.Path, action="append", default=[], help="Validate LA-FEATURES/1.0 JSON file(s)")
    parser.add_argument("--validation-json", type=pathlib.Path, action="append", default=[], help="Validate LA-VALIDATION-RECORD/1.0 JSON file(s)")
    parser.add_argument("--blind-json", type=pathlib.Path, action="append", default=[], help="Validate strict blind-validation-record.schema.json file(s) with semantic verification")
    parser.add_argument("--self-test", action="store_true", help="Run built-in positive & negative test vector suite")
    args = parser.parse_args()

    feature_schema = json.loads(FEATURE_SCHEMA_PATH.read_text(encoding="utf-8"))
    validation_schema = json.loads(VALIDATION_SCHEMA_PATH.read_text(encoding="utf-8"))
    blind_schema = json.loads(BLIND_SCHEMA_PATH.read_text(encoding="utf-8"))

    run_tests = args.self_test or (not args.feature_json and not args.validation_json and not args.blind_json)
    rc = 0

    if run_tests:
        rc |= run_self_test(feature_schema, blind_schema)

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

    for path in args.blind_json:
        data = json.loads(path.read_text(encoding="utf-8"))
        records = data if isinstance(data, list) else [data]
        for idx, rec in enumerate(records):
            s_errs, _ = validate_against_schema(rec, blind_schema)
            if s_errs:
                print(f"[STRUCTURAL FAIL] {path}[{idx}]:")
                for e in s_errs:
                    print(f"  - {e}")
                rc = 1
                continue
            sem = validate_blind_record_semantics(rec)
            if not sem["semantic_pass"]:
                print(f"[SEMANTIC FAIL] {path}[{idx}] (structural JSON valid, semantic check FAILED):")
                for e in sem["errors"]:
                    print(f"  - {e}")
                rc = 1
            else:
                v_status = sem["recalculated_validation_result"]["validation_status"]
                sci_label = "SCIENTIFIC PASS" if sem["scientific_identification_pass"] else f"SCIENTIFIC STATUS={v_status}"
                print(
                    f"[STRUCTURAL+SEMANTIC PASS | {sci_label}] {path}[{idx}] "
                    f"(best={sem['recalculated_best_score']:.6f}, second={sem['recalculated_second_score']:.6f}, "
                    f"margin={sem['recalculated_confidence_margin']:.6f}, decision={sem['recalculated_decision']})"
                )

    return rc


if __name__ == "__main__":
    sys.exit(main())
