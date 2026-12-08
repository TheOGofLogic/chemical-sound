#!/usr/bin/env python3
"""Liquid Analyzer Schema & Scientific / Semantic Gate Validation Harness.

Validates JSON records against:
  1. schemas/liquid-acoustic-feature-record-1.0.json  (LA-FEATURES/1.0)
  2. schemas/liquid-analyzer-validation-record-1.0.json (LA-VALIDATION-RECORD/1.0)
  3. schemas/blind-validation-record.schema.json (Strict Blind Validation Record)

Uses `jsonschema.Draft202012Validator` when installed, and falls back to an embedded
strict Draft 2020-12 validator (supporting $ref/$defs, allOf, if/then/else, type, const,
enum, required, additionalProperties, properties, items, prefixItems, minItems/maxItems,
uniqueItems, minLength/maxLength, minimum/maximum/exclusiveMinimum, pattern, and
uuid/date-time formats) so validation runs deterministically in offline environments.

Explicitly separates:
  - Structural Schema Pass (JSON Schema conformance)
  - Semantic Validation Pass (independent recalculation of feature_coverage, match_ratio,
    confidence_margin, hard/critical feature flags, dynamic threshold_checks, decision
    hierarchy, chronological reveal >= freeze, and validation_result consistency)
  - Scientific Identification Pass (validation_status == PASS and whole-study acceptance gates)

Usage:
  python scripts/validate_feature_schema.py --self-test
  python scripts/validate_feature_schema.py --feature-json path/to/features.json
  python scripts/validate_feature_schema.py --validation-json path/to/validation.json
  python scripts/validate_feature_schema.py --blind-json path/to/blind_records.json
"""

from __future__ import annotations

import argparse
import copy
import datetime
import hashlib
import json
import math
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

NO_MATCH_RATIO_FLOOR = 0.65
FLOAT_TOL = 1e-5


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
        if type(instance) is bool and type(schema["const"]) is not bool:
            errors.append(f"{path}: expected const {schema['const']!r}, got {instance!r}")
            return
        if type(schema["const"]) is bool and type(instance) is not bool:
            errors.append(f"{path}: expected const {schema['const']!r}, got {instance!r}")
            return
        if instance != schema["const"]:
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

    # Draft 2020-12 conditional & composition keywords (allOf, if/then/else)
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
                        errors.append(
                            "BLIND_ORDER_VIOLATION: revealed_at_utc precedes frozen_at_utc"
                        )
                except ValueError:
                    pass
    return errors


# ---------------------------------------------------------------------------
# Strict Blind Validation Decision Engine, Semantic Validator & Whole-Study Gates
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
    """Exact Section 3 decision hierarchy + threshold_checks evaluated against dynamic thresholds."""
    min_usable = int(thresholds["minimum_usable_features"])
    min_cov = float(thresholds["minimum_feature_coverage"])
    min_match_ratio = float(thresholds["minimum_match_ratio"])
    min_possible_score = float(thresholds["minimum_possible_match_score"])
    min_match_score = float(thresholds["minimum_match_score"])
    min_margin = float(thresholds["minimum_confidence_margin"])
    max_hard_fail = int(thresholds["maximum_hard_feature_failures"])
    crit_allowed = bool(thresholds["critical_feature_failure_allowed"])

    checks = {
        "usable_features_pass": usable_feature_count >= min_usable,
        "feature_coverage_pass": feature_coverage >= min_cov - 1e-12,
        "match_ratio_pass": match_ratio >= min_match_ratio - 1e-12,
        "match_score_pass": best_match_score >= min_match_score - 1e-12,
        "confidence_margin_pass": confidence_margin >= min_margin - 1e-12,
        "hard_failure_limit_pass": hard_feature_failures <= max_hard_fail,
        "critical_feature_check_pass": True if crit_allowed else (not critical_feature_failure),
    }

    if usable_feature_count < min_usable or feature_coverage < min_cov - 1e-12:
        decision = "INSUFFICIENT_DATA"
    elif best_match_score < min_possible_score - 1e-12 or match_ratio < NO_MATCH_RATIO_FLOOR - 1e-12:
        decision = "NO_MATCH"
    elif (
        best_match_score >= min_match_score - 1e-12
        and match_ratio >= min_match_ratio - 1e-12
        and hard_feature_failures <= max_hard_fail
        and (crit_allowed or not critical_feature_failure)
        and confidence_margin < min_margin - 1e-12
    ):
        decision = "AMBIGUOUS"
    elif (
        best_match_score >= min_match_score - 1e-12
        and match_ratio >= min_match_ratio - 1e-12
        and hard_feature_failures <= max_hard_fail
        and (crit_allowed or not critical_feature_failure)
        and confidence_margin >= min_margin - 1e-12
    ):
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
        # decision == "NO_MATCH" on OUT_OF_LIBRARY is a correct rejection
        return {
            "prediction_correct": True,
            "validation_status": "PASS",
            "counts_as_success": True,
            "counts_as_failure": False,
        }

    # library_membership == "IN_LIBRARY"
    if decision == "NO_MATCH":
        return {
            "prediction_correct": False,
            "validation_status": "FAIL_MISSED_IDENTIFICATION",
            "counts_as_success": False,
            "counts_as_failure": True,
        }
    # decision == "MATCH"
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

    Recalculates every mathematical relationship, dynamic threshold check, decision hierarchy,
    chronological freeze ordering, and blind validation outcome. Explicitly distinguishes a
    structural JSON Schema pass from a semantic pass and a scientific identification pass.
    """
    errors: List[str] = []
    thresholds = record["thresholds"]
    candidates = record["candidate_results"]
    fp = record["frozen_prediction"]
    gt = record["ground_truth"]
    vr = record["validation_result"]

    # 1. Verify candidate-level arithmetic and ranking
    seen_ranks = set()
    seen_ids = set()
    for idx, cand in enumerate(candidates):
        cid = cand["candidate_sample_id"]
        if cid in seen_ids:
            errors.append(f"SEMANTIC: duplicate candidate_sample_id {cid!r}")
        seen_ids.add(cid)
        seen_ranks.add(cand["candidate_rank"])

        tot_exp = cand["total_expected_features"]
        usable = cand["usable_feature_count"]
        matched = cand["matched_feature_count"]
        if usable > tot_exp:
            errors.append(f"SEMANTIC: candidate[{idx}] usable_feature_count ({usable}) > total_expected_features ({tot_exp})")
        if matched > usable:
            errors.append(f"SEMANTIC: candidate[{idx}] matched_feature_count ({matched}) > usable_feature_count ({usable})")

        exp_cov = usable / float(tot_exp)
        if abs(cand["feature_coverage"] - exp_cov) > FLOAT_TOL:
            errors.append(
                f"SEMANTIC: candidate[{idx}] feature_coverage={cand['feature_coverage']} != {usable}/{tot_exp} ({exp_cov:.6f})"
            )

        exp_ratio = (matched / float(usable)) if usable > 0 else 0.0
        if abs(cand["match_ratio"] - exp_ratio) > FLOAT_TOL:
            errors.append(
                f"SEMANTIC: candidate[{idx}] match_ratio={cand['match_ratio']} != {matched}/{usable} ({exp_ratio:.6f})"
            )

        # Recalculate feature_results aggregates
        f_results = cand["feature_results"]
        recalc_matched = sum(1 for fr in f_results if fr["within_tolerance"])
        recalc_hard_fail = sum(1 for fr in f_results if fr["hard_failure"])
        recalc_crit_fail = any(fr["critical_feature"] and (not fr["within_tolerance"]) for fr in f_results)

        for f_idx, fr in enumerate(f_results):
            exp_abs = abs(fr["query_value"] - fr["library_center"])
            if abs(fr["absolute_difference"] - exp_abs) > 1e-4:
                errors.append(
                    f"SEMANTIC: candidate[{idx}].feature_results[{f_idx}] absolute_difference={fr['absolute_difference']} != |{fr['query_value']}-{fr['library_center']}| ({exp_abs:.6f})"
                )
            if fr["library_min"] > fr["library_max"]:
                errors.append(
                    f"SEMANTIC: candidate[{idx}].feature_results[{f_idx}] library_min > library_max"
                )

        if len(f_results) == usable and recalc_matched != matched:
            errors.append(
                f"SEMANTIC: candidate[{idx}] matched_feature_count={matched} != recalculated {recalc_matched}"
            )
        if recalc_hard_fail != cand["hard_feature_failures"]:
            errors.append(
                f"SEMANTIC: candidate[{idx}] hard_feature_failures={cand['hard_feature_failures']} != recalculated {recalc_hard_fail}"
            )
        if recalc_crit_fail != cand["critical_feature_failure"]:
            errors.append(
                f"SEMANTIC: candidate[{idx}] critical_feature_failure={cand['critical_feature_failure']} != recalculated {recalc_crit_fail}"
            )

    expected_ranks = set(range(1, len(candidates) + 1))
    if seen_ranks != expected_ranks:
        errors.append(f"SEMANTIC: candidate_rank values {sorted(seen_ranks)} must be contiguous 1..{len(candidates)}")

    # 2. Verify frozen_prediction against top candidates
    sorted_cands = sorted(candidates, key=lambda c: c["candidate_rank"])
    top = sorted_cands[0]
    runner_up = sorted_cands[1] if len(sorted_cands) > 1 else None

    for i in range(len(sorted_cands) - 1):
        if sorted_cands[i]["overall_match_score"] + 1e-9 < sorted_cands[i + 1]["overall_match_score"]:
            errors.append(
                f"SEMANTIC: candidate_rank ordering inconsistent with overall_match_score ({sorted_cands[i]['overall_match_score']} < {sorted_cands[i + 1]['overall_match_score']})"
            )

    if abs(fp["best_match_score"] - top["overall_match_score"]) > FLOAT_TOL:
        errors.append(
            f"SEMANTIC: frozen_prediction.best_match_score ({fp['best_match_score']}) != rank-1 score ({top['overall_match_score']})"
        )
    exp_second = runner_up["overall_match_score"] if runner_up else 0.0
    if abs(fp["second_best_score"] - exp_second) > FLOAT_TOL:
        errors.append(
            f"SEMANTIC: frozen_prediction.second_best_score ({fp['second_best_score']}) != rank-2 score ({exp_second})"
        )

    exp_margin = max(0.0, fp["best_match_score"] - fp["second_best_score"])
    if abs(fp["confidence_margin"] - exp_margin) > FLOAT_TOL:
        errors.append(
            f"SEMANTIC: frozen_prediction.confidence_margin ({fp['confidence_margin']}) != best - second ({exp_margin:.6f})"
        )

    if fp["usable_feature_count"] != top["usable_feature_count"]:
        errors.append("SEMANTIC: frozen_prediction.usable_feature_count != rank-1 usable_feature_count")
    if abs(fp["feature_coverage"] - top["feature_coverage"]) > FLOAT_TOL:
        errors.append("SEMANTIC: frozen_prediction.feature_coverage != rank-1 feature_coverage")
    if abs(fp["match_ratio"] - top["match_ratio"]) > FLOAT_TOL:
        errors.append("SEMANTIC: frozen_prediction.match_ratio != rank-1 match_ratio")
    if fp["hard_feature_failures"] != top["hard_feature_failures"]:
        errors.append("SEMANTIC: frozen_prediction.hard_feature_failures != rank-1 hard_feature_failures")
    if fp["critical_feature_failure"] != top["critical_feature_failure"]:
        errors.append("SEMANTIC: frozen_prediction.critical_feature_failure != rank-1 critical_feature_failure")

    # 3. Independently recalculate decision & threshold_checks from dynamic thresholds
    recalc_decision, recalc_checks = evaluate_blind_decision(
        usable_feature_count=fp["usable_feature_count"],
        feature_coverage=fp["feature_coverage"],
        match_ratio=fp["match_ratio"],
        best_match_score=fp["best_match_score"],
        confidence_margin=exp_margin,
        hard_feature_failures=fp["hard_feature_failures"],
        critical_feature_failure=fp["critical_feature_failure"],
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
            f"SEMANTIC: MATCH best_candidate_sample_id ({fp['best_candidate_sample_id']!r}) != rank-1 candidate ({top['candidate_sample_id']!r})"
        )

    # 4. Chronological freeze-before-reveal enforcement
    try:
        t_frozen = datetime.datetime.fromisoformat(record["prediction_frozen_at"].replace("Z", "+00:00"))
        t_revealed = datetime.datetime.fromisoformat(gt["revealed_at"].replace("Z", "+00:00"))
        if t_revealed < t_frozen:
            errors.append(
                f"SEMANTIC: ground_truth.revealed_at ({gt['revealed_at']}) precedes prediction_frozen_at ({record['prediction_frozen_at']})"
            )
    except ValueError as exc:
        errors.append(f"SEMANTIC: timestamp parse error: {exc}")

    # 5. Independently recalculate validation_result
    expected_vr = derive_blind_validation_result(
        decision=recalc_decision,
        best_candidate_sample_id=fp["best_candidate_sample_id"],
        library_membership=gt["library_membership"],
        true_sample_id=gt["true_sample_id"],
    )
    if vr != expected_vr:
        errors.append(
            f"SEMANTIC: validation_result mismatch: got {vr}, expected {expected_vr}"
        )

    return {
        "semantic_pass": len(errors) == 0,
        "errors": errors,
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

    # Check zero training-vs-test leakage
    leaked_acqs: List[str] = []
    if train_id_set:
        for r in records:
            for acq in r["unknown_sample"]["acquisitions"]:
                if acq["acquisition_id"] in train_id_set:
                    leaked_acqs.append(acq["acquisition_id"])

    # Check frozen uniform thresholds across the entire study
    threshold_fingerprints = {
        json.dumps(r["thresholds"], sort_keys=True, separators=(",", ":")) for r in records
    }
    thresholds_unchanged = len(threshold_fingerprints) == 1

    # Check every prediction chronologically frozen before reveal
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


def build_blind_record(
    test_id: str = "LA-VAL-MDMP1-001",
    best_id: str = "WATER",
    second_id: str = "WHOLE_MILK",
    best_score: float = 0.91,
    second_score: float = 0.72,
    total_expected: int = 8,
    usable_count: int = 8,
    matched_count: int = 7,
    hard_fail_count: int = 0,
    critical_fail: bool = False,
    library_membership: str = "IN_LIBRARY",
    true_sample_id: Optional[str] = "WATER",
    thresholds: Optional[Dict[str, Any]] = None,
) -> Dict[str, Any]:
    thr = copy.deepcopy(thresholds or STRICT_V1_THRESHOLDS)
    cov = round(usable_count / float(total_expected), 6)
    ratio = round((matched_count / float(usable_count)) if usable_count > 0 else 0.0, 6)
    margin = round(max(0.0, best_score - second_score), 6)

    decision, checks = evaluate_blind_decision(
        usable_feature_count=usable_count,
        feature_coverage=cov,
        match_ratio=ratio,
        best_match_score=best_score,
        confidence_margin=margin,
        hard_feature_failures=hard_fail_count,
        critical_feature_failure=critical_fail,
        thresholds=thr,
    )

    # Construct consistent feature_results of length max(1, usable_count)
    f_count = max(1, usable_count)
    feat_rows_top: List[Dict[str, Any]] = []
    for i in range(f_count):
        is_crit = (i == 0)
        if is_crit and critical_fail:
            within = False
        elif i < matched_count:
            within = True
        else:
            within = False
        # Mark trailing failed features as hard_failure up to hard_fail_count
        fail_idx = i - matched_count
        is_hard = (not within) and (0 <= fail_idx < hard_fail_count)
        center = 100.0 + i * 10.0
        qval = center + (0.5 if within else 4.0)
        feat_rows_top.append(
            {
                "feature_id": f"feat_{i + 1}",
                "critical_feature": is_crit,
                "library_center": center,
                "library_min": center - 2.0,
                "library_max": center + 2.0,
                "query_value": qval,
                "unit": "Hz",
                "absolute_difference": round(abs(qval - center), 6),
                "normalized_difference": 0.25 if within else 2.5,
                "applied_tolerance": 2.0,
                "within_tolerance": within,
                "hard_failure": is_hard,
                "feature_match_score": 0.95 if within else 0.25,
                "feature_weight": 1.0,
            }
        )

    # If critical_fail forced feature 0 to fail, ensure matched_count reflects exact count
    actual_matched = sum(1 for fr in feat_rows_top if fr["within_tolerance"])
    if usable_count > 0 and actual_matched != matched_count:
        # Adjust a non-critical feature so exact counts align cleanly
        for fr in feat_rows_top[1:]:
            if not fr["within_tolerance"] and not fr["hard_failure"]:
                fr["within_tolerance"] = True
                fr["query_value"] = fr["library_center"] + 0.5
                fr["absolute_difference"] = 0.5
                fr["normalized_difference"] = 0.25
                fr["feature_match_score"] = 0.95
                break
        actual_matched = sum(1 for fr in feat_rows_top if fr["within_tolerance"])
        matched_count = actual_matched
        ratio = round(matched_count / float(usable_count), 6)
        decision, checks = evaluate_blind_decision(
            usable_feature_count=usable_count,
            feature_coverage=cov,
            match_ratio=ratio,
            best_match_score=best_score,
            confidence_margin=margin,
            hard_feature_failures=hard_fail_count,
            critical_feature_failure=critical_fail,
            thresholds=thr,
        )

    feat_rows_second = copy.deepcopy(feat_rows_top)
    for fr in feat_rows_second:
        fr["library_center"] += 2.0
        fr["library_min"] += 2.0
        fr["library_max"] += 2.0
        fr["absolute_difference"] = round(abs(fr["query_value"] - fr["library_center"]), 6)
        fr["feature_match_score"] = 0.70

    best_cand_id_out: Optional[str] = best_id if decision in {"MATCH", "POSSIBLE_MATCH", "AMBIGUOUS"} else None
    val_res = derive_blind_validation_result(
        decision=decision,
        best_candidate_sample_id=best_cand_id_out,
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
                        {"feature_id": f"feat_{i + 1}", "feature_value": 100.5 + i * 10.0, "unit": "Hz", "quality_status": "USABLE"}
                        for i in range(f_count)
                    ],
                }
            ],
        },
        "candidate_results": [
            {
                "candidate_sample_id": best_id,
                "candidate_rank": 1,
                "total_expected_features": total_expected,
                "usable_feature_count": usable_count,
                "feature_coverage": cov,
                "matched_feature_count": matched_count,
                "match_ratio": ratio,
                "hard_feature_failures": hard_fail_count,
                "critical_feature_failure": critical_fail,
                "overall_match_score": best_score,
                "feature_results": feat_rows_top,
            },
            {
                "candidate_sample_id": second_id,
                "candidate_rank": 2,
                "total_expected_features": total_expected,
                "usable_feature_count": usable_count,
                "feature_coverage": cov,
                "matched_feature_count": matched_count,
                "match_ratio": ratio,
                "hard_feature_failures": hard_fail_count,
                "critical_feature_failure": critical_fail,
                "overall_match_score": second_score,
                "feature_results": feat_rows_second,
            },
        ],
        "frozen_prediction": {
            "decision": decision,
            "best_candidate_sample_id": best_cand_id_out,
            "second_best_candidate_sample_id": second_id,
            "best_match_score": best_score,
            "second_best_score": second_score,
            "confidence_margin": margin,
            "usable_feature_count": usable_count,
            "feature_coverage": cov,
            "match_ratio": ratio,
            "hard_feature_failures": hard_fail_count,
            "critical_feature_failure": critical_fail,
            "threshold_checks": checks,
        },
        "prediction_frozen_at": "2026-12-07T23:00:00Z",
        "ground_truth": {
            "revealed_after_prediction_freeze": True,
            "library_membership": library_membership,
            "true_sample_id": true_sample_id,
            "revealed_at": "2026-12-07T23:05:00Z",
        },
        "validation_result": val_res,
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

    # --- LA-FEATURES/1.0 tests ---
    valid_feat = build_valid_feature_record()
    s_errs, engine = validate_against_schema(valid_feat, feature_schema)
    g_errs = validate_feature_gate_rules(valid_feat)
    print(f"Validator engine: {engine}")
    check("LA-FEATURES/1.0 positive record passes schema + gate rules", not s_errs and not g_errs, f"schema={s_errs} gate={g_errs}")

    bad_enum = copy.deepcopy(valid_feat)
    bad_enum["featureDomains"]["resonance"]["dominantDetectedPeakHz"]["status"] = "ESTIMATED_MAGIC"
    s_errs, _ = validate_against_schema(bad_enum, feature_schema)
    check("LA-FEATURES/1.0 rejects invalid measurementStatus enum", len(s_errs) > 0, "expected schema error")

    bad_vel = copy.deepcopy(valid_feat)
    bad_vel["featureDomains"]["propagation"]["soundVelocityMPerSec"]["status"] = "DIRECTLY_MEASURED"
    bad_vel["featureDomains"]["propagation"]["soundVelocityMPerSec"]["value"] = 1482.0
    check("LA-FEATURES/1.0 gate rejects soundVelocityMPerSec as DIRECTLY_MEASURED", len(validate_feature_gate_rules(bad_vel)) > 0)

    bad_cal = copy.deepcopy(valid_feat)
    bad_cal["featureDomains"]["impedanceAndReflection"]["acousticImpedanceRayl"]["status"] = "DERIVED_CALIBRATED"
    check("LA-FEATURES/1.0 gate rejects DERIVED_CALIBRATED missing calibrationID", len(validate_feature_gate_rules(bad_cal)) > 0)

    # --- Strict Blind Validation Record tests (all 5 decision branches + OOL) ---
    rec_match = build_blind_record(test_id="LA-VAL-MATCH-01", best_score=0.92, second_score=0.75)
    se, _ = validate_against_schema(rec_match, blind_schema)
    sem = validate_blind_record_semantics(rec_match)
    check("Blind MATCH -> PASS passes schema + semantic + scientific pass", not se and sem["semantic_pass"] and sem["scientific_identification_pass"], f"se={se} sem={sem}")

    rec_amb = build_blind_record(test_id="LA-VAL-AMB-01", best_score=0.90, second_score=0.85)
    se, _ = validate_against_schema(rec_amb, blind_schema)
    sem = validate_blind_record_semantics(rec_amb)
    check("Blind AMBIGUOUS -> INCONCLUSIVE_AMBIGUOUS passes schema + semantic (scientific_pass=False)", not se and sem["semantic_pass"] and not sem["scientific_identification_pass"] and rec_amb["validation_result"]["validation_status"] == "INCONCLUSIVE_AMBIGUOUS", f"se={se} sem={sem}")

    rec_poss = build_blind_record(test_id="LA-VAL-POSS-01", best_score=0.82, second_score=0.60, matched_count=7)
    se, _ = validate_against_schema(rec_poss, blind_schema)
    sem = validate_blind_record_semantics(rec_poss)
    check("Blind POSSIBLE_MATCH -> INCONCLUSIVE_POSSIBLE_MATCH passes schema + semantic", not se and sem["semantic_pass"] and rec_poss["frozen_prediction"]["decision"] == "POSSIBLE_MATCH", f"se={se} sem={sem}")

    rec_nomatch = build_blind_record(test_id="LA-VAL-NOMATCH-01", best_score=0.68, second_score=0.55)
    se, _ = validate_against_schema(rec_nomatch, blind_schema)
    sem = validate_blind_record_semantics(rec_nomatch)
    check("Blind IN_LIBRARY NO_MATCH -> FAIL_MISSED_IDENTIFICATION passes schema + semantic", not se and sem["semantic_pass"] and rec_nomatch["validation_result"]["validation_status"] == "FAIL_MISSED_IDENTIFICATION", f"se={se} sem={sem}")

    rec_insuff = build_blind_record(test_id="LA-VAL-INSUFF-01", total_expected=8, usable_count=5, matched_count=5)
    se, _ = validate_against_schema(rec_insuff, blind_schema)
    sem = validate_blind_record_semantics(rec_insuff)
    check("Blind usable=5 (<6) -> INSUFFICIENT_DATA / INCONCLUSIVE_INSUFFICIENT_DATA", not se and sem["semantic_pass"] and rec_insuff["validation_result"]["validation_status"] == "INCONCLUSIVE_INSUFFICIENT_DATA", f"se={se} sem={sem}")

    rec_ool_fail = build_blind_record(test_id="LA-VAL-OOL-FAIL", best_score=0.91, second_score=0.72, library_membership="OUT_OF_LIBRARY", true_sample_id=None)
    se, _ = validate_against_schema(rec_ool_fail, blind_schema)
    sem = validate_blind_record_semantics(rec_ool_fail)
    check("Blind OUT_OF_LIBRARY MATCH -> FAIL_FALSE_MATCH passes schema + semantic", not se and sem["semantic_pass"] and rec_ool_fail["validation_result"]["validation_status"] == "FAIL_FALSE_MATCH", f"se={se} sem={sem}")

    rec_ool_pass = build_blind_record(test_id="LA-VAL-OOL-PASS", best_score=0.62, second_score=0.50, library_membership="OUT_OF_LIBRARY", true_sample_id=None)
    se, _ = validate_against_schema(rec_ool_pass, blind_schema)
    sem = validate_blind_record_semantics(rec_ool_pass)
    check("Blind OUT_OF_LIBRARY NO_MATCH -> PASS passes schema + semantic", not se and sem["semantic_pass"] and rec_ool_pass["validation_result"]["validation_status"] == "PASS", f"se={se} sem={sem}")

    # --- Structural Draft 2020-12 if/then rejections ---
    bad_if_match = copy.deepcopy(rec_match)
    bad_if_match["frozen_prediction"]["confidence_margin"] = 0.04
    se, _ = validate_against_schema(bad_if_match, blind_schema)
    check("Blind schema if/then rejects MATCH with confidence_margin < 0.08", len(se) > 0, "expected if/then error")

    bad_if_ool = copy.deepcopy(rec_ool_pass)
    bad_if_ool["ground_truth"]["true_sample_id"] = "WATER"
    se, _ = validate_against_schema(bad_if_ool, blind_schema)
    check("Blind schema if/then rejects OUT_OF_LIBRARY with non-null true_sample_id", len(se) > 0, "expected if/then error")

    bad_if_inc = copy.deepcopy(rec_amb)
    bad_if_inc["validation_result"]["counts_as_failure"] = True
    se, _ = validate_against_schema(bad_if_inc, blind_schema)
    check("Blind schema if/then rejects INCONCLUSIVE_AMBIGUOUS with counts_as_failure=true", len(se) > 0, "expected if/then error")

    # --- Semantic-only rejections on STRUCTURALLY VALID JSON ---
    bad_sem_margin = copy.deepcopy(rec_match)
    bad_sem_margin["frozen_prediction"]["confidence_margin"] = 0.25  # still >= 0.08 (schema valid!) but != 0.92 - 0.75 (0.17)
    se, _ = validate_against_schema(bad_sem_margin, blind_schema)
    sem = validate_blind_record_semantics(bad_sem_margin)
    check("Semantic validator catches margin math error on structurally valid JSON", not se and not sem["semantic_pass"], f"se={se} sem={sem}")

    bad_sem_time = copy.deepcopy(rec_match)
    bad_sem_time["ground_truth"]["revealed_at"] = "2026-12-07T22:55:00Z"  # before 23:00:00Z freeze
    se, _ = validate_against_schema(bad_sem_time, blind_schema)
    sem = validate_blind_record_semantics(bad_sem_time)
    check("Semantic validator catches revealed_at < prediction_frozen_at on structurally valid JSON", not se and not sem["semantic_pass"], f"se={se} sem={sem}")

    bad_sem_wrong_id = copy.deepcopy(rec_match)
    bad_sem_wrong_id["ground_truth"]["true_sample_id"] = "WHOLE_MILK"  # schema still valid for PASS, but semantic detects wrong ID!
    se, _ = validate_against_schema(bad_sem_wrong_id, blind_schema)
    sem = validate_blind_record_semantics(bad_sem_wrong_id)
    check("Semantic validator catches PASS claimed for wrong ground-truth sample", not se and not sem["semantic_pass"], f"se={se} sem={sem}")

    # --- Whole-Study Acceptance Gate tests ---
    passing_study = [
        build_blind_record(test_id=f"LA-VAL-W{i}", best_id="WATER", second_id="WHOLE_MILK", true_sample_id="WATER")
        for i in range(1, 11)
    ] + [
        build_blind_record(test_id=f"LA-VAL-M{i}", best_id="WHOLE_MILK", second_id="WATER", true_sample_id="WHOLE_MILK")
        for i in range(1, 11)
    ] + [
        build_blind_record(test_id="LA-VAL-OOL1", best_score=0.60, second_score=0.50, library_membership="OUT_OF_LIBRARY", true_sample_id=None)
    ]
    study_ok = evaluate_whole_study_acceptance(passing_study, expected_library_samples=["WATER", "WHOLE_MILK"])
    check("Whole-study acceptance PASSES when all 8 Section 4 gates satisfied", study_ok["study_pass"], str(study_ok))

    failing_study = copy.deepcopy(passing_study)
    failing_study[0]["thresholds"]["minimum_match_score"] = 0.80  # Mid-study threshold tampering!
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
                print(f"[STRUCTURAL+SEMANTIC PASS | {sci_label}] {path}[{idx}]")

    return rc


if __name__ == "__main__":
    sys.exit(main())
