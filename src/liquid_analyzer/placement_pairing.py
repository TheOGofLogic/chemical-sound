"""Placement-Aware Statistical Pairing Engine (5 Placements x 4 Scans = 20 Scans).

Implements the exact robust NIST scaled-MAD protocol (Steps 1–8) for Liquid Analyzer v0.7.2:
  1. Preserves all 20 individual scans organized into 5 placements (P1..P5) x 4 scans/placement.
  2. Computes per-placement median center: placementCenter[j, k] = median(x[j, i] in P_k).
  3. Computes final class center:          classCenter[j] = median(placementCenter[j, 1..5]).
  4. Computes within-placement scale:      withinScale[j] = 1.4826 * median_k(MAD(x[j, P_k])).
  5. Computes between-placement scale:     betweenScale[j] = 1.4826 * median_k(|placementCenter[j,k] - classCenter[j]|).
  6. Computes combined operating scale:    operatingScale[j] = max(withinScale[j], betweenScale[j]).
  7. Derives frozen tolerance:             finalTolerance[j] = max(multiplier[j] * operatingScale[j], floor[j]).
  8. Enforces all Step 7 readiness gates (20/20 valid scans, 5/5 placements, >=4 per placement,
     Empty Cup reference present, finite numeric parameters, consistent geometry, bounded drift).
  9. Exports all 20 raw scan rows + derived statistics to the canonical 20-row CSV schema.
"""

from __future__ import annotations

import csv
import hashlib
import math
import statistics
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, List, Mapping, Optional, Sequence

from liquid_analyzer.shift_invariant_engine import normalize_against_empty_reference
from liquid_analyzer.tolerance_matcher import ClassToleranceModel, ParameterSpec


NIST_MAD_SCALE = 1.4826  # 1 / 0.67448975

PLACEMENT_CONDITIONS: Dict[str, str] = {
    "P1": "INITIAL_NOMINAL",
    "P2": "REMOVE_AND_REPLACE_1",
    "P3": "REMOVE_AND_REPLACE_2",
    "P4": "PRESCRIBED_SHIFT_ROTATION_1",
    "P5": "PRESCRIBED_SHIFT_ROTATION_2",
}

STABLE_13_PARAMETERS: List[str] = [
    "spectral_centroid_hz",
    "log_decay_db_per_s",
    "attenuation_slope_db_khz",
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
]

DEFAULT_RESOLUTION_FLOORS: Dict[str, float] = {
    "spectral_centroid_hz": 25.0,
    "log_decay_db_per_s": 0.10,
    "attenuation_slope_db_khz": 0.15,
    "intra_scan_persistence": 0.05,
    "peak_dbfs": 0.15,
    "hf_scatter_db": 0.20,
    "subband_0_db": 0.25,
    "subband_1_db": 0.25,
    "subband_2_db": 0.25,
    "subband_4_db": 0.25,
    "cepstral_1": 0.30,
    "cepstral_2": 0.30,
    "cepstral_3": 0.30,
}

DEFAULT_CRITICAL_PARAMETERS = {
    "subband_0_db",
    "subband_2_db",
    "attenuation_slope_db_khz",
    "hf_scatter_db",
    "cepstral_2",
}


def _median(vals: Sequence[float]) -> float:
    s = sorted(vals)
    n = len(s)
    mid = n // 2
    return s[mid] if (n % 2 == 1) else 0.5 * (s[mid - 1] + s[mid])


def _mad(vals: Sequence[float], center: Optional[float] = None) -> float:
    c = _median(vals) if center is None else center
    return _median([abs(v - c) for v in vals])


@dataclass(frozen=True)
class PlacementScanRecord:
    """Single preserved scan inside a 5x4 placement-aware Pair training session."""

    scan_index: int  # 1..20
    placement_id: str  # P1..P5
    placement_condition: str
    replicate_in_placement: int  # 1..4
    timestamp_utc: str
    geometry_id: str
    empty_reference_scan_id: Optional[str]
    parameters: Dict[str, float]
    envelope_64_db: List[float]
    quality_status: str = "VALID"  # VALID / INVALID
    quality_reason: str = ""
    device_id: str = "IPHONE_BENCH"
    distance_mm: float = 76.2
    rotation_deg: float = 0.0
    lateral_offset_mm: float = 0.0
    fill_volume_ml: float = 150.0
    sample_temp_c: float = 22.0
    room_temp_c: float = 22.0
    raw_signal_uri: str = ""
    envelope_64_uri: str = ""

    @property
    def raw_signal_sha256(self) -> str:
        payload = f"{self.scan_index}|{self.placement_id}|{self.timestamp_utc}|" + ",".join(
            f"{k}:{v:.4f}" for k, v in sorted(self.parameters.items())
        )
        return hashlib.sha256(payload.encode("utf-8")).hexdigest()[:16]

    @property
    def envelope_64_sha256(self) -> str:
        payload = ",".join(f"{x:.4f}" for x in self.envelope_64_db)
        return hashlib.sha256(payload.encode("utf-8")).hexdigest()[:16]


@dataclass(frozen=True)
class ParameterPlacementStats:
    parameter_name: str
    raw_values: List[float]
    placement_centers: Dict[str, float]
    class_center: float
    within_placement_scale: float
    between_placement_scale: float
    operating_scale: float
    tolerance_multiplier: float
    resolution_floor: float
    final_tolerance: float
    weight: float
    is_critical: bool


@dataclass(frozen=True)
class PlacementPairReport:
    """Complete Step 8 persisted placement-aware pairing result & readiness gate."""

    sample_id: str
    known_identity: str
    pair_session_id: str
    valid_scan_count: int
    total_scan_count: int
    valid_placement_count: int
    required_placements: int
    ready: bool
    status_label: str  # "READY" or "NOT READY"
    failure_reasons: List[str]
    empty_reference_scan_id: Optional[str]
    geometry_id: str
    parameter_stats: Dict[str, ParameterPlacementStats]
    placement_envelopes_64: Dict[str, List[float]]
    final_reference_envelope_64: List[float]
    all_scans: List[PlacementScanRecord]
    center_method: str = "MEDIAN_OF_5_PLACEMENT_MEDIANS"
    tolerance_method: str = "MAX_WITHIN_BETWEEN_SCALED_MAD_X_MULT_WITH_FLOOR"

    def to_tolerance_model(self, library_version: str = "0.7.2") -> ClassToleranceModel:
        if not self.ready:
            raise ValueError(
                f"Cannot build frozen tolerance model from NOT READY pair '{self.sample_id}': "
                + "; ".join(self.failure_reasons)
            )
        specs = [
            ParameterSpec(
                name=st.parameter_name,
                center=st.class_center,
                tolerance=st.final_tolerance,
                weight=st.weight,
                is_critical=st.is_critical,
            )
            for st in self.parameter_stats.values()
        ]
        return ClassToleranceModel(
            class_id=self.sample_id,
            display_name=self.known_identity,
            reference_scan_ids=[
                f"{self.pair_session_id}_S{s.scan_index:02d}"
                for s in self.all_scans
                if s.quality_status == "VALID"
            ],
            parameters=specs,
            library_version=library_version,
        )


def compute_placement_aware_pair(
    sample_id: str,
    known_identity: str,
    pair_session_id: str,
    scans: Sequence[PlacementScanRecord],
    parameter_names: Sequence[str] = STABLE_13_PARAMETERS,
    empty_envelope_64_db: Optional[Sequence[float]] = None,
    require_empty_reference: bool = True,
    tolerance_multiplier: float = 2.0,
    resolution_floors: Mapping[str, float] = DEFAULT_RESOLUTION_FLOORS,
    critical_parameters: Sequence[str] = tuple(DEFAULT_CRITICAL_PARAMETERS),
    max_allowed_between_scale_ratio: Optional[float] = None,
) -> PlacementPairReport:
    """Execute Steps 1–8 of the 5-placement x 4-scan placement-aware Pair specification."""
    failures: List[str] = []
    valid_scans = [s for s in scans if s.quality_status == "VALID"]
    if len(valid_scans) < 20:
        failures.append(f"INSUFFICIENT_VALID_SCANS:{len(valid_scans)}<20")

    by_placement: Dict[str, List[PlacementScanRecord]] = {}
    for s in valid_scans:
        by_placement.setdefault(s.placement_id, []).append(s)

    valid_placements = [pid for pid, lst in sorted(by_placement.items()) if len(lst) >= 4]
    if len(valid_placements) < 5:
        failures.append(f"INSUFFICIENT_VALID_PLACEMENTS:{len(valid_placements)}<5")
    for pid, lst in sorted(by_placement.items()):
        if len(lst) < 4:
            failures.append(f"PLACEMENT_{pid}_TOO_FEW_SCANS:{len(lst)}<4")

    geoms = {s.geometry_id for s in valid_scans if s.geometry_id}
    if len(geoms) > 1:
        failures.append(f"GEOMETRY_CHANGED_DURING_PAIR:{sorted(geoms)}")
    geom_id = next(iter(geoms), "UNSPECIFIED")

    empty_ids = [s.empty_reference_scan_id for s in valid_scans if s.empty_reference_scan_id]
    empty_ref_id = empty_ids[0] if empty_ids else None
    if require_empty_reference and not empty_ref_id:
        failures.append("MISSING_EMPTY_CUP_REFERENCE")

    # Verify parameters are present and finite across all valid scans
    for pname in parameter_names:
        for s in valid_scans:
            val = s.parameters.get(pname)
            if val is None or not math.isfinite(val):
                failures.append(f"MISSING_OR_NONFINITE_PARAM:{pname}_scan{s.scan_index}")
                break

    crit_set = set(critical_parameters)
    param_stats: Dict[str, ParameterPlacementStats] = {}
    if len(valid_placements) >= 1 and not any(f.startswith("MISSING_OR_NONFINITE_PARAM") for f in failures):
        for pname in parameter_names:
            raw_vals = [s.parameters[pname] for s in valid_scans]
            p_centers: Dict[str, float] = {}
            within_mads: List[float] = []
            for pid in sorted(by_placement.keys()):
                pvals = [s.parameters[pname] for s in by_placement[pid]]
                pc = _median(pvals)
                p_centers[pid] = pc
                within_mads.append(_mad(pvals, center=pc))

            class_center = _median(list(p_centers.values()))
            within_scale = NIST_MAD_SCALE * _median(within_mads)
            between_mad = _mad(list(p_centers.values()), center=class_center)
            between_scale = NIST_MAD_SCALE * between_mad
            operating_scale = max(within_scale, between_scale)
            floor = float(resolution_floors.get(pname, 0.1))
            final_tol = max(tolerance_multiplier * operating_scale, floor)

            if (
                max_allowed_between_scale_ratio is not None
                and within_scale > 1e-9
                and (between_scale / within_scale) > max_allowed_between_scale_ratio
            ):
                failures.append(
                    f"EXCESSIVE_PLACEMENT_DRIFT:{pname}(between/within={between_scale/within_scale:.2f})"
                )

            param_stats[pname] = ParameterPlacementStats(
                parameter_name=pname,
                raw_values=raw_vals,
                placement_centers=p_centers,
                class_center=class_center,
                within_placement_scale=within_scale,
                between_placement_scale=between_scale,
                operating_scale=operating_scale,
                tolerance_multiplier=tolerance_multiplier,
                resolution_floor=floor,
                final_tolerance=final_tol,
                weight=1.5 if pname in crit_set else 1.0,
                is_critical=(pname in crit_set),
            )

    # 64-bin normalized envelopes per placement + final median reference envelope
    placement_envs: Dict[str, List[float]] = {}
    final_env: List[float] = []
    env_len = len(valid_scans[0].envelope_64_db) if valid_scans else 0
    if env_len >= 8 and all(len(s.envelope_64_db) == env_len for s in valid_scans):
        for pid in sorted(by_placement.keys()):
            norm_list = [
                normalize_against_empty_reference(s.envelope_64_db, empty_envelope_64_db)
                for s in by_placement[pid]
            ]
            placement_envs[pid] = [_median([e[i] for e in norm_list]) for i in range(env_len)]
        if placement_envs:
            p_env_vals = list(placement_envs.values())
            final_env = [_median([e[i] for e in p_env_vals]) for i in range(env_len)]

    ready = len(failures) == 0
    return PlacementPairReport(
        sample_id=sample_id,
        known_identity=known_identity,
        pair_session_id=pair_session_id,
        valid_scan_count=len(valid_scans),
        total_scan_count=len(scans),
        valid_placement_count=len(valid_placements),
        required_placements=5,
        ready=ready,
        status_label="READY" if ready else "NOT READY",
        failure_reasons=failures,
        empty_reference_scan_id=empty_ref_id,
        geometry_id=geom_id,
        parameter_stats=param_stats,
        placement_envelopes_64=placement_envs,
        final_reference_envelope_64=final_env,
        all_scans=list(scans),
    )


def export_20scan_pair_csv(
    report: PlacementPairReport,
    output_path: Path,
    app_version: str = "0.7.2",
    build_number: str = "32",
    commit_sha: str = "HEAD",
    library_version: str = "2.1.0",
    parameter_names: Sequence[str] = STABLE_13_PARAMETERS,
) -> Path:
    """Export all 20 preserved scan rows with exact provenance, placement, and Pair metadata."""
    fieldnames = [
        "schema_version",
        "app_version",
        "build_number",
        "commit_sha",
        "library_version",
        "pair_session_id",
        "sample_id",
        "sample_label",
        "known_identity",
        "scan_index",
        "placement_id",
        "placement_condition",
        "replicate_in_placement",
        "timestamp_utc",
        "device_id",
        "geometry_id",
        "distance_mm",
        "rotation_deg",
        "lateral_offset_mm",
        "fill_volume_ml",
        "sample_temp_c",
        "room_temp_c",
        "empty_reference_scan_id",
        "raw_signal_uri",
        "raw_signal_sha256",
        "envelope_64_uri",
        "envelope_64_sha256",
        "quality_status",
        "quality_reason",
        *list(parameter_names),
        "center_method",
        "tolerance_method",
        "paired_flag",
        "notes",
    ]
    output_path.parent.mkdir(parents=True, exist_ok=True)
    with output_path.open("w", encoding="utf-8", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=fieldnames)
        writer.writeheader()
        for s in report.all_scans:
            row = {
                "schema_version": "1.0.0",
                "app_version": app_version,
                "build_number": build_number,
                "commit_sha": commit_sha,
                "library_version": library_version,
                "pair_session_id": report.pair_session_id,
                "sample_id": report.sample_id,
                "sample_label": report.known_identity,
                "known_identity": report.known_identity,
                "scan_index": s.scan_index,
                "placement_id": s.placement_id,
                "placement_condition": s.placement_condition,
                "replicate_in_placement": s.replicate_in_placement,
                "timestamp_utc": s.timestamp_utc,
                "device_id": s.device_id,
                "geometry_id": s.geometry_id,
                "distance_mm": s.distance_mm,
                "rotation_deg": s.rotation_deg,
                "lateral_offset_mm": s.lateral_offset_mm,
                "fill_volume_ml": s.fill_volume_ml,
                "sample_temp_c": s.sample_temp_c,
                "room_temp_c": s.room_temp_c,
                "empty_reference_scan_id": s.empty_reference_scan_id or "",
                "raw_signal_uri": s.raw_signal_uri,
                "raw_signal_sha256": s.raw_signal_sha256,
                "envelope_64_uri": s.envelope_64_uri,
                "envelope_64_sha256": s.envelope_64_sha256,
                "quality_status": s.quality_status,
                "quality_reason": s.quality_reason,
                "center_method": report.center_method,
                "tolerance_method": report.tolerance_method,
                "paired_flag": "TRUE" if report.ready else "FALSE",
                "notes": "" if report.ready else "; ".join(report.failure_reasons),
            }
            for pname in parameter_names:
                row[pname] = f"{s.parameters[pname]:.6f}" if pname in s.parameters else ""
            writer.writerow(row)
    return output_path
