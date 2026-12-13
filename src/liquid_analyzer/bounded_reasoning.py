"""Slice 1 Bounded Reasoning, Evidence, Channel A/B Provenance & Explanation Layer.

Scope & Governance Contract:
- Exact Python parity implementation of `BoundedReasoningLayer.swift` inside `chemical-sound`.
- Strictly NON-LEARNING software scaffolding for `LA-INTERPRETATION-AND-LEARNING-PROTOCOL-v0.2`
  (Parent SHA-256: `e88e2259b278b98a53a17265e44d97e4e0781a5fd4efb6c264274eb381e693ef`)
  and `LA-ACOUSTIC-CHANNEL-ADDENDUM-001` (`DESIGN ONLY`).
- Zero Store B mutation/DAG persistence, zero Store C persistence, zero Gate 1-9 admission execution,
  zero Core ML updates, zero threshold/weight edits, and zero ultrasonic hardware control.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass, field
from typing import Any

from .library_comparator import (
    AppliedThresholds,
    LiquidProfileLibrary,
    LiquidReading,
    SingleReadingDecision,
    evaluate_single_reading,
)

SLICE1_SCHEMA_VERSION = "LA-SLICE1-REASONING-1.0"
PROTOCOL_PARENT_VERSION = "LA-INTERPRETATION-AND-LEARNING-PROTOCOL-v0.2"
PROTOCOL_PARENT_SHA256 = "e88e2259b278b98a53a17265e44d97e4e0781a5fd4efb6c264274eb381e693ef"
CHANNEL_ADDENDUM_ID = "LA-ACOUSTIC-CHANNEL-ADDENDUM-001"
DISABLED_LEARNING_BANNER = "DISABLED_SLICE1_NON_LEARNING"

EVIDENCE_STATES = frozenset(
    {
        "VALID",
        "DEGRADED",
        "MISSING",
        "CONTEXT_UNRESOLVED",
        "CONTRADICTORY",
    }
)

INTERPRETATION_STATES = frozenset(
    {
        "IDENTIFIED",
        "RESEMBLES",
        "AMBIGUOUS",
        "UNKNOWN",
        "REPEATED UNKNOWN",
        "CONTEXT CHANGE",
        "MEASUREMENT DEGRADED",
        "INSUFFICIENT EVIDENCE",
        "CONFLICTING EVIDENCE",
    }
)

ACOUSTIC_CHANNEL_KINDS = frozenset({"CHANNEL_A_AIRBORNE", "CHANNEL_B_STRUCTURAL_CONTACT"})
COUPLING_QUALITY_STATES = frozenset({"QUALIFIED", "DEGRADED", "UNRESOLVED", "CONTRADICTORY", "NOT_EVALUATED"})
CROSS_CHANNEL_AGREEMENTS = frozenset(
    {"SINGLE_CHANNEL_A_ONLY", "AGREEING", "DISAGREEING", "UNRESOLVED", "MISSING_CHANNEL_A"}
)


@dataclass(frozen=True)
class ConfidenceVector:
    """Visible 5-dimensional evidence vector (`Integrity | Completeness | ClassFit | Separation | Contradiction`).

    Intentionally carries NO sixth scalar confidence percentage or composite probability.
    """

    integrity: str
    completeness: str
    class_fit: str
    separation: str
    contradiction: str

    @property
    def derived_support_tier(self) -> str:
        if self.integrity == "DEGRADED" or self.completeness == "INSUFFICIENT_REQUIRED":
            return "INSUFFICIENT EVIDENCE"
        if (
            self.contradiction == "CRITICAL_CONFLICT"
            or self.separation == "OVERLAPPING"
            or self.class_fit == "OUT_OF_DISTRIBUTION"
        ):
            return "LOW EVIDENCE SUPPORT"
        if self.class_fit == "NOT_EVALUATED":
            return "INSUFFICIENT EVIDENCE"
        if (
            self.integrity == "PASS"
            and self.completeness == "COMPLETE"
            and self.class_fit == "CORE_IN_DISTRIBUTION"
            and self.separation == "CLEAR"
            and self.contradiction == "NONE"
        ):
            return "HIGH EVIDENCE SUPPORT"
        return "MODERATE EVIDENCE SUPPORT"

    def to_dict(self) -> dict[str, str]:
        return {
            "integrity": self.integrity,
            "completeness": self.completeness,
            "class_fit": self.class_fit,
            "separation": self.separation,
            "contradiction": self.contradiction,
        }


@dataclass(frozen=True)
class ChannelEvidenceDescriptor:
    channel: str
    is_present: bool
    coupling_quality_state: str
    container_spec: str = "UNSPECIFIED_CONTAINER"
    coupling_note: str = ""
    is_experimentally_validated: bool = False
    feature_provenance_tags: tuple[str, ...] = ()
    raw_amplitude_magnitude: float | None = None

    def __post_init__(self) -> None:
        if self.channel not in ACOUSTIC_CHANNEL_KINDS:
            raise ValueError(f"Unsupported channel '{self.channel}'")
        if self.coupling_quality_state not in COUPLING_QUALITY_STATES:
            raise ValueError(f"Unsupported coupling_quality_state '{self.coupling_quality_state}'")

    @classmethod
    def default_airborne_present(cls, container_spec: str = "FIXED_JIG_V1") -> ChannelEvidenceDescriptor:
        return cls(
            channel="CHANNEL_A_AIRBORNE",
            is_present=True,
            coupling_quality_state="QUALIFIED",
            container_spec=container_spec,
            coupling_note="Airborne acoustic excitation/reception path.",
            is_experimentally_validated=True,
            feature_provenance_tags=("airborne_path",),
        )

    def to_dict(self) -> dict[str, Any]:
        return {
            "channel": self.channel,
            "is_present": self.is_present,
            "coupling_quality_state": self.coupling_quality_state,
            "container_spec": self.container_spec,
            "coupling_note": self.coupling_note,
            "is_experimentally_validated": self.is_experimentally_validated,
            "feature_provenance_tags": list(self.feature_provenance_tags),
            "raw_amplitude_magnitude": self.raw_amplitude_magnitude,
        }


@dataclass(frozen=True)
class DualChannelEvidenceContext:
    channel_a: ChannelEvidenceDescriptor = field(default_factory=ChannelEvidenceDescriptor.default_airborne_present)
    channel_b: ChannelEvidenceDescriptor | None = None
    cross_channel_agreement: str = "SINGLE_CHANNEL_A_ONLY"
    has_validated_context_shift_evidence: bool = False
    context_shift_description: str | None = None
    store_c_cluster_match_id: str | None = None
    store_c_cluster_observation_count: int | None = None
    is_candidate_store_b_entry_validated: bool = True
    requires_multi_scan_confirmation_for_identification: bool = False

    def __post_init__(self) -> None:
        if self.cross_channel_agreement not in CROSS_CHANNEL_AGREEMENTS:
            raise ValueError(f"Unsupported cross_channel_agreement '{self.cross_channel_agreement}'")

    def to_dict(self) -> dict[str, Any]:
        return {
            "channel_a": self.channel_a.to_dict(),
            "channel_b": None if self.channel_b is None else self.channel_b.to_dict(),
            "cross_channel_agreement": self.cross_channel_agreement,
            "has_validated_context_shift_evidence": self.has_validated_context_shift_evidence,
            "context_shift_description": self.context_shift_description,
            "store_c_cluster_match_id": self.store_c_cluster_match_id,
            "store_c_cluster_observation_count": self.store_c_cluster_observation_count,
            "is_candidate_store_b_entry_validated": self.is_candidate_store_b_entry_validated,
            "requires_multi_scan_confirmation_for_identification": self.requires_multi_scan_confirmation_for_identification,
        }


@dataclass(frozen=True)
class BoundedExplanationReceipt:
    schema_version: str
    protocol_parent_version: str
    protocol_parent_sha256: str
    channel_addendum_id: str
    learning_status: str
    q1_what_was_observed: str
    q2_what_did_it_resemble: str
    q3_what_contradicted_match: str
    q4_alternatives_considered: str
    q5_why_outcome: str
    active_library_digest_sha256: str
    permitted_statement: str

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass(frozen=True)
class BoundedReasoningAssessment:
    evidence_state: str
    interpretation_state: str
    confidence_vector: ConfidenceVector
    support_tier: str
    triggered_abstention_rule: str | None
    channel_provenance: DualChannelEvidenceContext
    compatible_profiles_evaluated_count: int
    top_candidate_profile_id: str | None
    top_candidate_label: str | None
    reason_codes: list[str]
    explanation_receipt: BoundedExplanationReceipt

    def to_dict(self) -> dict[str, Any]:
        return {
            "evidence_state": self.evidence_state,
            "interpretation_state": self.interpretation_state,
            "confidence_vector": self.confidence_vector.to_dict(),
            "support_tier": self.support_tier,
            "triggered_abstention_rule": self.triggered_abstention_rule,
            "channel_provenance": self.channel_provenance.to_dict(),
            "compatible_profiles_evaluated_count": self.compatible_profiles_evaluated_count,
            "top_candidate_profile_id": self.top_candidate_profile_id,
            "top_candidate_label": self.top_candidate_label,
            "reason_codes": list(self.reason_codes),
            "explanation_receipt": self.explanation_receipt.to_dict(),
        }


def evaluate_bounded_reasoning(
    decision: SingleReadingDecision,
    library: LiquidProfileLibrary,
    dual_channel: DualChannelEvidenceContext | None = None,
    tx_handshake_verified: bool = True,
    rx_handshake_verified: bool = True,
    compatible_profiles_evaluated_count: int | None = None,
) -> BoundedReasoningAssessment:
    """Strictly read-only Slice 1 bounded reasoning layer over an existing comparator decision."""

    ctx = dual_channel if dual_channel is not None else DualChannelEvidenceContext()
    reason_codes: list[str] = list(decision.reason_codes)
    top_entry = decision.candidate_scores[0] if decision.candidate_scores else None
    top_critical = list(top_entry.critical_failures) if top_entry is not None else []
    has_critical_missing = any("MISSING" in item for item in top_critical)
    has_noncritical_missing = bool(top_entry.missing_features) if top_entry is not None else False
    incompatible_rig = "INCOMPATIBLE_GEOMETRY_OR_COUPLING" in decision.reason_codes
    empty_store_b = len(library.profiles) == 0

    ch_b_active = ctx.channel_b is not None and ctx.channel_b.is_present
    ch_b_coupling = ctx.channel_b.coupling_quality_state if ctx.channel_b is not None else "NOT_EVALUATED"
    temp_state = decision.temperature_insignia.state

    has_temp_required_profile = any(
        p.requires_temperature_validation or p.thermal_model is not None
        for p in library.profiles
    )
    thermal_not_calibrated_failure = (
        temp_state == "NOT CALIBRATED"
        and decision.cutoff_evaluation.temperature_outcome == "FAIL"
        and (has_temp_required_profile or (not empty_store_b and not incompatible_rig))
    )

    qc_signal_failure = (
        decision.cutoff_evaluation.quality_outcome == "FAIL"
        and not incompatible_rig
    )

    # 1. Pre-scoring 5-state EvidenceState
    integrity_failed = (
        not tx_handshake_verified
        or not rx_handshake_verified
        or qc_signal_failure
        or thermal_not_calibrated_failure
        or ctx.channel_a.coupling_quality_state == "DEGRADED"
        or (ch_b_active and ch_b_coupling == "DEGRADED")
    )
    ch_missing = not ctx.channel_a.is_present or ctx.cross_channel_agreement == "MISSING_CHANNEL_A"
    essential_missing = empty_store_b or incompatible_rig or has_critical_missing or ch_missing
    context_unresolved = (
        temp_state in {"UNRESOLVED", "OUT OF RANGE"}
        or ctx.channel_a.coupling_quality_state == "UNRESOLVED"
        or (ch_b_active and ch_b_coupling == "UNRESOLVED")
        or ctx.cross_channel_agreement == "UNRESOLVED"
    )
    cross_channel_disagreement = ctx.cross_channel_agreement == "DISAGREEING"
    coupling_contradictory = ctx.channel_a.coupling_quality_state == "CONTRADICTORY" or (
        ch_b_active and ch_b_coupling == "CONTRADICTORY"
    )
    non_missing_critical = [item for item in top_critical if "MISSING" not in item]
    strong_subset_match = False
    if top_entry is not None:
        if top_entry.total_score + 1e-12 >= decision.applied_thresholds.minimum_candidate_score:
            strong_subset_match = True
        elif sum(1 for v in top_entry.feature_scores.values() if v >= 0.85) >= 2:
            strong_subset_match = True
    critical_modality_contradiction = bool(non_missing_critical) and strong_subset_match
    contradictory_detected = cross_channel_disagreement or coupling_contradictory or critical_modality_contradiction

    if integrity_failed:
        evidence_state = "DEGRADED"
        if not tx_handshake_verified:
            reason_codes.append("SLICE1_TX_HANDSHAKE_FAILED")
        if not rx_handshake_verified:
            reason_codes.append("SLICE1_RX_HANDSHAKE_FAILED")
        if thermal_not_calibrated_failure:
            reason_codes.append("SLICE1_THERMAL_NOT_CALIBRATED")
        if ctx.channel_a.coupling_quality_state == "DEGRADED" or (ch_b_active and ch_b_coupling == "DEGRADED"):
            reason_codes.append("SLICE1_COUPLING_DEGRADED")
    elif essential_missing:
        evidence_state = "MISSING"
        if empty_store_b:
            reason_codes.append("SLICE1_EMPTY_STORE_B_NO_CLASSES")
        if ch_missing:
            reason_codes.append("SLICE1_CHANNEL_A_MISSING")
    elif context_unresolved:
        evidence_state = "CONTEXT_UNRESOLVED"
        reason_codes.append(f"CONTEXT_UNRESOLVED_{temp_state.replace(' ', '_')}")
        if ctx.channel_a.coupling_quality_state == "UNRESOLVED" or (ch_b_active and ch_b_coupling == "UNRESOLVED"):
            reason_codes.append("CONTEXT_UNRESOLVED_COUPLING")
    elif contradictory_detected:
        evidence_state = "CONTRADICTORY"
        if cross_channel_disagreement:
            reason_codes.append("CROSS_CHANNEL_DISAGREEMENT")
        if coupling_contradictory:
            reason_codes.append("COUPLING_CONTRADICTION")
    else:
        evidence_state = "VALID"

    # 2. Visible 5-axis ConfidenceVector (zero hidden scalar)
    axis_integrity = "DEGRADED" if evidence_state == "DEGRADED" else "PASS"
    if evidence_state == "MISSING":
        axis_completeness = "INSUFFICIENT_REQUIRED"
    elif has_noncritical_missing:
        axis_completeness = "PARTIAL_NONCRITICAL"
    else:
        axis_completeness = "COMPLETE"

    axis_contradiction = (
        "CRITICAL_CONFLICT" if (evidence_state == "CONTRADICTORY" or contradictory_detected) else "NONE"
    )
    can_inspect_vector = not integrity_failed and not essential_missing and not context_unresolved
    thresholds = decision.applied_thresholds

    if not can_inspect_vector or not decision.candidate_scores:
        axis_class_fit = "NOT_EVALUATED"
    elif top_entry is not None:
        if top_entry.total_score + 1e-12 < thresholds.minimum_candidate_score:
            axis_class_fit = "OUT_OF_DISTRIBUTION"
        elif top_entry.total_score + 1e-12 >= thresholds.minimum_identification_score:
            axis_class_fit = "CORE_IN_DISTRIBUTION"
        else:
            axis_class_fit = "BOUNDARY"
    else:
        axis_class_fit = "NOT_EVALUATED"

    if not can_inspect_vector or not decision.candidate_scores:
        axis_separation = "NOT_EVALUATED"
    elif decision.score_separation is not None:
        if (
            decision.score_separation + 1e-12 < thresholds.borderline_winner_separation
            or decision.disposition == "AMBIGUOUS"
        ):
            axis_separation = "OVERLAPPING"
        elif decision.score_separation + 1e-12 < thresholds.minimum_winner_separation:
            axis_separation = "NARROW"
        else:
            axis_separation = "CLEAR"
    else:
        axis_separation = "CLEAR"

    confidence_vector = ConfidenceVector(
        integrity=axis_integrity,
        completeness=axis_completeness,
        class_fit=axis_class_fit,
        separation=axis_separation,
        contradiction=axis_contradiction,
    )
    support_tier = confidence_vector.derived_support_tier
    if evidence_state == "CONTEXT_UNRESOLVED":
        support_tier = "INSUFFICIENT EVIDENCE"
    elif (
        support_tier == "HIGH EVIDENCE SUPPORT"
        and ctx.requires_multi_scan_confirmation_for_identification
        and decision.confirmation_tier != "MULTI_SCAN_CONFIRMED"
    ):
        support_tier = "MODERATE EVIDENCE SUPPORT"

    # 3. Ordered Abstention Rules A1 -> A8
    channel_b_only_unvalidated = (
        not ctx.channel_a.is_present
        and ch_b_active
        and not (ctx.channel_b is not None and ctx.channel_b.is_experimentally_validated)
    )

    if evidence_state == "DEGRADED":
        interpretation_state = "MEASUREMENT DEGRADED"
        triggered_rule: str | None = "A1_INTEGRITY_FAILURE"
    elif evidence_state == "MISSING":
        interpretation_state = "INSUFFICIENT EVIDENCE"
        triggered_rule = "A2_ESSENTIAL_ATTRIBUTE_OR_COMPATIBILITY_MISSING"
    elif evidence_state == "CONTEXT_UNRESOLVED":
        interpretation_state = "INSUFFICIENT EVIDENCE"
        triggered_rule = "A3_CONTEXT_UNRESOLVED"
    elif ctx.has_validated_context_shift_evidence:
        interpretation_state = "CONTEXT CHANGE"
        triggered_rule = "A4_VALIDATED_CONTEXT_SHIFT_DOMINANCE"
        reason_codes.append("SLICE1_VALIDATED_CONTEXT_SHIFT")
    elif evidence_state == "CONTRADICTORY" or axis_contradiction == "CRITICAL_CONFLICT":
        interpretation_state = "CONFLICTING EVIDENCE"
        triggered_rule = "A5_CRITICAL_MODALITY_OR_PHYSICS_CONTRADICTION"
    elif not ctx.is_candidate_store_b_entry_validated or channel_b_only_unvalidated:
        interpretation_state = "INSUFFICIENT EVIDENCE"
        triggered_rule = "A8_UNVALIDATED_SOURCE_BLOCK"
        reason_codes.append("SLICE1_UNVALIDATED_SOURCE_BLOCKED")
    elif decision.disposition == "AMBIGUOUS" or axis_separation == "OVERLAPPING":
        interpretation_state = "AMBIGUOUS"
        triggered_rule = "A6_COMPETITOR_OVERLAP"
    elif decision.disposition == "UNKNOWN" or axis_class_fit == "OUT_OF_DISTRIBUTION":
        triggered_rule = "A7_OUTSIDE_KNOWN_POPULATION"
        if ctx.store_c_cluster_match_id is not None:
            interpretation_state = "REPEATED UNKNOWN"
            reason_codes.append("SLICE1_REPEATED_UNKNOWN_PATTERN_MATCH")
        else:
            interpretation_state = "UNKNOWN"
    elif decision.disposition == "IDENTIFIED" and support_tier == "HIGH EVIDENCE SUPPORT":
        interpretation_state = "IDENTIFIED"
        triggered_rule = None
    else:
        interpretation_state = "RESEMBLES"
        triggered_rule = None
        reason_codes.append("SLICE1_MODERATE_SUPPORT_DOWNGRADED_TO_RESEMBLES")

    label = top_entry.liquid_label if top_entry is not None else (decision.identified_label or "Reference Class")
    if interpretation_state == "IDENTIFIED":
        permitted = (
            f"Measurement satisfies the validated acoustic reference criteria for class '{label}' "
            "under locked conditions."
        )
    elif interpretation_state == "RESEMBLES":
        permitted = (
            f"Measured acoustic attributes resemble stored reference population '{label}'; "
            "evidence does not justify full class identification."
        )
    elif interpretation_state == "AMBIGUOUS":
        permitted = "Measured acoustic evidence aligns plausibly with multiple stored reference classes; separation is insufficient."
    elif interpretation_state == "UNKNOWN":
        permitted = "Valid acoustic measurement falls outside all currently validated stored reference populations."
    elif interpretation_state == "REPEATED UNKNOWN":
        cluster = ctx.store_c_cluster_match_id or "UNLABELED_CLUSTER"
        permitted = f"Valid measurement matches previously recorded unlabeled pattern '{cluster}'; class identity remains unassigned."
    elif interpretation_state == "CONTEXT CHANGE":
        ctx_note = ctx.context_shift_description or "validated environmental/context conditions"
        permitted = f"Observed acoustic variation is consistent with {ctx_note} rather than a class change."
    elif interpretation_state == "MEASUREMENT DEGRADED":
        permitted = "Abstaining: acquisition integrity or calibration state is degraded and cannot support reference comparison."
    elif interpretation_state == "INSUFFICIENT EVIDENCE":
        permitted = "Abstaining: required acoustic attributes, source validation, or environmental context resolution are insufficient."
    else:
        permitted = "Abstaining: independent acoustic modalities or channels contradict one another; subset similarity is not a match."

    compat_count = (
        compatible_profiles_evaluated_count
        if compatible_profiles_evaluated_count is not None
        else len(decision.candidate_scores)
    )
    skipped_count = max(0, len(library.profiles) - compat_count)
    q1 = (
        f"TX={'VERIFIED' if tx_handshake_verified else 'FAILED'}, "
        f"RX={'VERIFIED' if rx_handshake_verified else 'FAILED'}, "
        f"Thermal={temp_state}, ChannelA={ctx.channel_a.coupling_quality_state}, "
        f"ChannelB={ch_b_coupling if ch_b_active else 'ABSENT'}, Evidence={evidence_state}."
    )
    if top_entry is not None:
        q2 = f"{top_entry.liquid_label} ({top_entry.profile_id}), classFit={axis_class_fit}"
    elif ctx.store_c_cluster_match_id is not None:
        q2 = f"Unlabeled pattern {ctx.store_c_cluster_match_id}"
    else:
        q2 = "None"
    issues = list(top_critical)
    if cross_channel_disagreement:
        issues.append("CROSS_CHANNEL_DISAGREEMENT")
    if context_unresolved:
        issues.append("CONTEXT_UNRESOLVED")
    q3 = ", ".join(issues) if issues else "None detected."
    q4 = (
        f"Compatible profiles evaluated: {compat_count}; skipped: {skipped_count}; "
        f"non-class hypotheses checked: Integrity={axis_integrity}, "
        f"ContextShift={'YES' if ctx.has_validated_context_shift_evidence else 'NO'}."
    )
    q5 = (
        f"SupportTier={support_tier}, "
        f"Vector=[I:{axis_integrity}|C:{axis_completeness}|F:{axis_class_fit}|S:{axis_separation}|X:{axis_contradiction}], "
        f"Rule={triggered_rule or 'NONE_IDENTIFY_OR_RESEMBLES'}, Learning={DISABLED_LEARNING_BANNER}."
    )

    receipt = BoundedExplanationReceipt(
        schema_version=SLICE1_SCHEMA_VERSION,
        protocol_parent_version=PROTOCOL_PARENT_VERSION,
        protocol_parent_sha256=PROTOCOL_PARENT_SHA256,
        channel_addendum_id=CHANNEL_ADDENDUM_ID,
        learning_status=DISABLED_LEARNING_BANNER,
        q1_what_was_observed=q1,
        q2_what_did_it_resemble=q2,
        q3_what_contradicted_match=q3,
        q4_alternatives_considered=q4,
        q5_why_outcome=q5,
        active_library_digest_sha256=decision.library_hash_sha256,
        permitted_statement=permitted,
    )

    dedup_reasons = list(dict.fromkeys(reason_codes))
    return BoundedReasoningAssessment(
        evidence_state=evidence_state,
        interpretation_state=interpretation_state,
        confidence_vector=confidence_vector,
        support_tier=support_tier,
        triggered_abstention_rule=triggered_rule,
        channel_provenance=ctx,
        compatible_profiles_evaluated_count=compat_count,
        top_candidate_profile_id=None if top_entry is None else top_entry.profile_id,
        top_candidate_label=None if top_entry is None else top_entry.liquid_label,
        reason_codes=dedup_reasons,
        explanation_receipt=receipt,
    )


@dataclass(frozen=True)
class ConsumerPipelineWiringResult:
    """Slice 2 read-only pipeline result pairing legacy decision with bounded assessment."""

    legacy_decision: SingleReadingDecision
    bounded_assessment: BoundedReasoningAssessment
    store_b_hash_before: str
    store_b_hash_after: str
    thresholds_hash_before: str
    thresholds_hash_after: str

    def to_dict(self) -> dict[str, Any]:
        return {
            "legacy_decision": self.legacy_decision.to_dict(),
            "bounded_assessment": self.bounded_assessment.to_dict(),
            "store_b_hash_before": self.store_b_hash_before,
            "store_b_hash_after": self.store_b_hash_after,
            "thresholds_hash_before": self.thresholds_hash_before,
            "thresholds_hash_after": self.thresholds_hash_after,
        }


def evaluate_consumer_pipeline(
    reading: LiquidReading,
    library: LiquidProfileLibrary,
    dual_channel: DualChannelEvidenceContext | None = None,
    thresholds: AppliedThresholds | None = None,
    mode: str = "quickScan1",
    tx_handshake_verified: bool = True,
    rx_handshake_verified: bool = True,
) -> ConsumerPipelineWiringResult:
    """Slice 2 read-only consumer wiring entry point preserving legacy decisions & immutable Store B."""

    active_thresholds = thresholds if thresholds is not None else AppliedThresholds()
    store_b_hash_before = library.library_hash_sha256
    thresholds_hash_before = active_thresholds.configuration_hash_sha256

    resolved_channel = dual_channel if dual_channel is not None else DualChannelEvidenceContext(
        channel_a=ChannelEvidenceDescriptor.default_airborne_present(container_spec=reading.geometry_condition),
        channel_b=None,
        cross_channel_agreement="SINGLE_CHANNEL_A_ONLY",
    )

    if not tx_handshake_verified or not rx_handshake_verified:
        blocked_reading = LiquidReading(
            **{
                **reading.__dict__,
                "quality_status": "INVALID",
                "quality_flags": list(reading.quality_flags) + ["HANDSHAKE_VERIFICATION_FAILED"],
            }
        )
        legacy_decision = evaluate_single_reading(
            blocked_reading, library, thresholds=active_thresholds, mode=mode
        )
    else:
        legacy_decision = evaluate_single_reading(
            reading, library, thresholds=active_thresholds, mode=mode
        )

    bounded = evaluate_bounded_reasoning(
        decision=legacy_decision,
        library=library,
        dual_channel=resolved_channel,
        tx_handshake_verified=tx_handshake_verified,
        rx_handshake_verified=rx_handshake_verified,
    )

    return ConsumerPipelineWiringResult(
        legacy_decision=legacy_decision,
        bounded_assessment=bounded,
        store_b_hash_before=store_b_hash_before,
        store_b_hash_after=library.library_hash_sha256,
        thresholds_hash_before=thresholds_hash_before,
        thresholds_hash_after=active_thresholds.configuration_hash_sha256,
    )
