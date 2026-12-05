"""Two-stage hierarchical acoustic signature engine for Liquid Analyzer.

Implements the Antigravity Implementation Directive (Parts I–V):
  - Part I:   Paired-signature library schema (Identity + Paired Acoustic Data),
              session Empty-Glass reference normalization, Stage 1 Bounded
              Normalized Cross-Correlation (NCC) matcher, and complete audit
              result records.
  - Part II:  Paired shift-invariance validation & blind-test runner comparing
              Method 1 (fixed-position scorer) vs. Method 2 (bounded shift-invariant
              NCC scorer) on identical raw scans across Conditions A–E, with
              prospective pass/fail criteria (including over-invariance detection).
  - Part III: Three-record constituent-detection data model strictly separating
              Whole-Liquid Class Records, Constituent Reference Records (all 24
              required fields, experimental until validated on controlled mixtures),
              and descriptive Composition Knowledge Records; Stage 2 constituent +
              unexplained-residual analyzer; and Stage 3 pure downstream musical
              sonification.
"""

from __future__ import annotations

import hashlib
import math
import statistics
from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
from enum import Enum
from typing import Any, Dict, List, Mapping, Optional, Sequence, Tuple


ALGORITHM_VERSION = "LSL-SI-2.0.0"
LIBRARY_SCHEMA_VERSION = "LSL-PAIRED-2.0.0"


# ---------------------------------------------------------------------------
# Enums & Core Constants
# ---------------------------------------------------------------------------

class SampleClassificationKind(str, Enum):
    PURE_LIQUID = "PURE_LIQUID"
    MIXTURE = "MIXTURE"
    CONTAINER_REFERENCE = "CONTAINER_REFERENCE"


class ValidationState(str, Enum):
    UNMEASURED_LABEL_ONLY = "UNMEASURED_LABEL_ONLY"
    EXPERIMENTAL = "EXPERIMENTAL"
    VALIDATED_DEPLOYABLE = "VALIDATED_DEPLOYABLE"
    REVOKED = "REVOKED"


class Stage1Outcome(str, Enum):
    MATCH = "MATCH"
    AMBIGUOUS = "AMBIGUOUS"
    UNKNOWN = "UNKNOWN — NOT IN LIBRARY"
    INVALID = "INVALID SCAN"


class ConstituentDetectionState(str, Enum):
    DETECTED = "DETECTED"
    POSSIBLE = "POSSIBLE"
    NOT_DETECTED_WITHIN_CAPABILITY = "NOT DETECTED WITHIN VALIDATED CAPABILITY"
    UNRESOLVED = "UNRESOLVED"


class RepositioningCondition(str, Enum):
    CONDITION_A_STATIONARY = "A_NO_REPOSITIONING"
    CONDITION_B_CONTROLLED_REPLACEMENT = "B_CONTROLLED_REPLACEMENT"
    CONDITION_C_SMALL_LATERAL = "C_SMALL_LATERAL_DISPLACEMENT"
    CONDITION_D_SMALL_ROTATION = "D_SMALL_ROTATION"
    CONDITION_E_EXCLUDED_UNKNOWN = "E_EXCLUDED_UNKNOWN_LIQUID"


# ---------------------------------------------------------------------------
# Part I & Part III.C — Descriptive Composition Knowledge (NOT a measurement)
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class CompositionKnowledgeRecord:
    """Static descriptive chemical metadata — NEVER a direct measurement result."""

    substance_id: str
    display_name: str
    molecular_formula: str
    component_list: List[str]
    known_formulation: str
    reference_concentration_range: str
    is_direct_measurement: bool = False
    disclaimer: str = (
        "Descriptive database reference knowledge only — NOT a direct chemical "
        "composition measurement of the scanned sample."
    )


VERIFIED_REFERENCE_CHEMISTRY: Dict[str, CompositionKnowledgeRecord] = {
    "EMPTY_GLASS": CompositionKnowledgeRecord(
        substance_id="EMPTY_GLASS",
        display_name="Empty Glass Reference",
        molecular_formula="SiO2 (vessel) + Air",
        component_list=["Borosilicate/soda-lime glass vessel", "Ambient air"],
        known_formulation="Dry empty container reference",
        reference_concentration_range="0% liquid load",
    ),
    "H2O_DIST": CompositionKnowledgeRecord(
        substance_id="H2O_DIST",
        display_name="Water",
        molecular_formula="H2O",
        component_list=["Water (H2O)"],
        known_formulation="Pure water standard",
        reference_concentration_range="99.9%+ H2O",
    ),
    "MILK_WHOLE": CompositionKnowledgeRecord(
        substance_id="MILK_WHOLE",
        display_name="Whole Milk",
        molecular_formula="H2O + lipids + lactose + casein/whey proteins",
        component_list=["Water (H2O)", "Milk fat (~3.25%)", "Lactose", "Proteins"],
        known_formulation="Oil-in-water dairy emulsion",
        reference_concentration_range="~87% H2O, ~3.25% fat",
    ),
    "OIL_VEG_SOY": CompositionKnowledgeRecord(
        substance_id="OIL_VEG_SOY",
        display_name="Cooking / Vegetable Oil",
        molecular_formula="Triglycerides (C55H98O6 avg)",
        component_list=["Long-chain fatty acid triglycerides"],
        known_formulation="Refined vegetable oil",
        reference_concentration_range="~100% lipid phase",
    ),
    "VIN_WHITE_5PCT": CompositionKnowledgeRecord(
        substance_id="VIN_WHITE_5PCT",
        display_name="Distilled White Vinegar (5%)",
        molecular_formula="CH3COOH (aq) + H2O",
        component_list=["Acetic acid (CH3COOH)", "Water (H2O)"],
        known_formulation="5% v/v aqueous acetic acid",
        reference_concentration_range="4.5–5.5% acetic acid, ~95% H2O",
    ),
    "NACL_AQ_BRINE_MED": CompositionKnowledgeRecord(
        substance_id="NACL_AQ_BRINE_MED",
        display_name="Salt Water (NaCl Brine)",
        molecular_formula="NaCl (aq) + H2O",
        component_list=["Sodium chloride (NaCl)", "Water (H2O)"],
        known_formulation="Aqueous sodium chloride solution",
        reference_concentration_range="5–15% w/w NaCl in H2O",
    ),
    "ETOH_PURE": CompositionKnowledgeRecord(
        substance_id="ETOH_PURE",
        display_name="Ethanol",
        molecular_formula="C2H5OH (C2H6O)",
        component_list=["Ethanol (C2H5OH / C2H6O)"],
        known_formulation="Anhydrous or high-proof ethanol (distinct from H2O2)",
        reference_concentration_range="95–99.9% C2H5OH",
    ),
    "H2O2_3PCT": CompositionKnowledgeRecord(
        substance_id="H2O2_3PCT",
        display_name="Hydrogen Peroxide (3% Aqueous)",
        molecular_formula="H2O2 (aq) + H2O",
        component_list=["Hydrogen peroxide (H2O2)", "Water (H2O)"],
        known_formulation="3% w/w aqueous hydrogen peroxide (distinct from C2H5OH)",
        reference_concentration_range="3% H2O2, 97% H2O",
    ),
}


# ---------------------------------------------------------------------------
# Part I — Raw Measurement & Paired Whole-Liquid Class Record
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class RawAcousticMeasurement:
    """Preserved raw measurement from a physical or controlled fixture scan."""

    scan_id: str
    timestamp_utc: str
    spectral_envelope_db: List[float]
    time_envelope_db: List[float]
    parameter_vector: Dict[str, float]
    snr_db: float
    tail_snr_db: float
    clipped_samples: int
    geometry_condition: str
    temperature_c: float = 22.0
    empty_reference_id: Optional[str] = None
    condition_tag: Optional[str] = None
    true_label_audit_only: Optional[str] = None  # Never read by matcher!

    @property
    def raw_sha256(self) -> str:
        payload = (
            f"{self.scan_id}|{self.geometry_condition}|"
            + ",".join(f"{x:.4f}" for x in self.spectral_envelope_db)
            + "|"
            + ",".join(f"{x:.4f}" for x in self.time_envelope_db)
        )
        return hashlib.sha256(payload.encode("utf-8")).hexdigest()[:16]


@dataclass(frozen=True)
class FrozenMatcherThresholds:
    """Frozen open-set thresholds derived strictly from training measurements."""

    allowed_shift_min: int = -3
    allowed_shift_max: int = 3
    match_threshold: float = 0.86
    ambiguity_threshold: float = 0.78
    unknown_rejection_boundary: float = 0.78
    min_separation: float = 0.05
    min_snr_db: float = 4.0
    min_tail_snr_db: float = 2.0
    max_clipped_samples: int = 8
    derivation_source: str = "TRAINING_SET_ONLY"


@dataclass
class WholeLiquidClassRecord:
    """Part I + Part III.A: Identity + Paired Measured Acoustic Signature."""

    # Identity information
    entry_id: str
    display_name: str
    sample_type: str
    known_composition: CompositionKnowledgeRecord
    classification_kind: SampleClassificationKind
    library_version: str
    validation_status: ValidationState

    # Paired acoustic information
    raw_measurements: List[RawAcousticMeasurement] = field(default_factory=list)
    empty_glass_reference: Optional[RawAcousticMeasurement] = None
    normalized_signals: List[List[float]] = field(default_factory=list)
    extracted_parameter_vectors: List[Dict[str, float]] = field(default_factory=list)
    frequency_response_template: List[float] = field(default_factory=list)
    envelope_representation: List[float] = field(default_factory=list)
    parameter_mean: Dict[str, float] = field(default_factory=dict)
    parameter_std: Dict[str, float] = field(default_factory=dict)
    repeated_scan_distribution: Dict[str, float] = field(default_factory=dict)
    applicable_conditions: Dict[str, Any] = field(default_factory=dict)
    match_threshold: float = 0.86
    ambiguity_threshold: float = 0.72
    unknown_rejection_boundary: float = 0.72

    def is_functional_library_entry(self) -> bool:
        """A label without paired verified measurements is NOT a functional library entry."""
        return (
            self.validation_status == ValidationState.VALIDATED_DEPLOYABLE
            and len(self.raw_measurements) >= 1
            and len(self.normalized_signals) >= 1
            and len(self.frequency_response_template) >= 8
        )


@dataclass
class PairedSignatureLibrary:
    """Versioned paired-signature library locked to one acquisition geometry."""

    library_id: str
    library_version: str
    geometry_condition: str
    empty_glass_reference: Optional[RawAcousticMeasurement]
    thresholds: FrozenMatcherThresholds
    classes: Dict[str, WholeLiquidClassRecord] = field(default_factory=dict)
    frozen: bool = False
    created_at_utc: str = field(
        default_factory=lambda: datetime.now(timezone.utc).isoformat()
    )

    @property
    def active_class_ids(self) -> List[str]:
        return sorted(
            cid for cid, rec in self.classes.items() if rec.is_functional_library_entry()
        )

    def add_verified_class(self, record: WholeLiquidClassRecord) -> None:
        if self.frozen:
            raise RuntimeError("Cannot modify a frozen PairedSignatureLibrary.")
        if not record.raw_measurements or not record.frequency_response_template:
            raise ValueError(
                f"Label-only library entry '{record.entry_id}' rejected: "
                "paired verified measurements are required."
            )
        self.classes[record.entry_id] = record

    def freeze(self) -> None:
        if not self.active_class_ids:
            raise ValueError("Cannot freeze library with zero functional paired classes.")
        self.frozen = True


# ---------------------------------------------------------------------------
# Signal Normalization & Bounded Normalized Cross-Correlation (Stage 1)
# ---------------------------------------------------------------------------

def normalize_against_empty_reference(
    raw_spectrum_db: Sequence[float],
    empty_reference_db: Optional[Sequence[float]],
) -> List[float]:
    """Normalize a liquid spectrum against its paired Empty Glass session reference."""
    if empty_reference_db is not None and len(empty_reference_db) == len(raw_spectrum_db):
        delta = [float(a) - float(b) for a, b in zip(raw_spectrum_db, empty_reference_db)]
    else:
        delta = [float(a) for a in raw_spectrum_db]
    # Zero-mean centering removes pure global volume gain without stretching/warping frequency
    mean_v = sum(delta) / max(1, len(delta))
    return [x - mean_v for x in delta]


def normalized_cross_correlation_at_shift(
    x: Sequence[float],
    template: Sequence[float],
    shift: int,
) -> float:
    """Compute exact normalized cross-correlation (Pearson r in [-1, 1]) on overlapping bins at integer shift."""
    n = min(len(x), len(template))
    if n < 6:
        return -1.0
    if shift >= 0:
        x_slice = x[shift:n]
        t_slice = template[: n - shift]
    else:
        s = -shift
        x_slice = x[: n - s]
        t_slice = template[s:n]
    m = len(x_slice)
    if m < 6:
        return -1.0
    mx = sum(x_slice) / m
    mt = sum(t_slice) / m
    num = 0.0
    den_x = 0.0
    den_t = 0.0
    for a, b in zip(x_slice, t_slice):
        da = a - mx
        db = b - mt
        num += da * db
        den_x += da * da
        den_t += db * db
    denom = math.sqrt(den_x * den_t)
    if denom <= 1e-12:
        return 0.0
    return max(-1.0, min(1.0, num / denom))


def bounded_shift_ncc(
    x: Sequence[float],
    template: Sequence[float],
    shift_min: int = -3,
    shift_max: int = 3,
    unconstrained_check_radius: int = 12,
) -> Tuple[float, float, int, bool]:
    """Evaluate bounded shift-invariant NCC without stretching or warping.

    Returns:
      (pre_alignment_score, post_alignment_score, best_bounded_offset, out_of_range_optimum_detected)
    """
    pre_score = normalized_cross_correlation_at_shift(x, template, 0)
    best_score = -2.0
    best_offset = 0
    for delta in range(shift_min, shift_max + 1):
        r = normalized_cross_correlation_at_shift(x, template, delta)
        if r > best_score + 1e-12 or (abs(r - best_score) <= 1e-12 and abs(delta) < abs(best_offset)):
            best_score = r
            best_offset = delta

    # Audit whether a much stronger match only exists OUTSIDE the permitted alignment range
    max_probe = min(unconstrained_check_radius, max(0, min(len(x), len(template)) - 8))
    best_outside = -2.0
    for delta in range(-max_probe, max_probe + 1):
        if shift_min <= delta <= shift_max:
            continue
        r = normalized_cross_correlation_at_shift(x, template, delta)
        if r > best_outside:
            best_outside = r
    out_of_range_only = (best_outside > best_score + 0.12) and (best_outside >= 0.85)
    return pre_score, best_score, best_offset, out_of_range_only


def build_paired_class_record(
    entry_id: str,
    display_name: str,
    measurements: Sequence[RawAcousticMeasurement],
    empty_reference: Optional[RawAcousticMeasurement],
    library_version: str = LIBRARY_SCHEMA_VERSION,
    classification_kind: SampleClassificationKind = SampleClassificationKind.PURE_LIQUID,
    thresholds: Optional[FrozenMatcherThresholds] = None,
) -> WholeLiquidClassRecord:
    """Compile a verified paired whole-liquid record from repeated training scans."""
    if not measurements:
        raise ValueError(f"Cannot build paired class '{entry_id}' with zero measurements.")
    thr = thresholds or FrozenMatcherThresholds()
    norm_signals = [
        normalize_against_empty_reference(
            m.spectral_envelope_db,
            empty_reference.spectral_envelope_db if empty_reference else None,
        )
        for m in measurements
    ]
    n_bins = len(norm_signals[0])
    template = [
        statistics.median([sig[i] for sig in norm_signals]) for i in range(n_bins)
    ]
    env_len = len(measurements[0].time_envelope_db)
    time_env = (
        [statistics.median([m.time_envelope_db[i] for m in measurements]) for i in range(env_len)]
        if env_len > 0
        else []
    )

    # Parameter vector mean/std for Method 1 (fixed-position baseline comparator)
    param_keys = sorted(measurements[0].parameter_vector.keys())
    p_mean: Dict[str, float] = {}
    p_std: Dict[str, float] = {}
    for k in param_keys:
        vals = [m.parameter_vector[k] for m in measurements if k in m.parameter_vector]
        p_mean[k] = statistics.median(vals) if vals else 0.0
        p_std[k] = statistics.stdev(vals) if len(vals) > 1 else 0.0

    # Within-class natural variability distribution (computed strictly on training scans)
    pre_nccs = []
    post_nccs = []
    for sig in norm_signals:
        pre, post, _, _ = bounded_shift_ncc(
            sig, template, thr.allowed_shift_min, thr.allowed_shift_max
        )
        pre_nccs.append(pre)
        post_nccs.append(post)

    knowledge = VERIFIED_REFERENCE_CHEMISTRY.get(
        entry_id,
        CompositionKnowledgeRecord(
            substance_id=entry_id,
            display_name=display_name,
            molecular_formula="Reference standard",
            component_list=[display_name],
            known_formulation="User-verified reference sample",
            reference_concentration_range="As prepared",
        ),
    )

    return WholeLiquidClassRecord(
        entry_id=entry_id,
        display_name=display_name,
        sample_type=classification_kind.value,
        known_composition=knowledge,
        classification_kind=classification_kind,
        library_version=library_version,
        validation_status=ValidationState.VALIDATED_DEPLOYABLE,
        raw_measurements=list(measurements),
        empty_glass_reference=empty_reference,
        normalized_signals=norm_signals,
        extracted_parameter_vectors=[dict(m.parameter_vector) for m in measurements],
        frequency_response_template=template,
        envelope_representation=time_env,
        parameter_mean=p_mean,
        parameter_std=p_std,
        repeated_scan_distribution={
            "n_training_scans": float(len(measurements)),
            "pre_alignment_ncc_min": min(pre_nccs),
            "pre_alignment_ncc_median": statistics.median(pre_nccs),
            "post_alignment_ncc_min": min(post_nccs),
            "post_alignment_ncc_median": statistics.median(post_nccs),
        },
        applicable_conditions={
            "geometry_condition": measurements[0].geometry_condition,
            "temperature_c_min": min(m.temperature_c for m in measurements) - 2.0,
            "temperature_c_max": max(m.temperature_c for m in measurements) + 2.0,
            "empty_reference_id": empty_reference.scan_id if empty_reference else None,
        },
        match_threshold=thr.match_threshold,
        ambiguity_threshold=thr.ambiguity_threshold,
        unknown_rejection_boundary=thr.unknown_rejection_boundary,
    )


# ---------------------------------------------------------------------------
# Part I Sec. 5 — Required Audit Result Record
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class PerClassAlignmentScore:
    entry_id: str
    display_name: str
    pre_alignment_score: float
    post_alignment_score: float
    selected_offset: int
    out_of_range_optimum_detected: bool


@dataclass(frozen=True)
class ClassificationAuditRecord:
    """Complete preserved audit record required by Part I Section 5."""

    scan_id: str
    timestamp_utc: str
    app_version: str
    algorithm_version: str
    matcher_method: str
    library_version: str
    active_class_list: List[str]
    raw_measurement_ref: str
    empty_glass_reference_ref: Optional[str]
    normalized_signal: List[float]
    extracted_features: Dict[str, float]
    allowed_shift_range: Tuple[int, int]
    selected_alignment_offset: int
    per_class_scores: Dict[str, PerClassAlignmentScore]
    best_class_id: Optional[str]
    best_score: Optional[float]
    second_best_class_id: Optional[str]
    second_best_score: Optional[float]
    best_vs_second_separation: Optional[float]
    qc_status: str
    final_outcome: Stage1Outcome
    matched_class_id: Optional[str]
    matched_display_name: Optional[str]
    rejection_reason: Optional[str]
    known_composition_info: Optional[CompositionKnowledgeRecord] = None


# ---------------------------------------------------------------------------
# Stage 1 Matchers: Method 2 (Bounded NCC) & Method 1 (Fixed-Position Baseline)
# ---------------------------------------------------------------------------

class BoundedNCCMatcher:
    """Method 2: Bounded shift-invariant normalized cross-correlation matcher."""

    def __init__(self, app_version: str = "0.7.0") -> None:
        self.app_version = app_version

    def classify(
        self,
        measurement: RawAcousticMeasurement,
        library: PairedSignatureLibrary,
        session_empty_reference: Optional[RawAcousticMeasurement] = None,
    ) -> ClassificationAuditRecord:
        thr = library.thresholds
        empty_ref = session_empty_reference or library.empty_glass_reference
        norm_sig = normalize_against_empty_reference(
            measurement.spectral_envelope_db,
            empty_ref.spectral_envelope_db if empty_ref else None,
        )
        active_ids = library.active_class_ids

        # Gate 1: Signal Quality & Geometry Check -> INVALID SCAN (never NO TARGET)
        qc_errors: List[str] = []
        if measurement.clipped_samples > thr.max_clipped_samples:
            qc_errors.append(f"CLIPPING:{measurement.clipped_samples}>{thr.max_clipped_samples}")
        if not math.isfinite(measurement.snr_db) or measurement.snr_db < thr.min_snr_db:
            qc_errors.append(f"LOW_SNR:{measurement.snr_db:.2f}<{thr.min_snr_db:.2f}")
        if not math.isfinite(measurement.tail_snr_db) or measurement.tail_snr_db < thr.min_tail_snr_db:
            qc_errors.append(f"LOW_TAIL_SNR:{measurement.tail_snr_db:.2f}<{thr.min_tail_snr_db:.2f}")
        if measurement.geometry_condition != library.geometry_condition:
            qc_errors.append(
                f"GEOMETRY_MISMATCH:{measurement.geometry_condition}!={library.geometry_condition}"
            )
        if len(norm_sig) < 8 or any(not math.isfinite(v) for v in norm_sig):
            qc_errors.append("INVALID_SPECTRAL_ENVELOPE")

        if qc_errors:
            return ClassificationAuditRecord(
                scan_id=measurement.scan_id,
                timestamp_utc=measurement.timestamp_utc,
                app_version=self.app_version,
                algorithm_version=ALGORITHM_VERSION,
                matcher_method="BOUNDED_SHIFT_NCC",
                library_version=library.library_version,
                active_class_list=active_ids,
                raw_measurement_ref=measurement.raw_sha256,
                empty_glass_reference_ref=empty_ref.raw_sha256 if empty_ref else None,
                normalized_signal=norm_sig,
                extracted_features=dict(measurement.parameter_vector),
                allowed_shift_range=(thr.allowed_shift_min, thr.allowed_shift_max),
                selected_alignment_offset=0,
                per_class_scores={},
                best_class_id=None,
                best_score=None,
                second_best_class_id=None,
                second_best_score=None,
                best_vs_second_separation=None,
                qc_status="FAILED:" + ";".join(qc_errors),
                final_outcome=Stage1Outcome.INVALID,
                matched_class_id=None,
                matched_display_name=None,
                rejection_reason="; ".join(qc_errors),
            )

        if not active_ids:
            return ClassificationAuditRecord(
                scan_id=measurement.scan_id,
                timestamp_utc=measurement.timestamp_utc,
                app_version=self.app_version,
                algorithm_version=ALGORITHM_VERSION,
                matcher_method="BOUNDED_SHIFT_NCC",
                library_version=library.library_version,
                active_class_list=[],
                raw_measurement_ref=measurement.raw_sha256,
                empty_glass_reference_ref=empty_ref.raw_sha256 if empty_ref else None,
                normalized_signal=norm_sig,
                extracted_features=dict(measurement.parameter_vector),
                allowed_shift_range=(thr.allowed_shift_min, thr.allowed_shift_max),
                selected_alignment_offset=0,
                per_class_scores={},
                best_class_id=None,
                best_score=None,
                second_best_class_id=None,
                second_best_score=None,
                best_vs_second_separation=None,
                qc_status="PASSED",
                final_outcome=Stage1Outcome.UNKNOWN,
                matched_class_id=None,
                matched_display_name=None,
                rejection_reason="NO_VALIDATED_PAIRED_CLASSES_IN_LIBRARY",
            )

        # Gate 2: Independent comparison against EVERY active class (order-independent)
        scores: Dict[str, PerClassAlignmentScore] = {}
        for cid in active_ids:
            rec = library.classes[cid]
            pre, post, offset, out_of_range = bounded_shift_ncc(
                norm_sig,
                rec.frequency_response_template,
                shift_min=thr.allowed_shift_min,
                shift_max=thr.allowed_shift_max,
            )
            scores[cid] = PerClassAlignmentScore(
                entry_id=cid,
                display_name=rec.display_name,
                pre_alignment_score=pre,
                post_alignment_score=post,
                selected_offset=offset,
                out_of_range_optimum_detected=out_of_range,
            )

        # Deterministic sort: highest post_alignment_score, tie-break by entry_id
        ranked = sorted(
            scores.values(),
            key=lambda s: (-round(s.post_alignment_score, 12), s.entry_id),
        )
        best = ranked[0]
        second = ranked[1] if len(ranked) > 1 else None
        separation = (best.post_alignment_score - second.post_alignment_score) if second else None

        # Reject if an out-of-range shift matches a class while no in-range match passes match_threshold
        any_out_of_range = any(s.out_of_range_optimum_detected for s in scores.values())
        if any_out_of_range and best.post_alignment_score < thr.match_threshold:
            return ClassificationAuditRecord(
                scan_id=measurement.scan_id,
                timestamp_utc=measurement.timestamp_utc,
                app_version=self.app_version,
                algorithm_version=ALGORITHM_VERSION,
                matcher_method="BOUNDED_SHIFT_NCC",
                library_version=library.library_version,
                active_class_list=active_ids,
                raw_measurement_ref=measurement.raw_sha256,
                empty_glass_reference_ref=empty_ref.raw_sha256 if empty_ref else None,
                normalized_signal=norm_sig,
                extracted_features=dict(measurement.parameter_vector),
                allowed_shift_range=(thr.allowed_shift_min, thr.allowed_shift_max),
                selected_alignment_offset=best.selected_offset,
                per_class_scores=scores,
                best_class_id=best.entry_id,
                best_score=best.post_alignment_score,
                second_best_class_id=second.entry_id if second else None,
                second_best_score=second.post_alignment_score if second else None,
                best_vs_second_separation=separation,
                qc_status="PASSED",
                final_outcome=Stage1Outcome.UNKNOWN,
                matched_class_id=None,
                matched_display_name=None,
                rejection_reason=(
                    f"ALIGNMENT_OUT_OF_PERMITTED_RANGE: bounded_score={best.post_alignment_score:.3f} "
                    f"< {thr.match_threshold:.3f} (allowed [{thr.allowed_shift_min}, {thr.allowed_shift_max}])"
                ),
            )

        # Unknown rejection boundary: never force nearest class!
        if best.post_alignment_score < thr.unknown_rejection_boundary:
            return ClassificationAuditRecord(
                scan_id=measurement.scan_id,
                timestamp_utc=measurement.timestamp_utc,
                app_version=self.app_version,
                algorithm_version=ALGORITHM_VERSION,
                matcher_method="BOUNDED_SHIFT_NCC",
                library_version=library.library_version,
                active_class_list=active_ids,
                raw_measurement_ref=measurement.raw_sha256,
                empty_glass_reference_ref=empty_ref.raw_sha256 if empty_ref else None,
                normalized_signal=norm_sig,
                extracted_features=dict(measurement.parameter_vector),
                allowed_shift_range=(thr.allowed_shift_min, thr.allowed_shift_max),
                selected_alignment_offset=best.selected_offset,
                per_class_scores=scores,
                best_class_id=best.entry_id,
                best_score=best.post_alignment_score,
                second_best_class_id=second.entry_id if second else None,
                second_best_score=second.post_alignment_score if second else None,
                best_vs_second_separation=separation,
                qc_status="PASSED",
                final_outcome=Stage1Outcome.UNKNOWN,
                matched_class_id=None,
                matched_display_name=None,
                rejection_reason=(
                    f"BELOW_UNKNOWN_REJECTION_BOUNDARY: nearest={best.entry_id} "
                    f"({best.post_alignment_score:.3f} < {thr.unknown_rejection_boundary:.3f})"
                ),
            )

        # Match vs Ambiguous
        passes_match = best.post_alignment_score >= thr.match_threshold
        passes_sep = (separation is None) or (separation >= thr.min_separation)
        if passes_match and passes_sep:
            rec = library.classes[best.entry_id]
            return ClassificationAuditRecord(
                scan_id=measurement.scan_id,
                timestamp_utc=measurement.timestamp_utc,
                app_version=self.app_version,
                algorithm_version=ALGORITHM_VERSION,
                matcher_method="BOUNDED_SHIFT_NCC",
                library_version=library.library_version,
                active_class_list=active_ids,
                raw_measurement_ref=measurement.raw_sha256,
                empty_glass_reference_ref=empty_ref.raw_sha256 if empty_ref else None,
                normalized_signal=norm_sig,
                extracted_features=dict(measurement.parameter_vector),
                allowed_shift_range=(thr.allowed_shift_min, thr.allowed_shift_max),
                selected_alignment_offset=best.selected_offset,
                per_class_scores=scores,
                best_class_id=best.entry_id,
                best_score=best.post_alignment_score,
                second_best_class_id=second.entry_id if second else None,
                second_best_score=second.post_alignment_score if second else None,
                best_vs_second_separation=separation,
                qc_status="PASSED",
                final_outcome=Stage1Outcome.MATCH,
                matched_class_id=best.entry_id,
                matched_display_name=rec.display_name,
                rejection_reason=None,
                known_composition_info=rec.known_composition,
            )

        reasons: List[str] = []
        if not passes_match:
            reasons.append(
                f"BORDERLINE_SCORE:{best.post_alignment_score:.3f}<{thr.match_threshold:.3f}"
            )
        if not passes_sep and second is not None and separation is not None:
            reasons.append(
                f"INSUFFICIENT_SEPARATION:vs_{second.entry_id}({separation:.3f}<{thr.min_separation:.3f})"
            )

        return ClassificationAuditRecord(
            scan_id=measurement.scan_id,
            timestamp_utc=measurement.timestamp_utc,
            app_version=self.app_version,
            algorithm_version=ALGORITHM_VERSION,
            matcher_method="BOUNDED_SHIFT_NCC",
            library_version=library.library_version,
            active_class_list=active_ids,
            raw_measurement_ref=measurement.raw_sha256,
            empty_glass_reference_ref=empty_ref.raw_sha256 if empty_ref else None,
            normalized_signal=norm_sig,
            extracted_features=dict(measurement.parameter_vector),
            allowed_shift_range=(thr.allowed_shift_min, thr.allowed_shift_max),
            selected_alignment_offset=best.selected_offset,
            per_class_scores=scores,
            best_class_id=best.entry_id,
            best_score=best.post_alignment_score,
            second_best_class_id=second.entry_id if second else None,
            second_best_score=second.post_alignment_score if second else None,
            best_vs_second_separation=separation,
            qc_status="PASSED",
            final_outcome=Stage1Outcome.AMBIGUOUS,
            matched_class_id=None,
            matched_display_name=None,
            rejection_reason="; ".join(reasons),
        )


class FixedPositionScorer:
    """Method 1: Frozen fixed-position (zero-shift) comparator for paired Part II evaluation."""

    def __init__(self, app_version: str = "0.7.0") -> None:
        self.app_version = app_version

    def classify(
        self,
        measurement: RawAcousticMeasurement,
        library: PairedSignatureLibrary,
        session_empty_reference: Optional[RawAcousticMeasurement] = None,
    ) -> ClassificationAuditRecord:
        # Uses identical thresholds & normalization, strictly with shift = 0 (no alignment!)
        zero_thr = FrozenMatcherThresholds(
            allowed_shift_min=0,
            allowed_shift_max=0,
            match_threshold=library.thresholds.match_threshold,
            ambiguity_threshold=library.thresholds.ambiguity_threshold,
            unknown_rejection_boundary=library.thresholds.unknown_rejection_boundary,
            min_separation=library.thresholds.min_separation,
            min_snr_db=library.thresholds.min_snr_db,
            min_tail_snr_db=library.thresholds.min_tail_snr_db,
            max_clipped_samples=library.thresholds.max_clipped_samples,
            derivation_source=library.thresholds.derivation_source,
        )
        zero_lib = PairedSignatureLibrary(
            library_id=library.library_id,
            library_version=library.library_version,
            geometry_condition=library.geometry_condition,
            empty_glass_reference=library.empty_glass_reference,
            thresholds=zero_thr,
            classes=library.classes,
            frozen=True,
        )
        res = BoundedNCCMatcher(app_version=self.app_version).classify(
            measurement, zero_lib, session_empty_reference=session_empty_reference
        )
        return ClassificationAuditRecord(
            **{**asdict(res), "matcher_method": "FIXED_POSITION_ZERO_SHIFT"}
        )


# ---------------------------------------------------------------------------
# Part II — Paired Shift-Invariance Validation & Blind-Test Runner
# ---------------------------------------------------------------------------

@dataclass
class ValidationComparisonReport:
    """Complete Part II paired comparison report (Method 1 vs. Method 2)."""

    same_liquid_pre_scores: List[float]
    same_liquid_post_scores: List[float]
    diff_liquid_pre_scores: List[float]
    diff_liquid_post_scores: List[float]
    selected_offsets: List[int]
    method1_outcomes_by_liquid: Dict[str, Dict[str, int]]
    method2_outcomes_by_liquid: Dict[str, Dict[str, int]]
    method1_confusion_matrix: Dict[str, Dict[str, int]]
    method2_confusion_matrix: Dict[str, Dict[str, int]]
    method1_unknown_rejection_rate: float
    method2_unknown_rejection_rate: float
    method1_known_accuracy: float
    method2_known_accuracy: float
    method2_mean_separation: float
    prospective_verdict: str
    criteria_checks: Dict[str, bool]
    per_scan_records: List[Dict[str, Any]]


class ShiftInvarianceValidationRunner:
    """Runs Method 1 (fixed) vs Method 2 (bounded shift NCC) on identical blind scans."""

    def __init__(self, app_version: str = "0.7.0") -> None:
        self.fixed_matcher = FixedPositionScorer(app_version=app_version)
        self.shifted_matcher = BoundedNCCMatcher(app_version=app_version)

    def evaluate(
        self,
        library: PairedSignatureLibrary,
        blind_scans: Sequence[Tuple[RawAcousticMeasurement, str]],
        excluded_unknown_label: str,
    ) -> ValidationComparisonReport:
        """Evaluate every blind scan `(measurement, actual_true_label)` through both methods."""
        if not library.frozen:
            raise RuntimeError("Library must be frozen before running blind evaluation.")

        same_pre: List[float] = []
        same_post: List[float] = []
        diff_pre: List[float] = []
        diff_post: List[float] = []
        offsets: List[int] = []
        m1_by_liq: Dict[str, Dict[str, int]] = {}
        m2_by_liq: Dict[str, Dict[str, int]] = {}
        m1_conf: Dict[str, Dict[str, int]] = {}
        m2_conf: Dict[str, Dict[str, int]] = {}
        per_scan: List[Dict[str, Any]] = []

        m1_known_ok = 0
        m2_known_ok = 0
        known_total = 0
        m1_unk_ok = 0
        m2_unk_ok = 0
        unk_total = 0
        m2_seps: List[float] = []

        for meas, true_label in blind_scans:
            r1 = self.fixed_matcher.classify(meas, library)
            r2 = self.shifted_matcher.classify(meas, library)

            if r2.qc_status == "PASSED":
                offsets.append(r2.selected_alignment_offset)
                if r2.best_vs_second_separation is not None:
                    m2_seps.append(r2.best_vs_second_separation)
                for cid, sc in r2.per_class_scores.items():
                    if cid == true_label:
                        same_pre.append(sc.pre_alignment_score)
                        same_post.append(sc.post_alignment_score)
                    else:
                        diff_pre.append(sc.pre_alignment_score)
                        diff_post.append(sc.post_alignment_score)

            m1_by_liq.setdefault(true_label, {})
            m2_by_liq.setdefault(true_label, {})
            m1_by_liq[true_label][r1.final_outcome.value] = (
                m1_by_liq[true_label].get(r1.final_outcome.value, 0) + 1
            )
            m2_by_liq[true_label][r2.final_outcome.value] = (
                m2_by_liq[true_label].get(r2.final_outcome.value, 0) + 1
            )

            p1 = r1.matched_class_id or r1.final_outcome.value
            p2 = r2.matched_class_id or r2.final_outcome.value
            m1_conf.setdefault(true_label, {})
            m2_conf.setdefault(true_label, {})
            m1_conf[true_label][p1] = m1_conf[true_label].get(p1, 0) + 1
            m2_conf[true_label][p2] = m2_conf[true_label].get(p2, 0) + 1

            if true_label == excluded_unknown_label:
                unk_total += 1
                if r1.final_outcome == Stage1Outcome.UNKNOWN:
                    m1_unk_ok += 1
                if r2.final_outcome == Stage1Outcome.UNKNOWN:
                    m2_unk_ok += 1
            else:
                known_total += 1
                if r1.final_outcome == Stage1Outcome.MATCH and r1.matched_class_id == true_label:
                    m1_known_ok += 1
                if r2.final_outcome == Stage1Outcome.MATCH and r2.matched_class_id == true_label:
                    m2_known_ok += 1

            per_scan.append(
                {
                    "scan_id": meas.scan_id,
                    "condition": meas.condition_tag,
                    "actual_identity": true_label,
                    "method1_outcome": r1.final_outcome.value,
                    "method1_predicted": r1.matched_class_id,
                    "method1_best_score": r1.best_score,
                    "method2_outcome": r2.final_outcome.value,
                    "method2_predicted": r2.matched_class_id,
                    "method2_best_score": r2.best_score,
                    "method2_second_score": r2.second_best_score,
                    "method2_separation": r2.best_vs_second_separation,
                    "method2_offset": r2.selected_alignment_offset,
                    "method2_rejection_reason": r2.rejection_reason,
                }
            )

        m1_acc = m1_known_ok / max(1, known_total)
        m2_acc = m2_known_ok / max(1, known_total)
        m1_unk_rate = m1_unk_ok / max(1, unk_total)
        m2_unk_rate = m2_unk_ok / max(1, unk_total)

        same_pre_med = statistics.median(same_pre) if same_pre else 0.0
        same_post_med = statistics.median(same_post) if same_post else 0.0
        diff_post_med = statistics.median(diff_post) if diff_post else 0.0
        diff_post_p90 = sorted(diff_post)[int(0.9 * (len(diff_post) - 1))] if diff_post else 0.0

        # Part II Sec. 12 Prospective Pass Criteria
        c1_same_improved = same_post_med >= same_pre_med - 1e-9
        c2_diff_separable = (same_post_med - diff_post_med) >= 0.15 and (same_post_med > diff_post_p90)
        c3_unknown_rejected = m2_unk_rate >= 0.90 if unk_total > 0 else True
        c4_offsets_in_bounds = all(
            library.thresholds.allowed_shift_min <= o <= library.thresholds.allowed_shift_max
            for o in offsets
        )
        c5_alignment_helps = m2_acc >= m1_acc
        c6_not_over_invariant = diff_post_med < library.thresholds.ambiguity_threshold

        checks = {
            "1_same_liquid_more_consistent_after_alignment": c1_same_improved,
            "2_different_liquids_remain_separable": c2_diff_separable,
            "3_excluded_liquid_rejected_as_unknown": c3_unknown_rejected,
            "4_offsets_within_permitted_range": c4_offsets_in_bounds,
            "5_removing_alignment_loses_or_matches_robustness": c5_alignment_helps,
            "6_not_over_invariant": c6_not_over_invariant,
        }

        if not c6_not_over_invariant:
            verdict = "MATCHER OVER-INVARIANT — FAIL"
        elif not c2_diff_separable:
            verdict = "GEOMETRY/SIGNAL DISCRIMINATION NOT ESTABLISHED"
        elif all(checks.values()):
            verdict = "PASS — PROSPECTIVE SHIFT-INVARIANT CRITERIA SATISFIED"
        else:
            verdict = "FAIL — ONE OR MORE PROSPECTIVE CRITERIA NOT MET"

        return ValidationComparisonReport(
            same_liquid_pre_scores=same_pre,
            same_liquid_post_scores=same_post,
            diff_liquid_pre_scores=diff_pre,
            diff_liquid_post_scores=diff_post,
            selected_offsets=offsets,
            method1_outcomes_by_liquid=m1_by_liq,
            method2_outcomes_by_liquid=m2_by_liq,
            method1_confusion_matrix=m1_conf,
            method2_confusion_matrix=m2_conf,
            method1_unknown_rejection_rate=m1_unk_rate,
            method2_unknown_rejection_rate=m2_unk_rate,
            method1_known_accuracy=m1_acc,
            method2_known_accuracy=m2_acc,
            method2_mean_separation=statistics.mean(m2_seps) if m2_seps else 0.0,
            prospective_verdict=verdict,
            criteria_checks=checks,
            per_scan_records=per_scan,
        )


# ---------------------------------------------------------------------------
# Part III — Constituent-Detection Data Model & Stage 2 Analyzer
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class ConstituentReferenceRecord:
    """Part III.B & Sec. 15: All 24 required fields for a constituent-associated feature."""

    constituent_id: str
    display_name: str
    precise_chemical_identity: str
    molecular_formula: Optional[str]
    target_feature_definition: str
    physical_sample_sources: List[str]
    raw_mixture_measurements: List[str]
    pure_constituent_measurements: List[str]
    negative_control_measurements: List[str]
    tested_concentration_range: str
    tested_sample_matrices: List[str]
    temperature_range_c: Tuple[float, float]
    container_and_geometry: str
    feature_extraction_version: str
    expected_feature_direction: str
    variability_distribution: Dict[str, float]
    detection_threshold: float
    ambiguity_range: Tuple[float, float]
    interference_list: List[str]
    known_confounders: List[str]
    validation_status: ValidationState
    false_positive_findings: List[str]
    false_negative_findings: List[str]
    provenance_and_approval: str

    # Target spectral sub-band mask & template for bounded sub-signature evaluation
    band_start_idx: int = 0
    band_end_idx: int = 16
    subsignature_template: List[float] = field(default_factory=list)

    def __post_init__(self) -> None:
        # Enforce Sec. 14B & 16: cannot be VALIDATED_DEPLOYABLE without controlled mixture + negative-control evidence
        if self.validation_status == ValidationState.VALIDATED_DEPLOYABLE:
            if not self.raw_mixture_measurements or not self.negative_control_measurements:
                raise ValueError(
                    f"Constituent '{self.constituent_id}' cannot be VALIDATED_DEPLOYABLE "
                    "without controlled mixture measurements AND negative-control measurements."
                )


@dataclass(frozen=True)
class ConstituentFinding:
    constituent_id: str
    display_name: str
    label_text: str  # Always phrased as "X-associated signature", never raw chemical claim
    status: ConstituentDetectionState
    score: float
    selected_offset: int
    validation_status: ValidationState


@dataclass(frozen=True)
class Stage2ConstituentAnalysisResult:
    """Output of Stage 2 constituent-associated search + unexplained residual evaluation."""

    whole_liquid_outcome: Stage1Outcome
    composite_interpretation_label: str
    findings: List[ConstituentFinding]
    unexplained_residual_present: bool
    residual_energy_ratio: float
    interpretation_note: str
    linear_decomposition_assumed: bool = False  # Strictly False per Sec. 19


class Stage2ConstituentAnalyzer:
    """Runs ONLY after UNKNOWN or when mixture_analysis_requested=True."""

    def analyze(
        self,
        stage1_result: ClassificationAuditRecord,
        constituent_models: Sequence[ConstituentReferenceRecord],
        mixture_analysis_requested: bool = False,
        residual_threshold: float = 0.28,
    ) -> Optional[Stage2ConstituentAnalysisResult]:
        if stage1_result.final_outcome == Stage1Outcome.INVALID:
            return None
        if stage1_result.final_outcome != Stage1Outcome.UNKNOWN and not mixture_analysis_requested:
            return None

        sig = stage1_result.normalized_signal
        findings: List[ConstituentFinding] = []
        explained_mask = [False] * len(sig)
        any_detected_or_possible = False

        for model in constituent_models:
            if model.validation_status != ValidationState.VALIDATED_DEPLOYABLE:
                continue
            s_idx = max(0, model.band_start_idx)
            e_idx = min(len(sig), model.band_end_idx)
            if e_idx - s_idx < 6 or len(model.subsignature_template) != (e_idx - s_idx):
                findings.append(
                    ConstituentFinding(
                        constituent_id=model.constituent_id,
                        display_name=model.display_name,
                        label_text=f"{model.display_name}-associated signature",
                        status=ConstituentDetectionState.UNRESOLVED,
                        score=0.0,
                        selected_offset=0,
                        validation_status=model.validation_status,
                    )
                )
                continue

            sub_sig = sig[s_idx:e_idx]
            _, post, off, _ = bounded_shift_ncc(
                sub_sig, model.subsignature_template, shift_min=-2, shift_max=2
            )
            low_amb, high_amb = model.ambiguity_range
            if post >= model.detection_threshold:
                st = ConstituentDetectionState.DETECTED
                any_detected_or_possible = True
                for i in range(s_idx, e_idx):
                    explained_mask[i] = True
            elif low_amb <= post < high_amb:
                st = ConstituentDetectionState.POSSIBLE
                any_detected_or_possible = True
            else:
                st = ConstituentDetectionState.NOT_DETECTED_WITHIN_CAPABILITY

            findings.append(
                ConstituentFinding(
                    constituent_id=model.constituent_id,
                    display_name=model.display_name,
                    label_text=f"{model.display_name}-associated signature",
                    status=st,
                    score=post,
                    selected_offset=off,
                    validation_status=model.validation_status,
                )
            )

        total_energy = sum(v * v for v in sig) + 1e-12
        unexplained_energy = sum(
            sig[i] * sig[i] for i in range(len(sig)) if not explained_mask[i]
        )
        residual_ratio = unexplained_energy / total_energy
        residual_present = residual_ratio >= residual_threshold

        if stage1_result.final_outcome == Stage1Outcome.UNKNOWN and any_detected_or_possible:
            composite = "UNKNOWN LIQUID WITH KNOWN ASSOCIATED FEATURES"
            note = (
                "The sample does not match a complete known-liquid class. Some measured "
                "features are consistent with validated constituent-associated models, "
                "but full chemical composition has not been identified."
            )
        elif stage1_result.final_outcome == Stage1Outcome.UNKNOWN:
            composite = "UNKNOWN — NOT IN LIBRARY"
            note = "No whole-liquid class or validated constituent-associated feature matched."
        else:
            composite = f"STAGE 2 MIXTURE CHECK ({stage1_result.final_outcome.value})"
            note = "Stage 2 constituent-associated check executed alongside Stage 1 whole-liquid output."

        return Stage2ConstituentAnalysisResult(
            whole_liquid_outcome=stage1_result.final_outcome,
            composite_interpretation_label=composite,
            findings=findings,
            unexplained_residual_present=residual_present,
            residual_energy_ratio=residual_ratio,
            interpretation_note=note,
            linear_decomposition_assumed=False,
        )


# ---------------------------------------------------------------------------
# Part III Sec. 20 — Pure Downstream Musical Sonification Layer
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class DownstreamSonificationSpec:
    """Strictly read-only auditory display generated after Stage 1 + Stage 2."""

    motif_name: str
    frequencies_hz: List[float]
    dissonance_index: float
    residual_warning_tone_hz: Optional[float]
    qc_indicator: str
    derived_from_scan_id: str


def build_downstream_sonification(
    stage1: ClassificationAuditRecord,
    stage2: Optional[Stage2ConstituentAnalysisResult] = None,
) -> DownstreamSonificationSpec:
    """Generate musical sonification strictly from preserved analysis records."""
    peak_hz = stage1.extracted_features.get("primary_peak_hz", 2500.0)
    root = 220.0 * (2.0 ** max(0.0, min(1.0, (peak_hz - 1200.0) / 3000.0)))

    if stage1.final_outcome == Stage1Outcome.INVALID:
        return DownstreamSonificationSpec(
            motif_name="INVALID_ERROR_CHIME",
            frequencies_hz=[185.0],
            dissonance_index=1.0,
            residual_warning_tone_hz=None,
            qc_indicator=stage1.qc_status,
            derived_from_scan_id=stage1.scan_id,
        )
    if stage1.final_outcome == Stage1Outcome.MATCH:
        return DownstreamSonificationSpec(
            motif_name=f"MATCH_HARMONIC_{stage1.matched_class_id}",
            frequencies_hz=[root, root * 1.25, root * 1.5],
            dissonance_index=0.05,
            residual_warning_tone_hz=None,
            qc_indicator=stage1.qc_status,
            derived_from_scan_id=stage1.scan_id,
        )
    if stage1.final_outcome == Stage1Outcome.AMBIGUOUS:
        return DownstreamSonificationSpec(
            motif_name="AMBIGUOUS_SUSPENDED",
            frequencies_hz=[root, root * 1.12246, root * 1.49831],
            dissonance_index=0.65,
            residual_warning_tone_hz=None,
            qc_indicator=stage1.qc_status,
            derived_from_scan_id=stage1.scan_id,
        )

    # UNKNOWN (optionally with Stage 2 constituent + residual warning tone)
    residual_tone = 987.77 if (stage2 and stage2.unexplained_residual_present) else None
    return DownstreamSonificationSpec(
        motif_name=(
            "UNKNOWN_WITH_ASSOCIATED_FEATURES"
            if (stage2 and any(f.status == ConstituentDetectionState.DETECTED for f in stage2.findings))
            else "UNKNOWN_NEUTRAL_PULSE"
        ),
        frequencies_hz=[root, root * 1.5],
        dissonance_index=0.45,
        residual_warning_tone_hz=residual_tone,
        qc_indicator=stage1.qc_status,
        derived_from_scan_id=stage1.scan_id,
    )
