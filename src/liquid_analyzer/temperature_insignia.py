"""5-State Temperature Insignia and Validated Thermal Compensation (`chemical-sound`).

Scope Boundary:
- Implements the 5-state Temperature Insignia (`VALID`, `COMPENSATED`, `OUT OF RANGE`,
  `UNRESOLVED`, `NOT CALIBRATED`) with validated thermal curve compensation and
  strict fail-closed semantics inside `chemical-sound`.
- Treats Build 12 echo-ranging documentation (`Temperature range`) strictly as
  experimental reference evidence motivating anchor-stability checks and fail-closed
  behavior; does NOT import unvalidated ToF temperature calculation logic.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass, field
import math
from typing import Any

TEMP_INSIGNIA_VALID = "VALID"
TEMP_INSIGNIA_COMPENSATED = "COMPENSATED"
TEMP_INSIGNIA_OUT_OF_RANGE = "OUT OF RANGE"
TEMP_INSIGNIA_UNRESOLVED = "UNRESOLVED"
TEMP_INSIGNIA_NOT_CALIBRATED = "NOT CALIBRATED"

TEMP_INSIGNIA_STATES = (
    TEMP_INSIGNIA_VALID,
    TEMP_INSIGNIA_COMPENSATED,
    TEMP_INSIGNIA_OUT_OF_RANGE,
    TEMP_INSIGNIA_UNRESOLVED,
    TEMP_INSIGNIA_NOT_CALIBRATED,
)

PERMITTED_TEMP_INSIGNIA_STATES = frozenset(
    {TEMP_INSIGNIA_VALID, TEMP_INSIGNIA_COMPENSATED}
)

FAIL_CLOSED_TEMP_INSIGNIA_STATES = frozenset(
    {TEMP_INSIGNIA_OUT_OF_RANGE, TEMP_INSIGNIA_UNRESOLVED, TEMP_INSIGNIA_NOT_CALIBRATED}
)


def insignia_allows_classification(state: str) -> bool:
    return state in PERMITTED_TEMP_INSIGNIA_STATES


def insignia_fails_closed(state: str) -> bool:
    return state not in PERMITTED_TEMP_INSIGNIA_STATES


@dataclass(frozen=True)
class ThermalFeatureCurve:
    """Polynomial thermal drift model around `reference_temperature_c`:
    delta(T) = linear_coeff_per_c * (T - T_ref) + quadratic_coeff_per_c2 * (T - T_ref)^2
    """

    linear_coeff_per_c: float
    quadratic_coeff_per_c2: float = 0.0
    provenance_label: str = "CALIBRATED_EMPIRICAL"

    def delta(self, delta_t_c: float) -> float | None:
        if not (
            math.isfinite(delta_t_c)
            and math.isfinite(self.linear_coeff_per_c)
            and math.isfinite(self.quadratic_coeff_per_c2)
        ):
            return None
        val = (
            self.linear_coeff_per_c * delta_t_c
            + self.quadratic_coeff_per_c2 * delta_t_c * delta_t_c
        )
        return val if math.isfinite(val) else None

    def to_dict(self) -> dict[str, Any]:
        return {
            "linear_coeff_per_c": float(self.linear_coeff_per_c),
            "quadratic_coeff_per_c2": float(self.quadratic_coeff_per_c2),
            "provenance_label": self.provenance_label,
        }

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> ThermalFeatureCurve:
        return cls(
            linear_coeff_per_c=float(data["linear_coeff_per_c"]),
            quadratic_coeff_per_c2=float(data.get("quadratic_coeff_per_c2", 0.0)),
            provenance_label=str(data.get("provenance_label", "CALIBRATED_EMPIRICAL")),
        )


@dataclass(frozen=True)
class ThermalCompensationModel:
    """Validated thermal calibration contract for an acoustic liquid profile or setup."""

    is_calibrated: bool
    calibration_id: str | None = None
    calibration_anchor_id: str | None = None
    anchor_stable: bool = True
    reference_temperature_c: float = 22.0
    validated_min_temp_c: float = 18.0
    validated_max_temp_c: float = 28.0
    max_conflict_delta_c: float = 2.5
    compensation_deadband_c: float = 0.25
    calibration_sample_count: int = 0
    feature_curves: dict[str, ThermalFeatureCurve] = field(default_factory=dict)

    def has_valid_calibration_structure(self) -> bool:
        if not self.is_calibrated:
            return False
        vals = (
            self.reference_temperature_c,
            self.validated_min_temp_c,
            self.validated_max_temp_c,
            self.max_conflict_delta_c,
            self.compensation_deadband_c,
        )
        if not all(math.isfinite(v) for v in vals):
            return False
        if self.validated_min_temp_c >= self.validated_max_temp_c:
            return False
        if self.max_conflict_delta_c <= 0.0 or self.compensation_deadband_c < 0.0:
            return False
        if self.calibration_sample_count <= 0:
            return False
        return (
            self.validated_min_temp_c
            <= self.reference_temperature_c
            <= self.validated_max_temp_c
        )

    def to_dict(self) -> dict[str, Any]:
        return {
            "is_calibrated": bool(self.is_calibrated),
            "calibration_id": self.calibration_id,
            "calibration_anchor_id": self.calibration_anchor_id,
            "anchor_stable": bool(self.anchor_stable),
            "reference_temperature_c": float(self.reference_temperature_c),
            "validated_min_temp_c": float(self.validated_min_temp_c),
            "validated_max_temp_c": float(self.validated_max_temp_c),
            "max_conflict_delta_c": float(self.max_conflict_delta_c),
            "compensation_deadband_c": float(self.compensation_deadband_c),
            "calibration_sample_count": int(self.calibration_sample_count),
            "feature_curves": {k: v.to_dict() for k, v in self.feature_curves.items()},
        }

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> ThermalCompensationModel:
        raw_curves = data.get("feature_curves", {}) or {}
        curves = {
            str(k): ThermalFeatureCurve.from_dict(v)
            for k, v in raw_curves.items()
        }
        return cls(
            is_calibrated=bool(data["is_calibrated"]),
            calibration_id=data.get("calibration_id"),
            calibration_anchor_id=data.get("calibration_anchor_id"),
            anchor_stable=bool(data.get("anchor_stable", True)),
            reference_temperature_c=float(data.get("reference_temperature_c", 22.0)),
            validated_min_temp_c=float(data.get("validated_min_temp_c", 18.0)),
            validated_max_temp_c=float(data.get("validated_max_temp_c", 28.0)),
            max_conflict_delta_c=float(data.get("max_conflict_delta_c", 2.5)),
            compensation_deadband_c=float(data.get("compensation_deadband_c", 0.25)),
            calibration_sample_count=int(data.get("calibration_sample_count", 0)),
            feature_curves=curves,
        )


@dataclass(frozen=True)
class ThermalEvidenceInput:
    primary_temperature_c: float | None = None
    secondary_temperature_c: float | None = None
    anchor_stable: bool = True
    has_conflicting_evidence: bool = False


@dataclass(frozen=True)
class TemperatureInsigniaAssessment:
    """Replayable 5-state temperature insignia decision and applied thermal shifts."""

    state: str
    badge_text: str
    allows_classification: bool
    fails_closed: bool
    measured_temperature_c: float | None
    reference_temperature_c: float | None
    validated_range_c: list[float] | None
    temperature_offset_c: float | None
    applied_corrections_by_feature: dict[str, float]
    reason_codes: list[str]
    status_summary: str

    def compensated_mean_vector(
        self, feature_names: list[str], base_mean_vector: list[float]
    ) -> list[float] | None:
        if not self.allows_classification or len(feature_names) != len(base_mean_vector):
            return None
        if self.state != TEMP_INSIGNIA_COMPENSATED or not self.applied_corrections_by_feature:
            return list(base_mean_vector)
        out = list(base_mean_vector)
        for idx, fname in enumerate(feature_names):
            if fname in self.applied_corrections_by_feature:
                delta = float(self.applied_corrections_by_feature[fname])
                if not math.isfinite(delta):
                    return None
                out[idx] += delta
        return out

    def to_dict(self) -> dict[str, Any]:
        return {
            "state": self.state,
            "badge_text": self.badge_text,
            "allows_classification": self.allows_classification,
            "fails_closed": self.fails_closed,
            "measured_temperature_c": self.measured_temperature_c,
            "reference_temperature_c": self.reference_temperature_c,
            "validated_range_c": self.validated_range_c,
            "temperature_offset_c": self.temperature_offset_c,
            "applied_corrections_by_feature": dict(self.applied_corrections_by_feature),
            "reason_codes": list(self.reason_codes),
            "status_summary": self.status_summary,
        }


def assess_temperature_insignia(
    evidence: ThermalEvidenceInput,
    model: ThermalCompensationModel | None,
) -> TemperatureInsigniaAssessment:
    """Evaluate the 5-state Temperature Insignia deterministically with fail-closed bounds."""
    range_arr = (
        None
        if model is None
        else [float(model.validated_min_temp_c), float(model.validated_max_temp_c)]
    )

    # 1. NOT CALIBRATED: Temperature path lacks a valid calibration.
    if model is None or not model.has_valid_calibration_structure():
        return TemperatureInsigniaAssessment(
            state=TEMP_INSIGNIA_NOT_CALIBRATED,
            badge_text=TEMP_INSIGNIA_NOT_CALIBRATED,
            allows_classification=False,
            fails_closed=True,
            measured_temperature_c=evidence.primary_temperature_c,
            reference_temperature_c=None if model is None else model.reference_temperature_c,
            validated_range_c=range_arr,
            temperature_offset_c=None,
            applied_corrections_by_feature={},
            reason_codes=["TEMPERATURE_PATH_NOT_CALIBRATED"],
            status_summary="Temperature path lacks a valid calibration; failing closed without invented correction.",
        )

    # 2. UNRESOLVED: Anchor instability, conflicting sensors, or missing/non-finite reading.
    if not model.anchor_stable or not evidence.anchor_stable:
        return TemperatureInsigniaAssessment(
            state=TEMP_INSIGNIA_UNRESOLVED,
            badge_text=TEMP_INSIGNIA_UNRESOLVED,
            allows_classification=False,
            fails_closed=True,
            measured_temperature_c=evidence.primary_temperature_c,
            reference_temperature_c=model.reference_temperature_c,
            validated_range_c=range_arr,
            temperature_offset_c=None,
            applied_corrections_by_feature={},
            reason_codes=["TEMPERATURE_ANCHOR_UNSTABLE"],
            status_summary="Thermal calibration anchor is unstable; classification failed closed.",
        )

    if evidence.has_conflicting_evidence:
        return TemperatureInsigniaAssessment(
            state=TEMP_INSIGNIA_UNRESOLVED,
            badge_text=TEMP_INSIGNIA_UNRESOLVED,
            allows_classification=False,
            fails_closed=True,
            measured_temperature_c=evidence.primary_temperature_c,
            reference_temperature_c=model.reference_temperature_c,
            validated_range_c=range_arr,
            temperature_offset_c=None,
            applied_corrections_by_feature={},
            reason_codes=["TEMPERATURE_EVIDENCE_CONFLICT"],
            status_summary="Conflicting thermal evidence detected; classification failed closed.",
        )

    primary_t = evidence.primary_temperature_c
    if primary_t is None:
        return TemperatureInsigniaAssessment(
            state=TEMP_INSIGNIA_UNRESOLVED,
            badge_text=TEMP_INSIGNIA_UNRESOLVED,
            allows_classification=False,
            fails_closed=True,
            measured_temperature_c=None,
            reference_temperature_c=model.reference_temperature_c,
            validated_range_c=range_arr,
            temperature_offset_c=None,
            applied_corrections_by_feature={},
            reason_codes=["TEMPERATURE_EVIDENCE_MISSING"],
            status_summary="No temperature measurement available for calibrated thermal path; failed closed.",
        )

    primary_t = float(primary_t)
    if not math.isfinite(primary_t):
        return TemperatureInsigniaAssessment(
            state=TEMP_INSIGNIA_UNRESOLVED,
            badge_text=TEMP_INSIGNIA_UNRESOLVED,
            allows_classification=False,
            fails_closed=True,
            measured_temperature_c=None,
            reference_temperature_c=model.reference_temperature_c,
            validated_range_c=range_arr,
            temperature_offset_c=None,
            applied_corrections_by_feature={},
            reason_codes=["TEMPERATURE_NON_FINITE"],
            status_summary="Temperature input is non-finite; failed closed.",
        )

    if evidence.secondary_temperature_c is not None:
        sec_t = float(evidence.secondary_temperature_c)
        if not math.isfinite(sec_t) or abs(primary_t - sec_t) > model.max_conflict_delta_c:
            return TemperatureInsigniaAssessment(
                state=TEMP_INSIGNIA_UNRESOLVED,
                badge_text=TEMP_INSIGNIA_UNRESOLVED,
                allows_classification=False,
                fails_closed=True,
                measured_temperature_c=primary_t,
                reference_temperature_c=model.reference_temperature_c,
                validated_range_c=range_arr,
                temperature_offset_c=None,
                applied_corrections_by_feature={},
                reason_codes=["TEMPERATURE_SENSOR_DISAGREEMENT"],
                status_summary="Primary and secondary temperature readings conflict beyond tolerance; failed closed.",
            )

    # 3. OUT OF RANGE
    if primary_t < model.validated_min_temp_c or primary_t > model.validated_max_temp_c:
        return TemperatureInsigniaAssessment(
            state=TEMP_INSIGNIA_OUT_OF_RANGE,
            badge_text=TEMP_INSIGNIA_OUT_OF_RANGE,
            allows_classification=False,
            fails_closed=True,
            measured_temperature_c=primary_t,
            reference_temperature_c=model.reference_temperature_c,
            validated_range_c=range_arr,
            temperature_offset_c=None,
            applied_corrections_by_feature={},
            reason_codes=[
                f"TEMPERATURE_OUT_OF_RANGE: {primary_t:.2f} C not in "
                f"[{model.validated_min_temp_c:.2f}, {model.validated_max_temp_c:.2f}] C"
            ],
            status_summary=(
                f"Temperature {primary_t:.1f} C is outside validated range "
                f"[{model.validated_min_temp_c:.1f}, {model.validated_max_temp_c:.1f}] C; failed closed."
            ),
        )

    # 4. COMPENSATED vs VALID
    offset_c = primary_t - model.reference_temperature_c
    if model.feature_curves and abs(offset_c) >= model.compensation_deadband_c:
        applied: dict[str, float] = {}
        for fname, curve in model.feature_curves.items():
            delta = curve.delta(offset_c)
            if delta is None:
                return TemperatureInsigniaAssessment(
                    state=TEMP_INSIGNIA_UNRESOLVED,
                    badge_text=TEMP_INSIGNIA_UNRESOLVED,
                    allows_classification=False,
                    fails_closed=True,
                    measured_temperature_c=primary_t,
                    reference_temperature_c=model.reference_temperature_c,
                    validated_range_c=range_arr,
                    temperature_offset_c=None,
                    applied_corrections_by_feature={},
                    reason_codes=["THERMAL_CURVE_NON_FINITE"],
                    status_summary="Thermal correction curve produced non-finite value; failed closed.",
                )
            if abs(delta) > 1e-12:
                applied[fname] = float(delta)
        if applied:
            return TemperatureInsigniaAssessment(
                state=TEMP_INSIGNIA_COMPENSATED,
                badge_text=TEMP_INSIGNIA_COMPENSATED,
                allows_classification=True,
                fails_closed=False,
                measured_temperature_c=primary_t,
                reference_temperature_c=model.reference_temperature_c,
                validated_range_c=range_arr,
                temperature_offset_c=offset_c,
                applied_corrections_by_feature=applied,
                reason_codes=["TEMPERATURE_COMPENSATION_APPLIED"],
                status_summary=(
                    f"Validated thermal compensation applied for {primary_t:.1f} C "
                    f"(dT = {offset_c:+.2f} C across {len(applied)} feature(s))."
                ),
            )

    return TemperatureInsigniaAssessment(
        state=TEMP_INSIGNIA_VALID,
        badge_text=TEMP_INSIGNIA_VALID,
        allows_classification=True,
        fails_closed=False,
        measured_temperature_c=primary_t,
        reference_temperature_c=model.reference_temperature_c,
        validated_range_c=range_arr,
        temperature_offset_c=offset_c,
        applied_corrections_by_feature={},
        reason_codes=["TEMPERATURE_WITHIN_VALIDATED_RANGE"],
        status_summary=(
            f"Temperature {primary_t:.1f} C is within validated range "
            f"[{model.validated_min_temp_c:.1f}, {model.validated_max_temp_c:.1f}] C; compensation applicable."
        ),
    )


def assess_passive_temperature_bounds(
    temperature_c: float | None,
    secondary_temperature_c: float | None = None,
    anchor_stable: bool = True,
    has_conflicting_evidence: bool = False,
    min_temp_c: float | None = None,
    max_temp_c: float | None = None,
) -> TemperatureInsigniaAssessment:
    range_arr = (
        [float(min_temp_c), float(max_temp_c)]
        if min_temp_c is not None
        and max_temp_c is not None
        and math.isfinite(min_temp_c)
        and math.isfinite(max_temp_c)
        else None
    )
    if not anchor_stable or has_conflicting_evidence:
        return TemperatureInsigniaAssessment(
            state=TEMP_INSIGNIA_UNRESOLVED,
            badge_text=TEMP_INSIGNIA_UNRESOLVED,
            allows_classification=False,
            fails_closed=True,
            measured_temperature_c=temperature_c,
            reference_temperature_c=None,
            validated_range_c=range_arr,
            temperature_offset_c=None,
            applied_corrections_by_feature={},
            reason_codes=[
                "TEMPERATURE_ANCHOR_UNSTABLE"
                if not anchor_stable
                else "TEMPERATURE_EVIDENCE_CONFLICT"
            ],
            status_summary="Thermal evidence is unstable or conflicting; failed closed.",
        )

    if temperature_c is not None:
        t = float(temperature_c)
        if not math.isfinite(t):
            return TemperatureInsigniaAssessment(
                state=TEMP_INSIGNIA_UNRESOLVED,
                badge_text=TEMP_INSIGNIA_UNRESOLVED,
                allows_classification=False,
                fails_closed=True,
                measured_temperature_c=None,
                reference_temperature_c=None,
                validated_range_c=range_arr,
                temperature_offset_c=None,
                applied_corrections_by_feature={},
                reason_codes=["TEMPERATURE_NON_FINITE"],
                status_summary="Temperature input is non-finite.",
            )
        if secondary_temperature_c is not None:
            t2 = float(secondary_temperature_c)
            if not math.isfinite(t2) or abs(t - t2) > 2.5:
                return TemperatureInsigniaAssessment(
                    state=TEMP_INSIGNIA_UNRESOLVED,
                    badge_text=TEMP_INSIGNIA_UNRESOLVED,
                    allows_classification=False,
                    fails_closed=True,
                    measured_temperature_c=t,
                    reference_temperature_c=None,
                    validated_range_c=range_arr,
                    temperature_offset_c=None,
                    applied_corrections_by_feature={},
                    reason_codes=["TEMPERATURE_SENSOR_DISAGREEMENT"],
                    status_summary="Primary and secondary temperatures conflict.",
                )
        if range_arr is not None and (t < range_arr[0] or t > range_arr[1]):
            return TemperatureInsigniaAssessment(
                state=TEMP_INSIGNIA_OUT_OF_RANGE,
                badge_text=TEMP_INSIGNIA_OUT_OF_RANGE,
                allows_classification=False,
                fails_closed=True,
                measured_temperature_c=t,
                reference_temperature_c=None,
                validated_range_c=range_arr,
                temperature_offset_c=None,
                applied_corrections_by_feature={},
                reason_codes=[
                    f"TEMPERATURE_OUT_OF_RANGE: {t:.2f} C not in [{range_arr[0]:.2f}, {range_arr[1]:.2f}] C"
                ],
                status_summary=f"Temperature {t:.1f} C is outside bounds [{range_arr[0]:.1f}, {range_arr[1]:.1f}] C.",
            )

    return TemperatureInsigniaAssessment(
        state=TEMP_INSIGNIA_NOT_CALIBRATED,
        badge_text=TEMP_INSIGNIA_NOT_CALIBRATED,
        allows_classification=False,
        fails_closed=True,
        measured_temperature_c=temperature_c,
        reference_temperature_c=None,
        validated_range_c=range_arr,
        temperature_offset_c=None,
        applied_corrections_by_feature={},
        reason_codes=["TEMPERATURE_PATH_NOT_CALIBRATED"],
        status_summary="No calibrated thermal compensation curve is bound to this profile.",
    )


def evaluate_guard_mode_comparison(
    distance_to_reference: float,
    temperature_insignia: TemperatureInsigniaAssessment,
    consistency_threshold: float = 1.35,
    qc_passed: bool = True,
) -> dict[str, Any]:
    """Library.docx Guard Mode verdict (`CONSISTENT_WITH_REFERENCE` / `SIGNIFICANT_CHANGE_DETECTED`
    / `INCONCLUSIVE` / `INVALID_MEASUREMENT`) enforcing fail-closed temperature gating.
    """
    if not qc_passed or not math.isfinite(distance_to_reference):
        return {
            "status": "INVALID_MEASUREMENT",
            "temperature_insignia": temperature_insignia.to_dict(),
            "reason_codes": ["GUARD_QC_OR_DISTANCE_INVALID"],
        }
    if temperature_insignia.fails_closed:
        return {
            "status": "INCONCLUSIVE",
            "temperature_insignia": temperature_insignia.to_dict(),
            "reason_codes": ["GUARD_TEMP_FAIL_CLOSED"] + list(temperature_insignia.reason_codes),
        }
    verdict = (
        "CONSISTENT_WITH_REFERENCE"
        if distance_to_reference <= consistency_threshold
        else "SIGNIFICANT_CHANGE_DETECTED"
    )
    return {
        "status": verdict,
        "distance": float(distance_to_reference),
        "threshold": float(consistency_threshold),
        "temperature_insignia": temperature_insignia.to_dict(),
        "reason_codes": list(temperature_insignia.reason_codes),
    }
