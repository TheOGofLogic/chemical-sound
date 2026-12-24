"""Slice 3 Read-Only Library Readiness, Reference Compatibility, and Pending Label Provenance.

Governing Design: LA-LABEL-PROVENANCE-001 under LA-INTERPRETATION-AND-LEARNING-PROTOCOL-v0.2
and LA-ACOUSTIC-CHANNEL-ADDENDUM-001.

Strict Slice 3 Boundaries:
- 100% READ-ONLY against Store B and Store C.
- Zero Gate 5B admission execution (`admission_authority_id` remains `None`, `ADMITTED` blocked).
- Scanner resolution provides source/package provenance ONLY, never liquid composition/purity/non-acoustic proof.
"""

from __future__ import annotations

from dataclasses import dataclass, field, replace
import hashlib
import json
import math
from typing import Any

from .library_comparator import LiquidProfile, LiquidProfileLibrary


DEFAULT_PACKAGE_BOUNDARY_STATEMENT = (
    "Scanner evidence identifies the associated labeled package or source record only; "
    "it does not establish chemical composition, concentration, purity, authenticity, "
    "or non-acoustic status of the container's current liquid contents."
)


@dataclass(frozen=True)
class ReferenceProfileProvenance:
    profile_id: str
    profile_version: str
    profile_hash_sha256: str
    library_id: str
    library_version: str
    library_hash_sha256: str
    supported_channel: str = "CHANNEL_A_AIRBORNE"
    is_channel_experimentally_validated: bool = True
    supported_geometry_conditions: tuple[str, ...] = ("FIXED_JIG_V1",)
    supported_container_specs: tuple[str, ...] = ()
    supported_coupling_modes: tuple[str, ...] = ("DIRECT_CONTACT",)
    requires_qualified_coupling: bool = True
    requires_temperature_validation: bool = False
    validated_min_temp_c: float | None = None
    validated_max_temp_c: float | None = None
    is_store_b_validated: bool = True
    is_revoked: bool = False
    revocation_reason: str | None = None

    @classmethod
    def from_profile(
        cls,
        profile: LiquidProfile,
        library: LiquidProfileLibrary,
        *,
        supported_channel: str = "CHANNEL_A_AIRBORNE",
        is_channel_experimentally_validated: bool | None = None,
        supported_container_specs: tuple[str, ...] = (),
        requires_qualified_coupling: bool = True,
        is_store_b_validated: bool = True,
        is_revoked: bool = False,
        revocation_reason: str | None = None,
    ) -> ReferenceProfileProvenance:
        validated = (
            is_channel_experimentally_validated
            if is_channel_experimentally_validated is not None
            else (supported_channel == "CHANNEL_A_AIRBORNE")
        )
        min_t = profile.thermal_model.validated_min_temp_c if profile.thermal_model is not None else None
        max_t = profile.thermal_model.validated_max_temp_c if profile.thermal_model is not None else None
        return cls(
            profile_id=profile.profile_id,
            profile_version=profile.version,
            profile_hash_sha256=profile.profile_hash_sha256,
            library_id=library.library_id,
            library_version=library.library_version,
            library_hash_sha256=library.library_hash_sha256,
            supported_channel=supported_channel,
            is_channel_experimentally_validated=validated,
            supported_geometry_conditions=(profile.geometry_condition,),
            supported_container_specs=supported_container_specs,
            supported_coupling_modes=(profile.coupling_mode,),
            requires_qualified_coupling=requires_qualified_coupling,
            requires_temperature_validation=profile.requires_temperature_validation,
            validated_min_temp_c=min_t,
            validated_max_temp_c=max_t,
            is_store_b_validated=is_store_b_validated,
            is_revoked=is_revoked,
            revocation_reason=revocation_reason,
        )


@dataclass(frozen=True)
class ReferenceObservationContext:
    channel: str = "CHANNEL_A_AIRBORNE"
    is_channel_experimentally_validated: bool = True
    geometry_condition: str = "FIXED_JIG_V1"
    container_spec: str = "FIXED_JIG_V1"
    coupling_mode: str = "DIRECT_CONTACT"
    coupling_quality_state: str = "QUALIFIED"
    temperature_c: float | None = 20.0
    secondary_temperature_c: float | None = 20.0
    temperature_anchor_stable: bool = True
    thermal_evidence_conflicting: bool = False


@dataclass(frozen=True)
class ReferenceEligibilityDecision:
    profile_id: str
    profile_version: str
    library_id: str
    library_version: str
    profile_hash_sha256: str
    library_hash_sha256: str
    is_eligible_for_comparison: bool
    ineligibility_reasons: tuple[str, ...]
    recommended_abstention_rule: str | None
    diagnostic_notes: tuple[str, ...]


@dataclass(frozen=True)
class LibraryReadinessEvaluation:
    store_b_hash_before: str
    store_b_hash_after: str
    decisions: tuple[ReferenceEligibilityDecision, ...]
    eligible_profile_ids: tuple[str, ...]
    ineligible_profile_ids: tuple[str, ...]


def evaluate_profile_eligibility(
    profile: ReferenceProfileProvenance,
    observation: ReferenceObservationContext,
) -> ReferenceEligibilityDecision:
    """Read-only check determining whether a Store B reference profile is eligible for comparison."""

    reasons: list[str] = []
    notes: list[str] = []

    if (
        not profile.library_id.strip()
        or not profile.profile_hash_sha256.strip()
        or not profile.library_hash_sha256.strip()
    ):
        reasons.append("LIBRARY_DIGEST_MISSING")
        notes.append("Library or profile provenance digest is missing.")

    if profile.is_revoked:
        reasons.append("REFERENCE_REVOKED")
        notes.append(profile.revocation_reason or "Reference provenance revoked.")

    if not profile.is_store_b_validated:
        reasons.append("UNVALIDATED_STORE_B_ENTRY")
        notes.append("Candidate reference entry lacks Store B validation.")

    if profile.supported_channel != observation.channel:
        reasons.append("CHANNEL_MISMATCH")
        notes.append(
            f"Profile expects {profile.supported_channel}; observation used {observation.channel}."
        )

    if not profile.is_channel_experimentally_validated or not observation.is_channel_experimentally_validated:
        reasons.append("UNVALIDATED_CHANNEL_BLOCKED")
        notes.append("Unvalidated channel path cannot participate in qualified reference comparison.")

    if (
        profile.supported_geometry_conditions
        and observation.geometry_condition not in profile.supported_geometry_conditions
    ):
        reasons.append("GEOMETRY_MISMATCH")
        notes.append(
            f"Geometry '{observation.geometry_condition}' incompatible with {profile.supported_geometry_conditions}."
        )

    if (
        profile.supported_container_specs
        and observation.container_spec not in profile.supported_container_specs
    ):
        reasons.append("CONTAINER_MISMATCH")
        notes.append(
            f"Container '{observation.container_spec}' incompatible with {profile.supported_container_specs}."
        )

    if (
        profile.supported_coupling_modes
        and observation.coupling_mode not in profile.supported_coupling_modes
    ):
        reasons.append("COUPLING_MODE_MISMATCH")
        notes.append(
            f"Coupling mode '{observation.coupling_mode}' incompatible with {profile.supported_coupling_modes}."
        )

    if profile.requires_qualified_coupling and observation.coupling_quality_state != "QUALIFIED":
        reasons.append("COUPLING_QUALITY_NOT_QUALIFIED")
        notes.append(f"Coupling quality state is {observation.coupling_quality_state}; QUALIFIED required.")

    if observation.thermal_evidence_conflicting:
        reasons.append("THERMAL_CONFLICTING")
        notes.append("Conflicting thermal evidence present.")

    if not observation.temperature_anchor_stable:
        reasons.append("THERMAL_ANCHOR_UNSTABLE")
        notes.append("Temperature calibration anchor is unstable.")

    if profile.requires_temperature_validation:
        t_c = observation.temperature_c
        if t_c is None or not math.isfinite(t_c):
            reasons.append("THERMAL_MISSING_OR_OUT_OF_RANGE")
            notes.append("Required temperature reading missing or non-finite.")
        elif profile.validated_min_temp_c is not None and t_c < profile.validated_min_temp_c:
            reasons.append("THERMAL_MISSING_OR_OUT_OF_RANGE")
            notes.append(f"Temperature {t_c} C is below validated minimum {profile.validated_min_temp_c} C.")
        elif profile.validated_max_temp_c is not None and t_c > profile.validated_max_temp_c:
            reasons.append("THERMAL_MISSING_OR_OUT_OF_RANGE")
            notes.append(f"Temperature {t_c} C exceeds validated maximum {profile.validated_max_temp_c} C.")

    if "THERMAL_CONFLICTING" in reasons or observation.coupling_quality_state == "CONTRADICTORY":
        rule: str | None = "A5_CRITICAL_MODALITY_OR_PHYSICS_CONTRADICTION"
    elif "THERMAL_ANCHOR_UNSTABLE" in reasons or observation.coupling_quality_state == "UNRESOLVED":
        rule = "A3_CONTEXT_UNRESOLVED"
    elif (
        "REFERENCE_REVOKED" in reasons
        or "UNVALIDATED_STORE_B_ENTRY" in reasons
        or "UNVALIDATED_CHANNEL_BLOCKED" in reasons
    ):
        rule = "A8_UNVALIDATED_SOURCE_BLOCK"
    elif reasons:
        rule = "A2_ESSENTIAL_ATTRIBUTE_OR_COMPATIBILITY_MISSING"
    else:
        rule = None

    return ReferenceEligibilityDecision(
        profile_id=profile.profile_id,
        profile_version=profile.profile_version,
        library_id=profile.library_id,
        library_version=profile.library_version,
        profile_hash_sha256=profile.profile_hash_sha256,
        library_hash_sha256=profile.library_hash_sha256,
        is_eligible_for_comparison=(len(reasons) == 0),
        ineligibility_reasons=tuple(reasons),
        recommended_abstention_rule=rule,
        diagnostic_notes=tuple(notes),
    )


def evaluate_library_readiness(
    library: LiquidProfileLibrary,
    profiles: list[ReferenceProfileProvenance] | tuple[ReferenceProfileProvenance, ...],
    observation: ReferenceObservationContext,
) -> LibraryReadinessEvaluation:
    """Evaluates all profiles read-only and proves Store B digest invariance."""

    before_hash = library.library_hash_sha256
    decisions = tuple(evaluate_profile_eligibility(p, observation) for p in profiles)
    eligible = tuple(d.profile_id for d in decisions if d.is_eligible_for_comparison)
    ineligible = tuple(d.profile_id for d in decisions if not d.is_eligible_for_comparison)
    return LibraryReadinessEvaluation(
        store_b_hash_before=before_hash,
        store_b_hash_after=library.library_hash_sha256,
        decisions=decisions,
        eligible_profile_ids=eligible,
        ineligible_profile_ids=ineligible,
    )


@dataclass(frozen=True)
class ScannerProvenanceMetadata:
    scanner_symbology: str
    raw_payload_digest_sha256: str
    source_identifier: str
    source_issuer_or_catalog: str
    resolver_status: str
    capture_link_id: str
    parsed_identifier_type: str = "PRODUCT_ID"
    resolved_product_label: str | None = None
    expected_container_spec: str | None = None
    scan_timestamp_iso: str = "2026-12-13T00:00:00Z"
    catalog_snapshot_digest_sha256: str | None = None
    is_container_content_verified: bool = field(default=False, init=False)
    package_boundary_statement: str = DEFAULT_PACKAGE_BOUNDARY_STATEMENT


@dataclass(frozen=True)
class PendingTemperatureContext:
    measured_temperature_c: float | None = None
    secondary_temperature_c: float | None = None
    anchor_stable: bool = True
    context_state: str = "NOT_CALIBRATED"


@dataclass(frozen=True)
class LabelProvenanceRecord:
    sample_id: str
    capture_id: str
    proposed_label: str | None
    label_authority_type: str
    source_identifier: str | None
    source_description: str | None
    authority_id: str | None
    original_interpretation_state: str
    original_evidence_state: str
    acoustic_reference_class: str
    acoustic_channel: str
    temperature_context: PendingTemperatureContext
    geometry_condition: str
    coupling_condition: str
    measurement_digest: str
    scanner_provenance: ScannerProvenanceMetadata | None
    label_status: str
    admission_authority_id: str | None = None
    quarantine_or_rejection_reasons: tuple[str, ...] = ()


def create_unidentified_pending_record(
    *,
    sample_id: str,
    capture_id: str,
    original_interpretation_state: str,
    original_evidence_state: str,
    measurement_digest: str,
    acoustic_reference_class: str = "UNIDENTIFIED_ACOUSTIC_SIGNATURE",
    acoustic_channel: str = "CHANNEL_A_AIRBORNE",
    temperature_context: PendingTemperatureContext | None = None,
    geometry_condition: str = "FIXED_JIG_V1",
    coupling_condition: str = "QUALIFIED",
) -> LabelProvenanceRecord:
    return LabelProvenanceRecord(
        sample_id=sample_id,
        capture_id=capture_id,
        proposed_label=None,
        label_authority_type="NONE",
        source_identifier=None,
        source_description=None,
        authority_id=None,
        original_interpretation_state=original_interpretation_state,
        original_evidence_state=original_evidence_state,
        acoustic_reference_class=acoustic_reference_class,
        acoustic_channel=acoustic_channel,
        temperature_context=temperature_context or PendingTemperatureContext(),
        geometry_condition=geometry_condition,
        coupling_condition=coupling_condition,
        measurement_digest=measurement_digest,
        scanner_provenance=None,
        label_status="UNLABELED",
        admission_authority_id=None,
        quarantine_or_rejection_reasons=(),
    )


def _merge_reasons(existing: tuple[str, ...], extra: list[str]) -> tuple[str, ...]:
    seen: list[str] = list(existing)
    for item in extra:
        if item not in seen:
            seen.append(item)
    return tuple(seen)


def attach_scanner_provenance(
    record: LabelProvenanceRecord,
    scanner: ScannerProvenanceMetadata,
    *,
    authority_id: str | None = None,
    source_description: str | None = None,
) -> LabelProvenanceRecord:
    if record.label_status == "REVOKED":
        return replace(
            record,
            scanner_provenance=scanner,
            admission_authority_id=None,
            quarantine_or_rejection_reasons=_merge_reasons(
                record.quarantine_or_rejection_reasons, ["PROVENANCE_ALREADY_REVOKED"]
            ),
        )

    if scanner.capture_link_id != record.capture_id:
        return replace(
            record,
            scanner_provenance=scanner,
            label_status="QUARANTINED",
            admission_authority_id=None,
            quarantine_or_rejection_reasons=_merge_reasons(
                record.quarantine_or_rejection_reasons, ["SCAN_CAPTURE_LINK_MISMATCH"]
            ),
        )

    if not scanner.raw_payload_digest_sha256.strip() or scanner.resolver_status == "MALFORMED_PAYLOAD":
        preserved_status = "UNLABELED" if record.proposed_label is None else "USER_PROPOSED"
        return replace(
            record,
            scanner_provenance=scanner,
            label_status=preserved_status,
            admission_authority_id=None,
            quarantine_or_rejection_reasons=_merge_reasons(
                record.quarantine_or_rejection_reasons, ["SCAN_MALFORMED_OR_MISSING_DIGEST"]
            ),
        )

    if scanner.resolver_status == "RESOLVED_CATALOG_MISS":
        preserved_status = "UNLABELED" if record.proposed_label is None else "USER_PROPOSED"
        return replace(
            record,
            scanner_provenance=scanner,
            label_status=preserved_status,
            admission_authority_id=None,
            quarantine_or_rejection_reasons=_merge_reasons(
                record.quarantine_or_rejection_reasons, ["SCAN_CATALOG_MISS"]
            ),
        )

    if scanner.resolver_status == "OFFLINE_UNRESOLVED":
        preserved_status = "UNLABELED" if record.proposed_label is None else "USER_PROPOSED"
        return replace(
            record,
            scanner_provenance=scanner,
            label_status=preserved_status,
            admission_authority_id=None,
            quarantine_or_rejection_reasons=_merge_reasons(
                record.quarantine_or_rejection_reasons, ["SCAN_OFFLINE_UNRESOLVED"]
            ),
        )

    expected_container = (scanner.expected_container_spec or "").strip()
    if expected_container and expected_container != record.geometry_condition:
        return replace(
            record,
            proposed_label=scanner.resolved_product_label or record.proposed_label,
            label_authority_type="AUTHORITATIVE_SCANNED_SOURCE",
            source_identifier=scanner.source_identifier,
            source_description=source_description or record.source_description,
            authority_id=authority_id or scanner.source_issuer_or_catalog,
            scanner_provenance=scanner,
            label_status="QUARANTINED",
            admission_authority_id=None,
            quarantine_or_rejection_reasons=_merge_reasons(
                record.quarantine_or_rejection_reasons, ["SCAN_CONTAINER_GEOMETRY_CONFLICT"]
            ),
        )

    scanned_label = (scanner.resolved_product_label or "").strip()
    existing_manual = (record.proposed_label or "").strip()
    if existing_manual and scanned_label and existing_manual.lower() != scanned_label.lower():
        return replace(
            record,
            source_identifier=scanner.source_identifier,
            source_description=source_description or record.source_description,
            authority_id=authority_id or scanner.source_issuer_or_catalog,
            scanner_provenance=scanner,
            label_status="QUARANTINED",
            admission_authority_id=None,
            quarantine_or_rejection_reasons=_merge_reasons(
                record.quarantine_or_rejection_reasons, ["CONFLICTING_LABEL_PROVENANCE"]
            ),
        )

    resolved_auth = (authority_id or "").strip() or scanner.source_issuer_or_catalog.strip()
    if not scanned_label or not scanner.source_identifier.strip() or not resolved_auth:
        preserved_status = "UNLABELED" if record.proposed_label is None else "USER_PROPOSED"
        return replace(
            record,
            scanner_provenance=scanner,
            label_status=preserved_status,
            admission_authority_id=None,
            quarantine_or_rejection_reasons=_merge_reasons(
                record.quarantine_or_rejection_reasons, ["SCAN_INCOMPLETE_SOURCE_AUTHORITY"]
            ),
        )

    return replace(
        record,
        proposed_label=scanned_label,
        label_authority_type="AUTHORITATIVE_SCANNED_SOURCE",
        source_identifier=scanner.source_identifier,
        source_description=source_description or record.source_description,
        authority_id=resolved_auth,
        scanner_provenance=scanner,
        label_status="SOURCE_VERIFIED_PENDING",
        admission_authority_id=None,
    )


def attach_manual_label(
    record: LabelProvenanceRecord,
    *,
    proposed_label: str,
    authority_type: str,
    authority_id: str | None = None,
    source_identifier: str | None = None,
    source_description: str | None = None,
) -> LabelProvenanceRecord:
    if record.label_status == "REVOKED":
        return replace(
            record,
            admission_authority_id=None,
            quarantine_or_rejection_reasons=_merge_reasons(
                record.quarantine_or_rejection_reasons, ["PROVENANCE_ALREADY_REVOKED"]
            ),
        )

    cleaned = proposed_label.strip()
    if not cleaned or authority_type == "NONE":
        return replace(
            record,
            proposed_label=None,
            label_authority_type="NONE",
            label_status="UNLABELED",
            admission_authority_id=None,
        )

    if authority_type == "AUTHORITATIVE_SCANNED_SOURCE":
        return replace(
            record,
            proposed_label=cleaned,
            label_authority_type=authority_type,
            source_identifier=source_identifier,
            source_description=source_description,
            authority_id=authority_id,
            label_status="QUARANTINED",
            admission_authority_id=None,
            quarantine_or_rejection_reasons=_merge_reasons(
                record.quarantine_or_rejection_reasons, ["SCANNER_PROVENANCE_REQUIRED"]
            ),
        )

    if (
        record.scanner_provenance is not None
        and record.scanner_provenance.resolver_status == "RESOLVED_VERIFIED"
        and record.scanner_provenance.resolved_product_label
        and record.scanner_provenance.resolved_product_label.strip().lower() != cleaned.lower()
    ):
        return replace(
            record,
            proposed_label=cleaned,
            label_authority_type=authority_type,
            source_identifier=source_identifier or record.source_identifier,
            source_description=source_description or record.source_description,
            authority_id=authority_id or record.authority_id,
            label_status="QUARANTINED",
            admission_authority_id=None,
            quarantine_or_rejection_reasons=_merge_reasons(
                record.quarantine_or_rejection_reasons, ["CONFLICTING_LABEL_PROVENANCE"]
            ),
        )

    clean_auth = (authority_id or "").strip()
    clean_source = (source_identifier or "").strip()
    reasons: list[str] = []
    if authority_type in {"ORDINARY_USER", "UNVERIFIED_USER"}:
        next_status = "USER_PROPOSED"
    elif authority_type == "KNOWN_SOURCE_MANUAL":
        if clean_source or clean_auth:
            next_status = "SOURCE_VERIFIED_PENDING"
        else:
            next_status = "USER_PROPOSED"
            reasons.append("KNOWN_SOURCE_DOCUMENTATION_MISSING")
    elif authority_type == "EXPERT_USER":
        if clean_auth:
            next_status = "EXPERT_VERIFIED_PENDING"
        else:
            next_status = "USER_PROPOSED"
            reasons.append("EXPERT_AUTHORITY_ID_MISSING")
    else:
        next_status = "QUARANTINED"
        reasons.append("UNKNOWN_LABEL_AUTHORITY_TYPE")

    return replace(
        record,
        proposed_label=cleaned,
        label_authority_type=authority_type,
        source_identifier=clean_source or record.source_identifier,
        source_description=source_description or record.source_description,
        authority_id=clean_auth or record.authority_id,
        label_status=next_status,
        admission_authority_id=None,
        quarantine_or_rejection_reasons=_merge_reasons(record.quarantine_or_rejection_reasons, reasons),
    )


def evaluate_admission_review_eligibility(
    record: LabelProvenanceRecord,
    *,
    has_gate_5a_authority_verified: bool,
) -> LabelProvenanceRecord:
    """Evaluates Gate 5A readiness only; never emits ADMITTED and keeps admission_authority_id == None."""

    if record.label_status in {"REVOKED", "QUARANTINED", "REJECTED"}:
        return record
    if record.label_status == "UNLABELED":
        return replace(
            record,
            admission_authority_id=None,
            quarantine_or_rejection_reasons=_merge_reasons(
                record.quarantine_or_rejection_reasons, ["UNLABELED_CANNOT_ENTER_ADMISSION_REVIEW"]
            ),
        )
    if record.label_status == "USER_PROPOSED" or record.label_authority_type in {"ORDINARY_USER", "UNVERIFIED_USER"}:
        return replace(
            record,
            label_status="USER_PROPOSED",
            admission_authority_id=None,
            quarantine_or_rejection_reasons=_merge_reasons(
                record.quarantine_or_rejection_reasons,
                ["ORDINARY_OR_UNVERIFIED_LABEL_CANNOT_ENTER_ADMISSION_REVIEW"],
            ),
        )
    if (
        not has_gate_5a_authority_verified
        or not (record.authority_id or "").strip()
        or bool(record.quarantine_or_rejection_reasons)
    ):
        return replace(
            record,
            admission_authority_id=None,
            quarantine_or_rejection_reasons=_merge_reasons(
                record.quarantine_or_rejection_reasons, ["GATE_5A_INDEPENDENT_AUTHORITY_REQUIRED"]
            ),
        )
    return replace(
        record,
        label_status="ELIGIBLE_FOR_ADMISSION_REVIEW",
        admission_authority_id=None,
    )


def revoke_provenance(record: LabelProvenanceRecord, *, reason: str) -> LabelProvenanceRecord:
    return replace(
        record,
        label_status="REVOKED",
        admission_authority_id=None,
        quarantine_or_rejection_reasons=_merge_reasons(
            record.quarantine_or_rejection_reasons, [f"REVOKED: {reason}"]
        ),
    )


# ---------------------------------------------------------------------------
# Scoped B1: Canonical 5-Class Reference Registry & Control/Liquid Roles
# ---------------------------------------------------------------------------

from dataclasses import dataclass as _b1_dataclass
from enum import Enum as _b1_Enum
from typing import Optional as _B1Optional, Tuple as _B1Tuple


class ReferenceClassRole(_b1_Enum):
    CONTROL = "control"
    LIQUID = "liquid"
    SOLID_CONTROL = "solid_control"
    UNRESOLVED = "unresolved"


class CanonicalReferenceResolutionStatus(_b1_Enum):
    RESOLVED_CANONICAL = "resolved_canonical"
    UNRESOLVED_MISSING_CONCENTRATION = "unresolved_missing_concentration"
    UNRESOLVED_AMBIGUOUS_FORMULATION = "unresolved_ambiguous_formulation"
    DISTINCT_FORMULATION = "distinct_formulation"


@_b1_dataclass(frozen=True)
class CanonicalBenchEntry:
    id: str
    display_name: str
    role: ReferenceClassRole
    is_premature_admission_blocked: bool


@_b1_dataclass(frozen=True)
class CanonicalReferenceResolution:
    raw_id: str
    canonical_id: _B1Optional[str]
    role: ReferenceClassRole
    status: CanonicalReferenceResolutionStatus
    reason: _B1Optional[str] = None


class CanonicalReferenceRegistry:
    """Frozen B1 five-class canonical registry (1 control + 4 liquids)."""

    EMPTY_CONTAINER_ID = "EMPTY_CONTAINER"
    WATER_DISTILLED_ID = "H2O_DIST"
    VEGETABLE_OIL_SOY_ID = "OIL_VEG_SOY"
    HYDROGEN_PEROXIDE_3PCT_ID = "H2O_H2O2_3PCT"
    SIMPLE_SYRUP_ID = "SUC_SIMPLE_SYRUP"

    AUTHORIZED_FIVE_CLASS_ENTRIES: _B1Tuple[CanonicalBenchEntry, ...] = (
        CanonicalBenchEntry(
            id=EMPTY_CONTAINER_ID,
            display_name="Empty Cup (Control)",
            role=ReferenceClassRole.CONTROL,
            is_premature_admission_blocked=False,
        ),
        CanonicalBenchEntry(
            id=WATER_DISTILLED_ID,
            display_name="Water (Distilled)",
            role=ReferenceClassRole.LIQUID,
            is_premature_admission_blocked=False,
        ),
        CanonicalBenchEntry(
            id=VEGETABLE_OIL_SOY_ID,
            display_name="Vegetable Oil (Soybean)",
            role=ReferenceClassRole.LIQUID,
            is_premature_admission_blocked=True,
        ),
        CanonicalBenchEntry(
            id=HYDROGEN_PEROXIDE_3PCT_ID,
            display_name="Hydrogen Peroxide (3%)",
            role=ReferenceClassRole.LIQUID,
            is_premature_admission_blocked=True,
        ),
        CanonicalBenchEntry(
            id=SIMPLE_SYRUP_ID,
            display_name="Simple Syrup",
            role=ReferenceClassRole.LIQUID,
            is_premature_admission_blocked=True,
        ),
    )

    _CONTROL_IDS = frozenset({
        EMPTY_CONTAINER_ID,
        "EMPTY_VESSEL_CTRL",
        "CAL_START_EMPTY_CONTAINER",
        "CONTROL_A_EMPTY_CONTAINER",
    })

    _SOLID_CONTROL_IDS = frozenset({
        "GLASS_EMPTY",
        "VESSEL_CONTROL",
    })

    _DISTINCT_LIQUID_IDS = frozenset({
        "H2O_TAP",
        "WATER_TAP_LOCAL",
        "H2O_H2O2_10PCT",
        "CORN_SYRUP",
        "MAPLE_SYRUP",
        "HONEY_RAW",
        "SUC_AQ",
        "SUC_AQ_25PCT",
        "SUC_AQ_50PCT",
        "OIL_OLIVE",
        "OIL_MINERAL",
        "NACL_AQ_BRINE_MED",
        "VIN_WHITE_5PCT",
        "MILK_WHOLE",
        "MILK_DAIRY",
    })

    @classmethod
    def entry(cls, target_id: str) -> _B1Optional[CanonicalBenchEntry]:
        normalized = target_id.strip().upper()
        for item in cls.AUTHORIZED_FIVE_CLASS_ENTRIES:
            if item.id == normalized:
                return item
        return None

    @classmethod
    def role_for(cls, target_id: str) -> ReferenceClassRole:
        normalized = target_id.strip().upper()
        if normalized in cls._CONTROL_IDS:
            return ReferenceClassRole.CONTROL
        if normalized in cls._SOLID_CONTROL_IDS:
            return ReferenceClassRole.SOLID_CONTROL
        if normalized in {
            cls.WATER_DISTILLED_ID,
            cls.VEGETABLE_OIL_SOY_ID,
            cls.HYDROGEN_PEROXIDE_3PCT_ID,
            cls.SIMPLE_SYRUP_ID,
        }:
            return ReferenceClassRole.LIQUID
        if normalized in cls._DISTINCT_LIQUID_IDS:
            return ReferenceClassRole.LIQUID
        return ReferenceClassRole.UNRESOLVED

    @classmethod
    def resolve_canonical_reference_id(
        cls,
        raw_id: str,
        *,
        verified_concentration_note: _B1Optional[str] = None,
        verified_formulation_note: _B1Optional[str] = None,
    ) -> CanonicalReferenceResolution:
        normalized = raw_id.strip().upper()

        # Equivalent empty-container control aliases resolve cleanly.
        if normalized in cls._CONTROL_IDS:
            return CanonicalReferenceResolution(
                raw_id=raw_id,
                canonical_id=cls.EMPTY_CONTAINER_ID,
                role=ReferenceClassRole.CONTROL,
                status=CanonicalReferenceResolutionStatus.RESOLVED_CANONICAL,
            )

        # Direct canonical liquid IDs.
        if normalized in {
            cls.WATER_DISTILLED_ID,
            cls.VEGETABLE_OIL_SOY_ID,
            cls.HYDROGEN_PEROXIDE_3PCT_ID,
            cls.SIMPLE_SYRUP_ID,
        }:
            return CanonicalReferenceResolution(
                raw_id=raw_id,
                canonical_id=normalized,
                role=ReferenceClassRole.LIQUID,
                status=CanonicalReferenceResolutionStatus.RESOLVED_CANONICAL,
            )

        # Safeguard B1-P1: H2O2_AQ requires verified 3% concentration before mapping.
        if normalized == "H2O2_AQ":
            note = (verified_concentration_note or "").strip().lower()
            if "3%" in note or "3 pct" in note or "3_pct" in note or "3pct" in note:
                return CanonicalReferenceResolution(
                    raw_id=raw_id,
                    canonical_id=cls.HYDROGEN_PEROXIDE_3PCT_ID,
                    role=ReferenceClassRole.LIQUID,
                    status=CanonicalReferenceResolutionStatus.RESOLVED_CANONICAL,
                )
            return CanonicalReferenceResolution(
                raw_id=raw_id,
                canonical_id=None,
                role=ReferenceClassRole.LIQUID,
                status=CanonicalReferenceResolutionStatus.UNRESOLVED_MISSING_CONCENTRATION,
                reason="B1_UNRESOLVED_H2O2_CONCENTRATION",
            )

        # Safeguard B1-P2: OIL_VEG requires verified soybean/vegetable-oil formulation.
        if normalized == "OIL_VEG":
            note = (verified_formulation_note or "").strip().lower()
            if "soy" in note or "soybean" in note:
                return CanonicalReferenceResolution(
                    raw_id=raw_id,
                    canonical_id=cls.VEGETABLE_OIL_SOY_ID,
                    role=ReferenceClassRole.LIQUID,
                    status=CanonicalReferenceResolutionStatus.RESOLVED_CANONICAL,
                )
            return CanonicalReferenceResolution(
                raw_id=raw_id,
                canonical_id=None,
                role=ReferenceClassRole.LIQUID,
                status=CanonicalReferenceResolutionStatus.UNRESOLVED_AMBIGUOUS_FORMULATION,
                reason="B1_UNRESOLVED_OIL_FORMULATION",
            )

        # Distinct formulations must never be silently collapsed into the 5 canonical classes.
        if normalized in cls._DISTINCT_LIQUID_IDS:
            return CanonicalReferenceResolution(
                raw_id=raw_id,
                canonical_id=normalized,
                role=ReferenceClassRole.LIQUID,
                status=CanonicalReferenceResolutionStatus.DISTINCT_FORMULATION,
                reason=f"B1_DISTINCT_FORMULATION:{normalized}",
            )

        return CanonicalReferenceResolution(
            raw_id=raw_id,
            canonical_id=None,
            role=cls.role_for(normalized),
            status=CanonicalReferenceResolutionStatus.UNRESOLVED_AMBIGUOUS_FORMULATION,
            reason=f"B1_UNRESOLVED_REFERENCE_ID:{normalized}",
        )


# ---------------------------------------------------------------------------
# Scoped B5: Frozen Milk Holdout Exclusion Policy (LA_B5_MILK_HOLDOUT_V1)
# ---------------------------------------------------------------------------

MILK_HOLDOUT_EXCLUSION_SET_ID = "LA_B5_MILK_HOLDOUT_V1"
MILK_HOLDOUT_POLICY_VERSION = "1.0.0"
HOLDOUT_MILK_REJECTION_CODE = "HOLDOUT_MILK_EXCLUDED_FROM_TRAINING"
EXPECTED_MILK_HOLDOUT_POLICY_SHA256 = (
    "09b585c066f689cb2dbfd2d1b26d0a7a79a410a6b2cc42c59bfddb725d7a3261"
)

FROZEN_MILK_HOLDOUT_IDS_V1: tuple[str, ...] = (
    "BUTTERMILK_KEFIR",
    "CREAM_HALF_HALF",
    "CREAM_HEAVY",
    "MILK",
    "MILK_2PCT",
    "MILK_ALMOND",
    "MILK_COCONUT",
    "MILK_DAIRY",
    "MILK_OAT",
    "MILK_SKIM",
    "MILK_SOY",
    "MILK_WHOLE",
    "WHOLE_MILK",
)


def compute_milk_holdout_policy_sha256() -> str:
    payload = json.dumps(
        {
            "exclusion_set_id": MILK_HOLDOUT_EXCLUSION_SET_ID,
            "version": MILK_HOLDOUT_POLICY_VERSION,
            "exact_excluded_ids_and_aliases": list(FROZEN_MILK_HOLDOUT_IDS_V1),
        },
        sort_keys=True,
        separators=(",", ":"),
    )
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()


def is_milk_holdout_excluded(
    raw_id: str,
    family_id: _B1Optional[str] = None,
) -> tuple[bool, _B1Optional[str], _B1Optional[str]]:
    normalized = raw_id.strip().upper()
    canonical = CanonicalReferenceRegistry.resolve_canonical_reference_id(raw_id).canonical_id
    norm_canon = canonical.strip().upper() if canonical else None
    frozen_set = frozenset(FROZEN_MILK_HOLDOUT_IDS_V1)

    if normalized in frozen_set or (norm_canon is not None and norm_canon in frozen_set):
        return (
            True,
            HOLDOUT_MILK_REJECTION_CODE,
            (
                f"{HOLDOUT_MILK_REJECTION_CODE}: '{raw_id}' is held out under frozen policy "
                f"{MILK_HOLDOUT_EXCLUSION_SET_ID} v{MILK_HOLDOUT_POLICY_VERSION}."
            ),
        )

    norm_family = (family_id or "").strip().upper()
    if normalized.startswith("MILK_") or (norm_canon is not None and norm_canon.startswith("MILK_")) or norm_family == "DAIRY_AND_EMULSIONS":
        return (
            True,
            HOLDOUT_MILK_REJECTION_CODE,
            (
                f"{HOLDOUT_MILK_REJECTION_CODE}: secondary dairy/prefix guard blocked '{raw_id}' "
                f"without altering frozen {MILK_HOLDOUT_EXCLUSION_SET_ID} v{MILK_HOLDOUT_POLICY_VERSION}."
            ),
        )

    return False, None, None


# ---------------------------------------------------------------------------
# Scoped B2: Provenance, Multimodal Separation & Held-Out Validation Gates
# ---------------------------------------------------------------------------


class B2EvidenceFailureCategory(_b1_Enum):
    MISSING = "MISSING"
    CONTRADICTORY = "CONTRADICTORY"
    INVALID = "INVALID"


@_b1_dataclass(frozen=True)
class B2DiagnosticFinding:
    category: B2EvidenceFailureCategory
    code: str
    detail: str


@_b1_dataclass(frozen=True)
class B2OpticalSensorProvenance:
    optical_center_brightness: _B1Optional[float] = None
    optical_interior_contrast: _B1Optional[float] = None
    optical_rim_contrast: _B1Optional[float] = None
    optics_locked: bool = False
    optical_modality_note: str = (
        "Physical optical light-interaction observation only (distinct from barcode/label provenance)."
    )

    @property
    def has_finite_optical_measurement(self) -> bool:
        return any(
            v is not None and math.isfinite(v)
            for v in (
                self.optical_center_brightness,
                self.optical_interior_contrast,
                self.optical_rim_contrast,
            )
        )


@_b1_dataclass(frozen=True)
class B2ThermalProvenance:
    measured_liquid_temp_c: _B1Optional[float] = None
    measured_ambient_temp_c: _B1Optional[float] = None
    temperature_state: _B1Optional[str] = None
    thermal_evidence_conflicting: bool = False
    temperature_anchor_stable: bool = True


def _is_valid_sha256_hex(digest: _B1Optional[str]) -> bool:
    if not digest:
        return False
    cleaned = digest.strip().lower()
    if len(cleaned) != 64:
        return False
    return all(c in "0123456789abcdef" for c in cleaned)


@_b1_dataclass(frozen=True)
class B2AcousticValidationEvidence:
    is_independently_validated: bool
    training_capture_ids: _B1Tuple[str, ...]
    training_raw_wav_sha256s: _B1Tuple[str, ...]
    training_session_ids: _B1Tuple[str, ...]
    training_physical_sample_ids: _B1Tuple[str, ...]
    held_out_validation_capture_ids: _B1Tuple[str, ...]
    held_out_validation_raw_wav_sha256s: _B1Tuple[str, ...]
    held_out_validation_session_ids: _B1Tuple[str, ...]
    held_out_validation_physical_sample_ids: _B1Tuple[str, ...]
    negative_control_passed: bool

    @property
    def has_data_leakage(self) -> bool:
        if set(self.training_capture_ids) & set(self.held_out_validation_capture_ids):
            return True
        train_shas = {s.strip().lower() for s in self.training_raw_wav_sha256s if s.strip()}
        val_shas = {s.strip().lower() for s in self.held_out_validation_raw_wav_sha256s if s.strip()}
        if train_shas & val_shas:
            return True
        train_sessions = {s.strip().lower() for s in self.training_session_ids if s.strip()}
        val_sessions = {s.strip().lower() for s in self.held_out_validation_session_ids if s.strip()}
        if train_sessions & val_sessions:
            return True
        train_samples = {s.strip().lower() for s in self.training_physical_sample_ids if s.strip()}
        val_samples = {s.strip().lower() for s in self.held_out_validation_physical_sample_ids if s.strip()}
        return bool(train_samples & val_samples)

    @property
    def has_valid_raw_wav_sha256s(self) -> bool:
        return (
            bool(self.training_raw_wav_sha256s)
            and bool(self.held_out_validation_raw_wav_sha256s)
            and all(_is_valid_sha256_hex(s) for s in self.training_raw_wav_sha256s)
            and all(_is_valid_sha256_hex(s) for s in self.held_out_validation_raw_wav_sha256s)
        )

    @property
    def has_non_empty_session_ids(self) -> bool:
        return (
            bool(self.training_session_ids)
            and bool(self.held_out_validation_session_ids)
            and all(bool(s.strip()) for s in self.training_session_ids)
            and all(bool(s.strip()) for s in self.held_out_validation_session_ids)
        )

    @property
    def is_qualified_and_leakage_free(self) -> bool:
        return (
            self.is_independently_validated
            and bool(self.training_capture_ids)
            and bool(self.held_out_validation_capture_ids)
            and self.has_non_empty_session_ids
            and self.negative_control_passed
            and not self.has_data_leakage
            and self.has_valid_raw_wav_sha256s
        )

    def validation_findings(self) -> _B1Tuple[B2DiagnosticFinding, ...]:
        findings: list[B2DiagnosticFinding] = []
        if not self.has_valid_raw_wav_sha256s:
            findings.append(
                B2DiagnosticFinding(
                    category=B2EvidenceFailureCategory.MISSING,
                    code="EVIDENCE_MISSING_RAW_WAV_SHA256",
                    detail="Requires valid 64-hex raw WAV SHA-256 digests on training and held-out sets.",
                )
            )
        if not self.held_out_validation_capture_ids or not self.has_non_empty_session_ids:
            findings.append(
                B2DiagnosticFinding(
                    category=B2EvidenceFailureCategory.MISSING,
                    code="EVIDENCE_MISSING_INDEPENDENT_VALIDATION",
                    detail="Independent held-out validation session and capture IDs are required.",
                )
            )
        if self.has_data_leakage:
            findings.append(
                B2DiagnosticFinding(
                    category=B2EvidenceFailureCategory.INVALID,
                    code="EVIDENCE_INVALID_VALIDATION_LEAKAGE",
                    detail="Training and held-out validation share capture, raw WAV hash, session, or physical sample.",
                )
            )
        if not self.is_independently_validated or not self.negative_control_passed:
            findings.append(
                B2DiagnosticFinding(
                    category=B2EvidenceFailureCategory.INVALID,
                    code="EVIDENCE_INVALID_UNVALIDATED_REFERENCE",
                    detail="Reference failed or has not completed independent positive/negative control validation.",
                )
            )
        return tuple(findings)


@_b1_dataclass(frozen=True)
class B2MultimodalEvidenceEnvelope:
    capture_id: _B1Optional[str] = None
    raw_wav_sha256: _B1Optional[str] = None
    measurement_session_id: _B1Optional[str] = None
    physical_sample_id: _B1Optional[str] = None
    container_id: _B1Optional[str] = None
    recording_conditions: _B1Optional[str] = None
    optical_provenance: _B1Optional[B2OpticalSensorProvenance] = None
    barcode_provenance: _B1Optional[ScannerProvenanceMetadata] = None
    thermal_provenance: _B1Optional[B2ThermalProvenance] = None


@_b1_dataclass(frozen=True)
class B2ThreeGateAssessment:
    gate1_acoustic_reference_validated: bool
    gate2_multimodal_evidence_validated: bool
    gate3_final_identification_authorized: bool
    acoustic_reference_eligible_for_comparison: bool
    barcode_claim_label: _B1Optional[str]
    barcode_container_content_verified: bool
    optical_sensor_present: bool
    thermal_present: bool
    findings: _B1Tuple[B2DiagnosticFinding, ...]
    missing_reasons: _B1Tuple[str, ...]
    contradictory_reasons: _B1Tuple[str, ...]
    invalid_reasons: _B1Tuple[str, ...]
    final_disposition: str
    admission_authority_id: _B1Optional[str] = None


def normalized_session_id(raw_id: _B1Optional[str]) -> _B1Optional[str]:
    """Preserve non-empty session identifiers verbatim and keep empty/whitespace IDs as None."""
    if raw_id is None:
        return None
    trimmed = raw_id.strip()
    return trimmed if trimmed else None


def is_local_prototype_deployable(
    *,
    sweep_count: int,
    raw_wav_sha256s: _B1Tuple[str, ...],
    validation_evidence: _B1Optional[B2AcousticValidationEvidence],
    requested_min_samples: int = 2,
) -> bool:
    """Rejects single-scan promotion, missing/checksum-substituted raw WAV SHA-256, and unvalidated prototypes."""
    effective_min = max(2, requested_min_samples)
    distinct_valid_hashes = {
        s.strip().lower() for s in raw_wav_sha256s if _is_valid_sha256_hex(s)
    }
    return (
        sweep_count >= effective_min
        and len(distinct_valid_hashes) >= 2
        and validation_evidence is not None
        and validation_evidence.is_qualified_and_leakage_free
    )


def evaluate_b2_three_gate(
    *,
    candidate_target_id: _B1Optional[str],
    acoustic_validation: _B1Optional[B2AcousticValidationEvidence],
    multimodal_envelope: B2MultimodalEvidenceEnvelope,
    require_optical_evidence: bool = True,
    require_thermal_evidence: bool = True,
    acoustic_comparison_matched: bool = True,
    barcode_matches_acoustic_candidate: _B1Optional[bool] = None,
    optical_agrees_with_acoustic_candidate: _B1Optional[bool] = None,
) -> B2ThreeGateAssessment:
    findings: list[B2DiagnosticFinding] = []

    if acoustic_validation is not None:
        findings.extend(acoustic_validation.validation_findings())
        gate1_ok = acoustic_validation.is_qualified_and_leakage_free
    else:
        findings.append(
            B2DiagnosticFinding(
                category=B2EvidenceFailureCategory.MISSING,
                code="EVIDENCE_MISSING_INDEPENDENT_VALIDATION",
                detail="Candidate acoustic reference lacks independent held-out validation record.",
            )
        )
        gate1_ok = False

    if not _is_valid_sha256_hex(multimodal_envelope.raw_wav_sha256):
        findings.append(
            B2DiagnosticFinding(
                category=B2EvidenceFailureCategory.MISSING,
                code="EVIDENCE_MISSING_RAW_WAV_SHA256",
                detail="Live measurement lacks a 64-hex raw WAV SHA-256 provenance digest.",
            )
        )

    optical_present = (
        multimodal_envelope.optical_provenance is not None
        and multimodal_envelope.optical_provenance.has_finite_optical_measurement
    )
    if require_optical_evidence and not optical_present:
        findings.append(
            B2DiagnosticFinding(
                category=B2EvidenceFailureCategory.MISSING,
                code="EVIDENCE_MISSING_OPTICAL_SENSOR",
                detail="Physical optical measurement is unavailable; barcode cannot substitute for optical sensing.",
            )
        )
    if optical_agrees_with_acoustic_candidate is False:
        findings.append(
            B2DiagnosticFinding(
                category=B2EvidenceFailureCategory.CONTRADICTORY,
                code="EVIDENCE_CONTRADICTION_OPTICAL_VS_ACOUSTIC",
                detail="Physical optical observation disagrees with the acoustic candidate.",
            )
        )

    barcode = multimodal_envelope.barcode_provenance
    if barcode is not None:
        if barcode_matches_acoustic_candidate is False:
            findings.append(
                B2DiagnosticFinding(
                    category=B2EvidenceFailureCategory.CONTRADICTORY,
                    code="EVIDENCE_CONTRADICTION_BARCODE_VS_ACOUSTIC",
                    detail="Scanned package label disagrees with acoustic measurement evidence.",
                )
            )
        if barcode.resolver_status in {"MALFORMED_PAYLOAD", "OFFLINE_UNRESOLVED", "RESOLVED_CATALOG_MISS"}:
            findings.append(
                B2DiagnosticFinding(
                    category=B2EvidenceFailureCategory.MISSING,
                    code="EVIDENCE_MISSING_BARCODE_RESOLUTION",
                    detail=f"Barcode/scanner source unresolved ({barcode.resolver_status}).",
                )
            )

    thermal = multimodal_envelope.thermal_provenance
    thermal_present = (
        thermal is not None
        and thermal.measured_liquid_temp_c is not None
        and math.isfinite(thermal.measured_liquid_temp_c)
    )
    if require_thermal_evidence and not thermal_present:
        findings.append(
            B2DiagnosticFinding(
                category=B2EvidenceFailureCategory.MISSING,
                code="EVIDENCE_MISSING_THERMAL_MEASUREMENT",
                detail="Required liquid temperature measurement is missing.",
            )
        )
    if thermal is not None:
        if thermal.thermal_evidence_conflicting:
            findings.append(
                B2DiagnosticFinding(
                    category=B2EvidenceFailureCategory.CONTRADICTORY,
                    code="EVIDENCE_CONTRADICTION_THERMAL",
                    detail="Thermal sensor readings are mutually contradictory.",
                )
            )
        if not thermal.temperature_anchor_stable or thermal.temperature_state in {"OUT_OF_RANGE", "UNRESOLVED"}:
            findings.append(
                B2DiagnosticFinding(
                    category=B2EvidenceFailureCategory.INVALID,
                    code="EVIDENCE_INVALID_THERMAL_CALIBRATION",
                    detail="Thermal calibration anchor is unstable, out of range, or unresolved.",
                )
            )

    gate1_codes = {
        "EVIDENCE_MISSING_INDEPENDENT_VALIDATION",
        "EVIDENCE_INVALID_VALIDATION_LEAKAGE",
        "EVIDENCE_INVALID_UNVALIDATED_REFERENCE",
    }
    gate2_ok = not any(f.code not in gate1_codes for f in findings)
    gate3_ok = gate1_ok and gate2_ok and acoustic_comparison_matched and (candidate_target_id is not None)

    missing_reasons = tuple(dict.fromkeys(f.code for f in findings if f.category == B2EvidenceFailureCategory.MISSING))
    contradictory_reasons = tuple(dict.fromkeys(f.code for f in findings if f.category == B2EvidenceFailureCategory.CONTRADICTORY))
    invalid_reasons = tuple(dict.fromkeys(f.code for f in findings if f.category == B2EvidenceFailureCategory.INVALID))

    return B2ThreeGateAssessment(
        gate1_acoustic_reference_validated=gate1_ok,
        gate2_multimodal_evidence_validated=gate2_ok,
        gate3_final_identification_authorized=gate3_ok,
        acoustic_reference_eligible_for_comparison=gate1_ok,
        barcode_claim_label=barcode.resolved_product_label if barcode is not None else None,
        barcode_container_content_verified=(barcode.is_container_content_verified if barcode is not None else False),
        optical_sensor_present=optical_present,
        thermal_present=thermal_present,
        findings=tuple(findings),
        missing_reasons=missing_reasons,
        contradictory_reasons=contradictory_reasons,
        invalid_reasons=invalid_reasons,
        final_disposition="IDENTIFIED_BOUNDED" if gate3_ok else "UNKNOWN",
        admission_authority_id=None,
    )


# ---------------------------------------------------------------------------
# Scoped B3: Missing / Non-Calibrated Feature Integrity & Frozen Model Schema
# ---------------------------------------------------------------------------

import hashlib as _b3_hashlib

CORE_REQUIRED_ACOUSTIC_FEATURES: _B1Tuple[str, ...] = (
    "spectral_centroid_hz",
    "log_decay_db_per_s",
    "intra_scan_persistence",
    "peak_dbfs",
    "hf_scatter_db",
    "subband_0_db",
    "subband_1_db",
    "subband_2_db",
    "subband_4_db",
    "cepstral_1",
    "cepstral_2",
    "cepstral_3",
)
CONDITIONAL_SLOPE_FEATURE = "attenuation_slope_db_khz"


def compute_model_schema_sha256(
    *,
    required_feature_names: _B1Tuple[str, ...],
    optional_feature_names: _B1Tuple[str, ...] = (),
    feature_extraction_version: str = "FEAT-1.2.0-CONTINUOUS",
    missing_value_policy: str = "FAIL_CLOSED_MISSING_REQUIRED",
) -> str:
    req_part = ",".join(required_feature_names)
    opt_part = ",".join(sorted(optional_feature_names))
    canonical = f"REQ=[{req_part}]|OPT=[{opt_part}]|EXT={feature_extraction_version}|POLICY={missing_value_policy}"
    return _b3_hashlib.sha256(canonical.encode("utf-8")).hexdigest()


@_b1_dataclass(frozen=True)
class B3FrozenFeatureSchema:
    required_feature_names: _B1Tuple[str, ...]
    optional_feature_names: _B1Tuple[str, ...] = ()
    feature_extraction_version: str = "FEAT-1.2.0-CONTINUOUS"
    missing_value_policy: str = "FAIL_CLOSED_MISSING_REQUIRED"
    model_schema_sha256: str = ""
    has_explicit_frozen_schema: bool = True

    @classmethod
    def create(
        cls,
        *,
        required_feature_names: _B1Tuple[str, ...],
        optional_feature_names: _B1Tuple[str, ...] = (),
        feature_extraction_version: str = "FEAT-1.2.0-CONTINUOUS",
        missing_value_policy: str = "FAIL_CLOSED_MISSING_REQUIRED",
    ) -> B3FrozenFeatureSchema:
        digest = compute_model_schema_sha256(
            required_feature_names=required_feature_names,
            optional_feature_names=optional_feature_names,
            feature_extraction_version=feature_extraction_version,
            missing_value_policy=missing_value_policy,
        )
        return cls(
            required_feature_names=required_feature_names,
            optional_feature_names=optional_feature_names,
            feature_extraction_version=feature_extraction_version,
            missing_value_policy=missing_value_policy,
            model_schema_sha256=digest,
            has_explicit_frozen_schema=True,
        )

    @classmethod
    def from_legacy_dict(cls, payload: dict[str, Any]) -> B3FrozenFeatureSchema:
        req = payload.get("required_feature_names")
        opt = tuple(payload.get("optional_feature_names") or ())
        ext = payload.get("feature_extraction_version")
        policy = payload.get("missing_value_policy")
        digest = payload.get("model_schema_sha256")
        if not req or not ext or not policy or not digest:
            fallback_req = tuple(payload.get("feature_names") or ())
            return cls(
                required_feature_names=fallback_req,
                optional_feature_names=opt,
                feature_extraction_version=str(ext or "FEAT-1.2.0-CONTINUOUS"),
                missing_value_policy=str(policy or "FAIL_CLOSED_MISSING_REQUIRED"),
                model_schema_sha256=str(digest or ""),
                has_explicit_frozen_schema=False,
            )
        req_tuple = tuple(req)
        expected = compute_model_schema_sha256(
            required_feature_names=req_tuple,
            optional_feature_names=opt,
            feature_extraction_version=str(ext),
            missing_value_policy=str(policy),
        )
        return cls(
            required_feature_names=req_tuple,
            optional_feature_names=opt,
            feature_extraction_version=str(ext),
            missing_value_policy=str(policy),
            model_schema_sha256=str(digest),
            has_explicit_frozen_schema=(str(digest) == expected),
        )


@_b1_dataclass(frozen=True)
class B3CanonicalFeatureExtraction:
    values: dict[str, float]
    missing_required_features: _B1Tuple[str, ...]
    missing_optional_features: _B1Tuple[str, ...]
    invalid_features: _B1Tuple[str, ...]


def extract_raw_canonical_feature_map_b3(
    *,
    has_valid_acoustic_measurement: bool,
    spectral_centroid_hz: _B1Optional[float] = None,
    decay_slope_db_per_s: _B1Optional[float] = None,
    attenuation_slope_db_khz: _B1Optional[float] = None,
    intra_scan_persistence: _B1Optional[float] = None,
    peak_dbfs: _B1Optional[float] = None,
    hf_scatter_db: _B1Optional[float] = None,
    sub_band_shape_db: _B1Tuple[_B1Optional[float], ...] = (),
) -> B3CanonicalFeatureExtraction:
    if not has_valid_acoustic_measurement:
        return B3CanonicalFeatureExtraction(
            values={},
            missing_required_features=CORE_REQUIRED_ACOUSTIC_FEATURES,
            missing_optional_features=(CONDITIONAL_SLOPE_FEATURE,),
            invalid_features=("EMPTY_OR_INVALID_ACOUSTIC_MEASUREMENT",),
        )

    values: dict[str, float] = {}
    missing_req: list[str] = []
    missing_opt: list[str] = []
    invalid: list[str] = []

    if spectral_centroid_hz is not None and math.isfinite(spectral_centroid_hz) and spectral_centroid_hz > 0.0:
        values["spectral_centroid_hz"] = float(spectral_centroid_hz)
    else:
        missing_req.append("spectral_centroid_hz")

    if decay_slope_db_per_s is not None and math.isfinite(decay_slope_db_per_s) and decay_slope_db_per_s > 0.0:
        values["decay_db_per_s"] = float(decay_slope_db_per_s)
        values["log_decay_db_per_s"] = math.log(float(decay_slope_db_per_s))
    else:
        if decay_slope_db_per_s is not None and not math.isfinite(decay_slope_db_per_s):
            invalid.append("decay_db_per_s")
        missing_req.append("log_decay_db_per_s")

    if attenuation_slope_db_khz is not None and math.isfinite(attenuation_slope_db_khz):
        values[CONDITIONAL_SLOPE_FEATURE] = float(attenuation_slope_db_khz)
    else:
        missing_opt.append(CONDITIONAL_SLOPE_FEATURE)

    for key, val in (
        ("intra_scan_persistence", intra_scan_persistence),
        ("peak_dbfs", peak_dbfs),
        ("hf_scatter_db", hf_scatter_db),
    ):
        if val is not None and math.isfinite(val):
            values[key] = float(val)
        else:
            missing_req.append(key)

    bands_finite = (
        len(sub_band_shape_db) >= 6
        and all(sub_band_shape_db[i] is not None and math.isfinite(float(sub_band_shape_db[i])) for i in range(6))
    )
    for idx in range(6):
        val = sub_band_shape_db[idx] if idx < len(sub_band_shape_db) else None
        if val is not None and math.isfinite(float(val)):
            values[f"subband_{idx}_db"] = float(val)
        elif idx in (0, 1, 2, 4):
            missing_req.append(f"subband_{idx}_db")

    if bands_finite:
        bands = [float(sub_band_shape_db[i]) for i in range(6)]
        for k in (1, 2, 3):
            norm = math.sqrt(2.0 / 6.0)
            values[f"cepstral_{k}"] = sum(
                bands[i] * math.cos(math.pi * (i + 0.5) * k / 6.0) for i in range(6)
            ) * norm
    else:
        missing_req.extend(["cepstral_1", "cepstral_2", "cepstral_3"])

    return B3CanonicalFeatureExtraction(
        values=values,
        missing_required_features=tuple(missing_req),
        missing_optional_features=tuple(missing_opt),
        invalid_features=tuple(invalid),
    )


def evaluate_b3_required_schema(
    *,
    schema: B3FrozenFeatureSchema,
    extracted: B3CanonicalFeatureExtraction,
) -> _B1Tuple[bool, _B1Optional[str]]:
    if not schema.has_explicit_frozen_schema:
        return False, "UNMIGRATED_LEGACY_MODEL_SCHEMA"
    for req_name in schema.required_feature_names:
        val = extracted.values.get(req_name)
        if val is None or not math.isfinite(val):
            return False, "MISSING_OR_NONFINITE_REQUIRED_FEATURES"
    return True, None



