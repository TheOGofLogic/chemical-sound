"""Mode 1 Known-Baseline Anomaly Detector, Modular Library Packs, and Real-Phone Feasibility Test Scorer.

Governing Safety & Scientific Principles:
- Asymmetric safety warning instrument:
    * `ANOMALY_DETECTED`: measured signature differs significantly from the locked baseline (discard to be safe).
    * `NO_ANOMALY_WITHIN_CAPABILITY`: no statistically significant change detected within this test's
      characterized detection capability. NEVER reports "SAFE TO DRINK".
    * `INVALID_SCAN`: poor SNR, clipping, or incompatible acquisition conditions.
- Modular Task-Specific Library Packs (`PERSONAL_SAFETY`, `CHEMISTRY_LAB`, `INDUSTRIAL_PROCESS`, `CUSTOM_RESEARCH`)
  allow each user to install only validated signature models relevant to their task.
- Includes a real-device bench/kitchen test scorer that ingests exported phone CSV logs (or feature dicts)
  from an Unchanged vs. Surrogate-Adulterated experiment and reports characterized False-Alarm Rate,
  Sensitivity (True Positive Rate), False-Negative Rate, and an empirical Hardware-Required vs. Feasible verdict.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass, field
import csv
import json
import math
from pathlib import Path
from typing import Any

import numpy as np


ANOMALY_STATUSES = frozenset(
    {
        "ANOMALY_DETECTED",
        "NO_ANOMALY_WITHIN_CAPABILITY",
        "INVALID_SCAN",
    }
)

LIBRARY_PACK_DOMAINS = frozenset(
    {
        "PERSONAL_SAFETY",
        "CHEMISTRY_LAB",
        "INDUSTRIAL_PROCESS",
        "CUSTOM_RESEARCH",
    }
)

SAFETY_NEGATIVE_DISCLAIMER = (
    "No anomaly detected within this test's validated detection capability. "
    "This does NOT establish that the drink is safe to consume."
)


@dataclass(frozen=True)
class ModularLibraryPackManifest:
    """Descriptor for a task-specific installable LSL-1.0 signature pack."""

    pack_id: str
    pack_name: str
    domain: str  # PERSONAL_SAFETY | CHEMISTRY_LAB | INDUSTRIAL_PROCESS | CUSTOM_RESEARCH
    pack_version: str
    acquisition_config_id: str
    included_entry_ids: list[str]
    validated_entry_count: int
    characterized_lod_summary: str
    intended_use_warning: str

    def __post_init__(self) -> None:
        if self.domain not in LIBRARY_PACK_DOMAINS:
            raise ValueError(f"Unsupported pack domain '{self.domain}'. Must be one of {sorted(LIBRARY_PACK_DOMAINS)}.")

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass(frozen=True)
class BaselineDrinkProfile:
    """Mode 1 (Scan 1 -> Leave Drink -> Scan 2) reference baseline captured for one specific drink & glass."""

    baseline_id: str
    acquisition_config_id: str
    feature_names: list[str]
    mean_vector: list[float]
    scale_vector: list[float]  # Per-feature dispersion floor (combining empirical repeat std & sensor floor)
    baseline_scan_count: int
    anomaly_threshold: float  # Standardized Mahalanobis/RMS z-distance above which ANOMALY_DETECTED fires
    within_baseline_p95: float

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass(frozen=True)
class BaselineComparisonOutcome:
    """Mode 1 comparison output strictly avoiding any false 'SAFE' reassurance."""

    status: str  # ANOMALY_DETECTED | NO_ANOMALY_WITHIN_CAPABILITY | INVALID_SCAN
    distance_score: float | None
    anomaly_threshold: float
    per_feature_z_shifts: dict[str, float]
    user_message: str
    safety_disclaimer: str
    reason_codes: list[str]

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def fit_known_baseline_profile(
    baseline_id: str,
    acquisition_config_id: str,
    baseline_scans: list[dict[str, float]],
    feature_names: list[str],
    feature_floor_scales: dict[str, float] | None = None,
    sensitivity_sigma: float = 2.2,
) -> BaselineDrinkProfile:
    """Fit a Mode 1 baseline from >=2 repeated scans of the untouched drink in its exact vessel."""
    if len(baseline_scans) < 2:
        raise ValueError("Need at least 2 repeated baseline scans to characterize natural baseline scatter.")
    if not feature_names:
        raise ValueError("feature_names must be non-empty.")

    mat = np.asarray([[float(s[f]) for f in feature_names] for s in baseline_scans], dtype=np.float64)
    if not np.all(np.isfinite(mat)):
        raise ValueError("Baseline scans contain non-finite feature values.")

    mu = np.mean(mat, axis=0)
    emp_std = np.std(mat, axis=0, ddof=1)
    floors = np.asarray(
        [
            float((feature_floor_scales or {}).get(f, max(1e-3, abs(mu[i]) * 0.015)))
            for i, f in enumerate(feature_names)
        ],
        dtype=np.float64,
    )
    scales = np.maximum(emp_std, floors)

    # Leave-one-out within-baseline distances
    loo_dists: list[float] = []
    for idx in range(mat.shape[0]):
        others = np.delete(mat, idx, axis=0)
        mu_loo = np.mean(others, axis=0)
        z = (mat[idx] - mu_loo) / scales
        loo_dists.append(float(np.sqrt(np.mean(z * z))))

    p95 = float(np.quantile(loo_dists, 0.95))
    # Lower threshold favors catching anomalies over false reassurance (asymmetric personal-safety bias)
    threshold = max(1.15, max(p95 * 1.25, sensitivity_sigma * 0.65))

    return BaselineDrinkProfile(
        baseline_id=baseline_id,
        acquisition_config_id=acquisition_config_id,
        feature_names=list(feature_names),
        mean_vector=[float(v) for v in mu],
        scale_vector=[float(v) for v in scales],
        baseline_scan_count=len(baseline_scans),
        anomaly_threshold=round(threshold, 5),
        within_baseline_p95=round(p95, 5),
    )


def evaluate_baseline_comparison(
    scan_features: dict[str, float],
    scan_config_id: str,
    qc_passed: bool,
    baseline: BaselineDrinkProfile,
    qc_failure_reasons: list[str] | None = None,
) -> BaselineComparisonOutcome:
    """Compare a follow-up scan against the drink's locked Mode 1 baseline."""
    invalid_reasons: list[str] = []
    if not qc_passed:
        invalid_reasons.extend(qc_failure_reasons or ["SIGNAL_QC_FAILED"])
    if scan_config_id != baseline.acquisition_config_id:
        invalid_reasons.append(
            f"CONFIG_MISMATCH: expected '{baseline.acquisition_config_id}', got '{scan_config_id}'"
        )
    for f in baseline.feature_names:
        if f not in scan_features or not math.isfinite(float(scan_features[f])):
            invalid_reasons.append(f"MISSING_OR_NONFINITE_FEATURE: {f}")

    if invalid_reasons:
        return BaselineComparisonOutcome(
            status="INVALID_SCAN",
            distance_score=None,
            anomaly_threshold=baseline.anomaly_threshold,
            per_feature_z_shifts={},
            user_message="Scan invalid or setup changed — cannot reliably compare against baseline. Do NOT assume the drink is unchanged.",
            safety_disclaimer=SAFETY_NEGATIVE_DISCLAIMER,
            reason_codes=invalid_reasons,
        )

    z_map: dict[str, float] = {}
    z_sq_sum = 0.0
    for f, mu, sc in zip(baseline.feature_names, baseline.mean_vector, baseline.scale_vector):
        z = (float(scan_features[f]) - mu) / max(1e-9, sc)
        z_map[f] = round(z, 4)
        z_sq_sum += z * z
    dist = math.sqrt(z_sq_sum / len(baseline.feature_names))

    if dist > baseline.anomaly_threshold:
        return BaselineComparisonOutcome(
            status="ANOMALY_DETECTED",
            distance_score=round(dist, 5),
            anomaly_threshold=baseline.anomaly_threshold,
            per_feature_z_shifts=z_map,
            user_message=(
                f"Anomaly / signature change detected relative to your baseline "
                f"(shift={dist:.2f} > threshold={baseline.anomaly_threshold:.2f}). "
                "Do not rely on this scan to identify the cause; discard to be safe."
            ),
            safety_disclaimer=(
                "An acoustic signature change can reflect adulteration, dilution, temperature shift, "
                "or container movement. Always err on the side of caution."
            ),
            reason_codes=["SIGNATURE_EXCEEDED_BASELINE_THRESHOLD"],
        )

    return BaselineComparisonOutcome(
        status="NO_ANOMALY_WITHIN_CAPABILITY",
        distance_score=round(dist, 5),
        anomaly_threshold=baseline.anomaly_threshold,
        per_feature_z_shifts=z_map,
        user_message=(
            f"No anomaly detected within this test's validated detection capability "
            f"(shift={dist:.2f} <= {baseline.anomaly_threshold:.2f})."
        ),
        safety_disclaimer=SAFETY_NEGATIVE_DISCLAIMER,
        reason_codes=["WITHIN_BASELINE_VARIANCE_ENVELOPE"],
    )


# ---------------------------------------------------------------------------
# Real-Phone Feasibility Experiment Scorer (Unchanged vs. Surrogate Doses)
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class ChangeTestTrial:
    """Single scan row in a real-phone drink-change feasibility test."""

    trial_id: str
    condition: str  # "BASELINE" | "UNCHANGED_CONTROL" | "DRIFT_CONTROL" | "DOSE_..." | "SWAP"
    is_changed: bool
    features: dict[str, float]
    qc_passed: bool = True


def _compute_auroc(neg_scores: list[float], pos_scores: list[float]) -> float | None:
    if not neg_scores or not pos_scores:
        return None
    wins = 0.0
    total = len(neg_scores) * len(pos_scores)
    for p in pos_scores:
        for n in neg_scores:
            if p > n:
                wins += 1.0
            elif p == n:
                wins += 0.5
    return round(wins / total, 4)


def score_drink_change_experiment(
    trials: list[ChangeTestTrial],
    feature_names: list[str],
    config_id: str = "PHONE_REAL_TEST_V1",
    feature_floor_scales: dict[str, float] | None = None,
    sensitivity_sigma: float = 2.2,
) -> dict[str, Any]:
    """Evaluate whether the app can actually separate untouched drinks from adulterated surrogate doses.

    Expects:
      - `condition == "BASELINE"` trials (untouched drink at T0) to fit the baseline envelope
      - `is_changed == False` follow-up trials (e.g. `UNCHANGED_CONTROL`, `DRIFT_CONTROL`) for False-Alarm Rate
      - `is_changed == True` trials (e.g. `DOSE_0.5PCT`, `DOSE_2.5PCT`, `DOSE_10PCT`, `SWAP`) for Sensitivity & FNR
    """
    baseline_rows = [t for t in trials if t.condition == "BASELINE" and t.qc_passed]
    if len(baseline_rows) < 2:
        raise ValueError("Experiment requires >= 2 QC-passed 'BASELINE' trials.")

    baseline = fit_known_baseline_profile(
        baseline_id="EXP_BASELINE",
        acquisition_config_id=config_id,
        baseline_scans=[t.features for t in baseline_rows],
        feature_names=feature_names,
        feature_floor_scales=feature_floor_scales,
        sensitivity_sigma=sensitivity_sigma,
    )

    neg_scores: list[float] = []
    pos_scores: list[float] = []
    per_condition: dict[str, dict[str, Any]] = {}

    eval_trials = [t for t in trials if t.condition != "BASELINE"]
    for trial in eval_trials:
        out = evaluate_baseline_comparison(
            scan_features=trial.features,
            scan_config_id=config_id,
            qc_passed=trial.qc_passed,
            baseline=baseline,
        )
        bucket = per_condition.setdefault(
            trial.condition,
            {
                "is_changed": trial.is_changed,
                "total": 0,
                "valid": 0,
                "invalid": 0,
                "anomaly_detected": 0,
                "no_anomaly": 0,
                "distances": [],
            },
        )
        bucket["total"] += 1
        if out.status == "INVALID_SCAN":
            bucket["invalid"] += 1
            continue
        bucket["valid"] += 1
        assert out.distance_score is not None
        bucket["distances"].append(out.distance_score)
        if out.status == "ANOMALY_DETECTED":
            bucket["anomaly_detected"] += 1
        else:
            bucket["no_anomaly"] += 1

        if trial.is_changed:
            pos_scores.append(out.distance_score)
        else:
            neg_scores.append(out.distance_score)

    # Summarize per-condition rates
    condition_summary: dict[str, Any] = {}
    detectable_conditions: list[str] = []
    missed_conditions: list[str] = []
    false_alarm_rates: list[float] = []

    for cond, stats in per_condition.items():
        valid = stats["valid"]
        rate = (stats["anomaly_detected"] / valid) if valid > 0 else None
        mean_d = float(np.mean(stats["distances"])) if stats["distances"] else None
        entry = {
            "is_changed": stats["is_changed"],
            "valid_trials": valid,
            "invalid_trials": stats["invalid"],
            "anomaly_flag_count": stats["anomaly_detected"],
            "mean_shift_distance": None if mean_d is None else round(mean_d, 4),
        }
        if stats["is_changed"]:
            entry["sensitivity_tpr"] = None if rate is None else round(rate, 4)
            entry["false_negative_rate"] = None if rate is None else round(1.0 - rate, 4)
            entry["auroc_vs_unchanged"] = _compute_auroc(neg_scores, stats["distances"])
            if rate is not None and rate >= 0.85:
                detectable_conditions.append(cond)
            else:
                missed_conditions.append(cond)
        else:
            entry["false_alarm_rate_fpr"] = None if rate is None else round(rate, 4)
            if rate is not None:
                false_alarm_rates.append(rate)
        condition_summary[cond] = entry

    overall_fpr = round(float(np.mean(false_alarm_rates)), 4) if false_alarm_rates else None
    overall_auroc = _compute_auroc(neg_scores, pos_scores)

    if detectable_conditions and (overall_fpr is None or overall_fpr <= 0.20):
        verdict = "PARTIALLY_OR_FULLY_DETECTABLE_AT_TESTED_DOSES"
    elif overall_fpr is not None and overall_fpr > 0.20:
        verdict = "UNSTABLE_BASELINE_DRIFT_TOO_HIGH"
    else:
        verdict = "BELOW_DETECTION_FLOOR_CONTACT_HARDWARE_REQUIRED"

    return {
        "baseline_profile": baseline.to_dict(),
        "overall_false_alarm_rate": overall_fpr,
        "overall_auroc_changed_vs_unchanged": overall_auroc,
        "detectable_conditions_tpr_ge_85pct": detectable_conditions,
        "missed_conditions_tpr_lt_85pct": missed_conditions,
        "per_condition": condition_summary,
        "verdict": verdict,
        "safety_note": SAFETY_NEGATIVE_DISCLAIMER,
    }


def load_change_test_csv(csv_path: Path | str) -> tuple[list[ChangeTestTrial], list[str]]:
    """Load an exported Liquid Analyzer phone CSV annotated with `test_condition` & `is_changed`.

    Supports both standard iOS/Android Repeatability Gate CSV columns (`primary_peak_hz`,
    `container_centroid_hz`, `hf_scatter_db`, `decay_db_per_s`, `cavity_multipath_db`, `echo_return_db`)
    and ultrasonic bench CSV columns (`sound_speed_m_s`, `attenuation_np_m`, `impedance_mrayl`).
    """
    candidate_feature_cols = [
        "primary_peak_hz",
        "container_centroid_hz",
        "hf_scatter_db",
        "decay_db_per_s",
        "cavity_multipath_db",
        "echo_return_db",
        "sound_speed_m_s",
        "attenuation_np_m",
        "impedance_mrayl",
    ]
    trials: list[ChangeTestTrial] = []
    present_features: list[str] = []

    with Path(csv_path).open("r", encoding="utf-8", newline="") as f:
        reader = csv.DictReader(f)
        if not reader.fieldnames:
            raise ValueError("CSV file has no header row.")
        present_features = [c for c in candidate_feature_cols if c in reader.fieldnames]
        if not present_features:
            raise ValueError(
                f"CSV contains none of the recognized acoustic feature columns: {candidate_feature_cols}"
            )
        for idx, row in enumerate(reader, start=1):
            cond = (row.get("test_condition") or row.get("control_series_tag") or "UNLABELED").strip()
            raw_changed = (row.get("is_changed") or "").strip().lower()
            if raw_changed in {"1", "true", "yes", "y"}:
                is_changed = True
            elif raw_changed in {"0", "false", "no", "n"}:
                is_changed = False
            else:
                is_changed = cond.upper().startswith(("DOSE_", "SPIKE_", "SWAP", "CHANGED"))
            final_status = (row.get("final_status") or "").strip().upper()
            qc_passed = final_status not in {"INVALID_MEASUREMENT", "INVALID", "REJECTED_SIGNAL_QUALITY"}

            feats: dict[str, float] = {}
            for c in present_features:
                val_str = (row.get(c) or "").strip()
                if val_str:
                    feats[c] = float(val_str)
            if len(feats) == len(present_features):
                trials.append(
                    ChangeTestTrial(
                        trial_id=row.get("scan_num") or f"ROW_{idx}",
                        condition=cond,
                        is_changed=is_changed,
                        features=feats,
                        qc_passed=qc_passed,
                    )
                )
    return trials, present_features
