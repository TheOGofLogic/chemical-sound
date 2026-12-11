# End-to-End Signal Handshake & Library Search Receipt Specification

> [!IMPORTANT]
> **Pre-Commit Status:** Implemented in `chemical-sound` (`feature/acoustic-lab-pivot`, unstaged/uncommitted). Pending PI review prior to commit, macOS Swift CI, and any TestFlight Build `46`. All `P2-G0` (`NOT_RUN`), `AUD-02` (`PENDING`), Build `12`, and ultrasonic hardware boundaries remain unchanged.

---

## 1. Signal-Handshake & Physical-Transformation Flow Diagram

```mermaid
flowchart TD
    G["Stage 1: Generated TX (SIG_ESS_v1)<br/>txGeneratedSHA256, count, rate, ch"] --> S["Stage 2: Scheduled TX (AVAudioPCMBuffer)<br/>txScheduledSHA256, count, rate, ch"]
    S --> H1{"Handshake 1: TX Integrity<br/>H(TX_gen) == H(TX_sched)<br/>& count/rate/IDs match?"}
    H1 -- "NO" --> F1["TX_HANDSHAKE_FAILED<br/>Reject Scan BEFORE Classification"]
    H1 -- "YES (VERIFIED IDENTICAL)" --> P["Physical Path Transformation<br/>RX != TX expected & analyzed<br/>(Delta RMS, Insertion Loss, SNR, Clipping)"]
    P --> R["Stage 3: Recorded RX (Captured)<br/>rxCapturedSHA256, count, rate"]
    R --> A["Analysis Input (classifier.classifySamples)<br/>rxAnalyzedSHA256"]
    A --> L["Stage 4: Library Input Record<br/>rxLibraryInputSHA256 & Schema LA-READING-1.0"]
    L --> H2{"Handshake 2: RX-to-Library<br/>H(RX_cap) == H(RX_ana) == H(RX_lib)<br/>& captureID/runID/schema match?"}
    H2 -- "NO" --> F2["LIBRARY_INPUT_HANDSHAKE_FAILED<br/>Reject Classification (0 profiles searched)"]
    H2 -- "YES (VERIFIED IDENTICAL TO CAPTURE)" --> C["Frozen Multimodal Comparator<br/>(LiquidLibraryComparator)"]
    C --> SR["Stage 5: LibrarySearchReceipt<br/>Features Received/Missing, Searched vs Skipped Profiles,<br/>Critical Failures, Winner Separation & Disposition"]
```

---

## 2. Concise Implementation Checklist (`chemical-sound`)

- [x] **1. Stage 1 TX Descriptor Extraction:** Capture exact generated `SIG_ESS_v1` waveform SHA-256, count, sample rate, channel count, and version in `ConsumerScanCoordinator`.
- [x] **2. Stage 2 Scheduled TX Buffer Extraction:** Read `AVAudioPCMBuffer` inside `WarmBatchAudioEngine.playSweep(fileURL:)`, schedule that buffer directly via `player.scheduleBuffer(...)`, and return `scheduledTXSamples` + uptime bounds in `PlaybackTimestamps`.
- [x] **3. Fail-Closed TX Handshake (`Handshake 1`):** `SignalHandshakeEvaluator.verifyTXHandshake` aborts scan (`TX_HANDSHAKE_FAILED`) **before** feature extraction or classification whenever any hash/count/rate/channel/ID mismatches.
- [x] **4. Physical-Path Separation:** `WaveformMonitorDSP` treats `TX != RX` strictly as physical measurement ($\Delta_{\text{physical}}$: peak, RMS, relative level dB, complete-path insertion loss, SNR, clipping), never as a hash failure.
- [x] **5. Fail-Closed RX-to-Library Handshake (`Handshake 2`):** `SignalHandshakeEvaluator.verifyRXLibraryHandshake` enforces $H(\text{RX}_{\text{captured}}) = H(\text{RX}_{\text{analyzed}}) = H(\text{RX}_{\text{library-input}})$ plus schema version, `captureID`, and `runID` checks (`LIBRARY_INPUT_HANDSHAKE_FAILED` rejects classification).
- [x] **6. Read-Only `LibrarySearchReceipt`:** Records every presented/missing/rejected feature, quality failure, compatible profile searched (`rank`, `totalScore`, `attenuationSpectrumScore`, per-feature `PASS`/`FAIL`, `criticalFailures`), skipped profiles + `skipReason`, winner/runner-up + separation, disposition, and reason codes without modifying library or thresholds.
- [x] **7. Diagnostic UI (`WaveformMonitorView`):** Added **Signal Handshake Panel (`0. End-to-End Digital Signal Handshakes`)** and **Library Input & Search Receipt Panel (`5. Library Input & Search Receipt`)** alongside the 4 oscilloscope panels.
- [x] **8. Deterministic Verification Suite:** Added [`SignalHandshakeReceiptTests.swift`](file:///C:/Users/acath/.gemini/antigravity/scratch/chemical-sound/LiquidAnalyzerTests/SignalHandshakeReceiptTests.swift) (`7` consolidated multi-assertion test methods covering all `13` required handshake/receipt checks) + updated [`WaveformMonitorTests.swift`](file:///C:/Users/acath/.gemini/antigravity/scratch/chemical-sound/LiquidAnalyzerTests/WaveformMonitorTests.swift) (`10` tests); macOS XCTest execution pending CI.

---

## 3. Acceptance Criteria for `LibrarySearchReceipt`

1. **Zero Bypass of Digital Handshakes:** Any `TX_HANDSHAKE_FAILED` or `LIBRARY_INPUT_HANDSHAKE_FAILED` forces `finalDisposition = INVALID_MEASUREMENT`, `compatibleProfilesSearched = []`, `decision = nil`, and prepends the exact failure code in `reasonCodes`.
2. **Physical Transformation Preservation:** Distinct `txSamples` and `rxSamples` (`rxRMS < txRMS`, delay offset, spectral loss) **must pass** both handshakes when digital TX and RX handoff chains remain bit-exact.
3. **Complete Input Feature Accounting:** Every receipt explicitly enumerates `extractedFeatureFamilies`, `requiredFieldsReceived`, `missingFields` (e.g., `attenuation_spectrum`, `thermal_response`), and `qualityFailures` with `inputSchemaVersion == "LA-READING-1.0"`.
4. **Full Profile Search & Exclusion Transparency:** `compatibleProfilesSearched.count + profilesSkipped.count == library.profiles.count`; skipped profiles carry explicit `skipReason` (`GEOMETRY_MISMATCH`, `COUPLING_MISMATCH`), and searched profiles expose per-feature scores, `attenuationSpectrumScore`, `temperatureInsigniaState`, and `criticalFailures`.
5. **Anti-Peak-Only & Read-Only Invariants Preserved:** Peak/resonance match with contradicting critical modalities still fails `WATER` identification, and producing a `LibrarySearchReceipt` leaves `library.libraryHashSHA256`, `thresholds.configurationHashSHA256`, picker state, and comparator outputs completely unaltered.

---

## 4. Frozen Search Scoring & Tie-Break Rules (`LiquidLibraryComparator`)

- **Weighted Similarity Score:** Each compatible profile receives normalized weighted score $S_j = \frac{\sum_i w_i s_{i,j}}{\sum_i w_i} \in [0, 1]$, where aligned `attenuation_spectrum` contributes exactly one family score.
- **Candidate Ranking & Tie-Break Behavior (`AT-WM-018` / `AT-WM-019`):** Candidates are ranked in descending `totalScore` order (`candidateScores.sort { $0.totalScore > $1.totalScore }`). Winner-to-runner-up separation is $\Delta = S_{(1)} - S_{(2)}$.
- **No Arbitrary Tie-Break Selection:** If duplicate profiles produce identical scores ($\Delta = 0.0 < \text{minimumWinnerSeparation}$), the comparator returns **`AMBIGUOUS`** with `identifiedProfileID = nil`, listing both tied candidates in the `LibrarySearchReceipt`.
- **Artificial Benchmark Fixture (`SYNTHETIC_12345`):** Tested in [`SyntheticKnownAnswerTests.swift`](file:///C:/Users/acath/.gemini/antigravity/scratch/chemical-sound/LiquidAnalyzerTests/SyntheticKnownAnswerTests.swift) (`AT-WM-011`–`AT-WM-020`, Swift XCTest execution pending macOS CI).
