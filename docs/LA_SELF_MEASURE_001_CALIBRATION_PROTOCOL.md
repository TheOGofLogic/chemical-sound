# LA-SELF-MEASURE-001 | Controlled Acoustic Calibration & Integration Protocol

**Status:** Integrated on isolated branch `feature/la-brain-unified-self-measure` (software-only gate). PI authorization to integrate code and run offline XCTests is recorded; no TestFlight release is triggered, and no physical trial is authorized by this file alone.

## Purpose and Physical Limitation

The iPhone emits a known chirp and records its own microphone response. The system compares the direct speaker-to-microphone coupling with a candidate reflection and uses the **difference in arrival times**, a known reflection geometry, a separately measured ambient temperature, and a calibrated timing offset to estimate an air-path distance. A single echo delay cannot independently solve for both distance and temperature. Phone `ProcessInfo.thermalState` is a categorical thermal-health signal, **not** an internal thermometer. The inferred temperature is **air-path only**, not liquid temperature.

A 5 mm fixture guide is **not** the reflection distance. The calibration reflector, acoustic path, speaker/microphone locations, and route must be documented. Reflections from cup, phone chassis, walls, and counter can interfere; do not treat a correlation maximum as proof of a physical path.

## Before Any Physical Test: Software-Only Gates

1. Integrate `LA_Brain_Unified_001.swift`, `LA_Self_Measure_001.swift`, `LA_IOS_Active_Probe.swift`, `LA_Optical_Escalation.swift`, `LA_Brain_SelfMeasure_Integration.swift`, and XCTests (`B01–B18`, `S01–S18`, `I01–I04`) on an isolated branch. Keep Builds 53/54 and existing frozen validation gates unchanged.
2. Verify microphone usage permission string (`NSMicrophoneUsageDescription`) and explicit user-triggered microphone consent UI before exposing active probe controls. Do not auto-capture or auto-play a probe when the app launches.
3. Verify exact device sample rate, route, `AVAudioTime` capture/playback alignment, and cancellation/interrupt handling on physical hardware. Reject Bluetooth, route changes, sample-rate changes, clipping, and missing/ambiguous direct reference.
4. Run all existing XCTests and new `B01–B18`, `S01–S18`, and `I01–I04`; review any failures without weakening acceptance thresholds.
5. Freeze the calibration and prospective validation criteria **before** any physical capture. Synthetic tests establish software behavior only.

## Proposed Physical Calibration (Requires Separate PI GO)

1. Choose a rigid, stationary reflector with a known specular acoustic path, away from nearby walls. Independently measure two one-way reflector distances (illustrative 300 and 600 mm), with distance uncertainties recorded. Verify the true speaker-to-reflector-to-microphone path geometry rather than assuming exactly twice the ruler distance.
2. Record ambient temperature from a calibrated external thermometer, instrument/source, timestamp, room condition, and iPhone thermal state. Keep the iPhone route and physical placement fixed.
3. At each distance, acquire multiple *raw* chirp responses and retain all successes and failures. Preregister minimum capture count, correlation quality, timing jitter, clipping limits, and acceptable path residuals. The code's current 0.55/0.60 correlations, 0.12 ms residual, and 30 mm distance tolerance are **provisional engineering guards**, not experimentally qualified limits.
4. Identify direct coupling and candidate reflection independently, including timing ambiguity and competing paths. Use the two known distances to test slope against expected sound speed and estimate instrument offset. Reject if slope, offset, route, or repeatability disagree; do not force a fit.
5. Use a third independently measured distance **not used for calibration** to assess bias, error, and uncertainty. Record signed distance errors and whether uncertainty bounds cover the true distance. Only then decide whether acoustic distance is qualified.
6. For acoustic thermometry, hold the independently verified path fixed and test multiple measured ambient temperatures. Preregister allowed temperature error and repeatability. Do not infer liquid temperature or chemical identity from an air-path delay.

## Baseline / Brain Behavior

- Preserve raw waveform, calibration ID, device route, thermal state, operator distance, external temperature, measured delay, predicted delay, residual, uncertainty, and failure reason.
- The measurement model **flags** wrong-time echoes and ambiguous multipath; it must not silently clip or alter the original spectral fingerprint.
- `LA-ACOUSTIC-BASELINE-002` remains an independent context service; it cannot automatically change the frozen chemical classifier weights, variance floors, or `d <= 2.50` policy.
- Multi-resonance `Fr Low` / `Fr High` and joint dB and dB/s ranges remain the scientific acoustic identity, not one winning peak. If evidence remains insufficient or inconsistent, the Brain asks **"Can I see it?"** and offers the optical path; no automatic camera access and no claim of optical chemical identification without independent validation.
- Signia sound remains silent unless the full trusted validation and multimodal identity gates have passed. A sound is a versioned expression of a validated reference, not molecular proof.

## Integration Limitations to Resolve Before Release

- `IOSActiveAcousticProbe` is an experimental hardware adapter, not a verified audio-timing instrument. Test on the actual iPhone model, verify microphone permission, route, `AVAudioTime` timestamp synchronization, buffer safety, and concurrency behavior.
- The present estimator uses a single strongest correlation peak within a **time gate**; it must be independently qualified against overlapping reflections and multipath.
- All `B01–B18`, `S01–S18`, and `I01–I04` tests are deterministic synthetic unit tests; no physical calibration certificates or prospective multi-resonance validation runs have been performed yet.
