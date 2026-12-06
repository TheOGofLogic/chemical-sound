# Liquid Analyzer Acoustic Compiler Architecture (Modules A–I)

Shared foundational architecture for **Liquid Analyzer**, **Chemical Wave**, and **Elementary Sonar**.

## 1. Complete Recognition Chain

```text
Scientific property record (Module A)
  -> Canonical SI material description (Module B: Assets/physics_properties_v1.json)
  -> Apparatus profile (Module C: Assets/apparatus_profile_la_couple_01.json)
  -> Physics-derived intermediate representation (Module D: Z, κ_s, λ, Δt, R, T, Stokes α)
  -> Hardware-target instrument translator (Module E: src/liquid_analyzer/acoustic_compiler.py)
  -> Empirical anchor correction (Module F: trained on designated safe anchors only)
  -> Provenance-tagged recognition signature (Module G: LA-LIB-1.0 JSON)
  -> Recognition & rejection engine (Module H: MATCH | AMBIGUOUS | UNKNOWN | INVALID)
  -> Library recitation & musical note (Module I: Voice + SignalMusicalNote)
```

## 2. Three Strictly Separated Objects

1. **Material-Property Record (`Assets/physics_properties_v1.json`)**: Canonical SI physical properties (`kg/m³`, `m/s`, `Pa·s`, `Rayl`, `K/°C`, `kPa`) with traceable citations and explicit `null` for unmeasured quantities (zero fabrication). Distinguishes `PURE_COMPOUND`, `KNOWN_MIXTURE`, `COMMERCIAL_FORMULATION`, `VARIABLE_SOURCE_MATERIAL`, and `UNKNOWN_FORMULATION`.
2. **Apparatus Profile (`Assets/apparatus_profile_la_couple_01.json`)**: Exact device model, excitation waveform, sample rate, vessel material/dimensions, coupling geometry, contact location, and ambient/liquid temperatures.
3. **Recognition Signature (`Assets/liquid_library.schema.json`)**: Feature centers, tolerances, weights, applicable temperature range, hardware target, and strict provenance label.

## 3. Mandatory Library Status Labels (`provenance`)

- **`EMPIRICALLY_TRAINED`** — Measured directly using the designated apparatus.
- **`PHYSICS_SEEDED`** — Compiled from Layer 1 physical properties; testable hypothesis, **not** physically tested.
- **`CALIBRATED`** — Physics-seeded and corrected using designated safe calibration anchors (never updated by held-out blind scans).
- **`VALIDATED_FOR_TEST_SCOPE`** — Passed a prospective held-out evaluation under the recorded vessel, geometry, temperature, and concentration range.
- **`RESEARCH_ONLY`** — Draft placeholder or insufficient evidence for operational identification.

> **Invariant:** A `PHYSICS_SEEDED` entry must **never** silently appear as `VALIDATED_FOR_TEST_SCOPE`.

## 4. Hardware Identifiability & Multi-Backend Compilation

Just like LLVM compiling one source language to different CPUs, the translator can only preserve physical contrast that the target sensor actually observes—and **declines to predict** features whose physical relationship to the chosen hardware is unestablished:

- **`IPHONE_AUDIBLE_CONTACT` (`LA-COUPLE-01`):** Bulk density / mass loading separates Empty Vessel (`1.2 kg/m³`) from liquids (`~920–1000 kg/m³`), while Water vs. Soybean Oil collapsed (`2503` vs. `2504 Hz`) because classical viscous attenuation in `1–6 kHz` is negligible.
- **`ULTRASONIC_MHZ_TRANSDUCER` (Chemical Wave hardware target):** The exact same Layer 1 records (`WATER_TAP_LOCAL` vs. `OIL_SOY_GREAT_VALUE`) separate cleanly across MHz time-of-flight (`tof_us`), wall reflection (`wall_reflection_abs`), and Stokes viscous attenuation (`attenuation_db_cm`).
- **`ELEMENTARY_SONAR_ECHO` (Assistive Hard-Surface Target):** Reuses Modules D–I for architectural surfaces (glass, metal, drywall, wood, fabric, open space) where reflection strength, high-frequency damping, and LiDAR range span orders of magnitude.

## 5. Safe Proof-of-Concept Phases (P0–P3) & Claim Boundary

- **Safe POC Materials:** Empty Vessel, Distilled Water, Regular Tap Water, Vegetable/Soybean Oil, and optional food-grade glycerin-water solution. No hazardous chemicals or drink-adulteration testing.
- **Phases:** `P0` Source Audit → `P1` Pre-measurement Translation Predictions → `P2` Frozen Empirical Calibration on designated calibration anchors → `P3` Held-out Prospective Evaluation without post-test threshold tuning.
- **Claim Boundary:** Output wording remains *"Closest research-library match under the recorded apparatus conditions."* Never implies drug detection, contamination screening, chemical confirmation, or personal-safety certification.
