# `LA-SOFTWARE-PIPELINE-VALIDATION-v1.0` — Test Matrix, Acceptance Criteria & Report Template

> [!IMPORTANT]
> **Governing Chain:** `Stage 0 Config -> Stage 1 Take Reading -> Stage 2 Extract Attributes -> Stage 3 Compensate Temperature -> Stage 4 Compare Reference/Library -> Stage 5 Score Match -> Stage 6 Return Result -> Stage 7 E2E Known-Answer Suite`
> **Non-Concealment Law:** *A later-stage PASS cannot erase or conceal an earlier-stage FAIL. Do not diagnose the physical signal until the software pipeline passes Stages `0`–`7` independently.*
> **Current Verification State:** Python `70/70` `PASS`; Swift repair `0d3e29c73abc0f7d306f92a45c049a64713c497d` + explicit `PipelineStageValidationTests.swift` suite added locally; macOS Swift CI is **NOT YET RE-RUN** (`0` post-`b4e2527` Swift tests executed on CI); `P2-G0 = NOT_RUN`.

---

## 1. Master Stage-by-Stage Test Matrix (`Stages 0–7`)

| Test ID | Stage | Known-Answer Input / Scenario | Objective `PASS` Acceptance Criterion | Objective `FAIL` Trigger | Current Code / Suite Coverage *(Pre-CI)* |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`STG0-POS-01`** | **0. Config & Fixture Lock** | Frozen threshold, library, schema, temperature-model & TX waveform IDs + SHA-256s; visible **`SYNTHETIC SOFTWARE TEST`** flag. | Every version + SHA-256 present, matches canonical hash, `0` prod library mutation. | Missing/mismatched digest or unflagged test mode (`CONFIG_REJECTED`). | `PipelineStageValidationTests.testStage0_CanonicalThresholdHashMatchesIndependentOracleAndDetectsSingleThresholdMutation` *(pending CI)*. |
| **`STG0-NEG-01..05`** | **0. Config & Fixture Lock** | Mutate 1 threshold post-hash; mutate 1 profile value post-hash; unsupported schema; remove temp model; remove test-mode flag. | Configuration rejected immediately; downstream stages `NOT_EXECUTED`; exact mismatch named. | Processing continues with altered config. | `PipelineStageValidationTests.testStage0_ProfileMutationUnsupportedSchemaAndMissingConfigBlockPipelineExecution` *(pending CI)*. |
| **`STG1-POS-01`** | **1. Take Reading** | `SYNTHETIC_RAW_12345`: immutable TX + RX PCM, rate, ch, timestamp, `captureID`, `runID`, temp, geometry, pre-roll, clip/noise masks. | `H(TX_gen) == H(TX_sched)` and `H(RX_cap) == H(RX_ana) == H(RX_lib)`; IDs, count, rate, ch unchanged; raw samples immutable. | Any 1-sample drift or silent buffer substitution (`AT-WM-012`). | `SignalHandshakeReceiptTests` + `WaveformScanPairStore` + `WaveformMonitorTests` *(pending CI)*. |
| **`STG1-NEG-01..10`** | **1. Take Reading** | Corrupt 1 TX or RX sample; alter rate; drop 1 sample; swap TX/RX across scans; alter `captureID`/`runID`; missing raw history; stale live mic TX. | Rejects BEFORE classification with exact code (`TX_HANDSHAKE_FAILED`, `LIBRARY_INPUT_HANDSHAKE_FAILED`, `CAPTURE_ID_MISMATCH`, `RUN_ID_MISMATCH`, `PAIRED_RAW_BUFFERS_UNAVAILABLE_NO_SUBSTITUTION`). | Classification runs or cross-scan/generic TX substituted. | `SignalHandshakeReceiptTests` + `WaveformMonitorTests` (`9` & `10`) *(pending CI)*. |
| **`STG2-FIX-A..E`** | **2. Extract Attributes** | Deterministic Fixtures: integer lag (`k=37`), fractional lag (`tau=42.35`, Hann-windowed 3-tone equation, tol `+/-0.10` samples), TX/RX ratio `0.500` (`6.0206 dB`), 4-freq `[2,4,6,8] dB`, pre-roll SNR (`26.02 dB`), `4/2048` clip fraction. | Every extracted metric matches independent analytical oracle within preregistered tolerance. | Value outside tolerance or implicit fabrication. | `WaveformMonitorTests` + `PipelineStageValidationTests.testStage2_KnownIntegerAndFractionalLagAgainstFrozenEquationAndOracle` & `testStage2_AmplitudeRatioInsertionLoss4FreqSpectrumSNRAndClippingFractionOracle` *(pending CI)*. |
| **`STG2-NEG-01..11`** | **2. Extract Attributes** | Empty / `< N_fft` (`32` samples); all-zero RX; `NaN`/`Inf`; above-Nyquist freq; duplicate/missing bins; clipped RX. | Returns `UNAVAILABLE` / `INVALID` (`NO_RX_SAMPLES_CAPTURED`, `ZERO_AMPLITUDE_RX_BUFFER`, `NON_FINITE_RX_SAMPLES`, `ATTENUATION_SPECTRUM_DUPLICATE_FREQUENCY`); never fabricates `0` or `1.0`. | Zero/default fabrication or silent interpolation. | `PipelineStageValidationTests.testStage2_NegativeControlsFailClosedWithoutFabrication` + `WaveformMonitorTests` + `LiquidLibraryComparatorTests` (`AT-007..010`); Python `70/70 PASS`. |
| **`STG3-POS-01`** | **3. Compensate Temp.** | `T_ref=20 C`, `mu_0=100`, `b=2/C`, `c=0.5/C^2` at `T=22 C` (`dT=2 C`). | Raw feature unchanged; base profile `mu_0=100` unchanged; adjusted mean = `106.0`; `TemperatureInsignia = COMPENSATED`. | Raw feature overwritten or wrong quadratic shift. | `PipelineStageValidationTests.testStage3_Explicit100To106QuadraticCompensationPreservesRawAndBaseProfile` + `TemperatureInsigniaTests` + `test_temperature_insignia.py` (`6/6 PASS`). |
| **`STG3-5STATE / NEG`** | **3. Compensate Temp.** | All 5 states, wrong coeff sign (`-2, -0.5 -> 94 != 106`), `OUT OF RANGE`, `UNRESOLVED` (unstable anchor / conflict / `NaN`), `NOT CALIBRATED`. | `VALID`/`COMPENSATED` permit inside bounds; final 3 fail closed without extrapolation; wrong sign caught. | Extrapolating outside `[minC, maxC]` or permitting unstable anchor (`Temperature range` failure). | `PipelineStageValidationTests.testStage3_NegativeControlsWrongSignOutOfRangeUnstableAnchorAndUncalibrated` + `TemperatureInsigniaTests` (`b4e2527` CI) + `test_temperature_insignia.py` (`PASS`). |
| **`STG4A-01..05`** | **4A. Library Retrieval** | Artificial library: `SYNTHETIC_12345`, `SYNTHETIC_12346`, incompatible rig, duplicate `12345`. | `12345` compatible & searched -> rank `1`, sim `1.0`, `0` critical fails, `IDENTIFIED`; `12346` rank `2`; duplicates -> `AMBIGUOUS`; wrongful skip caught (`profilesSkipped`). | `SYNTHETIC_12345` returns `UNKNOWN` or silently skipped (`AT-WM-011..020`). | `SyntheticKnownAnswerTests.swift` (`AT-WM-011`–`AT-WM-020`) *(pending macOS CI)*. |
| **`STG4B-01..06`** | **4B. Reference Check** | NOW == BEFORE; noncritical diff; critical diff; incomplete NOW; wrong ref ID; long-term vs tonight ref. | `CONSISTENT WITH REFERENCE` / `SIGNIFICANT CHANGE DETECTED` / `INCONCLUSIVE` / `INVALID MEASUREMENT`; immediate tonight ref prioritized; zero causal speculation. | Wrong verdict string or prohibited cause claim. | `GuardReferenceComparator` (`LiquidLibraryComparatorTests` `AT-023..030` `b4e2527` CI `PASS`, Python `PASS`). |
| **`STG5-POS / BOUND`** | **5. Score Match** | Hand-computed Gaussian fixture (`z=0`, `z=1`, `z=2`), attenuation spectrum family weight, boundary points (`-eps`, `0`, `+eps`), plus **`AT-001` anti-peak**. | Exact Gaussian weighted sum; spectrum contributes `1` family weight; separation = `top - second`; **`AT-001` blocks Water (`!IDENTIFIED`)**. | Feature double-counted, bin overweighting, `NaN` score, peak-only Water false match. | `LiquidLibraryComparatorTests` (`b4e2527` CI `PASS`) + `test_library_comparator.py` (`PASS`). |
| **`STG6-DEC / MODE`** | **6. Return Result** | Full truth-table for `IDENTIFIED`, `AMBIGUOUS`, `UNKNOWN`, `INVALID MEASUREMENT`; `train20` / `measure20` / `quickScan1`; prohibited-word scan. | Exact truth-table disposition match + reason codes; `measure20`/`quickScan1` cannot mutate library; zero prohibited strings. | Any false identification, library mutation in measure mode, or prohibited string. | `LiquidLibraryComparatorTests` (`b4e2527` CI `PASS`) + `test_library_comparator.py` + `check_swift_monitor.py`. |
| **`E2E-001`..`010`** | **7. End-to-End Pipeline** | `E2E-001` exact `12345`; `002` transfer corrupt; `003` extractor ToF fault; `004` temp coeff fault; `005` wrong filter; `006` weight/score fault; `007` decision truth-table fault; `008` neighbor; `009` tie; `010` realistic `UNKNOWN`. | **Every fault (`E2E-002..007`) fails AT ITS OWN INJECTED STAGE** (test-only `TestOnlyPipelineHarness`, downstream `NOT_EXECUTED`); `E2E-001 -> IDENTIFIED`; `E2E-008 -> 12345 > 12346`; `E2E-009 -> AMBIGUOUS`; `E2E-010 -> Stages 1..5 PASS, Stage 6 UNKNOWN`. | Any downstream stage overrides/hides an upstream failure, or `E2E-010` misdiagnoses valid signal transfer as corruption. | `PipelineStageValidationTests.testStage7_E2E001BaselinePassesAllStagesWithoutConcealment` & `testStage7_FaultInjection_E2E003_004_006_007_FailAtExactInjectedStage` + `SyntheticKnownAnswerTests` (`E2E-002,005,008,009,010`) *(pending macOS CI)*. |

---

## 2. Release-Gate Acceptance Criteria (Software Pipeline Verification)

1. **Sequential Non-Masking Criterion:** Stages must execute and report `PASS` strictly in order `0 -> 1 -> 2 -> 3 -> 4 -> 5 -> 6 -> 7`; any upstream `FAIL` immediately blocks downstream `PASS` declaration.
2. **Independent Numeric Oracle Criterion:** Stages `2`, `3`, and `5` must assert equality against pre-computed analytical truth within explicit tolerance (`<= 1e-4` similarity/dB or `<= 1e-6` frequency/time), never circular self-comparison.
3. **Fail-Closed Negative Control Criterion:** All negative controls across Stages `0`–`6` (and injected stage faults `E2E-002..007`) must trigger the exact preregistered failure reason code without fabricating defaults.
4. **Read-Only & Non-Tuning Criterion:** Test harnesses and receipts cannot modify production library entries, thresholds, feature weights, or comparator rules to obtain a passing fixture.
5. **Cross-Language & CI Execution Criterion:** Both Python (`unittest`) and Swift (`macos-15` + `macos-26` XCTest on CI) must execute and pass `100%` (`0` failures, `0` skips) on the exact same frozen commit SHA before physical signal studies (`P2-G0`+) resume.
6. **Zero Physical / Calibration Claim Criterion:** Passing `LA-SOFTWARE-PIPELINE-VALIDATION-v1.0` certifies software correctness only; `P2-G0` (`NOT_RUN`), `AUD-02` (`PENDING`), and ultrasonic hardware boundaries (`UNAUTHORIZED`) remain unaltered.

---

## 3. Sample Stage-by-Stage Test Report Template (`LA-PIPELINE-VALIDATION-REPORT-1.0`)

```markdown
# Liquid Analyzer Software Pipeline Validation Report

- **Protocol:** `LA-SOFTWARE-PIPELINE-VALIDATION-v1.0`
- **Repository / Branch / Commit SHA:** `chemical-sound` / `feature/acoustic-lab-pivot` / `<COMMIT_SHA>`
- **App Version / Build:** `0.9.0 (<BUILD>)` *(Mode Banner: `SYNTHETIC SOFTWARE TEST`)*
- **Threshold Set ID & SHA-256:** `<THRESHOLD_ID>` / `<SHA256>`
- **Test Library ID & SHA-256:** `<LIBRARY_ID>` / `<SHA256>`
- **Execution Platforms:** Python `<VERSION>` (`Windows/macOS`) | Swift/XCTest (`macos-15`, `macos-26` Run `<ID>`)

## Stage-by-Stage Gate Verdict (Non-Masking Order)

| Stage | Positive Control | Negative / Fault Controls | Stage Receipt Exported | First Diverging Reason Code | Verdict (`PASS`/`FAIL`/`NOT_RUN`) |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `Stage 0` Config & Fixture Lock | `<PASS/FAIL/NOT_RUN>` | `<N/N>` | `<PATH/SHA256>` | `<NONE_OR_CODE>` | `<VERDICT>` |
| `Stage 1` Take Reading (`TX/RX`) | `<PASS/FAIL/NOT_RUN>` | `<10/10>` | `<SHA256_PAIR>` | `<NONE_OR_CODE>` | `<VERDICT>` |
| `Stage 2` Extract Attributes | `<PASS/FAIL/NOT_RUN>` | `<11/11>` | `<FEATURE_RECEIPT>` | `<NONE_OR_CODE>` | `<VERDICT>` |
| `Stage 3` Compensate Temp. | `<PASS/FAIL/NOT_RUN>` | `<5-state + neg>` | `<INSIGNIA_RECEIPT>` | `<NONE_OR_CODE>` | `<VERDICT>` |
| `Stage 4` Reference / Library Search | `<PASS/FAIL/NOT_RUN>` | `<4A + 4B>` | `<SEARCH_RECEIPT>` | `<NONE_OR_CODE>` | `<VERDICT>` |
| `Stage 5` Score Match & Vetoes | `<PASS/FAIL/NOT_RUN>` | `<AT-001 + neg>` | `<SCORE_RECEIPT>` | `<NONE_OR_CODE>` | `<VERDICT>` |
| `Stage 6` Return Result & Modes | `<PASS/FAIL/NOT_RUN>` | `<Modes + wording>` | `<DECISION_RECEIPT>` | `<NONE_OR_CODE>` | `<VERDICT>` |
| `Stage 7` End-to-End (`E2E-001..010`) | `<PASS/FAIL/NOT_RUN>` | `<E2E-002..010>` | `<BUNDLE_SHA256>` | `<NONE_OR_CODE>` | `<VERDICT>` |

## Fault-Localization & Final Release Gate Determination
- **Python Suite Result:** `<M/M PASS>` (`0` failures, `0` skips)
- **Swift/macOS CI Result (`macos-15` / `macos-26`):** `<N/N PASS or NOT_RUN>` (`0` warnings/failures/skips)
- **Cross-Language Swift/Python Parity:** `<PASS/FAIL/NOT_RUN>`
- **Pipeline Verification Verdict:** **`BLOCKED / NOT VERIFIED`** *(becomes `SOFTWARE_PIPELINE_VERIFIED` ONLY when Stages `0`–`7` and Python + macOS Swift CI all read `PASS`)*
- **Physical & Research Boundary:** `P2-G0 = NOT_RUN` | `AUD-02 = PENDING` | `Ultrasonic Hardware = UNAUTHORIZED` | `Build 12 = Untouched`
```
