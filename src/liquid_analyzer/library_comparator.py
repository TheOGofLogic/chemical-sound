"""Complete Multimodal Liquid Analyzer Library, Comparator & Guard Engine (`Library.docx` P0 + P1).

Scope Boundary:
- Exact Python parity implementation of `LiquidLibraryComparator.swift` inside `chemical-sound`.
- Integrates 5-state `TemperatureInsignia` fail-closed handling cleanly (`temperature_insignia.py`).
- Zero Build 12 echo-bench logic imported.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass, field
import hashlib
import math
import statistics
from typing import Any

from .temperature_insignia import (
    TemperatureInsigniaAssessment,
    ThermalCompensationModel,
    ThermalEvidenceInput,
    assess_passive_temperature_bounds,
    assess_temperature_insignia,
)

ANALYZER_MODES = frozenset({"train20", "measure20", "quickScan1"})
DATASET_PARTITIONS = frozenset({"DEVELOPMENT", "THRESHOLD_CALIBRATION", "BLIND_VALIDATION"})
READING_VALIDATION_STATUSES = frozenset({"VALID", "VALID_WITH_WARNING", "OUTLIER", "INVALID"})
READING_DISPOSITIONS = frozenset({"IDENTIFIED", "AMBIGUOUS", "UNKNOWN", "INVALID_MEASUREMENT"})
THRESHOLD_OUTCOMES = frozenset({"PASS", "BORDERLINE", "FAIL", "NOT_EVALUATED"})
GUARD_OUTCOME_STATUSES = frozenset(
    {
        "CONSISTENT WITH REFERENCE",
        "SIGNIFICANT CHANGE DETECTED",
        "INCONCLUSIVE",
        "INVALID MEASUREMENT",
    }
)
SIX_BLOCK_SUMMARY_STATUSES = frozenset(
    {
        "NO REPEATED CHANGE DETECTED",
        "ISOLATED CHANGE RESULT",
        "MIXED RESULT",
        "REPEATED CHANGE DETECTED",
        "HIGHLY REPEATABLE CHANGE DETECTED",
        "INVALID MEASUREMENT",
    }
)

OBSERVATIONAL_DISCLAIMER = (
    "The Liquid Analyzer measures acoustic and thermal consistency only and does not determine "
    "the cause of any change or claim safety, purity, or contamination."
)

PROHIBITED_RESULT_PHRASES = (
    "safe to drink",
    "unsafe to drink",
    "tampering detected",
    "tampering proven",
    "drug detected",
    "drug-free",
    "spiked",
    "contaminated",
)


class LibraryComparatorError(ValueError):
    """Raised on mode write-locks, partition leakage, or invalid spectrum/block contracts."""


@dataclass(frozen=True)
class AttenuationPoint:
    frequency_hz: float
    transmitted_amplitude: float
    received_amplitude: float
    insertion_loss_db: float
    attenuation_db_per_meter: float | None = None
    snr_db: float = 20.0
    quality_outcome: str = "PASS"

    @classmethod
    def create(
        cls,
        frequency_hz: float,
        transmitted_amplitude: float,
        received_amplitude: float,
        insertion_loss_db: float,
        attenuation_db_per_meter: float | None = None,
        path_calibrated: bool = False,
        snr_db: float = 20.0,
        quality_outcome: str = "PASS",
    ) -> AttenuationPoint:
        if attenuation_db_per_meter is not None and not path_calibrated:
            raise LibraryComparatorError(
                f"AttenuationPoint at {frequency_hz} Hz cannot populate attenuation_db_per_meter "
                "without path calibration."
            )
        return cls(
            frequency_hz=float(frequency_hz),
            transmitted_amplitude=float(transmitted_amplitude),
            received_amplitude=float(received_amplitude),
            insertion_loss_db=float(insertion_loss_db),
            attenuation_db_per_meter=(
                None if attenuation_db_per_meter is None else float(attenuation_db_per_meter)
            ),
            snr_db=float(snr_db),
            quality_outcome=str(quality_outcome),
        )

    def to_dict(self) -> dict[str, Any]:
        return {
            "frequency_hz": self.frequency_hz,
            "transmitted_amplitude": self.transmitted_amplitude,
            "received_amplitude": self.received_amplitude,
            "insertion_loss_db": self.insertion_loss_db,
            "attenuation_db_per_meter": self.attenuation_db_per_meter,
            "snr_db": self.snr_db,
            "quality_outcome": self.quality_outcome,
        }

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> AttenuationPoint:
        return cls(
            frequency_hz=float(data["frequency_hz"]),
            transmitted_amplitude=float(data["transmitted_amplitude"]),
            received_amplitude=float(data["received_amplitude"]),
            insertion_loss_db=float(data["insertion_loss_db"]),
            attenuation_db_per_meter=(
                None
                if data.get("attenuation_db_per_meter") is None
                else float(data["attenuation_db_per_meter"])
            ),
            snr_db=float(data.get("snr_db", 20.0)),
            quality_outcome=str(data.get("quality_outcome", "PASS")),
        )


@dataclass(frozen=True)
class ThermalResponseFingerprint:
    thermal_rise_c: float | None = None
    heating_slope_c_per_second: float | None = None
    cooling_slope_c_per_second: float | None = None
    thermal_time_constant_seconds: float | None = None

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> ThermalResponseFingerprint:
        return cls(
            thermal_rise_c=None if data.get("thermal_rise_c") is None else float(data["thermal_rise_c"]),
            heating_slope_c_per_second=(
                None
                if data.get("heating_slope_c_per_second") is None
                else float(data["heating_slope_c_per_second"])
            ),
            cooling_slope_c_per_second=(
                None
                if data.get("cooling_slope_c_per_second") is None
                else float(data["cooling_slope_c_per_second"])
            ),
            thermal_time_constant_seconds=(
                None
                if data.get("thermal_time_constant_seconds") is None
                else float(data["thermal_time_constant_seconds"])
            ),
        )


@dataclass(frozen=True)
class LiquidReading:
    reading_id: str
    timestamp_iso: str = "2026-12-11T00:00:00Z"
    dataset_partition: str = "BLIND_VALIDATION"
    temperature_c: float | None = None
    secondary_temperature_c: float | None = None
    temperature_anchor_stable: bool = True
    thermal_evidence_conflicting: bool = False
    resonance_frequency_hz: float | None = None
    peak_frequency_hz: float | None = None
    transmitted_amplitude: float | None = None
    received_amplitude: float | None = None
    normalized_amplitude: float | None = None
    reference_frequency_hz: float | None = None
    insertion_loss_db: float | None = None
    attenuation_spectrum: list[AttenuationPoint] = field(default_factory=list)
    time_of_flight_seconds: float | None = None
    waveform_shape_score: float | None = None
    spectral_shape: list[float] = field(default_factory=list)
    thermal_response: ThermalResponseFingerprint | None = None
    acoustic_path_length_meters: float | None = None
    geometry_condition: str = "FIXED_JIG_V1"
    coupling_mode: str = "DIRECT_CONTACT"
    geometry_deviation_mm: float | None = None
    snr_db: float = 22.0
    clipping_fraction: float = 0.0
    quality_status: str = "VALID"
    quality_flags: list[str] = field(default_factory=list)
    outlier_flag: bool = False
    outlier_reason: str | None = None
    raw_waveform_sha256: str | None = None

    def __post_init__(self) -> None:
        if (
            self.normalized_amplitude is None
            and self.transmitted_amplitude is not None
            and self.received_amplitude is not None
            and math.isfinite(self.transmitted_amplitude)
            and math.isfinite(self.received_amplitude)
            and self.transmitted_amplitude > 0
        ):
            object.__setattr__(
                self,
                "normalized_amplitude",
                float(self.received_amplitude) / float(self.transmitted_amplitude),
            )

    def flagged_as_outlier(self, reason: str) -> LiquidReading:
        flags = list(self.quality_flags)
        if "OUTLIER_FLAGGED" not in flags:
            flags.append("OUTLIER_FLAGGED")
        data = self.to_dict()
        data["quality_status"] = "OUTLIER"
        data["quality_flags"] = flags
        data["outlier_flag"] = True
        data["outlier_reason"] = reason
        return LiquidReading.from_dict(data)

    @property
    def scalar_feature_map(self) -> dict[str, float]:
        out: dict[str, float] = {}
        pairs = (
            ("resonance_frequency_hz", self.resonance_frequency_hz),
            ("peak_frequency_hz", self.peak_frequency_hz),
            ("normalized_amplitude", self.normalized_amplitude),
            ("insertion_loss_db", self.insertion_loss_db),
            ("time_of_flight_seconds", self.time_of_flight_seconds),
            ("waveform_shape_score", self.waveform_shape_score),
            (
                "thermal_time_constant_seconds",
                None
                if self.thermal_response is None
                else self.thermal_response.thermal_time_constant_seconds,
            ),
        )
        for k, v in pairs:
            if v is not None and math.isfinite(float(v)):
                out[k] = float(v)
        return out

    def to_dict(self) -> dict[str, Any]:
        return {
            "reading_id": self.reading_id,
            "timestamp_iso": self.timestamp_iso,
            "dataset_partition": self.dataset_partition,
            "temperature_c": self.temperature_c,
            "secondary_temperature_c": self.secondary_temperature_c,
            "temperature_anchor_stable": self.temperature_anchor_stable,
            "thermal_evidence_conflicting": self.thermal_evidence_conflicting,
            "resonance_frequency_hz": self.resonance_frequency_hz,
            "peak_frequency_hz": self.peak_frequency_hz,
            "transmitted_amplitude": self.transmitted_amplitude,
            "received_amplitude": self.received_amplitude,
            "normalized_amplitude": self.normalized_amplitude,
            "reference_frequency_hz": self.reference_frequency_hz,
            "insertion_loss_db": self.insertion_loss_db,
            "attenuation_spectrum": [p.to_dict() for p in self.attenuation_spectrum],
            "time_of_flight_seconds": self.time_of_flight_seconds,
            "waveform_shape_score": self.waveform_shape_score,
            "spectral_shape": list(self.spectral_shape),
            "thermal_response": None if self.thermal_response is None else self.thermal_response.to_dict(),
            "acoustic_path_length_meters": self.acoustic_path_length_meters,
            "geometry_condition": self.geometry_condition,
            "coupling_mode": self.coupling_mode,
            "geometry_deviation_mm": self.geometry_deviation_mm,
            "snr_db": self.snr_db,
            "clipping_fraction": self.clipping_fraction,
            "quality_status": self.quality_status,
            "quality_flags": list(self.quality_flags),
            "outlier_flag": self.outlier_flag,
            "outlier_reason": self.outlier_reason,
            "raw_waveform_sha256": self.raw_waveform_sha256,
        }

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> LiquidReading:
        return cls(
            reading_id=str(data["reading_id"]),
            timestamp_iso=str(data.get("timestamp_iso", "2026-12-11T00:00:00Z")),
            dataset_partition=str(data.get("dataset_partition", "BLIND_VALIDATION")),
            temperature_c=None if data.get("temperature_c") is None else float(data["temperature_c"]),
            secondary_temperature_c=(
                None
                if data.get("secondary_temperature_c") is None
                else float(data["secondary_temperature_c"])
            ),
            temperature_anchor_stable=bool(data.get("temperature_anchor_stable", True)),
            thermal_evidence_conflicting=bool(data.get("thermal_evidence_conflicting", False)),
            resonance_frequency_hz=(
                None
                if data.get("resonance_frequency_hz") is None
                else float(data["resonance_frequency_hz"])
            ),
            peak_frequency_hz=(
                None if data.get("peak_frequency_hz") is None else float(data["peak_frequency_hz"])
            ),
            transmitted_amplitude=(
                None
                if data.get("transmitted_amplitude") is None
                else float(data["transmitted_amplitude"])
            ),
            received_amplitude=(
                None if data.get("received_amplitude") is None else float(data["received_amplitude"])
            ),
            normalized_amplitude=(
                None
                if data.get("normalized_amplitude") is None
                else float(data["normalized_amplitude"])
            ),
            reference_frequency_hz=(
                None
                if data.get("reference_frequency_hz") is None
                else float(data["reference_frequency_hz"])
            ),
            insertion_loss_db=(
                None if data.get("insertion_loss_db") is None else float(data["insertion_loss_db"])
            ),
            attenuation_spectrum=[
                AttenuationPoint.from_dict(p) for p in (data.get("attenuation_spectrum") or [])
            ],
            time_of_flight_seconds=(
                None
                if data.get("time_of_flight_seconds") is None
                else float(data["time_of_flight_seconds"])
            ),
            waveform_shape_score=(
                None
                if data.get("waveform_shape_score") is None
                else float(data["waveform_shape_score"])
            ),
            spectral_shape=[float(v) for v in (data.get("spectral_shape") or [])],
            thermal_response=(
                None
                if data.get("thermal_response") is None
                else ThermalResponseFingerprint.from_dict(data["thermal_response"])
            ),
            acoustic_path_length_meters=(
                None
                if data.get("acoustic_path_length_meters") is None
                else float(data["acoustic_path_length_meters"])
            ),
            geometry_condition=str(data.get("geometry_condition", "FIXED_JIG_V1")),
            coupling_mode=str(data.get("coupling_mode", "DIRECT_CONTACT")),
            geometry_deviation_mm=(
                None
                if data.get("geometry_deviation_mm") is None
                else float(data["geometry_deviation_mm"])
            ),
            snr_db=float(data.get("snr_db", 22.0)),
            clipping_fraction=float(data.get("clipping_fraction", 0.0)),
            quality_status=str(data.get("quality_status", "VALID")),
            quality_flags=[str(f) for f in (data.get("quality_flags") or [])],
            outlier_flag=bool(data.get("outlier_flag", False)),
            outlier_reason=data.get("outlier_reason"),
            raw_waveform_sha256=data.get("raw_waveform_sha256"),
        )


@dataclass(frozen=True)
class AppliedThresholds:
    threshold_set_id: str = "LA_PROVISIONAL_TH_V1"
    threshold_version: str = "1.0.0-provisional"
    frozen_at_iso: str = "2026-12-11T00:00:00Z"
    is_provisional: bool = True
    minimum_snr_db: float = 15.0
    maximum_clipping_fraction: float = 0.001
    minimum_attempted_readings: int = 10
    minimum_quality_valid_readings: int = 8
    minimum_post_outlier_readings: int = 5
    maximum_outlier_fraction: float = 0.20
    maximum_geometry_deviation_mm: float = 5.0
    minimum_identification_score: float = 0.85
    minimum_candidate_score: float = 0.65
    minimum_winner_separation: float = 0.15
    borderline_winner_separation: float = 0.08
    minimum_attenuation_spectrum_similarity: float = 0.80
    minimum_waveform_similarity: float = 0.85
    maximum_normalized_tof_error_sd: float = 2.0
    minimum_thermal_similarity: float = 0.75
    minimum_independent_modalities_required: int = 3
    guard_consistent_min_similarity: float = 0.90
    guard_inconclusive_min_similarity: float = 0.75
    configuration_hash_sha256: str = ""

    def __post_init__(self) -> None:
        if not self.configuration_hash_sha256:
            object.__setattr__(self, "configuration_hash_sha256", self.compute_hash())

    def compute_hash(self) -> str:
        canonical = "|".join(
            [
                self.threshold_set_id,
                self.threshold_version,
                self.frozen_at_iso,
                "1" if self.is_provisional else "0",
                f"{self.minimum_snr_db:.6f}",
                f"{self.maximum_clipping_fraction:.6f}",
                f"{self.minimum_attempted_readings}",
                f"{self.minimum_quality_valid_readings}",
                f"{self.minimum_post_outlier_readings}",
                f"{self.maximum_outlier_fraction:.6f}",
                f"{self.maximum_geometry_deviation_mm:.6f}",
                f"{self.minimum_identification_score:.6f}",
                f"{self.minimum_candidate_score:.6f}",
                f"{self.minimum_winner_separation:.6f}",
                f"{self.borderline_winner_separation:.6f}",
                f"{self.minimum_attenuation_spectrum_similarity:.6f}",
                f"{self.minimum_waveform_similarity:.6f}",
                f"{self.maximum_normalized_tof_error_sd:.6f}",
                f"{self.minimum_thermal_similarity:.6f}",
                f"{self.minimum_independent_modalities_required}",
                f"{self.guard_consistent_min_similarity:.6f}",
                f"{self.guard_inconclusive_min_similarity:.6f}",
            ]
        )
        return hashlib.sha256(canonical.encode("utf-8")).hexdigest()

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> AppliedThresholds:
        return cls(
            threshold_set_id=str(data["threshold_set_id"]),
            threshold_version=str(data["threshold_version"]),
            frozen_at_iso=str(data["frozen_at_iso"]),
            is_provisional=bool(data["is_provisional"]),
            minimum_snr_db=float(data["minimum_snr_db"]),
            maximum_clipping_fraction=float(data["maximum_clipping_fraction"]),
            minimum_attempted_readings=int(data["minimum_attempted_readings"]),
            minimum_quality_valid_readings=int(data["minimum_quality_valid_readings"]),
            minimum_post_outlier_readings=int(data["minimum_post_outlier_readings"]),
            maximum_outlier_fraction=float(data["maximum_outlier_fraction"]),
            maximum_geometry_deviation_mm=float(data["maximum_geometry_deviation_mm"]),
            minimum_identification_score=float(data["minimum_identification_score"]),
            minimum_candidate_score=float(data["minimum_candidate_score"]),
            minimum_winner_separation=float(data["minimum_winner_separation"]),
            borderline_winner_separation=float(data["borderline_winner_separation"]),
            minimum_attenuation_spectrum_similarity=float(
                data["minimum_attenuation_spectrum_similarity"]
            ),
            minimum_waveform_similarity=float(data["minimum_waveform_similarity"]),
            maximum_normalized_tof_error_sd=float(data["maximum_normalized_tof_error_sd"]),
            minimum_thermal_similarity=float(data["minimum_thermal_similarity"]),
            minimum_independent_modalities_required=int(
                data["minimum_independent_modalities_required"]
            ),
            guard_consistent_min_similarity=float(data["guard_consistent_min_similarity"]),
            guard_inconclusive_min_similarity=float(data["guard_inconclusive_min_similarity"]),
            configuration_hash_sha256=str(data.get("configuration_hash_sha256", "")),
        )


@dataclass(frozen=True)
class GaussianFeatureDistribution:
    mean: float
    standard_deviation: float
    weight: float
    critical: bool = False
    minimum_similarity: float = 0.50
    required: bool = False

    def __post_init__(self) -> None:
        object.__setattr__(self, "standard_deviation", max(1e-9, float(self.standard_deviation)))
        object.__setattr__(self, "weight", max(0.0, float(self.weight)))

    def similarity(self, measured_value: float, mean_override: float | None = None) -> float:
        mu = self.mean if mean_override is None else mean_override
        z = (float(measured_value) - float(mu)) / max(1e-9, self.standard_deviation)
        s = math.exp(-0.5 * z * z)
        return s if math.isfinite(s) else 0.0

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> GaussianFeatureDistribution:
        return cls(
            mean=float(data["mean"]),
            standard_deviation=float(data["standard_deviation"]),
            weight=float(data["weight"]),
            critical=bool(data.get("critical", False)),
            minimum_similarity=float(data.get("minimum_similarity", 0.50)),
            required=bool(data.get("required", False)),
        )


@dataclass(frozen=True)
class SpectrumDistribution:
    frequencies_hz: list[float]
    means: list[float]
    standard_deviations: list[float]
    weight: float = 0.15
    critical: bool = True
    minimum_similarity: float = 0.80
    frequency_tolerance_hz: float = 25.0
    allow_partial_missing_bins: bool = False
    min_aligned_bin_fraction: float = 0.80

    def __post_init__(self) -> None:
        object.__setattr__(
            self,
            "standard_deviations",
            [max(1e-6, float(s)) for s in self.standard_deviations],
        )
        object.__setattr__(self, "weight", max(0.0, float(self.weight)))

    def evaluate_alignment(
        self, spectrum: list[AttenuationPoint]
    ) -> tuple[float | None, int, str | None]:
        n = len(self.frequencies_hz)
        if n == 0 or n != len(self.means) or n != len(self.standard_deviations):
            return None, 0, "PROFILE_SPECTRUM_SCHEMA_INVALID"
        if not spectrum:
            return None, 0, "ATTENUATION_SPECTRUM_MISSING"

        usable: list[tuple[float, float]] = []
        for pt in spectrum:
            if not (math.isfinite(pt.frequency_hz) and math.isfinite(pt.insertion_loss_db)):
                continue
            if any(abs(f - pt.frequency_hz) <= 1e-6 for f, _ in usable):
                return None, 0, "ATTENUATION_SPECTRUM_DUPLICATE_FREQUENCY"
            if pt.quality_outcome == "FAIL":
                continue
            usable.append((pt.frequency_hz, pt.insertion_loss_db))

        z_sq_sum = 0.0
        matched = 0
        for target_f, mu, sd in zip(self.frequencies_hz, self.means, self.standard_deviations):
            candidates = [
                (f, loss) for f, loss in usable if abs(f - target_f) <= self.frequency_tolerance_hz
            ]
            if not candidates:
                continue
            _, best_loss = min(candidates, key=lambda pair: abs(pair[0] - target_f))
            z = (best_loss - mu) / max(1e-6, sd)
            z_sq_sum += z * z
            matched += 1

        fraction = matched / float(n)
        if not self.allow_partial_missing_bins and matched < n:
            return None, matched, "ATTENUATION_SPECTRUM_MISALIGNED_OR_MISSING_BINS"
        if fraction < self.min_aligned_bin_fraction or matched == 0:
            return None, matched, "ATTENUATION_SPECTRUM_INSUFFICIENT_BIN_COVERAGE"

        sim = math.exp(-0.5 * (z_sq_sum / float(matched)))
        return (sim if math.isfinite(sim) else 0.0), matched, None

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> SpectrumDistribution:
        return cls(
            frequencies_hz=[float(v) for v in data["frequencies_hz"]],
            means=[float(v) for v in data["means"]],
            standard_deviations=[float(v) for v in data["standard_deviations"]],
            weight=float(data.get("weight", 0.15)),
            critical=bool(data.get("critical", True)),
            minimum_similarity=float(data.get("minimum_similarity", 0.80)),
            frequency_tolerance_hz=float(data.get("frequency_tolerance_hz", 25.0)),
            allow_partial_missing_bins=bool(data.get("allow_partial_missing_bins", False)),
            min_aligned_bin_fraction=float(data.get("min_aligned_bin_fraction", 0.80)),
        )


@dataclass(frozen=True)
class LiquidProfile:
    profile_id: str
    liquid_label: str
    feature_distributions: dict[str, GaussianFeatureDistribution]
    version: str = "1.0.0"
    geometry_condition: str = "FIXED_JIG_V1"
    coupling_mode: str = "DIRECT_CONTACT"
    attenuation_spectrum: SpectrumDistribution | None = None
    thermal_model: ThermalCompensationModel | None = None
    requires_temperature_validation: bool = False
    trained_from_partition: str = "DEVELOPMENT"
    training_reading_count: int = 20
    outlier_reading_ids: list[str] = field(default_factory=list)
    profile_hash_sha256: str = ""

    def __post_init__(self) -> None:
        if not self.profile_hash_sha256:
            keys = ",".join(sorted(self.feature_distributions.keys()))
            raw = f"{self.profile_id}|{self.version}|{self.liquid_label}|{keys}|{self.training_reading_count}"
            object.__setattr__(
                self,
                "profile_hash_sha256",
                hashlib.sha256(raw.encode("utf-8")).hexdigest(),
            )

    def to_dict(self) -> dict[str, Any]:
        return {
            "profile_id": self.profile_id,
            "version": self.version,
            "liquid_label": self.liquid_label,
            "geometry_condition": self.geometry_condition,
            "coupling_mode": self.coupling_mode,
            "feature_distributions": {
                k: v.to_dict() for k, v in self.feature_distributions.items()
            },
            "attenuation_spectrum": (
                None if self.attenuation_spectrum is None else self.attenuation_spectrum.to_dict()
            ),
            "thermal_model": None if self.thermal_model is None else self.thermal_model.to_dict(),
            "requires_temperature_validation": self.requires_temperature_validation,
            "trained_from_partition": self.trained_from_partition,
            "training_reading_count": self.training_reading_count,
            "outlier_reading_ids": list(self.outlier_reading_ids),
            "profile_hash_sha256": self.profile_hash_sha256,
        }

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> LiquidProfile:
        return cls(
            profile_id=str(data["profile_id"]),
            version=str(data.get("version", "1.0.0")),
            liquid_label=str(data["liquid_label"]),
            geometry_condition=str(data.get("geometry_condition", "FIXED_JIG_V1")),
            coupling_mode=str(data.get("coupling_mode", "DIRECT_CONTACT")),
            feature_distributions={
                str(k): GaussianFeatureDistribution.from_dict(v)
                for k, v in data["feature_distributions"].items()
            },
            attenuation_spectrum=(
                None
                if data.get("attenuation_spectrum") is None
                else SpectrumDistribution.from_dict(data["attenuation_spectrum"])
            ),
            thermal_model=(
                None
                if data.get("thermal_model") is None
                else ThermalCompensationModel.from_dict(data["thermal_model"])
            ),
            requires_temperature_validation=bool(data.get("requires_temperature_validation", False)),
            trained_from_partition=str(data.get("trained_from_partition", "DEVELOPMENT")),
            training_reading_count=int(data.get("training_reading_count", 20)),
            outlier_reading_ids=[str(x) for x in (data.get("outlier_reading_ids") or [])],
            profile_hash_sha256=str(data.get("profile_hash_sha256", "")),
        )


@dataclass(frozen=True)
class LiquidProfileLibrary:
    library_id: str
    profiles: list[LiquidProfile]
    library_version: str = "1.0.0"
    library_hash_sha256: str = ""

    def __post_init__(self) -> None:
        if not self.library_hash_sha256:
            joined = "|".join(sorted(p.profile_hash_sha256 for p in self.profiles))
            raw = f"{self.library_id}|{self.library_version}|{joined}"
            object.__setattr__(
                self,
                "library_hash_sha256",
                hashlib.sha256(raw.encode("utf-8")).hexdigest(),
            )

    def to_dict(self) -> dict[str, Any]:
        return {
            "library_id": self.library_id,
            "library_version": self.library_version,
            "profiles": [p.to_dict() for p in self.profiles],
            "library_hash_sha256": self.library_hash_sha256,
        }

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> LiquidProfileLibrary:
        return cls(
            library_id=str(data["library_id"]),
            library_version=str(data.get("library_version", "1.0.0")),
            profiles=[LiquidProfile.from_dict(p) for p in data["profiles"]],
            library_hash_sha256=str(data.get("library_hash_sha256", "")),
        )


@dataclass(frozen=True)
class CandidateScore:
    profile_id: str
    liquid_label: str
    total_score: float
    feature_scores: dict[str, float]
    attenuation_spectrum_score: float | None
    temperature_insignia_state: str
    critical_failures: list[str]
    missing_features: list[str]

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass(frozen=True)
class CutoffEvaluation:
    quality_outcome: str
    temperature_outcome: str
    identification_score_outcome: str
    winner_separation_outcome: str
    critical_features_outcome: str
    reason_codes: list[str]

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass(frozen=True)
class SingleReadingDecision:
    reading_snapshot: LiquidReading
    mode_used: str
    confirmation_tier: str
    disposition: str
    identified_profile_id: str | None
    identified_label: str | None
    top_candidate_score: float | None
    second_candidate_score: float | None
    score_separation: float | None
    candidate_scores: list[CandidateScore]
    applied_thresholds: AppliedThresholds
    cutoff_evaluation: CutoffEvaluation
    temperature_insignia: TemperatureInsigniaAssessment
    reason_codes: list[str]
    library_hash_sha256: str

    def to_dict(self) -> dict[str, Any]:
        return {
            "reading_snapshot": self.reading_snapshot.to_dict(),
            "mode_used": self.mode_used,
            "confirmation_tier": self.confirmation_tier,
            "disposition": self.disposition,
            "identified_profile_id": self.identified_profile_id,
            "identified_label": self.identified_label,
            "top_candidate_score": self.top_candidate_score,
            "second_candidate_score": self.second_candidate_score,
            "score_separation": self.score_separation,
            "candidate_scores": [c.to_dict() for c in self.candidate_scores],
            "applied_thresholds": self.applied_thresholds.to_dict(),
            "cutoff_evaluation": self.cutoff_evaluation.to_dict(),
            "temperature_insignia": self.temperature_insignia.to_dict(),
            "reason_codes": list(self.reason_codes),
            "library_hash_sha256": self.library_hash_sha256,
        }


@dataclass(frozen=True)
class RunDecision:
    run_id: str
    mode_used: str
    confirmation_tier: str
    disposition: str
    identified_profile_id: str | None
    identified_label: str | None
    attempted_count: int
    quality_valid_count: int
    retained_post_outlier_count: int
    outlier_fraction: float
    retained_raw_readings: list[LiquidReading]
    excluded_outlier_reading_ids: list[str]
    per_reading_dispositions: list[str]
    aggregate_score: float | None
    runner_up_aggregate_score: float | None
    aggregate_separation: float | None
    median_tof_seconds: float | None
    tof_spread_sd_seconds: float | None
    applied_thresholds: AppliedThresholds
    reason_codes: list[str]
    library_hash_sha256: str


@dataclass(frozen=True)
class TrainingOutcome:
    profile: LiquidProfile
    retained_raw_readings: list[LiquidReading]
    usable_reading_ids: list[str]
    outlier_reading_ids: list[str]
    validation_accuracy_claim_permitted: bool
    reason_codes: list[str]


def attempt_library_mutation(
    library: LiquidProfileLibrary,
    new_profile: LiquidProfile,
    mode: str,
) -> LiquidProfileLibrary:
    if mode != "train20":
        raise LibraryComparatorError(
            f"Library mutation forbidden in read-only mode '{mode}'."
        )
    updated = [p for p in library.profiles if p.profile_id != new_profile.profile_id]
    updated.append(new_profile)
    return LiquidProfileLibrary(
        library_id=library.library_id,
        library_version=library.library_version,
        profiles=updated,
    )


def assert_training_cannot_report_accuracy(mode: str) -> None:
    if mode == "train20":
        raise LibraryComparatorError("Training mode cannot output validation accuracy claims.")


def train_profile(
    profile_id: str,
    liquid_label: str,
    known_readings: list[LiquidReading],
    base_weights: dict[str, float],
    critical_features: set[str] | None = None,
    spectrum_weight: float = 0.15,
    spectrum_critical: bool = True,
    minimum_spectrum_similarity: float = 0.80,
    thermal_model: ThermalCompensationModel | None = None,
    requires_temperature_validation: bool = False,
    minimum_usable_readings: int = 10,
    outlier_z_cutoff: float = 3.5,
) -> TrainingOutcome:
    if critical_features is None:
        critical_features = {"attenuation_spectrum", "time_of_flight_seconds", "waveform_shape_score"}

    for r in known_readings:
        if r.dataset_partition != "DEVELOPMENT":
            raise LibraryComparatorError(
                f"Partition isolation error: expected 'DEVELOPMENT', got '{r.dataset_partition}'."
            )

    qc_valid = [
        r
        for r in known_readings
        if r.quality_status != "INVALID" and r.snr_db >= 15.0 and r.clipping_fraction <= 0.001
    ]
    if len(qc_valid) < minimum_usable_readings:
        raise LibraryComparatorError(
            f"Training requires at least {minimum_usable_readings} usable readings (got {len(qc_valid)})."
        )

    metric_keys = [
        "peak_frequency_hz",
        "time_of_flight_seconds",
        "insertion_loss_db",
        "normalized_amplitude",
    ]
    medians: dict[str, float] = {}
    scales: dict[str, float] = {}
    for k in metric_keys:
        vals = sorted(
            r.scalar_feature_map[k] for r in qc_valid if k in r.scalar_feature_map
        )
        if vals:
            med = statistics.median(vals)
            mad = 1.4826 * statistics.median([abs(v - med) for v in vals])
            medians[k] = med
            scales[k] = max(mad, max(1e-9, abs(med) * 0.02))

    preserved_all: list[LiquidReading] = []
    usable: list[LiquidReading] = []
    outlier_ids: list[str] = []
    for r in known_readings:
        if r.quality_status == "INVALID" or r.snr_db < 15.0 or r.clipping_fraction > 0.001:
            preserved_all.append(r)
            continue
        flagged_reason: str | None = None
        fm = r.scalar_feature_map
        for k in metric_keys:
            if k in fm and k in medians:
                z = abs(fm[k] - medians[k]) / scales[k]
                if z > outlier_z_cutoff:
                    flagged_reason = f"TRAINING_OUTLIER_{k.upper()} (z={z:.2f})"
                    break
        if flagged_reason is not None:
            preserved_all.append(r.flagged_as_outlier(flagged_reason))
            outlier_ids.append(r.reading_id)
        else:
            preserved_all.append(r)
            usable.append(r)

    if len(usable) < max(3, minimum_usable_readings // 2):
        raise LibraryComparatorError(
            f"Training requires at least {minimum_usable_readings} post-outlier usable readings (got {len(usable)})."
        )

    distributions: dict[str, GaussianFeatureDistribution] = {}
    for fname, weight in base_weights.items():
        if fname == "attenuation_spectrum":
            continue
        vals = [r.scalar_feature_map[fname] for r in usable if fname in r.scalar_feature_map]
        if not vals:
            continue
        mean_val = sum(vals) / float(len(vals))
        var_val = (
            sum((v - mean_val) ** 2 for v in vals) / float(len(vals) - 1)
            if len(vals) > 1
            else 0.0
        )
        sd_floor = max(1e-7, abs(mean_val) * 0.015)
        distributions[fname] = GaussianFeatureDistribution(
            mean=mean_val,
            standard_deviation=max(math.sqrt(max(0.0, var_val)), sd_floor),
            weight=weight,
            critical=(fname in critical_features),
            minimum_similarity=0.50,
        )

    spectrum_dist: SpectrumDistribution | None = None
    first_with_spec = next((r for r in usable if r.attenuation_spectrum), None)
    if first_with_spec is not None:
        freqs = sorted(p.frequency_hz for p in first_with_spec.attenuation_spectrum)
        bin_means: list[float] = []
        bin_sds: list[float] = []
        for f in freqs:
            losses = [
                pt.insertion_loss_db
                for r in usable
                for pt in r.attenuation_spectrum
                if abs(pt.frequency_hz - f) <= 1e-6
            ]
            if len(losses) == len(usable) and losses:
                m = sum(losses) / float(len(losses))
                v = (
                    sum((x - m) ** 2 for x in losses) / float(len(losses) - 1)
                    if len(losses) > 1
                    else 0.0
                )
                bin_means.append(m)
                bin_sds.append(max(math.sqrt(max(0.0, v)), 0.05))
        if len(bin_means) == len(freqs):
            spectrum_dist = SpectrumDistribution(
                frequencies_hz=freqs,
                means=bin_means,
                standard_deviations=bin_sds,
                weight=spectrum_weight,
                critical=spectrum_critical,
                minimum_similarity=minimum_spectrum_similarity,
            )

    profile = LiquidProfile(
        profile_id=profile_id,
        liquid_label=liquid_label,
        geometry_condition=usable[0].geometry_condition,
        coupling_mode=usable[0].coupling_mode,
        feature_distributions=distributions,
        attenuation_spectrum=spectrum_dist,
        thermal_model=thermal_model,
        requires_temperature_validation=requires_temperature_validation,
        trained_from_partition="DEVELOPMENT",
        training_reading_count=len(usable),
        outlier_reading_ids=outlier_ids,
    )
    return TrainingOutcome(
        profile=profile,
        retained_raw_readings=preserved_all,
        usable_reading_ids=[r.reading_id for r in usable],
        outlier_reading_ids=outlier_ids,
        validation_accuracy_claim_permitted=False,
        reason_codes=["PROFILE_TRAINED_DEVELOPMENT_ONLY"],
    )


def evaluate_single_reading(
    reading: LiquidReading,
    library: LiquidProfileLibrary,
    thresholds: AppliedThresholds | None = None,
    mode: str = "quickScan1",
) -> SingleReadingDecision:
    if thresholds is None:
        thresholds = AppliedThresholds()

    quality_failures: list[str] = []
    if reading.quality_status == "INVALID":
        quality_failures.append("READING_STATUS_INVALID")
    if not math.isfinite(reading.snr_db) or reading.snr_db < thresholds.minimum_snr_db:
        quality_failures.append("LOW_SNR")
    if (
        not math.isfinite(reading.clipping_fraction)
        or reading.clipping_fraction > thresholds.maximum_clipping_fraction
    ):
        quality_failures.append("CLIPPING_EXCEEDED")
    if reading.geometry_deviation_mm is not None and (
        not math.isfinite(reading.geometry_deviation_mm)
        or abs(reading.geometry_deviation_mm) > thresholds.maximum_geometry_deviation_mm
    ):
        quality_failures.append("GEOMETRY_TOLERANCE_EXCEEDED")

    thermal_input = ThermalEvidenceInput(
        primary_temperature_c=reading.temperature_c,
        secondary_temperature_c=reading.secondary_temperature_c,
        anchor_stable=reading.temperature_anchor_stable,
        has_conflicting_evidence=reading.thermal_evidence_conflicting,
    )

    first_thermal = next((p.thermal_model for p in library.profiles if p.thermal_model is not None), None)
    default_temp_insignia = (
        assess_temperature_insignia(thermal_input, first_thermal)
        if first_thermal is not None
        else assess_passive_temperature_bounds(
            temperature_c=reading.temperature_c,
            secondary_temperature_c=reading.secondary_temperature_c,
            anchor_stable=reading.temperature_anchor_stable,
            has_conflicting_evidence=reading.thermal_evidence_conflicting,
            min_temp_c=18.0,
            max_temp_c=28.0,
        )
    )

    if quality_failures:
        return SingleReadingDecision(
            reading_snapshot=reading,
            mode_used=mode,
            confirmation_tier="NONE",
            disposition="INVALID_MEASUREMENT",
            identified_profile_id=None,
            identified_label=None,
            top_candidate_score=None,
            second_candidate_score=None,
            score_separation=None,
            candidate_scores=[],
            applied_thresholds=thresholds,
            cutoff_evaluation=CutoffEvaluation(
                quality_outcome="FAIL",
                temperature_outcome="FAIL" if default_temp_insignia.fails_closed else "PASS",
                identification_score_outcome="NOT_EVALUATED",
                winner_separation_outcome="NOT_EVALUATED",
                critical_features_outcome="NOT_EVALUATED",
                reason_codes=quality_failures,
            ),
            temperature_insignia=default_temp_insignia,
            reason_codes=quality_failures,
            library_hash_sha256=library.library_hash_sha256,
        )

    compatible = [
        p
        for p in library.profiles
        if p.geometry_condition == reading.geometry_condition
        and p.coupling_mode == reading.coupling_mode
    ]
    if not compatible:
        return SingleReadingDecision(
            reading_snapshot=reading,
            mode_used=mode,
            confirmation_tier="NONE",
            disposition="INVALID_MEASUREMENT",
            identified_profile_id=None,
            identified_label=None,
            top_candidate_score=None,
            second_candidate_score=None,
            score_separation=None,
            candidate_scores=[],
            applied_thresholds=thresholds,
            cutoff_evaluation=CutoffEvaluation(
                quality_outcome="FAIL",
                temperature_outcome="FAIL" if default_temp_insignia.fails_closed else "PASS",
                identification_score_outcome="NOT_EVALUATED",
                winner_separation_outcome="NOT_EVALUATED",
                critical_features_outcome="NOT_EVALUATED",
                reason_codes=["INCOMPATIBLE_GEOMETRY_OR_COUPLING"],
            ),
            temperature_insignia=default_temp_insignia,
            reason_codes=["INCOMPATIBLE_GEOMETRY_OR_COUPLING"],
            library_hash_sha256=library.library_hash_sha256,
        )

    scalars = reading.scalar_feature_map
    candidate_scores: list[CandidateScore] = []
    fail_closed_temps: list[TemperatureInsigniaAssessment] = []

    for profile in compatible:
        if profile.thermal_model is not None:
            temp_assessment = assess_temperature_insignia(thermal_input, profile.thermal_model)
        elif profile.requires_temperature_validation:
            temp_assessment = assess_temperature_insignia(thermal_input, None)
        else:
            temp_assessment = assess_passive_temperature_bounds(
                temperature_c=reading.temperature_c,
                secondary_temperature_c=reading.secondary_temperature_c,
                anchor_stable=reading.temperature_anchor_stable,
                has_conflicting_evidence=reading.thermal_evidence_conflicting,
                min_temp_c=18.0,
                max_temp_c=28.0,
            )

        if (profile.requires_temperature_validation or profile.thermal_model is not None) and temp_assessment.fails_closed:
            fail_closed_temps.append(temp_assessment)
            continue
        if temp_assessment.state in {"OUT OF RANGE", "UNRESOLVED"}:
            fail_closed_temps.append(temp_assessment)
            continue

        weighted_sum = 0.0
        weight_total = 0.0
        feat_scores: dict[str, float] = {}
        critical_fails: list[str] = []
        missing_feats: list[str] = []
        passing_modalities = 0

        deltas = (
            temp_assessment.applied_corrections_by_feature
            if temp_assessment.state == "COMPENSATED"
            else {}
        )

        for fname in sorted(profile.feature_distributions.keys()):
            dist = profile.feature_distributions[fname]
            if fname not in scalars:
                missing_feats.append(fname)
                if dist.required:
                    critical_fails.append(f"REQUIRED_FEATURE_MISSING_{fname.upper()}")
                continue
            val = scalars[fname]
            mu_override = (dist.mean + deltas[fname]) if fname in deltas else None
            sim = dist.similarity(val, mean_override=mu_override)
            feat_scores[fname] = sim
            weighted_sum += dist.weight * sim
            weight_total += dist.weight

            if fname == "time_of_flight_seconds":
                eff_mu = dist.mean if mu_override is None else mu_override
                z_err = abs(val - eff_mu) / max(1e-9, dist.standard_deviation)
                if dist.critical and (
                    z_err > thresholds.maximum_normalized_tof_error_sd
                    or sim < dist.minimum_similarity
                ):
                    critical_fails.append("CRITICAL_TOF_MISMATCH")
                elif sim >= dist.minimum_similarity:
                    passing_modalities += 1
            elif fname == "waveform_shape_score":
                min_req = max(dist.minimum_similarity, thresholds.minimum_waveform_similarity)
                if dist.critical and sim < min_req:
                    critical_fails.append("CRITICAL_WAVEFORM_MISMATCH")
                elif sim >= dist.minimum_similarity:
                    passing_modalities += 1
            else:
                if dist.critical and sim < dist.minimum_similarity:
                    critical_fails.append(f"CRITICAL_{fname.upper()}_MISMATCH")
                elif sim >= dist.minimum_similarity:
                    passing_modalities += 1

        spec_score: float | None = None
        if profile.attenuation_spectrum is not None:
            aligned_sim, _, spec_err = profile.attenuation_spectrum.evaluate_alignment(
                reading.attenuation_spectrum
            )
            if aligned_sim is not None:
                spec_score = aligned_sim
                feat_scores["attenuation_spectrum"] = aligned_sim
                weighted_sum += profile.attenuation_spectrum.weight * aligned_sim
                weight_total += profile.attenuation_spectrum.weight
                min_spec = max(
                    profile.attenuation_spectrum.minimum_similarity,
                    thresholds.minimum_attenuation_spectrum_similarity,
                )
                if profile.attenuation_spectrum.critical and aligned_sim < min_spec:
                    critical_fails.append("CRITICAL_ATTENUATION_SPECTRUM_MISMATCH")
                elif aligned_sim >= min_spec:
                    passing_modalities += 1
            else:
                missing_feats.append("attenuation_spectrum")
                if profile.attenuation_spectrum.critical:
                    critical_fails.append(spec_err or "CRITICAL_ATTENUATION_SPECTRUM_MISSING")

        if weight_total > 0 and passing_modalities < thresholds.minimum_independent_modalities_required:
            configured_count = len(profile.feature_distributions) + (
                1 if profile.attenuation_spectrum is not None else 0
            )
            if not critical_fails and configured_count >= thresholds.minimum_independent_modalities_required:
                critical_fails.append("INSUFFICIENT_INDEPENDENT_MODALITY_AGREEMENT")

        total_score = (weighted_sum / weight_total) if weight_total > 0.0 else 0.0
        candidate_scores.append(
            CandidateScore(
                profile_id=profile.profile_id,
                liquid_label=profile.liquid_label,
                total_score=total_score,
                feature_scores=feat_scores,
                attenuation_spectrum_score=spec_score,
                temperature_insignia_state=temp_assessment.state,
                critical_failures=critical_fails,
                missing_features=missing_feats,
            )
        )

    if not candidate_scores and fail_closed_temps:
        fail_temp = fail_closed_temps[0]
        return SingleReadingDecision(
            reading_snapshot=reading,
            mode_used=mode,
            confirmation_tier="NONE",
            disposition="INVALID_MEASUREMENT",
            identified_profile_id=None,
            identified_label=None,
            top_candidate_score=None,
            second_candidate_score=None,
            score_separation=None,
            candidate_scores=[],
            applied_thresholds=thresholds,
            cutoff_evaluation=CutoffEvaluation(
                quality_outcome="PASS",
                temperature_outcome="FAIL",
                identification_score_outcome="NOT_EVALUATED",
                winner_separation_outcome="NOT_EVALUATED",
                critical_features_outcome="NOT_EVALUATED",
                reason_codes=list(fail_temp.reason_codes),
            ),
            temperature_insignia=fail_temp,
            reason_codes=list(fail_temp.reason_codes),
            library_hash_sha256=library.library_hash_sha256,
        )

    candidate_scores.sort(key=lambda c: c.total_score, reverse=True)
    if not candidate_scores:
        return SingleReadingDecision(
            reading_snapshot=reading,
            mode_used=mode,
            confirmation_tier="NONE",
            disposition="UNKNOWN",
            identified_profile_id=None,
            identified_label=None,
            top_candidate_score=None,
            second_candidate_score=None,
            score_separation=None,
            candidate_scores=[],
            applied_thresholds=thresholds,
            cutoff_evaluation=CutoffEvaluation(
                quality_outcome="PASS",
                temperature_outcome="PASS",
                identification_score_outcome="FAIL",
                winner_separation_outcome="NOT_EVALUATED",
                critical_features_outcome="NOT_EVALUATED",
                reason_codes=["NO_SCORABLE_PROFILES"],
            ),
            temperature_insignia=default_temp_insignia,
            reason_codes=["NO_SCORABLE_PROFILES"],
            library_hash_sha256=library.library_hash_sha256,
        )

    top = candidate_scores[0]
    runner_up = candidate_scores[1] if len(candidate_scores) > 1 else None
    separation = None if runner_up is None else (top.total_score - runner_up.total_score)

    top_profile = next((p for p in compatible if p.profile_id == top.profile_id), None)
    top_temp = (
        assess_temperature_insignia(thermal_input, top_profile.thermal_model)
        if top_profile is not None and top_profile.thermal_model is not None
        else default_temp_insignia
    )

    tier = "SINGLE_SCAN_SCREENED" if mode == "quickScan1" else "NONE"

    if top.total_score + 1e-12 < thresholds.minimum_candidate_score:
        reasons = ["TOP_SCORE_BELOW_CANDIDATE_CUTOFF"] + list(top.critical_failures)
        return SingleReadingDecision(
            reading_snapshot=reading,
            mode_used=mode,
            confirmation_tier=tier,
            disposition="UNKNOWN",
            identified_profile_id=None,
            identified_label=None,
            top_candidate_score=top.total_score,
            second_candidate_score=None if runner_up is None else runner_up.total_score,
            score_separation=separation,
            candidate_scores=candidate_scores,
            applied_thresholds=thresholds,
            cutoff_evaluation=CutoffEvaluation(
                quality_outcome="PASS",
                temperature_outcome="PASS",
                identification_score_outcome="FAIL",
                winner_separation_outcome="NOT_EVALUATED",
                critical_features_outcome="FAIL" if top.critical_failures else "PASS",
                reason_codes=reasons,
            ),
            temperature_insignia=top_temp,
            reason_codes=reasons,
            library_hash_sha256=library.library_hash_sha256,
        )

    if top.critical_failures:
        reasons = ["CRITICAL_FEATURE_VETO_BLOCKED_IDENTIFICATION"] + list(top.critical_failures)
        any_plausible_valid = any(
            (c.total_score + 1e-12 >= thresholds.minimum_candidate_score)
            and (not c.critical_failures)
            for c in candidate_scores
        )
        disp = "AMBIGUOUS" if any_plausible_valid else "UNKNOWN"
        return SingleReadingDecision(
            reading_snapshot=reading,
            mode_used=mode,
            confirmation_tier=tier,
            disposition=disp,
            identified_profile_id=None,
            identified_label=None,
            top_candidate_score=top.total_score,
            second_candidate_score=None if runner_up is None else runner_up.total_score,
            score_separation=separation,
            candidate_scores=candidate_scores,
            applied_thresholds=thresholds,
            cutoff_evaluation=CutoffEvaluation(
                quality_outcome="PASS",
                temperature_outcome="PASS",
                identification_score_outcome=(
                    "PASS" if top.total_score + 1e-12 >= thresholds.minimum_identification_score else "BORDERLINE"
                ),
                winner_separation_outcome=(
                    "PASS"
                    if separation is None or separation + 1e-12 >= thresholds.minimum_winner_separation
                    else "FAIL"
                ),
                critical_features_outcome="FAIL",
                reason_codes=reasons,
            ),
            temperature_insignia=top_temp,
            reason_codes=reasons,
            library_hash_sha256=library.library_hash_sha256,
        )

    id_score_pass = (top.total_score + 1e-12) >= thresholds.minimum_identification_score
    sep_pass = (separation is None) or ((separation + 1e-12) >= thresholds.minimum_winner_separation)
    if id_score_pass and sep_pass:
        return SingleReadingDecision(
            reading_snapshot=reading,
            mode_used=mode,
            confirmation_tier=tier,
            disposition="IDENTIFIED",
            identified_profile_id=top.profile_id,
            identified_label=top.liquid_label,
            top_candidate_score=top.total_score,
            second_candidate_score=None if runner_up is None else runner_up.total_score,
            score_separation=separation,
            candidate_scores=candidate_scores,
            applied_thresholds=thresholds,
            cutoff_evaluation=CutoffEvaluation(
                quality_outcome="PASS",
                temperature_outcome="PASS",
                identification_score_outcome="PASS",
                winner_separation_outcome="PASS",
                critical_features_outcome="PASS",
                reason_codes=["IDENTIFIED_ALL_GATES_PASSED"],
            ),
            temperature_insignia=top_temp,
            reason_codes=["IDENTIFIED_ALL_GATES_PASSED"],
            library_hash_sha256=library.library_hash_sha256,
        )

    ambig_reasons: list[str] = []
    if not id_score_pass:
        ambig_reasons.append("SCORE_IN_BORDERLINE_AMBIGUOUS_BAND")
    if not sep_pass:
        ambig_reasons.append("INSUFFICIENT_WINNER_SEPARATION")
    return SingleReadingDecision(
        reading_snapshot=reading,
        mode_used=mode,
        confirmation_tier=tier,
        disposition="AMBIGUOUS",
        identified_profile_id=None,
        identified_label=None,
        top_candidate_score=top.total_score,
        second_candidate_score=None if runner_up is None else runner_up.total_score,
        score_separation=separation,
        candidate_scores=candidate_scores,
        applied_thresholds=thresholds,
        cutoff_evaluation=CutoffEvaluation(
            quality_outcome="PASS",
            temperature_outcome="PASS",
            identification_score_outcome="PASS" if id_score_pass else "BORDERLINE",
            winner_separation_outcome="PASS" if sep_pass else "FAIL",
            critical_features_outcome="PASS",
            reason_codes=ambig_reasons,
        ),
        temperature_insignia=top_temp,
        reason_codes=ambig_reasons,
        library_hash_sha256=library.library_hash_sha256,
    )


def evaluate_run(
    run_id: str,
    readings: list[LiquidReading],
    library: LiquidProfileLibrary,
    thresholds: AppliedThresholds | None = None,
    outlier_z_cutoff: float = 3.5,
    max_allowed_tof_relative_sd: float = 0.08,
) -> RunDecision:
    if thresholds is None:
        thresholds = AppliedThresholds()

    attempted = len(readings)
    if attempted < thresholds.minimum_attempted_readings:
        return RunDecision(
            run_id=run_id,
            mode_used="measure20",
            confirmation_tier="NONE",
            disposition="INVALID_MEASUREMENT",
            identified_profile_id=None,
            identified_label=None,
            attempted_count=attempted,
            quality_valid_count=0,
            retained_post_outlier_count=0,
            outlier_fraction=0.0,
            retained_raw_readings=list(readings),
            excluded_outlier_reading_ids=[],
            per_reading_dispositions=[],
            aggregate_score=None,
            runner_up_aggregate_score=None,
            aggregate_separation=None,
            median_tof_seconds=None,
            tof_spread_sd_seconds=None,
            applied_thresholds=thresholds,
            reason_codes=["INSUFFICIENT_ATTEMPTED_READINGS"],
            library_hash_sha256=library.library_hash_sha256,
        )

    per_scan = [
        evaluate_single_reading(r, library, thresholds=thresholds, mode="measure20")
        for r in readings
    ]
    valid_pairs = [(r, d) for r, d in zip(readings, per_scan) if d.disposition != "INVALID_MEASUREMENT"]
    quality_valid_count = len(valid_pairs)
    per_disps = [d.disposition for d in per_scan]

    if quality_valid_count < thresholds.minimum_quality_valid_readings:
        return RunDecision(
            run_id=run_id,
            mode_used="measure20",
            confirmation_tier="NONE",
            disposition="INVALID_MEASUREMENT",
            identified_profile_id=None,
            identified_label=None,
            attempted_count=attempted,
            quality_valid_count=quality_valid_count,
            retained_post_outlier_count=0,
            outlier_fraction=0.0,
            retained_raw_readings=list(readings),
            excluded_outlier_reading_ids=[],
            per_reading_dispositions=per_disps,
            aggregate_score=None,
            runner_up_aggregate_score=None,
            aggregate_separation=None,
            median_tof_seconds=None,
            tof_spread_sd_seconds=None,
            applied_thresholds=thresholds,
            reason_codes=["INSUFFICIENT_QUALITY_VALID_READINGS"],
            library_hash_sha256=library.library_hash_sha256,
        )

    valid_readings = [r for r, _ in valid_pairs]
    tofs = sorted(r.time_of_flight_seconds for r in valid_readings if r.time_of_flight_seconds is not None)
    peaks = sorted(r.peak_frequency_hz for r in valid_readings if r.peak_frequency_hz is not None)
    tof_med = statistics.median(tofs) if tofs else None
    tof_mad = (
        max(1e-7, 1.4826 * statistics.median([abs(v - tof_med) for v in tofs]), abs(tof_med) * 0.02)
        if tof_med is not None
        else None
    )
    peak_med = statistics.median(peaks) if peaks else None
    peak_mad = (
        max(1.0, 1.4826 * statistics.median([abs(v - peak_med) for v in peaks]), abs(peak_med) * 0.02)
        if peak_med is not None
        else None
    )

    preserved_readings: list[LiquidReading] = []
    excluded_ids: list[str] = []
    retained_decisions: list[SingleReadingDecision] = []
    retained_readings: list[LiquidReading] = []

    for r, dec in zip(readings, per_scan):
        if dec.disposition == "INVALID_MEASUREMENT":
            preserved_readings.append(r)
            continue
        outlier_reason: str | None = None
        if r.time_of_flight_seconds is not None and tof_med is not None and tof_mad is not None:
            if abs(r.time_of_flight_seconds - tof_med) / tof_mad > outlier_z_cutoff:
                outlier_reason = "RUN_OUTLIER_TIME_OF_FLIGHT"
        if (
            outlier_reason is None
            and r.peak_frequency_hz is not None
            and peak_med is not None
            and peak_mad is not None
        ):
            if abs(r.peak_frequency_hz - peak_med) / peak_mad > outlier_z_cutoff:
                outlier_reason = "RUN_OUTLIER_PEAK_FREQUENCY"
        if outlier_reason is not None:
            preserved_readings.append(r.flagged_as_outlier(outlier_reason))
            excluded_ids.append(r.reading_id)
        else:
            preserved_readings.append(r)
            retained_readings.append(r)
            retained_decisions.append(dec)

    outlier_frac = len(excluded_ids) / float(max(1, attempted))
    retained_count = len(retained_readings)
    retained_tofs = sorted(
        r.time_of_flight_seconds for r in retained_readings if r.time_of_flight_seconds is not None
    )
    med_tof_val = statistics.median(retained_tofs) if retained_tofs else None
    tof_sd_val: float | None = (
        statistics.stdev(retained_tofs) if len(retained_tofs) > 1 else None
    )

    if (
        retained_count < thresholds.minimum_post_outlier_readings
        or outlier_frac > thresholds.maximum_outlier_fraction
    ):
        return RunDecision(
            run_id=run_id,
            mode_used="measure20",
            confirmation_tier="NONE",
            disposition="INVALID_MEASUREMENT",
            identified_profile_id=None,
            identified_label=None,
            attempted_count=attempted,
            quality_valid_count=quality_valid_count,
            retained_post_outlier_count=retained_count,
            outlier_fraction=outlier_frac,
            retained_raw_readings=preserved_readings,
            excluded_outlier_reading_ids=excluded_ids,
            per_reading_dispositions=per_disps,
            aggregate_score=None,
            runner_up_aggregate_score=None,
            aggregate_separation=None,
            median_tof_seconds=med_tof_val,
            tof_spread_sd_seconds=tof_sd_val,
            applied_thresholds=thresholds,
            reason_codes=[
                "OUTLIER_FRACTION_EXCEEDED"
                if outlier_frac > thresholds.maximum_outlier_fraction
                else "INSUFFICIENT_POST_OUTLIER_READINGS"
            ],
            library_hash_sha256=library.library_hash_sha256,
        )

    if med_tof_val is not None and tof_sd_val is not None and med_tof_val > 0:
        if (tof_sd_val / med_tof_val) > max_allowed_tof_relative_sd:
            return RunDecision(
                run_id=run_id,
                mode_used="measure20",
                confirmation_tier="NONE",
                disposition="AMBIGUOUS",
                identified_profile_id=None,
                identified_label=None,
                attempted_count=attempted,
                quality_valid_count=quality_valid_count,
                retained_post_outlier_count=retained_count,
                outlier_fraction=outlier_frac,
                retained_raw_readings=preserved_readings,
                excluded_outlier_reading_ids=excluded_ids,
                per_reading_dispositions=per_disps,
                aggregate_score=None,
                runner_up_aggregate_score=None,
                aggregate_separation=None,
                median_tof_seconds=med_tof_val,
                tof_spread_sd_seconds=tof_sd_val,
                applied_thresholds=thresholds,
                reason_codes=["UNSTABLE_REPEATABILITY_TOF_SPREAD"],
                library_hash_sha256=library.library_hash_sha256,
            )

    scores_by_profile: dict[str, list[float]] = {}
    labels_by_profile: dict[str, str] = {}
    crit_fail_by_profile: dict[str, int] = {}
    for dec in retained_decisions:
        for cand in dec.candidate_scores:
            scores_by_profile.setdefault(cand.profile_id, []).append(cand.total_score)
            labels_by_profile[cand.profile_id] = cand.liquid_label
            if cand.critical_failures:
                crit_fail_by_profile[cand.profile_id] = crit_fail_by_profile.get(cand.profile_id, 0) + 1

    ranked = sorted(
        (
            (pid, labels_by_profile[pid], statistics.median(arr), crit_fail_by_profile.get(pid, 0))
            for pid, arr in scores_by_profile.items()
        ),
        key=lambda item: item[2],
        reverse=True,
    )

    if not ranked:
        return RunDecision(
            run_id=run_id,
            mode_used="measure20",
            confirmation_tier="NONE",
            disposition="UNKNOWN",
            identified_profile_id=None,
            identified_label=None,
            attempted_count=attempted,
            quality_valid_count=quality_valid_count,
            retained_post_outlier_count=retained_count,
            outlier_fraction=outlier_frac,
            retained_raw_readings=preserved_readings,
            excluded_outlier_reading_ids=excluded_ids,
            per_reading_dispositions=per_disps,
            aggregate_score=None,
            runner_up_aggregate_score=None,
            aggregate_separation=None,
            median_tof_seconds=med_tof_val,
            tof_spread_sd_seconds=tof_sd_val,
            applied_thresholds=thresholds,
            reason_codes=["NO_CANDIDATE_SCORES_IN_RUN"],
            library_hash_sha256=library.library_hash_sha256,
        )

    top_pid, top_label, top_med, top_crit = ranked[0]
    runner_score = ranked[1][2] if len(ranked) > 1 else None
    sep = None if runner_score is None else (top_med - runner_score)
    agreeing = sum(1 for d in retained_decisions if d.identified_profile_id == top_pid)
    agreement_frac = agreeing / float(max(1, retained_count))

    if top_med + 1e-12 < thresholds.minimum_candidate_score:
        return RunDecision(
            run_id=run_id,
            mode_used="measure20",
            confirmation_tier="NONE",
            disposition="UNKNOWN",
            identified_profile_id=None,
            identified_label=None,
            attempted_count=attempted,
            quality_valid_count=quality_valid_count,
            retained_post_outlier_count=retained_count,
            outlier_fraction=outlier_frac,
            retained_raw_readings=preserved_readings,
            excluded_outlier_reading_ids=excluded_ids,
            per_reading_dispositions=per_disps,
            aggregate_score=top_med,
            runner_up_aggregate_score=runner_score,
            aggregate_separation=sep,
            median_tof_seconds=med_tof_val,
            tof_spread_sd_seconds=tof_sd_val,
            applied_thresholds=thresholds,
            reason_codes=["RUN_AGGREGATE_BELOW_CANDIDATE_CUTOFF"],
            library_hash_sha256=library.library_hash_sha256,
        )

    is_confirmed = (
        top_med + 1e-12 >= thresholds.minimum_identification_score
        and (sep is None or sep + 1e-12 >= thresholds.minimum_winner_separation)
        and top_crit == 0
        and agreement_frac >= 0.70
    )
    if is_confirmed:
        return RunDecision(
            run_id=run_id,
            mode_used="measure20",
            confirmation_tier="MULTI_SCAN_CONFIRMED",
            disposition="IDENTIFIED",
            identified_profile_id=top_pid,
            identified_label=top_label,
            attempted_count=attempted,
            quality_valid_count=quality_valid_count,
            retained_post_outlier_count=retained_count,
            outlier_fraction=outlier_frac,
            retained_raw_readings=preserved_readings,
            excluded_outlier_reading_ids=excluded_ids,
            per_reading_dispositions=per_disps,
            aggregate_score=top_med,
            runner_up_aggregate_score=runner_score,
            aggregate_separation=sep,
            median_tof_seconds=med_tof_val,
            tof_spread_sd_seconds=tof_sd_val,
            applied_thresholds=thresholds,
            reason_codes=["MULTI_SCAN_CONFIRMED"],
            library_hash_sha256=library.library_hash_sha256,
        )

    ambig_reasons: list[str] = []
    if agreement_frac < 0.70:
        ambig_reasons.append("CONFLICTING_PER_SCAN_CLASSIFICATIONS")
    if top_crit > 0:
        ambig_reasons.append("CRITICAL_FEATURE_FAILURES_IN_RUN")
    if sep is not None and sep + 1e-12 < thresholds.minimum_winner_separation:
        ambig_reasons.append("RUN_INSUFFICIENT_SEPARATION")
    if not ambig_reasons:
        ambig_reasons.append("RUN_BELOW_IDENTIFICATION_CUTOFF")
    return RunDecision(
        run_id=run_id,
        mode_used="measure20",
        confirmation_tier="NONE",
        disposition="AMBIGUOUS",
        identified_profile_id=None,
        identified_label=None,
        attempted_count=attempted,
        quality_valid_count=quality_valid_count,
        retained_post_outlier_count=retained_count,
        outlier_fraction=outlier_frac,
        retained_raw_readings=preserved_readings,
        excluded_outlier_reading_ids=excluded_ids,
        per_reading_dispositions=per_disps,
        aggregate_score=top_med,
        runner_up_aggregate_score=runner_score,
        aggregate_separation=sep,
        median_tof_seconds=med_tof_val,
        tof_spread_sd_seconds=tof_sd_val,
        applied_thresholds=thresholds,
        reason_codes=ambig_reasons,
        library_hash_sha256=library.library_hash_sha256,
    )


# ---------------------------------------------------------------------------
# Guard Mode: Personal Drink Reference & 6-Block Confirmation (`RTM-035..040`)
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class PersonalDrinkReferenceProfile:
    profile_id: str
    display_name: str
    long_term_baseline: LiquidProfile
    version: str = "1.0.0"
    preparation_notes: str = ""
    immediate_reference: LiquidProfile | None = None
    immediate_reference_captured_at_iso: str | None = None


@dataclass(frozen=True)
class GuardComparisonResult:
    status: str
    similarity_score: float | None
    reference_source_used: str
    reference_profile_id: str
    temperature_insignia: TemperatureInsigniaAssessment
    headline_text: str
    explanation_text: str
    disclaimer_text: str
    is_provisional_thresholds: bool
    reason_codes: list[str]


@dataclass(frozen=True)
class ConfirmationBlockInput:
    block_index: int
    readings: list[LiquidReading]


@dataclass(frozen=True)
class ConfirmationBlockOutcome:
    block_index: int
    scan_count: int
    status: str
    median_similarity: float | None
    is_changed: bool

    @property
    def display_line(self) -> str:
        sim_str = "N/A" if self.median_similarity is None else f"{self.median_similarity:.2f} similarity"
        return f"Block {self.block_index}: {self.status} ({sim_str})"


@dataclass(frozen=True)
class SixBlockVerificationResult:
    summary_status: str
    changed_block_count: int
    consistent_block_count: int
    inconclusive_or_invalid_block_count: int
    blocks: list[ConfirmationBlockOutcome]
    headline_text: str
    explanation_text: str
    disclaimer_text: str


def compare_guard_reference(
    reading: LiquidReading,
    drink_profile: PersonalDrinkReferenceProfile,
    thresholds: AppliedThresholds | None = None,
) -> GuardComparisonResult:
    if thresholds is None:
        thresholds = AppliedThresholds()

    active_ref = drink_profile.immediate_reference or drink_profile.long_term_baseline
    source_tag = (
        "IMMEDIATE_REFERENCE"
        if drink_profile.immediate_reference is not None
        else "LONG_TERM_PROFILE"
    )
    lib = LiquidProfileLibrary(library_id=f"GUARD_{drink_profile.profile_id}", profiles=[active_ref])
    decision = evaluate_single_reading(reading, lib, thresholds=thresholds, mode="quickScan1")

    if decision.disposition == "INVALID_MEASUREMENT":
        if decision.temperature_insignia.fails_closed and reading.snr_db >= thresholds.minimum_snr_db:
            return GuardComparisonResult(
                status="INCONCLUSIVE",
                similarity_score=None,
                reference_source_used=source_tag,
                reference_profile_id=active_ref.profile_id,
                temperature_insignia=decision.temperature_insignia,
                headline_text="INCONCLUSIVE",
                explanation_text=(
                    f"The current measurement cannot be reliably compared with the reference due to "
                    f"temperature state ({decision.temperature_insignia.badge_text}). No determination made."
                ),
                disclaimer_text=OBSERVATIONAL_DISCLAIMER,
                is_provisional_thresholds=thresholds.is_provisional,
                reason_codes=list(decision.reason_codes),
            )
        return GuardComparisonResult(
            status="INVALID MEASUREMENT",
            similarity_score=None,
            reference_source_used=source_tag,
            reference_profile_id=active_ref.profile_id,
            temperature_insignia=decision.temperature_insignia,
            headline_text="INVALID MEASUREMENT",
            explanation_text="Measurement quality did not meet the acquisition gate; no reference comparison made.",
            disclaimer_text=OBSERVATIONAL_DISCLAIMER,
            is_provisional_thresholds=thresholds.is_provisional,
            reason_codes=list(decision.reason_codes),
        )

    if not decision.candidate_scores:
        return GuardComparisonResult(
            status="INCONCLUSIVE",
            similarity_score=None,
            reference_source_used=source_tag,
            reference_profile_id=active_ref.profile_id,
            temperature_insignia=decision.temperature_insignia,
            headline_text="INCONCLUSIVE",
            explanation_text="The current measurement cannot be reliably compared with the reference. No determination made.",
            disclaimer_text=OBSERVATIONAL_DISCLAIMER,
            is_provisional_thresholds=thresholds.is_provisional,
            reason_codes=["NO_GUARD_SCORE_AVAILABLE"],
        )

    top_cand = decision.candidate_scores[0]
    sim = top_cand.total_score
    if (sim + 1e-12) < thresholds.guard_inconclusive_min_similarity or top_cand.critical_failures:
        return GuardComparisonResult(
            status="SIGNIFICANT CHANGE DETECTED",
            similarity_score=sim,
            reference_source_used=source_tag,
            reference_profile_id=active_ref.profile_id,
            temperature_insignia=decision.temperature_insignia,
            headline_text="SIGNIFICANT CHANGE DETECTED",
            explanation_text=(
                "The current measurement differs significantly from the previously recorded reference. "
                "The Liquid Analyzer does not determine the cause of this change."
            ),
            disclaimer_text=OBSERVATIONAL_DISCLAIMER,
            is_provisional_thresholds=thresholds.is_provisional,
            reason_codes=list(top_cand.critical_failures) or ["SIMILARITY_BELOW_GUARD_THRESHOLD"],
        )

    if (sim + 1e-12) >= thresholds.guard_consistent_min_similarity:
        return GuardComparisonResult(
            status="CONSISTENT WITH REFERENCE",
            similarity_score=sim,
            reference_source_used=source_tag,
            reference_profile_id=active_ref.profile_id,
            temperature_insignia=decision.temperature_insignia,
            headline_text="CONSISTENT WITH REFERENCE",
            explanation_text="No significant measured change from the previously recorded reference was detected.",
            disclaimer_text=OBSERVATIONAL_DISCLAIMER,
            is_provisional_thresholds=thresholds.is_provisional,
            reason_codes=["CONSISTENT_WITH_REFERENCE"],
        )

    return GuardComparisonResult(
        status="INCONCLUSIVE",
        similarity_score=sim,
        reference_source_used=source_tag,
        reference_profile_id=active_ref.profile_id,
        temperature_insignia=decision.temperature_insignia,
        headline_text="INCONCLUSIVE",
        explanation_text="The current measurement cannot be reliably compared with the reference. No determination made.",
        disclaimer_text=OBSERVATIONAL_DISCLAIMER,
        is_provisional_thresholds=thresholds.is_provisional,
        reason_codes=["GUARD_SIMILARITY_IN_INCONCLUSIVE_BAND"],
    )


def evaluate_six_blocks(
    blocks: list[ConfirmationBlockInput],
    drink_profile: PersonalDrinkReferenceProfile,
    thresholds: AppliedThresholds | None = None,
    min_scans_per_block: int = 10,
) -> SixBlockVerificationResult:
    if thresholds is None:
        thresholds = AppliedThresholds()
    if len(blocks) != 6:
        raise LibraryComparatorError(
            f"Six-block verification requires exactly 6 discrete blocks (got {len(blocks)})."
        )

    outcomes: list[ConfirmationBlockOutcome] = []
    for blk in sorted(blocks, key=lambda b: b.block_index):
        results = [
            compare_guard_reference(r, drink_profile, thresholds=thresholds) for r in blk.readings
        ]
        sims = [r.similarity_score for r in results if r.similarity_score is not None]
        med_sim = statistics.median(sims) if sims else None
        valid_count = sum(1 for r in results if r.status != "INVALID MEASUREMENT")
        changed_count = sum(1 for r in results if r.status == "SIGNIFICANT CHANGE DETECTED")
        consistent_count = sum(1 for r in results if r.status == "CONSISTENT WITH REFERENCE")

        if len(blk.readings) < min_scans_per_block or valid_count < max(1, min_scans_per_block // 2):
            block_status = "INVALID MEASUREMENT"
        elif changed_count >= max(1, valid_count // 2) or (
            med_sim is not None and med_sim + 1e-12 < thresholds.guard_inconclusive_min_similarity
        ):
            block_status = "SIGNIFICANT CHANGE DETECTED"
        elif (
            consistent_count > valid_count // 2
            and med_sim is not None
            and med_sim + 1e-12 >= thresholds.guard_consistent_min_similarity
        ):
            block_status = "CONSISTENT WITH REFERENCE"
        else:
            block_status = "INCONCLUSIVE"

        outcomes.append(
            ConfirmationBlockOutcome(
                block_index=blk.block_index,
                scan_count=len(blk.readings),
                status=block_status,
                median_similarity=med_sim,
                is_changed=(block_status == "SIGNIFICANT CHANGE DETECTED"),
            )
        )

    changed_blocks = sum(1 for o in outcomes if o.is_changed)
    consistent_blocks = sum(1 for o in outcomes if o.status == "CONSISTENT WITH REFERENCE")
    other_blocks = 6 - changed_blocks - consistent_blocks

    if changed_blocks == 0 and consistent_blocks > 0:
        summary = "NO REPEATED CHANGE DETECTED"
        explanation = "0 of 6 measurement blocks detected a significant change. All valid blocks were consistent with the reference."
    elif changed_blocks in (1, 2):
        summary = "ISOLATED CHANGE RESULT"
        explanation = f"{changed_blocks} of 6 measurement blocks differed from the reference while the remaining blocks did not."
    elif changed_blocks == 3:
        summary = "MIXED RESULT"
        explanation = "3 of 6 measurement blocks detected a significant change. Repeated blocks do not agree strongly enough in either direction."
    elif changed_blocks in (4, 5):
        summary = "REPEATED CHANGE DETECTED"
        explanation = f"{changed_blocks} of 6 measurement blocks differed significantly from the saved reference. The Liquid Analyzer does not determine the cause of this change."
    elif changed_blocks == 6:
        summary = "HIGHLY REPEATABLE CHANGE DETECTED"
        explanation = "6 of 6 measurement blocks differed significantly from the saved reference. The Liquid Analyzer does not determine the cause (e.g., temperature, dilution, settling, or alteration)."
    else:
        summary = "INVALID MEASUREMENT"
        explanation = "Insufficient valid measurement blocks to summarize repeatable change."

    return SixBlockVerificationResult(
        summary_status=summary,
        changed_block_count=changed_blocks,
        consistent_block_count=consistent_blocks,
        inconclusive_or_invalid_block_count=other_blocks,
        blocks=outcomes,
        headline_text=summary,
        explanation_text=explanation,
        disclaimer_text=OBSERVATIONAL_DISCLAIMER,
    )


# ---------------------------------------------------------------------------
# Blind Validation Partition & Metrics Engine (`RTM-033`, `AT-031..033`)
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class LabeledValidationReading:
    expected_label: str
    reading: LiquidReading


@dataclass(frozen=True)
class BlindValidationSummaryReport:
    total_count: int
    identified_count: int
    ambiguous_count: int
    unknown_count: int
    invalid_count: int
    false_identification_count: int
    false_unknown_count: int
    false_ambiguity_count: int
    threshold_version: str
    threshold_hash_sha256: str
    library_hash_sha256: str
    confusion_matrix: dict[str, dict[str, int]]
    per_class_metrics: dict[str, dict[str, float]]
    performance_by_temperature: dict[str, dict[str, int]]


def evaluate_blind_set(
    samples: list[LabeledValidationReading],
    library: LiquidProfileLibrary,
    thresholds: AppliedThresholds | None = None,
) -> BlindValidationSummaryReport:
    if thresholds is None:
        thresholds = AppliedThresholds()

    for s in samples:
        if s.reading.dataset_partition != "BLIND_VALIDATION":
            raise LibraryComparatorError(
                f"Partition isolation error: expected 'BLIND_VALIDATION', got '{s.reading.dataset_partition}'."
            )

    id_count = 0
    ambig_count = 0
    unk_count = 0
    inv_count = 0
    false_id = 0
    false_unk = 0
    false_ambig = 0
    matrix: dict[str, dict[str, int]] = {}
    temp_perf: dict[str, dict[str, int]] = {}
    known_labels = {p.liquid_label for p in library.profiles}

    for s in samples:
        dec = evaluate_single_reading(s.reading, library, thresholds=thresholds, mode="quickScan1")
        predicted = dec.identified_label or dec.disposition
        matrix.setdefault(s.expected_label, {})
        matrix[s.expected_label][predicted] = matrix[s.expected_label].get(predicted, 0) + 1

        t_bucket = (
            "UNSPECIFIED"
            if s.reading.temperature_c is None
            else f"{int(s.reading.temperature_c // 5) * 5}-{int(s.reading.temperature_c // 5) * 5 + 5}C"
        )
        temp_perf.setdefault(
            t_bucket,
            {"total": 0, "IDENTIFIED": 0, "AMBIGUOUS": 0, "UNKNOWN": 0, "INVALID_MEASUREMENT": 0},
        )
        temp_perf[t_bucket]["total"] += 1
        temp_perf[t_bucket][dec.disposition] += 1

        if dec.disposition == "IDENTIFIED":
            id_count += 1
            if dec.identified_label != s.expected_label:
                false_id += 1
        elif dec.disposition == "AMBIGUOUS":
            ambig_count += 1
            if s.expected_label in known_labels:
                false_ambig += 1
        elif dec.disposition == "UNKNOWN":
            unk_count += 1
            if s.expected_label in known_labels:
                false_unk += 1
        else:
            inv_count += 1

    per_class: dict[str, dict[str, float]] = {}
    for cls_label in sorted(known_labels):
        row = matrix.get(cls_label, {})
        cls_total = sum(row.values())
        tp = row.get(cls_label, 0)
        sensitivity = (tp / float(cls_total)) if cls_total > 0 else 0.0
        other_total = sum(
            cnt
            for exp_lbl, r in matrix.items()
            if exp_lbl != cls_label
            for cnt in r.values()
        )
        fp = sum(
            r.get(cls_label, 0)
            for exp_lbl, r in matrix.items()
            if exp_lbl != cls_label
        )
        specificity = ((other_total - fp) / float(other_total)) if other_total > 0 else 1.0
        per_class[cls_label] = {
            "sensitivity": round(sensitivity, 4),
            "specificity": round(specificity, 4),
        }

    return BlindValidationSummaryReport(
        total_count=len(samples),
        identified_count=id_count,
        ambiguous_count=ambig_count,
        unknown_count=unk_count,
        invalid_count=inv_count,
        false_identification_count=false_id,
        false_unknown_count=false_unk,
        false_ambiguity_count=false_ambig,
        threshold_version=thresholds.threshold_version,
        threshold_hash_sha256=thresholds.configuration_hash_sha256,
        library_hash_sha256=library.library_hash_sha256,
        confusion_matrix=matrix,
        per_class_metrics=per_class,
        performance_by_temperature=temp_perf,
    )
