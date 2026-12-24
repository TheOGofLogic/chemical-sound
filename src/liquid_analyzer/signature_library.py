"""Versioned Liquid Signature Library (LSL-1.0): Stage 1 Compiler, Stage 2 Evaluator, Stage 3 Sonifier.

Governing Logic:
- A list of chemical names never creates the acoustic-to-chemical association.
  Verified physical measurements collected under the intended AcquisitionConfig create the association.
- Supports >= 100 liquid classes and composition families (pure substances, concentration ranges, mixtures).
- Stage 2 evaluates unknown scans ONLY against `VALIDATED_DEPLOYABLE` models matching the exact
  AcquisitionConfig (hardware domain, coupling mode, excitation checksum, preprocessing/feature version,
  and temperature bounds).
- Returns strictly one of 4 mutually exclusive states:
    1. MATCH
    2. AMBIGUOUS
    3. UNKNOWN
    4. INVALID
  Never forces an unknown sample into the nearest listed class.
- Strictly separates three distinct result fields:
    (a) identity_result
    (b) known_reference_description (typical class info, never claimed as directly measured)
    (c) measured_composition_estimate (populated ONLY when a validated quantitative estimator ran)
- Stage 3 musical sonification consumes ONLY preserved Stage 1 + Stage 2 outputs and never feeds back
  into classification.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
import hashlib
import json
import math
from pathlib import Path
from typing import Any

import numpy as np

from .catalog_seed import build_100plus_catalog_entries
from .library_readiness import is_milk_holdout_excluded
from .temperature_insignia import (
    TemperatureInsigniaAssessment,
    ThermalCompensationModel,
    ThermalEvidenceInput,
    assess_passive_temperature_bounds,
    assess_temperature_insignia,
)


LSL_SCHEMA_VERSION = "LSL-1.0.0"
LSL_ALGORITHM_VERSION = "LSL-EVAL-1.0.0"

VALIDATION_STATUSES = frozenset(
    {
        "UNMEASURED_CATALOG_ONLY",
        "PROVISIONAL_BENCH",
        "VALIDATED_DEPLOYABLE",
        "REVOKED",
    }
)

CLASSIFICATION_STATUSES = frozenset({"MATCH", "AMBIGUOUS", "UNKNOWN", "INVALID"})

ENTRY_KINDS = frozenset({"PURE_SUBSTANCE", "CONCENTRATION_FAMILY", "MIXTURE_FAMILY"})


@dataclass(frozen=True)
class AcquisitionConfig:
    """Locked physical and DSP acquisition configuration binding Stage 1 training to Stage 2 scans."""

    config_id: str
    hardware_domain: str  # e.g. PHONE_AIRBORNE_FIXED_FIXTURE | PHONE_LOCAL_VESSEL | CONTACT_ULTRASONIC_LA_H1
    coupling_mode: str  # e.g. AIRBORNE_MODE_A | DIRECT_CONTACT_MODE_B | PITCH_CATCH_ULTRASONIC
    sample_rate_hz: int
    excitation_waveform_id: str
    excitation_sha256: str
    container_spec: str
    geometry_bounds: str
    temperature_c_min: float = 18.0
    temperature_c_max: float = 28.0
    preprocessing_version: str = "PREP-1.0.0"
    feature_extractor_version: str = "FEAT-1.0.0"

    def check_compatibility(
        self,
        other: AcquisitionConfig,
        scan_temperature_c: float | None = None,
    ) -> tuple[bool, list[str]]:
        reasons: list[str] = []
        if self.config_id != other.config_id:
            reasons.append(f"CONFIG_ID_MISMATCH: expected '{self.config_id}', got '{other.config_id}'")
        if self.hardware_domain != other.hardware_domain:
            reasons.append(
                f"HARDWARE_DOMAIN_MISMATCH: expected '{self.hardware_domain}', got '{other.hardware_domain}'"
            )
        if self.coupling_mode != other.coupling_mode:
            reasons.append(f"COUPLING_MODE_MISMATCH: expected '{self.coupling_mode}', got '{other.coupling_mode}'")
        if self.sample_rate_hz != other.sample_rate_hz:
            reasons.append(f"SAMPLE_RATE_MISMATCH: expected {self.sample_rate_hz}, got {other.sample_rate_hz}")
        if self.excitation_sha256 != other.excitation_sha256:
            reasons.append("EXCITATION_WAVEFORM_CHECKSUM_MISMATCH")
        if self.preprocessing_version != other.preprocessing_version:
            reasons.append(
                f"PREPROCESSING_VERSION_MISMATCH: expected '{self.preprocessing_version}', got '{other.preprocessing_version}'"
            )
        if self.feature_extractor_version != other.feature_extractor_version:
            reasons.append(
                f"FEATURE_EXTRACTOR_MISMATCH: expected '{self.feature_extractor_version}', got '{other.feature_extractor_version}'"
            )
        if scan_temperature_c is not None:
            if not math.isfinite(scan_temperature_c):
                reasons.append("TEMPERATURE_NON_FINITE")
            elif scan_temperature_c < self.temperature_c_min or scan_temperature_c > self.temperature_c_max:
                reasons.append(
                    f"TEMPERATURE_OUT_OF_RANGE: {scan_temperature_c:.1f} C not in "
                    f"[{self.temperature_c_min:.1f}, {self.temperature_c_max:.1f}] C"
                )
        return (len(reasons) == 0), reasons

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> AcquisitionConfig:
        return cls(
            config_id=str(data["config_id"]),
            hardware_domain=str(data["hardware_domain"]),
            coupling_mode=str(data["coupling_mode"]),
            sample_rate_hz=int(data["sample_rate_hz"]),
            excitation_waveform_id=str(data["excitation_waveform_id"]),
            excitation_sha256=str(data["excitation_sha256"]),
            container_spec=str(data["container_spec"]),
            geometry_bounds=str(data["geometry_bounds"]),
            temperature_c_min=float(data.get("temperature_c_min", 18.0)),
            temperature_c_max=float(data.get("temperature_c_max", 28.0)),
            preprocessing_version=str(data.get("preprocessing_version", "PREP-1.0.0")),
            feature_extractor_version=str(data.get("feature_extractor_version", "FEAT-1.0.0")),
        )


@dataclass(frozen=True)
class VerifiedSampleRef:
    """Traceable reference to a verified physical training measurement."""

    sample_id: str
    batch_id: str
    session_id: str
    container_id: str
    raw_wav_sha256: str
    temperature_c: float | None = None
    concentration_value: float | None = None
    concentration_unit: str | None = None
    lab_verification_note: str = ""

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> VerifiedSampleRef:
        return cls(
            sample_id=str(data["sample_id"]),
            batch_id=str(data["batch_id"]),
            session_id=str(data["session_id"]),
            container_id=str(data["container_id"]),
            raw_wav_sha256=str(data["raw_wav_sha256"]),
            temperature_c=None if data.get("temperature_c") is None else float(data["temperature_c"]),
            concentration_value=None if data.get("concentration_value") is None else float(data["concentration_value"]),
            concentration_unit=data.get("concentration_unit"),
            lab_verification_note=str(data.get("lab_verification_note", "")),
        )


@dataclass(frozen=True)
class KnownReferenceDescription:
    """Static class-level reference description; NEVER presented as a direct sample measurement."""

    typical_formula: str
    typical_constituents: list[dict[str, str]]
    nominal_concentration_note: str
    disclaimer: str = (
        "Reference description typically associated with this library class. "
        "Does NOT represent a direct chemical composition measurement of this sample."
    )

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> KnownReferenceDescription:
        return cls(
            typical_formula=str(data["typical_formula"]),
            typical_constituents=list(data.get("typical_constituents", [])),
            nominal_concentration_note=str(data.get("nominal_concentration_note", "")),
            disclaimer=str(
                data.get(
                    "disclaimer",
                    "Reference description typically associated with this library class. "
                    "Does NOT represent a direct chemical composition measurement of this sample.",
                )
            ),
        )


@dataclass(frozen=True)
class QuantitativeEstimatorSpec:
    """Validated regression/curve model for direct composition estimation (e.g., salinity %, ethanol %)."""

    analyte_name: str
    unit: str
    feature_names: list[str]
    weights: list[float]
    intercept: float
    validated_range_min: float
    validated_range_max: float
    validation_rmse: float
    is_validated: bool
    model_version: str = "QEST-LINEAR-1.0.0"

    def predict(self, feature_map: dict[str, float]) -> MeasuredCompositionEstimate | None:
        if not self.is_validated:
            return None
        vals: list[float] = []
        for fname in self.feature_names:
            if fname not in feature_map or not math.isfinite(feature_map[fname]):
                return None
            vals.append(float(feature_map[fname]))
        est = float(self.intercept + sum(w * x for w, x in zip(self.weights, vals)))
        if not math.isfinite(est):
            return None
        in_range = (self.validated_range_min <= est <= self.validated_range_max)
        return MeasuredCompositionEstimate(
            analyte_name=self.analyte_name,
            estimated_value=round(est, 4),
            uncertainty_pm=round(float(self.validation_rmse), 4),
            unit=self.unit,
            within_validated_range=in_range,
            model_version=self.model_version,
        )

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> QuantitativeEstimatorSpec:
        return cls(
            analyte_name=str(data["analyte_name"]),
            unit=str(data["unit"]),
            feature_names=[str(x) for x in data["feature_names"]],
            weights=[float(x) for x in data["weights"]],
            intercept=float(data["intercept"]),
            validated_range_min=float(data["validated_range_min"]),
            validated_range_max=float(data["validated_range_max"]),
            validation_rmse=float(data["validation_rmse"]),
            is_validated=bool(data["is_validated"]),
            model_version=str(data.get("model_version", "QEST-LINEAR-1.0.0")),
        )


@dataclass(frozen=True)
class MeasuredCompositionEstimate:
    """Directly measured quantitative component estimate (populated ONLY when validated)."""

    analyte_name: str
    estimated_value: float
    uncertainty_pm: float
    unit: str
    within_validated_range: bool
    model_version: str

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass(frozen=True)
class ClassDistributionModel:
    """Bounded statistical acoustic signature distribution trained from verified physical samples."""

    feature_names: list[str]
    mean_vector: list[float]
    inv_cov_matrix: list[list[float]]  # Shrunk regularized inverse covariance for Mahalanobis distance
    within_class_dispersion: float
    match_threshold: float
    ambiguous_threshold: float
    min_margin_over_runner_up: float
    training_sample_count: int
    training_batch_count: int

    def mahalanobis_distance(
        self,
        feature_map: dict[str, float],
        adjusted_mean_vector: list[float] | None = None,
    ) -> float | None:
        vec: list[float] = []
        for fname in self.feature_names:
            if fname not in feature_map:
                return None
            v = float(feature_map[fname])
            if not math.isfinite(v):
                return None
            vec.append(v)
        x = np.asarray(vec, dtype=np.float64)
        mu_source = self.mean_vector if adjusted_mean_vector is None else adjusted_mean_vector
        if len(mu_source) != len(self.feature_names):
            return None
        mu = np.asarray(mu_source, dtype=np.float64)
        inv_cov = np.asarray(self.inv_cov_matrix, dtype=np.float64)
        diff = x - mu
        quad = float(diff @ inv_cov @ diff)
        if not math.isfinite(quad) or quad < 0.0:
            return None
        return math.sqrt(quad / max(1, len(self.feature_names)))

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> ClassDistributionModel:
        return cls(
            feature_names=[str(x) for x in data["feature_names"]],
            mean_vector=[float(x) for x in data["mean_vector"]],
            inv_cov_matrix=[[float(v) for v in row] for row in data["inv_cov_matrix"]],
            within_class_dispersion=float(data["within_class_dispersion"]),
            match_threshold=float(data["match_threshold"]),
            ambiguous_threshold=float(data["ambiguous_threshold"]),
            min_margin_over_runner_up=float(data["min_margin_over_runner_up"]),
            training_sample_count=int(data["training_sample_count"]),
            training_batch_count=int(data["training_batch_count"]),
        )


@dataclass
class LiquidLibraryEntry:
    """Complete library record associating an identity with verified acoustic measurements & governance."""

    entry_id: str
    display_name: str
    family_id: str
    entry_kind: str
    known_reference_description: KnownReferenceDescription
    concentration_range: str
    known_variants_and_mixtures: list[str]
    known_interferents: list[str]
    temperature_c_range: tuple[float, float] = (18.0, 28.0)
    acquisition_config_id: str | None = None
    algorithm_version: str = LSL_ALGORITHM_VERSION
    validation_status: str = "UNMEASURED_CATALOG_ONLY"
    verified_sample_refs: list[VerifiedSampleRef] = field(default_factory=list)
    distribution_model: ClassDistributionModel | None = None
    quantitative_estimator: QuantitativeEstimatorSpec | None = None
    validation_metrics: dict[str, Any] | None = None
    thermal_compensation_model: ThermalCompensationModel | None = None

    def is_deployable_for(self, config_id: str) -> bool:
        excluded, _, _ = is_milk_holdout_excluded(self.entry_id, family_id=self.family_id)
        if excluded:
            return False
        return (
            self.validation_status == "VALIDATED_DEPLOYABLE"
            and self.distribution_model is not None
            and self.acquisition_config_id == config_id
            and len(self.verified_sample_refs) >= 2
        )

    def to_dict(self) -> dict[str, Any]:
        out = {
            "entry_id": self.entry_id,
            "display_name": self.display_name,
            "family_id": self.family_id,
            "entry_kind": self.entry_kind,
            "known_reference_description": self.known_reference_description.to_dict(),
            "concentration_range": self.concentration_range,
            "known_variants_and_mixtures": list(self.known_variants_and_mixtures),
            "known_interferents": list(self.known_interferents),
            "temperature_c_range": [self.temperature_c_range[0], self.temperature_c_range[1]],
            "acquisition_config_id": self.acquisition_config_id,
            "algorithm_version": self.algorithm_version,
            "validation_status": self.validation_status,
            "verified_sample_refs": [r.to_dict() for r in self.verified_sample_refs],
            "distribution_model": None if self.distribution_model is None else self.distribution_model.to_dict(),
            "quantitative_estimator": (
                None if self.quantitative_estimator is None else self.quantitative_estimator.to_dict()
            ),
            "validation_metrics": self.validation_metrics,
        }
        if self.thermal_compensation_model is not None:
            out["thermal_compensation_model"] = self.thermal_compensation_model.to_dict()
        return out

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> LiquidLibraryEntry:
        t_range = data.get("temperature_c_range", [18.0, 28.0])
        return cls(
            entry_id=str(data["entry_id"]),
            display_name=str(data["display_name"]),
            family_id=str(data["family_id"]),
            entry_kind=str(data["entry_kind"]),
            known_reference_description=KnownReferenceDescription.from_dict(data["known_reference_description"]),
            concentration_range=str(data["concentration_range"]),
            known_variants_and_mixtures=[str(x) for x in data.get("known_variants_and_mixtures", [])],
            known_interferents=[str(x) for x in data.get("known_interferents", [])],
            temperature_c_range=(float(t_range[0]), float(t_range[1])),
            acquisition_config_id=data.get("acquisition_config_id"),
            algorithm_version=str(data.get("algorithm_version", LSL_ALGORITHM_VERSION)),
            validation_status=str(data.get("validation_status", "UNMEASURED_CATALOG_ONLY")),
            verified_sample_refs=[VerifiedSampleRef.from_dict(r) for r in data.get("verified_sample_refs", [])],
            distribution_model=(
                None
                if data.get("distribution_model") is None
                else ClassDistributionModel.from_dict(data["distribution_model"])
            ),
            quantitative_estimator=(
                None
                if data.get("quantitative_estimator") is None
                else QuantitativeEstimatorSpec.from_dict(data["quantitative_estimator"])
            ),
            validation_metrics=data.get("validation_metrics"),
            thermal_compensation_model=(
                None
                if data.get("thermal_compensation_model") is None
                else ThermalCompensationModel.from_dict(data["thermal_compensation_model"])
            ),
        )


@dataclass
class LiquidSignatureLibrary:
    """Versioned, checksum-verified Liquid Signature Library bundle (`LSL-1.0`)."""

    library_id: str
    library_version: str
    acquisition_config: AcquisitionConfig
    entries: list[LiquidLibraryEntry]
    schema_version: str = LSL_SCHEMA_VERSION
    algorithm_version: str = LSL_ALGORITHM_VERSION
    created_utc: str = field(default_factory=lambda: datetime.now(timezone.utc).isoformat())
    bundle_sha256: str = ""
    thermal_calibration: ThermalCompensationModel | None = None
    enforce_temperature_insignia: bool = False

    def __post_init__(self) -> None:
        if not self.bundle_sha256:
            self.bundle_sha256 = self.compute_digest()

    @property
    def active_entries(self) -> list[LiquidLibraryEntry]:
        return [e for e in self.entries if e.is_deployable_for(self.acquisition_config.config_id)]

    def compute_digest(self) -> str:
        payload = self._body_dict()
        canonical = json.dumps(payload, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode("utf-8")
        return hashlib.sha256(canonical).hexdigest()

    def verify_integrity(self) -> bool:
        return bool(self.bundle_sha256) and (self.bundle_sha256 == self.compute_digest())

    def _body_dict(self) -> dict[str, Any]:
        body: dict[str, Any] = {
            "schema_version": self.schema_version,
            "library_id": self.library_id,
            "library_version": self.library_version,
            "algorithm_version": self.algorithm_version,
            "created_utc": self.created_utc,
            "acquisition_config": self.acquisition_config.to_dict(),
            "supported_catalog_count": len(self.entries),
            "validated_active_count": len(self.active_entries),
            "entries": [e.to_dict() for e in self.entries],
        }
        if self.thermal_calibration is not None:
            body["thermal_calibration"] = self.thermal_calibration.to_dict()
        if self.enforce_temperature_insignia:
            body["enforce_temperature_insignia"] = True
        return body

    def to_dict(self) -> dict[str, Any]:
        body = self._body_dict()
        body["bundle_sha256"] = self.compute_digest()
        return body

    def save_json(self, path: Path | str) -> Path:
        p = Path(path)
        p.parent.mkdir(parents=True, exist_ok=True)
        self.bundle_sha256 = self.compute_digest()
        p.write_text(json.dumps(self.to_dict(), indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        return p

    @classmethod
    def load_json(cls, path: Path | str, verify_digest: bool = True) -> LiquidSignatureLibrary:
        raw = json.loads(Path(path).read_text(encoding="utf-8"))
        lib = cls(
            library_id=str(raw["library_id"]),
            library_version=str(raw["library_version"]),
            acquisition_config=AcquisitionConfig.from_dict(raw["acquisition_config"]),
            entries=[LiquidLibraryEntry.from_dict(e) for e in raw["entries"]],
            schema_version=str(raw.get("schema_version", LSL_SCHEMA_VERSION)),
            algorithm_version=str(raw.get("algorithm_version", LSL_ALGORITHM_VERSION)),
            created_utc=str(raw.get("created_utc", "")),
            bundle_sha256=str(raw.get("bundle_sha256", "")),
            thermal_calibration=(
                None
                if raw.get("thermal_calibration") is None
                else ThermalCompensationModel.from_dict(raw["thermal_calibration"])
            ),
            enforce_temperature_insignia=bool(raw.get("enforce_temperature_insignia", False)),
        )
        if verify_digest and not lib.verify_integrity():
            raise ValueError(
                f"LiquidSignatureLibrary integrity check failed for '{lib.library_id}' "
                f"(stored={lib.bundle_sha256[:12]}..., computed={lib.compute_digest()[:12]}...)."
            )
        return lib


@dataclass(frozen=True)
class VerifiedTrainingSample:
    """Stage 1 verified physical sample measurement bound to an AcquisitionConfig."""

    entry_id: str
    sample_ref: VerifiedSampleRef
    acquisition_config: AcquisitionConfig
    features: dict[str, float]
    qc_passed: bool = True


@dataclass(frozen=True)
class AcousticScanObservation:
    """Stage 1->2 preserved physical measurement record (contains ZERO chemical names)."""

    scan_id: str
    acquisition_config: AcquisitionConfig
    features: dict[str, float]
    qc_passed: bool
    qc_failure_reasons: list[str] = field(default_factory=list)
    temperature_c: float | None = None
    snr_db: float | None = None
    baseline_delta: dict[str, float] | None = None
    secondary_temperature_c: float | None = None
    temperature_anchor_stable: bool = True
    thermal_evidence_conflicting: bool = False


@dataclass(frozen=True)
class CandidateDistance:
    entry_id: str
    display_name: str
    distance: float
    match_threshold: float
    ambiguous_threshold: float

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass(frozen=True)
class IdentityResult:
    """Part 1 of the 3-part result contract: strictly bounded 4-state identity outcome."""

    status: str  # MATCH | AMBIGUOUS | UNKNOWN | INVALID
    matched_entry_id: str | None
    matched_display_name: str | None
    plausible_candidates: list[CandidateDistance]
    winning_distance: float | None
    winning_margin: float | None
    reason_codes: list[str]
    library_id: str
    library_version: str
    acquisition_config_id: str

    def to_dict(self) -> dict[str, Any]:
        return {
            "status": self.status,
            "matched_entry_id": self.matched_entry_id,
            "matched_display_name": self.matched_display_name,
            "plausible_candidates": [c.to_dict() for c in self.plausible_candidates],
            "winning_distance": self.winning_distance,
            "winning_margin": self.winning_margin,
            "reason_codes": list(self.reason_codes),
            "library_id": self.library_id,
            "library_version": self.library_version,
            "acquisition_config_id": self.acquisition_config_id,
        }


@dataclass(frozen=True)
class LiquidAnalysisResult:
    """Complete Stage 2 output preserving Stage 1 measurement + strictly separated 3-part result."""

    scan_id: str
    measured_features: dict[str, float]
    identity_result: IdentityResult
    known_reference_description: KnownReferenceDescription | None
    measured_composition_estimate: MeasuredCompositionEstimate | None
    diagnostic_ranked_candidates: list[CandidateDistance]
    baseline_delta: dict[str, float] | None = None
    temperature_insignia: TemperatureInsigniaAssessment | None = None

    def to_dict(self) -> dict[str, Any]:
        out = {
            "scan_id": self.scan_id,
            "measured_features": dict(self.measured_features),
            "identity_result": self.identity_result.to_dict(),
            "known_reference_description": (
                None if self.known_reference_description is None else self.known_reference_description.to_dict()
            ),
            "measured_composition_estimate": (
                None if self.measured_composition_estimate is None else self.measured_composition_estimate.to_dict()
            ),
            "diagnostic_ranked_candidates": [c.to_dict() for c in self.diagnostic_ranked_candidates],
            "baseline_delta": self.baseline_delta,
        }
        if self.temperature_insignia is not None:
            out["temperature_insignia"] = self.temperature_insignia.to_dict()
        return out


@dataclass(frozen=True)
class SonificationPlan:
    """Stage 3 musical encoding derived strictly downstream from preserved Stage 1 + Stage 2 outputs."""

    status: str
    root_frequency_hz: float
    chord_frequencies_hz: list[float]
    harmonic_brightness: float
    decay_rate_per_sec: float
    stability_index: float
    encoding_summary: str

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


# ---------------------------------------------------------------------------
# Stage 1: Verified Sample Library Compiler
# ---------------------------------------------------------------------------


def build_base_100plus_library(
    library_id: str,
    library_version: str,
    acquisition_config: AcquisitionConfig,
) -> LiquidSignatureLibrary:
    """Initialize a versioned >=100-class library where every entry starts UNMEASURED_CATALOG_ONLY."""
    raw_entries = build_100plus_catalog_entries()
    entries = [LiquidLibraryEntry.from_dict(r) for r in raw_entries]
    return LiquidSignatureLibrary(
        library_id=library_id,
        library_version=library_version,
        acquisition_config=acquisition_config,
        entries=entries,
    )


def compile_library_from_verified_samples(
    library_id: str,
    library_version: str,
    acquisition_config: AcquisitionConfig,
    verified_samples: list[VerifiedTrainingSample],
    feature_names: list[str],
    min_samples_per_class: int = 3,
    min_batches_per_class: int = 1,
    covariance_shrinkage: float = 0.15,
    match_threshold_scale: float = 1.35,
    ambiguous_threshold_scale: float = 1.95,
    min_margin_over_runner_up: float = 0.25,
    quantitative_analyte_by_entry: dict[str, tuple[str, str]] | None = None,
) -> LiquidSignatureLibrary:
    """Stage 1: Associate verified physical measurements with library entries under a locked AcquisitionConfig.

    - Rejects any sample whose AcquisitionConfig does not match `acquisition_config` or whose QC failed.
    - Only entries with >= `min_samples_per_class` and >= `min_batches_per_class` verified samples AND
      passing finite-covariance / within-vs-between separability checks are promoted to `VALIDATED_DEPLOYABLE`.
    - All other entries in the 100+ catalog remain `UNMEASURED_CATALOG_ONLY` (zero fabricated signatures).
    """
    if not feature_names:
        raise ValueError("feature_names must be non-empty.")

    lib = build_base_100plus_library(
        library_id=library_id,
        library_version=library_version,
        acquisition_config=acquisition_config,
    )
    entry_by_id = {e.entry_id: e for e in lib.entries}

    grouped: dict[str, list[VerifiedTrainingSample]] = {}
    for sample in verified_samples:
        if not sample.qc_passed:
            continue
        ok, reasons = acquisition_config.check_compatibility(
            sample.acquisition_config,
            scan_temperature_c=sample.sample_ref.temperature_c,
        )
        if not ok:
            raise ValueError(
                f"Training sample '{sample.sample_ref.sample_id}' violates locked AcquisitionConfig: {'; '.join(reasons)}"
            )
        if sample.entry_id not in entry_by_id:
            raise KeyError(f"Unknown catalog entry_id '{sample.entry_id}'. Add to catalog before compiling.")
        target_entry = entry_by_id[sample.entry_id]
        excluded, _, detail = is_milk_holdout_excluded(
            sample.entry_id,
            family_id=target_entry.family_id,
        )
        if excluded:
            raise ValueError(detail or "HOLDOUT_MILK_EXCLUDED_FROM_TRAINING")
        grouped.setdefault(sample.entry_id, []).append(sample)

    # First pass: compute per-class statistics and leave-one-out normalized distances
    provisional_models: dict[str, tuple[ClassDistributionModel, np.ndarray]] = {}
    for eid, samples in grouped.items():
        batches = {s.sample_ref.batch_id for s in samples}
        if len(samples) < min_samples_per_class or len(batches) < min_batches_per_class:
            entry = entry_by_id[eid]
            entry.acquisition_config_id = acquisition_config.config_id
            entry.verified_sample_refs = [s.sample_ref for s in samples]
            entry.validation_status = "PROVISIONAL_BENCH"
            entry.validation_metrics = {
                "promoted": False,
                "reason": (
                    f"Insufficient verified training support "
                    f"(samples={len(samples)}/{min_samples_per_class}, batches={len(batches)}/{min_batches_per_class})."
                ),
            }
            continue

        mat = np.asarray([[float(s.features[f]) for f in feature_names] for s in samples], dtype=np.float64)
        if not np.all(np.isfinite(mat)):
            raise ValueError(f"Non-finite feature value found while compiling class '{eid}'.")

        mu = np.mean(mat, axis=0)
        if mat.shape[0] > 1:
            cov = np.cov(mat, rowvar=False, ddof=1)
            if cov.ndim == 0:
                cov = np.asarray([[float(cov)]], dtype=np.float64)
        else:
            cov = np.eye(len(feature_names), dtype=np.float64)

        diag_var = np.maximum(np.diag(cov), 1e-6)
        mean_var = float(np.mean(diag_var))
        shrunk_cov = (1.0 - covariance_shrinkage) * cov + covariance_shrinkage * np.diag(
            np.maximum(diag_var, 0.25 * mean_var)
        )
        shrunk_cov = shrunk_cov + np.eye(len(feature_names), dtype=np.float64) * 1e-6
        inv_cov = np.linalg.pinv(shrunk_cov)

        # Compute leave-one-out distances to set empirical bounded thresholds without overfitting
        loo_dists: list[float] = []
        d_dim = len(feature_names)
        for idx in range(mat.shape[0]):
            others = np.delete(mat, idx, axis=0)
            mu_loo = np.mean(others, axis=0)
            diff = mat[idx] - mu_loo
            q = max(0.0, float(diff @ inv_cov @ diff))
            loo_dists.append(math.sqrt(q / d_dim))

        within_disp = float(np.mean(loo_dists))
        q95 = float(np.quantile(loo_dists, 0.95))
        match_thr = max(1.0, q95 * match_threshold_scale)
        ambig_thr = max(match_thr + 0.35, q95 * ambiguous_threshold_scale)

        model = ClassDistributionModel(
            feature_names=list(feature_names),
            mean_vector=[float(v) for v in mu],
            inv_cov_matrix=[[float(v) for v in row] for row in inv_cov],
            within_class_dispersion=round(within_disp, 5),
            match_threshold=round(match_thr, 5),
            ambiguous_threshold=round(ambig_thr, 5),
            min_margin_over_runner_up=round(float(min_margin_over_runner_up), 5),
            training_sample_count=len(samples),
            training_batch_count=len(batches),
        )
        provisional_models[eid] = (model, mat)

    # Second pass: check pairwise separation (D_within < D_between) and fit optional validated quantitative estimators
    for eid, (model, mat) in provisional_models.items():
        samples = grouped[eid]
        entry = entry_by_id[eid]

        nearest_between: float | None = None
        nearest_other_id: str | None = None
        for other_id, (other_model, _) in provisional_models.items():
            if other_id == eid:
                continue
            other_mu_map = dict(zip(other_model.feature_names, other_model.mean_vector))
            d_between = model.mahalanobis_distance(other_mu_map)
            if d_between is not None and (nearest_between is None or d_between < nearest_between):
                nearest_between = d_between
                nearest_other_id = other_id

        separable = (nearest_between is None) or (model.within_class_dispersion < nearest_between)
        entry.acquisition_config_id = acquisition_config.config_id
        entry.algorithm_version = LSL_ALGORITHM_VERSION
        entry.verified_sample_refs = [s.sample_ref for s in samples]
        entry.distribution_model = model

        temps = [s.sample_ref.temperature_c for s in samples if s.sample_ref.temperature_c is not None]
        if temps:
            entry.temperature_c_range = (
                max(acquisition_config.temperature_c_min, min(temps) - 2.0),
                min(acquisition_config.temperature_c_max, max(temps) + 2.0),
            )

        # Optional validated quantitative estimator if concentration labels vary across verified samples
        quant_spec: QuantitativeEstimatorSpec | None = None
        if quantitative_analyte_by_entry and eid in quantitative_analyte_by_entry:
            analyte_name, unit = quantitative_analyte_by_entry[eid]
            conc_rows = [
                (i, s.sample_ref.concentration_value)
                for i, s in enumerate(samples)
                if s.sample_ref.concentration_value is not None
            ]
            if len(conc_rows) >= max(4, len(feature_names) + 1):
                idxs = [r[0] for r in conc_rows]
                y = np.asarray([float(r[1]) for r in conc_rows], dtype=np.float64)
                if float(np.std(y)) > 1e-6:
                    x_sub = mat[idxs]
                    x_aug = np.hstack([x_sub, np.ones((x_sub.shape[0], 1), dtype=np.float64)])
                    # Ridge least-squares fit + leave-one-out RMSE check
                    reg = np.eye(x_aug.shape[1], dtype=np.float64) * 1e-3
                    reg[-1, -1] = 0.0
                    coef = np.linalg.solve(x_aug.T @ x_aug + reg, x_aug.T @ y)
                    loo_err_sq: list[float] = []
                    for j in range(x_aug.shape[0]):
                        xa_tr = np.delete(x_aug, j, axis=0)
                        y_tr = np.delete(y, j)
                        c_loo = np.linalg.solve(xa_tr.T @ xa_tr + reg, xa_tr.T @ y_tr)
                        pred = float(x_aug[j] @ c_loo)
                        loo_err_sq.append((pred - float(y[j])) ** 2)
                    loo_rmse = math.sqrt(float(np.mean(loo_err_sq)))
                    r2 = 1.0 - (float(np.mean(loo_err_sq)) / max(1e-9, float(np.var(y))))
                    quant_spec = QuantitativeEstimatorSpec(
                        analyte_name=analyte_name,
                        unit=unit,
                        feature_names=list(feature_names),
                        weights=[float(v) for v in coef[:-1]],
                        intercept=float(coef[-1]),
                        validated_range_min=float(np.min(y)),
                        validated_range_max=float(np.max(y)),
                        validation_rmse=round(loo_rmse, 5),
                        is_validated=(r2 >= 0.70),
                    )
        entry.quantitative_estimator = quant_spec

        entry.validation_status = "VALIDATED_DEPLOYABLE" if separable else "PROVISIONAL_BENCH"
        entry.validation_metrics = {
            "promoted": separable,
            "d_within": round(model.within_class_dispersion, 5),
            "nearest_d_between": None if nearest_between is None else round(nearest_between, 5),
            "nearest_other_entry_id": nearest_other_id,
            "training_sample_count": len(samples),
            "training_batch_count": model.training_batch_count,
            "has_validated_quantitative_estimator": bool(quant_spec and quant_spec.is_validated),
        }

    lib.bundle_sha256 = lib.compute_digest()
    return lib


# ---------------------------------------------------------------------------
# Stage 2: Open-Set 4-State Classification Engine
# ---------------------------------------------------------------------------


def evaluate_unknown_scan(
    observation: AcousticScanObservation,
    library: LiquidSignatureLibrary,
) -> LiquidAnalysisResult:
    """Stage 2: Classify an unknown scan against bounded validated models in the active library.

    Returns strictly MATCH, AMBIGUOUS, UNKNOWN, or INVALID. Never forces nearest-neighbor identity.
    """
    # 1. Integrity, QC, and Acquisition Configuration Gate -> INVALID
    deployable = library.active_entries
    has_calibrated_thermal = (library.thermal_calibration is not None) or any(
        e.thermal_compensation_model is not None for e in deployable
    )
    thermal_gating_active = (
        library.enforce_temperature_insignia
        or has_calibrated_thermal
        or (not observation.temperature_anchor_stable)
        or observation.thermal_evidence_conflicting
    )
    thermal_input = ThermalEvidenceInput(
        primary_temperature_c=observation.temperature_c,
        secondary_temperature_c=observation.secondary_temperature_c,
        anchor_stable=observation.temperature_anchor_stable,
        has_conflicting_evidence=observation.thermal_evidence_conflicting,
    )
    passive_insignia = assess_passive_temperature_bounds(
        temperature_c=observation.temperature_c,
        secondary_temperature_c=observation.secondary_temperature_c,
        anchor_stable=observation.temperature_anchor_stable,
        has_conflicting_evidence=observation.thermal_evidence_conflicting,
        min_temp_c=library.acquisition_config.temperature_c_min,
        max_temp_c=library.acquisition_config.temperature_c_max,
    )

    invalid_reasons: list[str] = []
    if not library.verify_integrity():
        invalid_reasons.append("LIBRARY_INTEGRITY_CHECKSUM_FAILED")
    if not observation.qc_passed:
        invalid_reasons.extend(observation.qc_failure_reasons or ["SIGNAL_QC_FAILED"])
    cfg_ok, cfg_reasons = library.acquisition_config.check_compatibility(
        observation.acquisition_config,
        scan_temperature_c=None if has_calibrated_thermal else observation.temperature_c,
    )
    if not cfg_ok:
        invalid_reasons.extend(cfg_reasons)

    if not observation.temperature_anchor_stable or observation.thermal_evidence_conflicting:
        reason = (
            "TEMPERATURE_ANCHOR_UNSTABLE"
            if not observation.temperature_anchor_stable
            else "TEMPERATURE_EVIDENCE_CONFLICT"
        )
        if reason not in invalid_reasons:
            invalid_reasons.append(reason)

    if invalid_reasons:
        err_model = library.thermal_calibration or next(
            (e.thermal_compensation_model for e in deployable if e.thermal_compensation_model is not None),
            None,
        )
        err_insignia = (
            assess_temperature_insignia(thermal_input, err_model)
            if err_model is not None
            else passive_insignia
        )
        return LiquidAnalysisResult(
            scan_id=observation.scan_id,
            measured_features=dict(observation.features),
            identity_result=IdentityResult(
                status="INVALID",
                matched_entry_id=None,
                matched_display_name=None,
                plausible_candidates=[],
                winning_distance=None,
                winning_margin=None,
                reason_codes=invalid_reasons,
                library_id=library.library_id,
                library_version=library.library_version,
                acquisition_config_id=library.acquisition_config.config_id,
            ),
            known_reference_description=None,
            measured_composition_estimate=None,
            diagnostic_ranked_candidates=[],
            baseline_delta=observation.baseline_delta,
            temperature_insignia=err_insignia,
        )

    # 2. Gather ONLY VALIDATED_DEPLOYABLE entries matching the locked AcquisitionConfig
    if not deployable:
        empty_insignia = (
            assess_temperature_insignia(thermal_input, library.thermal_calibration)
            if library.thermal_calibration is not None
            else passive_insignia
        )
        if library.enforce_temperature_insignia and empty_insignia.fails_closed:
            return LiquidAnalysisResult(
                scan_id=observation.scan_id,
                measured_features=dict(observation.features),
                identity_result=IdentityResult(
                    status="INVALID",
                    matched_entry_id=None,
                    matched_display_name=None,
                    plausible_candidates=[],
                    winning_distance=None,
                    winning_margin=None,
                    reason_codes=list(empty_insignia.reason_codes),
                    library_id=library.library_id,
                    library_version=library.library_version,
                    acquisition_config_id=library.acquisition_config.config_id,
                ),
                known_reference_description=None,
                measured_composition_estimate=None,
                diagnostic_ranked_candidates=[],
                baseline_delta=observation.baseline_delta,
                temperature_insignia=empty_insignia,
            )
        return LiquidAnalysisResult(
            scan_id=observation.scan_id,
            measured_features=dict(observation.features),
            identity_result=IdentityResult(
                status="UNKNOWN",
                matched_entry_id=None,
                matched_display_name=None,
                plausible_candidates=[],
                winning_distance=None,
                winning_margin=None,
                reason_codes=["NO_VALIDATED_MODELS_IN_ACTIVE_LIBRARY"],
                library_id=library.library_id,
                library_version=library.library_version,
                acquisition_config_id=library.acquisition_config.config_id,
            ),
            known_reference_description=None,
            measured_composition_estimate=None,
            diagnostic_ranked_candidates=[],
            baseline_delta=observation.baseline_delta,
            temperature_insignia=empty_insignia,
        )

    # 3. Compute bounded Mahalanobis distances against every deployable entry
    scored: list[tuple[LiquidLibraryEntry, CandidateDistance, TemperatureInsigniaAssessment]] = []
    fail_closed_assessments: list[TemperatureInsigniaAssessment] = []
    for entry in deployable:
        assert entry.distribution_model is not None
        active_thermal_model = entry.thermal_compensation_model or library.thermal_calibration
        entry_requires_temp_gate = library.enforce_temperature_insignia or (active_thermal_model is not None)
        if entry_requires_temp_gate:
            assessment = assess_temperature_insignia(thermal_input, active_thermal_model)
            if assessment.fails_closed:
                fail_closed_assessments.append(assessment)
                continue
            adj_means = assessment.compensated_mean_vector(
                entry.distribution_model.feature_names,
                entry.distribution_model.mean_vector,
            )
        else:
            assessment = passive_insignia
            adj_means = None

        dist = entry.distribution_model.mahalanobis_distance(
            observation.features,
            adjusted_mean_vector=adj_means,
        )
        if dist is None:
            continue
        scored.append(
            (
                entry,
                CandidateDistance(
                    entry_id=entry.entry_id,
                    display_name=entry.display_name,
                    distance=round(dist, 5),
                    match_threshold=entry.distribution_model.match_threshold,
                    ambiguous_threshold=entry.distribution_model.ambiguous_threshold,
                ),
                assessment,
            )
        )

    if not scored and thermal_gating_active and fail_closed_assessments:
        blocking = fail_closed_assessments[0]
        return LiquidAnalysisResult(
            scan_id=observation.scan_id,
            measured_features=dict(observation.features),
            identity_result=IdentityResult(
                status="INVALID",
                matched_entry_id=None,
                matched_display_name=None,
                plausible_candidates=[],
                winning_distance=None,
                winning_margin=None,
                reason_codes=list(blocking.reason_codes),
                library_id=library.library_id,
                library_version=library.library_version,
                acquisition_config_id=library.acquisition_config.config_id,
            ),
            known_reference_description=None,
            measured_composition_estimate=None,
            diagnostic_ranked_candidates=[],
            baseline_delta=observation.baseline_delta,
            temperature_insignia=blocking,
        )

    if not scored:
        return LiquidAnalysisResult(
            scan_id=observation.scan_id,
            measured_features=dict(observation.features),
            identity_result=IdentityResult(
                status="INVALID",
                matched_entry_id=None,
                matched_display_name=None,
                plausible_candidates=[],
                winning_distance=None,
                winning_margin=None,
                reason_codes=["MISSING_OR_NONFINITE_REQUIRED_FEATURES"],
                library_id=library.library_id,
                library_version=library.library_version,
                acquisition_config_id=library.acquisition_config.config_id,
            ),
            known_reference_description=None,
            measured_composition_estimate=None,
            diagnostic_ranked_candidates=[],
            baseline_delta=observation.baseline_delta,
            temperature_insignia=fail_closed_assessments[0] if fail_closed_assessments else passive_insignia,
        )

    scored.sort(key=lambda pair: pair[1].distance)
    ranked_diag = [cand for _, cand, _ in scored]
    best_entry, best_cand, best_insignia = scored[0]
    assert best_entry.distribution_model is not None
    runner_up_cand = scored[1][1] if len(scored) > 1 else None
    margin = None if runner_up_cand is None else round(runner_up_cand.distance - best_cand.distance, 5)

    plausible = [cand for _, cand, _ in scored if cand.distance <= cand.ambiguous_threshold]

    # 4A. Outside every accepted class boundary -> UNKNOWN (never force nearest!)
    if not plausible:
        return LiquidAnalysisResult(
            scan_id=observation.scan_id,
            measured_features=dict(observation.features),
            identity_result=IdentityResult(
                status="UNKNOWN",
                matched_entry_id=None,
                matched_display_name=None,
                plausible_candidates=[],
                winning_distance=best_cand.distance,
                winning_margin=margin,
                reason_codes=[
                    f"OUTSIDE_ALL_CLASS_BOUNDARIES: nearest={best_cand.entry_id} "
                    f"(d={best_cand.distance:.3f} > ambig_thr={best_cand.ambiguous_threshold:.3f})"
                ],
                library_id=library.library_id,
                library_version=library.library_version,
                acquisition_config_id=library.acquisition_config.config_id,
            ),
            known_reference_description=None,
            measured_composition_estimate=None,
            diagnostic_ranked_candidates=ranked_diag,
            baseline_delta=observation.baseline_delta,
            temperature_insignia=best_insignia,
        )

    # 4B. Strictly inside ONE class boundary with required separation margin -> MATCH
    # If more than one validated class accepts the scan within its match_threshold, it is AMBIGUOUS.
    matched_within_bound = [cand for _, cand, _ in scored if cand.distance <= cand.match_threshold]
    min_margin = best_entry.distribution_model.min_margin_over_runner_up
    passes_match_bound = best_cand.distance <= best_cand.match_threshold
    is_unique_match_bound = len(matched_within_bound) == 1
    passes_margin = (margin is None) or (margin >= min_margin)

    if passes_match_bound and is_unique_match_bound and passes_margin:
        measured_est: MeasuredCompositionEstimate | None = None
        if best_entry.quantitative_estimator is not None and best_entry.quantitative_estimator.is_validated:
            measured_est = best_entry.quantitative_estimator.predict(observation.features)

        return LiquidAnalysisResult(
            scan_id=observation.scan_id,
            measured_features=dict(observation.features),
            identity_result=IdentityResult(
                status="MATCH",
                matched_entry_id=best_entry.entry_id,
                matched_display_name=best_entry.display_name,
                plausible_candidates=[best_cand],
                winning_distance=best_cand.distance,
                winning_margin=margin,
                reason_codes=["WITHIN_VALIDATED_CLASS_BOUNDARY_AND_MARGIN"] + list(best_insignia.reason_codes),
                library_id=library.library_id,
                library_version=library.library_version,
                acquisition_config_id=library.acquisition_config.config_id,
            ),
            known_reference_description=best_entry.known_reference_description,
            measured_composition_estimate=measured_est,
            diagnostic_ranked_candidates=ranked_diag,
            baseline_delta=observation.baseline_delta,
            temperature_insignia=best_insignia,
        )

    # 4C. Within plausible region but overlapping classes or borderline boundary -> AMBIGUOUS
    ambig_reasons: list[str] = []
    if len(matched_within_bound) > 1:
        ids = ", ".join(c.entry_id for c in matched_within_bound[:5])
        ambig_reasons.append(f"MULTIPLE_PLAUSIBLE_CLASSES_WITHIN_MATCH_BOUNDARY: [{ids}]")
    if not passes_match_bound:
        ambig_reasons.append(
            f"BORDERLINE_CLASS_DISTANCE: d={best_cand.distance:.3f} in "
            f"({best_cand.match_threshold:.3f}, {best_cand.ambiguous_threshold:.3f}]"
        )
    if not passes_margin and runner_up_cand is not None and margin is not None:
        ambig_reasons.append(
            f"INSUFFICIENT_CLASS_MARGIN: {best_cand.entry_id} vs {runner_up_cand.entry_id} "
            f"(margin={margin:.3f} < {min_margin:.3f})"
        )

    return LiquidAnalysisResult(
        scan_id=observation.scan_id,
        measured_features=dict(observation.features),
        identity_result=IdentityResult(
            status="AMBIGUOUS",
            matched_entry_id=None,
            matched_display_name=None,
            plausible_candidates=plausible[:5],
            winning_distance=best_cand.distance,
            winning_margin=margin,
            reason_codes=ambig_reasons,
            library_id=library.library_id,
            library_version=library.library_version,
            acquisition_config_id=library.acquisition_config.config_id,
        ),
        known_reference_description=None,
        measured_composition_estimate=None,
        diagnostic_ranked_candidates=ranked_diag,
        baseline_delta=observation.baseline_delta,
        temperature_insignia=best_insignia,
    )


# ---------------------------------------------------------------------------
# Stage 3: Strictly Downstream Musical Sonification Engine
# ---------------------------------------------------------------------------


def sonify_analysis_result(result: LiquidAnalysisResult) -> SonificationPlan:
    """Stage 3: Deterministic musical encoding derived ONLY from preserved Stage 1 + Stage 2 outputs.

    - Root pitch is driven by primary measured physical/acoustic feature (e.g. sound speed or dominant frequency).
    - Decay rate & brightness are driven by measured attenuation/decay & spectral shape.
    - Harmonic structure reflects the 4-state outcome & uncertainty (never pretending an UNKNOWN liquid is a known chord).
    - Validated composition estimates (when present) modulate upper harmonic voicing.
    """
    status = result.identity_result.status
    feats = result.measured_features

    # 1. Derive root pitch strictly from measured physical observables (bounded to pleasant C3..C5 range)
    if "sound_speed_m_s" in feats and math.isfinite(feats["sound_speed_m_s"]):
        norm = max(0.0, min(1.0, (feats["sound_speed_m_s"] - 1000.0) / 800.0))
        root_hz = 220.0 * (2.0 ** (norm * 1.25))
    elif "dominant_peak_hz" in feats and math.isfinite(feats["dominant_peak_hz"]):
        norm = max(0.0, min(1.0, (feats["dominant_peak_hz"] - 800.0) / 4200.0))
        root_hz = 220.0 * (2.0 ** (norm * 1.25))
    elif feats:
        finite_vals = [abs(v) for v in feats.values() if math.isfinite(v)]
        seed_norm = (sum(finite_vals) % 100.0) / 100.0 if finite_vals else 0.5
        root_hz = 246.94 * (2.0 ** (seed_norm * 0.75))
    else:
        root_hz = 261.63

    # 2. Derive decay rate & brightness from measured attenuation/damping
    if "decay_db_per_s" in feats and math.isfinite(feats["decay_db_per_s"]):
        decay_norm = max(0.0, min(1.0, (feats["decay_db_per_s"] - 40.0) / 260.0))
        decay_rate = 1.1 + 1.6 * decay_norm
        brightness = 1.25 - 0.55 * decay_norm
    elif "attenuation_np_m" in feats and math.isfinite(feats["attenuation_np_m"]):
        att_norm = max(0.0, min(1.0, feats["attenuation_np_m"] / 40.0))
        decay_rate = 1.1 + 1.6 * att_norm
        brightness = 1.25 - 0.55 * att_norm
    else:
        decay_rate = 1.5
        brightness = 1.0

    # 3. Map Stage 2 classification status + uncertainty to harmonic intervals
    if status == "INVALID":
        return SonificationPlan(
            status=status,
            root_frequency_hz=round(root_hz, 2),
            chord_frequencies_hz=[round(root_hz, 2)],
            harmonic_brightness=0.5,
            decay_rate_per_sec=3.0,
            stability_index=0.0,
            encoding_summary="Muted single neutral pulse representing an invalid/rejected acquisition.",
        )

    if status == "UNKNOWN":
        chord = [root_hz, root_hz * 1.5, root_hz * 2.0]
        return SonificationPlan(
            status=status,
            root_frequency_hz=round(root_hz, 2),
            chord_frequencies_hz=[round(f, 2) for f in chord],
            harmonic_brightness=round(brightness, 3),
            decay_rate_per_sec=round(decay_rate, 3),
            stability_index=0.35,
            encoding_summary=(
                "Open neutral fifth sonification derived strictly from measured acoustic features "
                "(UNKNOWN / not in active library)."
            ),
        )

    if status == "AMBIGUOUS":
        chord = [root_hz, root_hz * 1.12246, root_hz * 1.49831, root_hz * 2.0]  # sus2 unresolved voicing
        return SonificationPlan(
            status=status,
            root_frequency_hz=round(root_hz, 2),
            chord_frequencies_hz=[round(f, 2) for f in chord],
            harmonic_brightness=round(brightness * 0.92, 3),
            decay_rate_per_sec=round(decay_rate, 3),
            stability_index=0.55,
            encoding_summary=(
                "Unresolved suspended voicing representing an AMBIGUOUS match across multiple plausible library classes."
            ),
        )

    # MATCH: consonant harmonic voicing modulated by validated composition estimate if present
    comp_shift = 1.0
    comp_note = ""
    if result.measured_composition_estimate is not None:
        est = result.measured_composition_estimate
        comp_shift = 1.0 + 0.08 * math.tanh(est.estimated_value / 50.0)
        comp_note = f" + validated {est.analyte_name} ({est.estimated_value:.2f} {est.unit}) harmonic modulation"

    dist = result.identity_result.winning_distance or 0.0
    stability = max(0.65, min(1.0, math.exp(-0.22 * dist)))
    chord = [
        root_hz,
        root_hz * 1.25,
        root_hz * 1.5,
        root_hz * 1.875 * comp_shift,
        root_hz * 2.0,
    ]
    return SonificationPlan(
        status=status,
        root_frequency_hz=round(root_hz, 2),
        chord_frequencies_hz=[round(f, 2) for f in chord],
        harmonic_brightness=round(brightness, 3),
        decay_rate_per_sec=round(decay_rate, 3),
        stability_index=round(stability, 3),
        encoding_summary=(
            f"Post-analysis sonification of validated MATCH ({result.identity_result.matched_display_name}) "
            f"driven by measured acoustic signature{comp_note}."
        ),
    )


def synthesize_sonification_pcm(
    plan: SonificationPlan,
    sample_rate_hz: int = 48_000,
    duration_sec: float = 4.0,
) -> np.ndarray:
    """Render a deterministic Float32 audio waveform from a Stage 3 SonificationPlan."""
    n_samples = max(1, int(round(sample_rate_hz * duration_sec)))
    t = np.arange(n_samples, dtype=np.float64) / float(sample_rate_hz)
    mix = np.zeros(n_samples, dtype=np.float64)

    for idx, freq in enumerate(plan.chord_frequencies_hz):
        amp = 0.25 / (1.0 + 0.35 * idx)
        env = np.exp(-plan.decay_rate_per_sec * 0.35 * t)
        voice = np.sin(2.0 * np.pi * freq * t) + 0.22 * plan.harmonic_brightness * np.sin(4.0 * np.pi * freq * t)
        mix += amp * env * voice

    fade_in = min(n_samples // 8, int(0.03 * sample_rate_hz))
    fade_out = min(n_samples // 4, int(0.20 * sample_rate_hz))
    if fade_in > 1:
        mix[:fade_in] *= 0.5 * (1.0 - np.cos(np.pi * np.arange(fade_in) / fade_in))
    if fade_out > 1:
        mix[-fade_out:] *= 0.5 * (1.0 + np.cos(np.pi * np.arange(fade_out) / fade_out))

    peak = float(np.max(np.abs(mix)))
    if peak > 1e-9:
        mix *= 0.7079 / peak
    return mix.astype(np.float32)
