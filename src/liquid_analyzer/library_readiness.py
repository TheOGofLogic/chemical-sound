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
                role=ReferenceClassRole.UNRESOLVED,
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
                role=ReferenceClassRole.UNRESOLVED,
                status=CanonicalReferenceResolutionStatus.UNRESOLVED_AMBIGUOUS_FORMULATION,
                reason="B1_UNRESOLVED_OIL_FORMULATION",
            )

        # Distinct formulations must never be silently collapsed into the 5 canonical classes.
        if normalized in cls._DISTINCT_LIQUID_IDS:
            return CanonicalReferenceResolution(
                raw_id=raw_id,
                canonical_id=None,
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

