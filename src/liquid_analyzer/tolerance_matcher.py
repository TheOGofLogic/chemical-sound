"""Option 2: Six-Level Parameter-by-Parameter Tolerance Matcher (v0.7.1 Build 31).

Runs independently in parallel with Option 1 (64-bin Bounded Shift-Invariant NCC)
on the exact same preserved scan acquisition. Neither matcher modifies or
overrides the other.

Six frozen tolerance levels (normalizedMiss = |x - c| / t):
  Level 1 EXACT        : 0.00 <= nm <= 0.25  (inside tolerance)
  Level 2 STRONG       : 0.25 <  nm <= 0.50  (inside tolerance)
  Level 3 ACCEPTABLE   : 0.50 <  nm <= 1.00  (inside tolerance)
  Level 4 BORDERLINE   : 1.00 <  nm <= 1.50  (outside tolerance, close)
  Level 5 OUTSIDE      : 1.50 <  nm <= 2.50  (material mismatch)
  Level 6 INCOMPATIBLE : nm > 2.50           (strongly inconsistent)

Weighted penalty:
  parameterPenalty = weight * max(0.0, normalizedMiss - 1.0)
  totalWeightedPenalty = sum(parameterPenalty)
"""

from __future__ import annotations

import hashlib
import json
import math
import statistics
from dataclasses import dataclass, field
from enum import IntEnum
from pathlib import Path
from typing import Any, Dict, List, Mapping, Optional, Sequence, Tuple

from liquid_analyzer.shift_invariant_engine import (
    BoundedNCCMatcher,
    ClassificationAuditRecord,
    PairedSignatureLibrary,
    RawAcousticMeasurement,
    Stage1Outcome,
)


TOLERANCE_ALGORITHM_VERSION = "LSL-TOL-6LVL-1.0.0"


class ToleranceLevel(IntEnum):
    EXACT = 1
    STRONG = 2
    ACCEPTABLE = 3
    BORDERLINE = 4
    OUTSIDE = 5
    INCOMPATIBLE = 6

    @property
    def in_tolerance(self) -> bool:
        return self.value <= 3


def classify_tolerance_level(normalized_miss: float) -> ToleranceLevel:
    """Map normalizedMiss = |x - c| / t onto the exact 6 frozen levels."""
    if not math.isfinite(normalized_miss) or normalized_miss < 0.0:
        return ToleranceLevel.INCOMPATIBLE
    if normalized_miss <= 0.25:
        return ToleranceLevel.EXACT
    if normalized_miss <= 0.50:
        return ToleranceLevel.STRONG
    if normalized_miss <= 1.00:
        return ToleranceLevel.ACCEPTABLE
    if normalized_miss <= 1.50:
        return ToleranceLevel.BORDERLINE
    if normalized_miss <= 2.50:
        return ToleranceLevel.OUTSIDE
    return ToleranceLevel.INCOMPATIBLE


@dataclass(frozen=True)
class ParameterSpec:
    """Frozen per-parameter center, tolerance, discriminatory weight, and critical flag."""

    name: str
    center: float
    tolerance: float
    weight: float = 1.0
    is_critical: bool = False

    def __post_init__(self) -> None:
        if not math.isfinite(self.tolerance) or self.tolerance <= 0.0:
            raise ValueError(f"Parameter '{self.name}' tolerance must be finite and > 0.")
        if not math.isfinite(self.weight) or self.weight < 0.0:
            raise ValueError(f"Parameter '{self.name}' weight must be finite and >= 0.")


@dataclass(frozen=True)
class ClassToleranceModel:
    """Per-class frozen parameter-tolerance model derived strictly from paired training scans."""

    class_id: str
    display_name: str
    reference_scan_ids: List[str]
    parameters: List[ParameterSpec]
    library_version: str = "0.7.1"
    algorithm_version: str = TOLERANCE_ALGORITHM_VERSION

    def __post_init__(self) -> None:
        if not self.reference_scan_ids:
            raise ValueError(
                f"Label-only tolerance class '{self.class_id}' rejected: "
                "paired reference scan IDs are required."
            )
        if not self.parameters:
            raise ValueError(f"Class '{self.class_id}' requires at least one parameter spec.")


@dataclass(frozen=True)
class FrozenToleranceRule:
    """Frozen class-level decision thresholds (never tuned on blind results)."""

    min_matched_fraction: float = 0.69  # e.g. >= 9/13 or >= 5/6 parameters in Levels 1-3
    max_weighted_penalty: float = 2.25
    ambiguous_min_matched_fraction: float = 0.50
    ambiguous_max_weighted_penalty: float = 4.50
    min_penalty_separation: float = 0.45
    min_snr_db: float = 4.0
    min_tail_snr_db: float = 2.0
    max_clipped_samples: int = 8


@dataclass(frozen=True)
class ParameterComparisonRecord:
    parameter_name: str
    input_value: float
    reference_center: float
    tolerance: float
    weight: float
    is_critical: bool
    absolute_difference: float
    normalized_miss: float
    distance_outside_tolerance: float
    level: ToleranceLevel
    in_tolerance: bool
    weighted_penalty: float


@dataclass(frozen=True)
class CandidateToleranceEvaluation:
    class_id: str
    display_name: str
    matched_count: int
    total_count: int
    level_counts: Dict[str, int]
    critical_level6_failures: List[str]
    failed_parameters: List[ParameterComparisonRecord]
    all_parameters: List[ParameterComparisonRecord]
    total_weighted_penalty: float
    mean_normalized_miss: float
    accepted: bool
    plausible: bool
    rejection_reasons: List[str]


@dataclass(frozen=True)
class ToleranceMatchResult:
    scan_id: str
    raw_measurement_ref: str
    algorithm_version: str
    library_version: str
    outcome: Stage1Outcome
    matched_class_id: Optional[str]
    matched_display_name: Optional[str]
    best_class_id: Optional[str]
    best_penalty: Optional[float]
    second_best_class_id: Optional[str]
    second_best_penalty: Optional[float]
    penalty_separation: Optional[float]
    qc_status: str
    reason: str
    ranked_candidates: List[CandidateToleranceEvaluation]


@dataclass(frozen=True)
class DualMatcherSideBySideResult:
    """Parallel Option 1 (Shift NCC) + Option 2 (Parameter Tolerance) on identical raw scan."""

    scan_id: str
    raw_measurement_ref: str
    option1_ncc: ClassificationAuditRecord
    option2_tolerance: ToleranceMatchResult
    matchers_disagree: bool
    disagreement_banner: Optional[str]
    frozen_record_sha256: str


def build_class_tolerance_model_from_training(
    class_id: str,
    display_name: str,
    training_scans: Sequence[RawAcousticMeasurement],
    parameter_floors: Mapping[str, float],
    parameter_weights: Mapping[str, float],
    critical_parameters: Sequence[str],
    sd_multiplier: float = 2.0,
    library_version: str = "0.7.1",
) -> ClassToleranceModel:
    """Derive parameter centers and frozen tolerances strictly from paired training repeats."""
    if not training_scans:
        raise ValueError(f"Cannot build tolerance model for '{class_id}' without training scans.")
    crit_set = set(critical_parameters)
    specs: List[ParameterSpec] = []
    for pname in sorted(parameter_floors.keys()):
        vals = [
            float(m.parameter_vector[pname])
            for m in training_scans
            if pname in m.parameter_vector and math.isfinite(m.parameter_vector[pname])
        ]
        if not vals:
            continue
        center = statistics.median(vals)
        emp_sd = statistics.stdev(vals) if len(vals) > 1 else 0.0
        tol = max(float(parameter_floors[pname]), sd_multiplier * emp_sd)
        specs.append(
            ParameterSpec(
                name=pname,
                center=center,
                tolerance=tol,
                weight=float(parameter_weights.get(pname, 1.0)),
                is_critical=(pname in crit_set),
            )
        )
    return ClassToleranceModel(
        class_id=class_id,
        display_name=display_name,
        reference_scan_ids=[m.scan_id for m in training_scans],
        parameters=specs,
        library_version=library_version,
    )


class ParameterToleranceMatcher:
    """Six-level hierarchical parameter-by-parameter tolerance matcher (Option 2)."""

    def __init__(self, rule: Optional[FrozenToleranceRule] = None) -> None:
        self.rule = rule or FrozenToleranceRule()

    def classify(
        self,
        measurement: RawAcousticMeasurement,
        models: Sequence[ClassToleranceModel],
        library_version: str = "0.7.1",
    ) -> ToleranceMatchResult:
        # Gate 1: Acquisition & Signal Quality Check -> INVALID
        qc_errs: List[str] = []
        if measurement.clipped_samples > self.rule.max_clipped_samples:
            qc_errs.append(f"CLIPPING:{measurement.clipped_samples}")
        if not math.isfinite(measurement.snr_db) or measurement.snr_db < self.rule.min_snr_db:
            qc_errs.append(f"LOW_SNR:{measurement.snr_db:.2f}")
        if not math.isfinite(measurement.tail_snr_db) or measurement.tail_snr_db < self.rule.min_tail_snr_db:
            qc_errs.append(f"LOW_TAIL_SNR:{measurement.tail_snr_db:.2f}")

        if qc_errs:
            return ToleranceMatchResult(
                scan_id=measurement.scan_id,
                raw_measurement_ref=measurement.raw_sha256,
                algorithm_version=TOLERANCE_ALGORITHM_VERSION,
                library_version=library_version,
                outcome=Stage1Outcome.INVALID,
                matched_class_id=None,
                matched_display_name=None,
                best_class_id=None,
                best_penalty=None,
                second_best_class_id=None,
                second_best_penalty=None,
                penalty_separation=None,
                qc_status="INVALID:" + ";".join(qc_errs),
                reason="; ".join(qc_errs),
                ranked_candidates=[],
            )

        if not models:
            return ToleranceMatchResult(
                scan_id=measurement.scan_id,
                raw_measurement_ref=measurement.raw_sha256,
                algorithm_version=TOLERANCE_ALGORITHM_VERSION,
                library_version=library_version,
                outcome=Stage1Outcome.UNKNOWN,
                matched_class_id=None,
                matched_display_name=None,
                best_class_id=None,
                best_penalty=None,
                second_best_class_id=None,
                second_best_penalty=None,
                penalty_separation=None,
                qc_status="VALID",
                reason="NO_PAIRED_TOLERANCE_MODELS",
                ranked_candidates=[],
            )

        # Evaluate EVERY class independently (order-independent; never stops early!)
        evals: List[CandidateToleranceEvaluation] = []
        for model in sorted(models, key=lambda m: m.class_id):
            comparisons: List[ParameterComparisonRecord] = []
            failed: List[ParameterComparisonRecord] = []
            crit_l6: List[str] = []
            level_counts = {lvl.name: 0 for lvl in ToleranceLevel}
            total_penalty = 0.0
            sum_nm = 0.0
            matched_cnt = 0

            for spec in model.parameters:
                val = measurement.parameter_vector.get(spec.name, float("nan"))
                if not math.isfinite(val):
                    abs_diff = float("inf")
                    nm = float("inf")
                    dist_out = float("inf")
                    lvl = ToleranceLevel.INCOMPATIBLE
                    pen = spec.weight * 5.0
                else:
                    abs_diff = abs(val - spec.center)
                    nm = abs_diff / spec.tolerance
                    dist_out = max(0.0, abs_diff - spec.tolerance)
                    lvl = classify_tolerance_level(nm)
                    pen = spec.weight * max(0.0, nm - 1.0)

                in_tol = lvl.in_tolerance
                if in_tol:
                    matched_cnt += 1
                level_counts[lvl.name] += 1
                total_penalty += pen
                sum_nm += nm if math.isfinite(nm) else 10.0

                rec = ParameterComparisonRecord(
                    parameter_name=spec.name,
                    input_value=val,
                    reference_center=spec.center,
                    tolerance=spec.tolerance,
                    weight=spec.weight,
                    is_critical=spec.is_critical,
                    absolute_difference=abs_diff,
                    normalized_miss=nm,
                    distance_outside_tolerance=dist_out,
                    level=lvl,
                    in_tolerance=in_tol,
                    weighted_penalty=pen,
                )
                comparisons.append(rec)
                if not in_tol:
                    failed.append(rec)
                if spec.is_critical and lvl == ToleranceLevel.INCOMPATIBLE:
                    crit_l6.append(spec.name)

            n_params = len(model.parameters)
            min_matched_req = max(1, math.ceil(self.rule.min_matched_fraction * n_params))
            amb_matched_req = max(1, math.ceil(self.rule.ambiguous_min_matched_fraction * n_params))

            reasons: List[str] = []
            if crit_l6:
                reasons.append(f"CRITICAL_LEVEL6_FAILURE:{','.join(crit_l6)}")
            if matched_cnt < min_matched_req:
                reasons.append(f"INSUFFICIENT_MATCHED_PARAMS:{matched_cnt}/{n_params}<{min_matched_req}")
            if total_penalty > self.rule.max_weighted_penalty:
                reasons.append(
                    f"WEIGHTED_PENALTY_EXCEEDED:{total_penalty:.3f}>{self.rule.max_weighted_penalty:.3f}"
                )

            accepted = len(reasons) == 0
            plausible = (
                accepted
                or (
                    len(crit_l6) == 0
                    and matched_cnt >= amb_matched_req
                    and total_penalty <= self.rule.ambiguous_max_weighted_penalty
                )
            )
            evals.append(
                CandidateToleranceEvaluation(
                    class_id=model.class_id,
                    display_name=model.display_name,
                    matched_count=matched_cnt,
                    total_count=n_params,
                    level_counts=level_counts,
                    critical_level6_failures=crit_l6,
                    failed_parameters=failed,
                    all_parameters=comparisons,
                    total_weighted_penalty=total_penalty,
                    mean_normalized_miss=sum_nm / max(1, n_params),
                    accepted=accepted,
                    plausible=plausible,
                    rejection_reasons=reasons,
                )
            )

        # Deterministic, order-independent ranking
        evals.sort(
            key=lambda e: (
                len(e.critical_level6_failures),
                round(e.total_weighted_penalty, 9),
                -e.matched_count,
                round(e.mean_normalized_miss, 9),
                e.class_id,
            )
        )
        best = evals[0]
        second = evals[1] if len(evals) > 1 else None
        sep = (second.total_weighted_penalty - best.total_weighted_penalty) if second else None

        # Level 6: Unknown rejection — never force nearest class!
        if not any(e.plausible for e in evals):
            return ToleranceMatchResult(
                scan_id=measurement.scan_id,
                raw_measurement_ref=measurement.raw_sha256,
                algorithm_version=TOLERANCE_ALGORITHM_VERSION,
                library_version=library_version,
                outcome=Stage1Outcome.UNKNOWN,
                matched_class_id=None,
                matched_display_name=None,
                best_class_id=best.class_id,
                best_penalty=best.total_weighted_penalty,
                second_best_class_id=second.class_id if second else None,
                second_best_penalty=second.total_weighted_penalty if second else None,
                penalty_separation=sep,
                qc_status="VALID",
                reason=(
                    f"NO_CLASS_SATISFIED_FROZEN_TOLERANCE: nearest={best.class_id} "
                    f"({best.matched_count}/{best.total_count}, penalty={best.total_weighted_penalty:.2f})"
                ),
                ranked_candidates=evals,
            )

        # Level 5: Separation check (MATCH vs AMBIGUOUS)
        accepted_list = [e for e in evals if e.accepted]
        passes_sep = (sep is None) or (sep >= self.rule.min_penalty_separation)
        if best.accepted and (len(accepted_list) == 1 or passes_sep) and passes_sep:
            return ToleranceMatchResult(
                scan_id=measurement.scan_id,
                raw_measurement_ref=measurement.raw_sha256,
                algorithm_version=TOLERANCE_ALGORITHM_VERSION,
                library_version=library_version,
                outcome=Stage1Outcome.MATCH,
                matched_class_id=best.class_id,
                matched_display_name=best.display_name,
                best_class_id=best.class_id,
                best_penalty=best.total_weighted_penalty,
                second_best_class_id=second.class_id if second else None,
                second_best_penalty=second.total_weighted_penalty if second else None,
                penalty_separation=sep,
                qc_status="VALID",
                reason=(
                    f"ACCEPTED:{best.matched_count}/{best.total_count} in tolerance, "
                    f"penalty={best.total_weighted_penalty:.3f}"
                ),
                ranked_candidates=evals,
            )

        amb_reason = (
            f"MULTIPLE_PLAUSIBLE_OR_INSUFFICIENT_SEPARATION: best={best.class_id} "
            f"(pen={best.total_weighted_penalty:.2f}) vs second={second.class_id if second else 'none'} "
            f"(sep={sep:.2f})"
            if sep is not None
            else f"BORDERLINE_CANDIDATE:{best.class_id}"
        )
        return ToleranceMatchResult(
            scan_id=measurement.scan_id,
            raw_measurement_ref=measurement.raw_sha256,
            algorithm_version=TOLERANCE_ALGORITHM_VERSION,
            library_version=library_version,
            outcome=Stage1Outcome.AMBIGUOUS,
            matched_class_id=None,
            matched_display_name=None,
            best_class_id=best.class_id,
            best_penalty=best.total_weighted_penalty,
            second_best_class_id=second.class_id if second else None,
            second_best_penalty=second.total_weighted_penalty if second else None,
            penalty_separation=sep,
            qc_status="VALID",
            reason=amb_reason,
            ranked_candidates=evals,
        )


def evaluate_dual_matchers_side_by_side(
    measurement: RawAcousticMeasurement,
    ncc_library: PairedSignatureLibrary,
    tolerance_models: Sequence[ClassToleranceModel],
    ncc_matcher: Optional[BoundedNCCMatcher] = None,
    tolerance_matcher: Optional[ParameterToleranceMatcher] = None,
) -> DualMatcherSideBySideResult:
    """Run Option 1 (Shift NCC) and Option 2 (Parameter Tolerance) independently on the exact same scan."""
    m1 = ncc_matcher or BoundedNCCMatcher(app_version="0.7.1")
    m2 = tolerance_matcher or ParameterToleranceMatcher()
    r1 = m1.classify(measurement, ncc_library)
    r2 = m2.classify(measurement, tolerance_models, library_version=ncc_library.library_version)

    disagree = (r1.final_outcome != r2.outcome) or (r1.matched_class_id != r2.matched_class_id)
    banner = "MATCHERS DISAGREE: REVIEW EVIDENCE" if disagree else None
    freeze_payload = (
        f"{measurement.scan_id}|{measurement.raw_sha256}|"
        f"{r1.final_outcome.value}:{r1.matched_class_id}|"
        f"{r2.outcome.value}:{r2.matched_class_id}"
    )
    freeze_hash = hashlib.sha256(freeze_payload.encode("utf-8")).hexdigest()

    return DualMatcherSideBySideResult(
        scan_id=measurement.scan_id,
        raw_measurement_ref=measurement.raw_sha256,
        option1_ncc=r1,
        option2_tolerance=r2,
        matchers_disagree=disagree,
        disagreement_banner=banner,
        frozen_record_sha256=freeze_hash,
    )


def export_schema_compliant_bundle(
    library: PairedSignatureLibrary,
    dual_results: Sequence[Tuple[RawAcousticMeasurement, DualMatcherSideBySideResult]],
    include_unblinded_truth: bool = False,
) -> Dict[str, Any]:
    """Export a Draft 2020-12 schema-compliant JSON document (`schemas/liquid-analyzer.schema.json`)."""
    outcome_map = {
        Stage1Outcome.MATCH: "MATCH",
        Stage1Outcome.AMBIGUOUS: "AMBIGUOUS",
        Stage1Outcome.UNKNOWN: "UNKNOWN",
        Stage1Outcome.INVALID: "INVALID",
    }

    whole_classes = []
    knowledge_records = []
    seen_knowledge = set()
    for cid in library.active_class_ids:
        rec = library.classes[cid]
        kid = f"KNOW_{cid}"
        whole_classes.append(
            {
                "classId": cid,
                "displayName": rec.display_name,
                "sampleType": "EMPTY_REFERENCE" if cid == "EMPTY_GLASS" else "PURE_LIQUID",
                "compositionKnowledgeId": kid,
                "referenceSignatureIds": [m.scan_id for m in rec.raw_measurements],
                "matchThreshold": rec.match_threshold,
                "ambiguityMargin": library.thresholds.min_separation,
                "maximumAlignmentOffset": max(
                    abs(library.thresholds.allowed_shift_min),
                    abs(library.thresholds.allowed_shift_max),
                ),
                "validationStatus": "BLIND_TEST_PENDING",
            }
        )
        if kid not in seen_knowledge:
            seen_knowledge.add(kid)
            knowledge_records.append(
                {
                    "knowledgeId": kid,
                    "displayName": rec.display_name,
                    "sourceType": "REFERENCE_INFORMATION",
                    "components": [
                        {
                            "name": comp,
                            "formula": rec.known_composition.molecular_formula,
                            "amount": None,
                            "unit": None,
                        }
                        for comp in rec.known_composition.component_list
                    ],
                }
            )

    scan_records = []
    for meas, dual in dual_results:
        r1 = dual.option1_ncc
        class_scores = [
            {
                "classId": cid,
                "preAlignmentScore": sc.pre_alignment_score,
                "postAlignmentScore": sc.post_alignment_score,
                "alignmentOffset": sc.selected_offset,
                "passesThreshold": sc.post_alignment_score >= library.thresholds.match_threshold,
            }
            for cid, sc in sorted(r1.per_class_scores.items())
        ]
        scan_records.append(
            {
                "scanId": meas.scan_id,
                "purpose": "BLIND_TEST",
                "actualClassId": meas.true_label_audit_only if include_unblinded_truth else None,
                "acquisition": {
                    "timestamp": meas.timestamp_utc,
                    "deviceId": "IPHONE_BENCH",
                    "appVersion": "0.7.1",
                    "geometryId": meas.geometry_condition,
                    "referenceScanId": meas.empty_reference_id or "EMPTY_REF_01",
                    "temperatureC": meas.temperature_c,
                    "fillLevelMl": None,
                    "placementCondition": "REPLACED",
                },
                "rawSignalUri": f"local://scans/{meas.scan_id}.wav",
                "normalizedSignalUri": f"local://norm/{meas.scan_id}.json",
                "featureVector": list(meas.spectral_envelope_db),
                "qualityStatus": "VALID" if r1.qc_status == "PASSED" else "INVALID",
                "qualityReasons": [] if r1.qc_status == "PASSED" else [r1.qc_status],
                "classification": {
                    "outcome": outcome_map[r1.final_outcome],
                    "bestClassId": r1.best_class_id,
                    "bestScore": r1.best_score,
                    "secondBestScore": r1.second_best_score,
                    "separation": r1.best_vs_second_separation,
                    "reason": r1.rejection_reason or "ACCEPTED_WITHIN_FROZEN_BOUNDS",
                },
                "classScores": class_scores,
                "constituentFindings": [],
                "sonification": None,
            }
        )

    return {
        "schemaVersion": "1.0.0",
        "library": {
            "libraryId": library.library_id,
            "name": "Liquid Analyzer Six-Liquid MVP Paired Library",
            "version": library.library_version,
            "createdAt": library.created_at_utc,
            "algorithmVersion": f"{library.thresholds.derivation_source}+LSL-SI-2.0.0+{TOLERANCE_ALGORITHM_VERSION}",
            "status": "FROZEN_FOR_TEST" if library.frozen else "DEVELOPMENT",
        },
        "wholeLiquidClasses": whole_classes,
        "constituentReferences": [],
        "compositionKnowledge": knowledge_records,
        "scanRecords": scan_records,
    }


def validate_against_liquid_analyzer_schema(doc: Mapping[str, Any], schema_path: Path) -> List[str]:
    """Validate exported JSON bundle strictly against `schemas/liquid-analyzer.schema.json`."""
    schema = json.loads(schema_path.read_text(encoding="utf-8"))
    errors: List[str] = []
    req_top = set(schema["required"])
    missing = req_top - set(doc.keys())
    extra = set(doc.keys()) - set(schema["properties"].keys())
    if missing:
        errors.append(f"Missing top-level keys: {sorted(missing)}")
    if extra:
        errors.append(f"Unexpected top-level keys: {sorted(extra)}")
    if doc.get("schemaVersion") != "1.0.0":
        errors.append(f"schemaVersion must be '1.0.0', got {doc.get('schemaVersion')}")

    # Validate libraryMetadata required keys & enum
    lib_def = schema["$defs"]["libraryMetadata"]
    lib_obj = doc.get("library", {})
    for k in lib_def["required"]:
        if k not in lib_obj:
            errors.append(f"library missing required key '{k}'")
    if lib_obj.get("status") not in lib_def["properties"]["status"]["enum"]:
        errors.append(f"Invalid library.status: {lib_obj.get('status')}")

    # Validate wholeLiquidClasses
    cls_def = schema["$defs"]["wholeLiquidClass"]
    for idx, cls in enumerate(doc.get("wholeLiquidClasses", [])):
        for k in cls_def["required"]:
            if k not in cls:
                errors.append(f"wholeLiquidClasses[{idx}] missing '{k}'")
        if not cls.get("referenceSignatureIds"):
            errors.append(f"wholeLiquidClasses[{idx}] must have >= 1 referenceSignatureIds")

    # Validate scanRecords
    sr_def = schema["$defs"]["scanRecord"]
    cr_def = schema["$defs"]["classificationResult"]
    for idx, sr in enumerate(doc.get("scanRecords", [])):
        for k in sr_def["required"]:
            if k not in sr:
                errors.append(f"scanRecords[{idx}] missing '{k}'")
        cr = sr.get("classification", {})
        for k in cr_def["required"]:
            if k not in cr:
                errors.append(f"scanRecords[{idx}].classification missing '{k}'")
        if cr.get("outcome") not in cr_def["properties"]["outcome"]["enum"]:
            errors.append(f"scanRecords[{idx}] invalid outcome: {cr.get('outcome')}")

    return errors
