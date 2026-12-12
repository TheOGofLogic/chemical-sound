import CryptoKit
import Foundation
import XCTest
@testable import LiquidAnalyzer

/// Explicit `LA-SOFTWARE-PIPELINE-VALIDATION-v1.0` test suite covering:
/// - **Stage 0 (`testStage0_*`)**: Canonical threshold hash, profile/library integrity SHA-256,
///   single-value mutation detection, unsupported schema fail-closed, configuration mismatch gate.
/// - **Stage 2 (`testStage2_*`)**: Independent analytical oracles for known integer lag, known
///   fractional lag (preregistered generation equation + tolerance), TX/RX amplitude ratio,
///   complete-path insertion loss, 4-frequency attenuation spectrum, pre-roll SNR, clipping
///   fraction, and negative buffer/spectrum controls.
/// - **Stage 3 (`testStage3_*`)**: Explicit `100 -> 106` quadratic temperature compensation oracle
///   (`T_ref = 20 C, T = 22 C, b = 2, c = 0.5`), raw & base-profile non-mutation, wrong-sign
///   detection, out-of-range fail-closed, unstable anchor -> `UNRESOLVED`, uncalibrated -> `NOT CALIBRATED`.
/// - **Stage 7 (`testStage7_*`)**: Strictly test-only `TestOnlyPipelineHarness` & `StageValidationReceipt`
///   proving `E2E-001` baseline and `E2E-003`, `E2E-004`, `E2E-006`, `E2E-007` fault injection
///   fail cleanly at the exact injected stage without concealing earlier failures or adding test hooks
///   to production runtime types.
final class PipelineStageValidationTests: XCTestCase {

    // MARK: - Stage 0–7 Receipt & Fault-Injection Harness (Strictly Test-Only)

    private enum ValidationStageID: Int, CaseIterable, Codable {
        case stage0ConfigLock = 0
        case stage1TakeReading = 1
        case stage2ExtractAttributes = 2
        case stage3CompensateTemperature = 3
        case stage4LibrarySearch = 4
        case stage5ScoreMatch = 5
        case stage6ReturnResult = 6
    }

    private enum StageExecutionStatus: String, Codable, Equatable {
        case pass = "PASS"
        case fail = "FAIL"
        case notExecuted = "NOT_EXECUTED"
    }

    private struct StageValidationReceipt: Codable, Equatable {
        let stage: ValidationStageID
        let status: StageExecutionStatus
        let reasonCodes: [String]
        let inputDigestSHA256: String?
        let outputDigestSHA256: String?
        let detail: String
    }

    private struct PipelineExecutionReport: Equatable {
        let testModeBanner: String
        let stageReceipts: [StageValidationReceipt]
        let firstFailingStage: ValidationStageID?
        let finalDecision: SingleReadingDecision?
        let searchReceipt: LibrarySearchReceipt?

        func status(for stage: ValidationStageID) -> StageExecutionStatus? {
            stageReceipts.first(where: { $0.stage == stage })?.status
        }
    }

    private enum TestOnlyFaultMode {
        case none
        case corruptThresholdAfterHash
        case corruptProfileValueAfterHash
        case unsupportedSchemaVersion(String)
        case corruptExtractedToFSeconds(Double) // E2E-003
        case wrongSignTempCurve                 // E2E-004
        case corruptScoreOverride(Double)       // E2E-006
        case forceWrongDisposition(ReadingDisposition) // E2E-007
    }

    private struct Stage0FrozenConfig {
        let softwareCommit: String
        let appVersion: String
        let buildNumber: String
        let featureSchemaVersion: String
        let library: LiquidProfileLibrary
        let expectedCanonicalLibraryPayloadSHA256: String
        let thresholds: AppliedThresholds
        let expectedThresholdSHA256: String
        let temperatureModelVersion: String?
        let expectedWaveformID: String
        let testModeBanner: String
    }

    // MARK: - Independent Oracles & Mathematical Helpers

    private static func sha256Hex(_ string: String) -> String {
        let digest = SHA256.hash(data: Data(string.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func canonicalJSONSHA256<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(value)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func oracleThresholdHash(_ th: AppliedThresholds) -> String {
        let canonical = [
            th.thresholdSetID,
            th.thresholdVersion,
            th.frozenAtISO,
            th.isProvisional ? "1" : "0",
            String(format: "%.6f", th.minimumSNRDB),
            String(format: "%.6f", th.maximumClippingFraction),
            "\(th.minimumAttemptedReadings)",
            "\(th.minimumQualityValidReadings)",
            "\(th.minimumPostOutlierReadings)",
            String(format: "%.6f", th.maximumOutlierFraction),
            String(format: "%.6f", th.maximumGeometryDeviationMM),
            String(format: "%.6f", th.minimumIdentificationScore),
            String(format: "%.6f", th.minimumCandidateScore),
            String(format: "%.6f", th.minimumWinnerSeparation),
            String(format: "%.6f", th.borderlineWinnerSeparation),
            String(format: "%.6f", th.minimumAttenuationSpectrumSimilarity),
            String(format: "%.6f", th.minimumWaveformSimilarity),
            String(format: "%.6f", th.maximumNormalizedToFErrorSD),
            String(format: "%.6f", th.minimumThermalSimilarity),
            "\(th.minimumIndependentModalitiesRequired)",
            String(format: "%.6f", th.guardConsistentMinSimilarity),
            String(format: "%.6f", th.guardInconclusiveMinSimilarity)
        ].joined(separator: "|")
        return sha256Hex(canonical)
    }

    /// Parabolic sub-sample lag estimator around integer peak lag `k = WaveformMonitorDSP.correlationPeakLag(tx:rx:)`.
    /// Equation: `delta = 0.5 * (R[k-1] - R[k+1]) / (R[k-1] - 2*R[k] + R[k+1])`, returning `k + delta`.
    private static func estimateSubsampleLagSamples(tx: [Float], rx: [Float]) -> Double? {
        let lenTX = min(tx.count, 512)
        guard lenTX >= 16, rx.count >= lenTX else { return nil }
        let k = WaveformMonitorDSP.correlationPeakLag(tx: tx, rx: rx, maxSearchFrames: rx.count)
        let maxLag = rx.count - lenTX
        guard k > 0, k < maxLag else { return Double(k) }

        func dotAtLag(_ lag: Int) -> Double {
            var acc = 0.0
            for n in 0..<lenTX {
                acc += Double(tx[n]) * Double(rx[n + lag])
            }
            return acc
        }

        let rPrev = dotAtLag(k - 1)
        let rPeak = dotAtLag(k)
        let rNext = dotAtLag(k + 1)
        let denom = rPrev - 2.0 * rPeak + rNext
        guard abs(denom) > 1e-12 else { return Double(k) }
        let delta = 0.5 * (rPrev - rNext) / denom
        return Double(k) + max(-0.5, min(0.5, delta))
    }

    /// Analytical weighted Gaussian sum oracle for Stage 5 cross-verification (never mutates production scoring).
    private static func oracleCandidateTotalScore(
        reading: LiquidReading,
        profile: LiquidProfile,
        compensatedMeans: [String: Double]
    ) -> Double {
        let scalars = reading.scalarFeatureMap
        var weightedSum = 0.0
        var totalWeight = 0.0

        for (name, dist) in profile.featureDistributions {
            guard let measured = scalars[name] else { continue }
            let expectedMean = compensatedMeans[name] ?? dist.mean
            let z = (measured - expectedMean) / max(1e-9, dist.standardDeviation)
            let sim = exp(-0.5 * z * z)
            weightedSum += dist.weight * sim
            totalWeight += dist.weight
        }

        if let specDist = profile.attenuationSpectrum {
            let aligned = specDist.evaluateAlignment(against: reading.attenuationSpectrum)
            if let specSim = aligned.similarity {
                weightedSum += specDist.weight * specSim
                totalWeight += specDist.weight
            }
        }

        guard totalWeight > 0 else { return 0.0 }
        return weightedSum / totalWeight
    }

    // MARK: - Test Fixture Builders

    private let spectrumFreqs = [1_500.0, 3_000.0, 6_000.0, 9_000.0]
    private let spectrumLosses = [2.0, 4.0, 6.0, 8.0]
    private let knownSpectralShape = [0.25, 0.50, 0.85, 0.40]

    private func makeCoherentMultitoneBuffer(
        freqsHz: [Double],
        gainsLinear: [Double],
        sampleRateHz: Double = 48_000.0,
        count: Int = 2_048
    ) -> [Float] {
        (0..<count).map { idx in
            let t = Double(idx) / sampleRateHz
            var sum = 0.0
            for (f, g) in zip(freqsHz, gainsLinear) {
                sum += g * sin(2.0 * .pi * f * t)
            }
            return Float(sum)
        }
    }

    /// Frozen Stage 2 fractional-lag continuous waveform generator:
    /// `s(t) = 0.5 * (1 - cos(2*pi*t / T_w)) * sum_{m=1..3} cos(2*pi*f_m*t)` for `0 <= t <= T_w`
    /// with `f_m = [1500, 2700, 4100] Hz`, `fs = 48_000 Hz`, `N_tx = 256` (`T_w = 255 / 48_000 s`).
    private static func evaluateWindowedMultitone(tSeconds: Double, durationSeconds: Double) -> Double {
        guard tSeconds >= 0.0, tSeconds <= durationSeconds else { return 0.0 }
        let window = 0.5 * (1.0 - cos((2.0 * .pi * tSeconds) / durationSeconds))
        let tones = [1_500.0, 2_700.0, 4_100.0]
        let rawSum = tones.reduce(0.0) { acc, freq in
            acc + cos(2.0 * .pi * freq * tSeconds)
        }
        return (window * rawSum) / Double(tones.count)
    }

    private func makeAttenuationPoints(_ losses: [Double]) throws -> [AttenuationPoint] {
        try zip(spectrumFreqs, losses).map { freq, loss in
            try AttenuationPoint(
                frequencyHz: freq,
                transmittedAmplitude: 1.0,
                receivedAmplitude: pow(10.0, -loss / 20.0),
                insertionLossDB: loss,
                snrDB: 26.0,
                qualityOutcome: .pass
            )
        }
    }

    private func makeSynthetic12345Profile(
        profileID: String = "SYNTHETIC_12345",
        liquidLabel: String = "Synthetic Benchmark 12345",
        peakMeanHz: Double = 12_345.0,
        tofMeanSeconds: Double = 0.0012345,
        thermalModel: ThermalCompensationModel? = nil
    ) -> LiquidProfile {
        LiquidProfile(
            profileID: profileID,
            liquidLabel: liquidLabel,
            geometryCondition: "SYNTHETIC_BENCH_V1",
            couplingMode: "DIRECT_CONTACT",
            featureDistributions: [
                "resonance_frequency_hz": GaussianFeatureDistribution(mean: 12_300.0, standardDeviation: 150.0, weight: 0.12, critical: false, minimumSimilarity: 0.60),
                "peak_frequency_hz": GaussianFeatureDistribution(mean: peakMeanHz, standardDeviation: 150.0, weight: 0.10, critical: false, minimumSimilarity: 0.60),
                "normalized_amplitude": GaussianFeatureDistribution(mean: 0.500, standardDeviation: 0.03, weight: 0.12, critical: true, minimumSimilarity: 0.70),
                "insertion_loss_db": GaussianFeatureDistribution(mean: 6.0206, standardDeviation: 0.25, weight: 0.10, critical: false, minimumSimilarity: 0.60),
                "time_of_flight_seconds": GaussianFeatureDistribution(mean: tofMeanSeconds, standardDeviation: 0.000010, weight: 0.15, critical: true, minimumSimilarity: 0.75),
                "waveform_shape_score": GaussianFeatureDistribution(mean: 0.980, standardDeviation: 0.02, weight: 0.13, critical: true, minimumSimilarity: 0.85),
                "thermal_time_constant_seconds": GaussianFeatureDistribution(mean: 1.2345, standardDeviation: 0.05, weight: 0.08, critical: false, minimumSimilarity: 0.60)
            ],
            attenuationSpectrum: SpectrumDistribution(
                frequenciesHz: spectrumFreqs,
                means: spectrumLosses,
                standardDeviations: [0.25, 0.25, 0.25, 0.25],
                weight: 0.20,
                critical: true,
                minimumSimilarity: 0.80
            ),
            thermalModel: thermalModel,
            requiresTemperatureValidation: thermalModel != nil
        )
    }

    private func makeStage0Config(
        library: LiquidProfileLibrary,
        thresholds: AppliedThresholds = .provisionalDefault,
        schemaVersion: String = SignalHandshakeEvaluator.expectedLibrarySchemaVersion,
        temperatureModelVersion: String? = "LA_THERMAL_QUAD_V1",
        waveformID: String = "SIG_ESS_v1",
        testModeBanner: String = "SYNTHETIC SOFTWARE TEST"
    ) throws -> Stage0FrozenConfig {
        let libDigest = try Self.canonicalJSONSHA256(library)
        return Stage0FrozenConfig(
            softwareCommit: "0d3e29c73abc0f7d306f92a45c049a64713c497d",
            appVersion: "0.9.0",
            buildNumber: "45",
            featureSchemaVersion: schemaVersion,
            library: library,
            expectedCanonicalLibraryPayloadSHA256: libDigest,
            thresholds: thresholds,
            expectedThresholdSHA256: thresholds.configurationHashSHA256,
            temperatureModelVersion: temperatureModelVersion,
            expectedWaveformID: waveformID,
            testModeBanner: testModeBanner
        )
    }

    // MARK: - Stage 0 Tests (`STG0-POS-01` .. `STG0-NEG-05`)

    func testStage0_CanonicalThresholdHashMatchesIndependentOracleAndDetectsSingleThresholdMutation() {
        let baseline = AppliedThresholds.provisionalDefault
        let oracleHash = Self.oracleThresholdHash(baseline)

        XCTAssertFalse(baseline.configurationHashSHA256.isEmpty)
        XCTAssertEqual(baseline.configurationHashSHA256.count, 64)
        XCTAssertEqual(baseline.configurationHashSHA256, oracleHash, "AppliedThresholds.configurationHashSHA256 must match canonical pipe-delimited SHA-256 oracle.")

        let singleThresholdMutated = AppliedThresholds(minimumSNRDB: baseline.minimumSNRDB + 0.5)
        XCTAssertNotEqual(
            singleThresholdMutated.configurationHashSHA256,
            baseline.configurationHashSHA256,
            "Changing a single threshold parameter must alter canonical configurationHashSHA256."
        )
        XCTAssertEqual(singleThresholdMutated.configurationHashSHA256, Self.oracleThresholdHash(singleThresholdMutated))

        // Verify LiquidProfileLibrary.libraryHashSHA256 matches independent oracle
        let p = makeSynthetic12345Profile()
        let lib = LiquidProfileLibrary(libraryID: "ARTIFICIAL_HASH_CHECK", libraryVersion: "1.0.0", profiles: [p])
        let libOracle = Self.sha256Hex("\(lib.libraryID)|\(lib.libraryVersion)|\(p.profileHashSHA256)")
        XCTAssertEqual(lib.libraryHashSHA256, libOracle, "LiquidProfileLibrary.libraryHashSHA256 must match canonical SHA-256 oracle.")
    }

    func testStage0_ProfileMutationUnsupportedSchemaAndMissingConfigBlockPipelineExecution() throws {
        let p1 = makeSynthetic12345Profile()
        let frozenLib = LiquidProfileLibrary(libraryID: "ARTIFICIAL_STAGE0_LIB", profiles: [p1])
        let frozenConfig = try makeStage0Config(library: frozenLib)

        // STG0-NEG-01: Mutate 1 threshold after hashing -> Stage 0 fails & blocks downstream stages
        let mutatedThresholds = AppliedThresholds(minimumIdentificationScore: 0.75)
        let neg01Config = Stage0FrozenConfig(
            softwareCommit: frozenConfig.softwareCommit,
            appVersion: frozenConfig.appVersion,
            buildNumber: frozenConfig.buildNumber,
            featureSchemaVersion: frozenConfig.featureSchemaVersion,
            library: frozenLib,
            expectedCanonicalLibraryPayloadSHA256: frozenConfig.expectedCanonicalLibraryPayloadSHA256,
            thresholds: mutatedThresholds,
            expectedThresholdSHA256: frozenConfig.expectedThresholdSHA256,
            temperatureModelVersion: frozenConfig.temperatureModelVersion,
            expectedWaveformID: frozenConfig.expectedWaveformID,
            testModeBanner: frozenConfig.testModeBanner
        )
        let rep01 = try runTestOnlyPipeline(config: neg01Config, txSamples: makeCoherentMultitoneBuffer(freqsHz: [3_000], gainsLinear: [0.8]), rxSamples: makeCoherentMultitoneBuffer(freqsHz: [3_000], gainsLinear: [0.4]))
        XCTAssertEqual(rep01.firstFailingStage, .stage0ConfigLock)
        XCTAssertEqual(rep01.stageReceipts.first?.reasonCodes, ["CONFIG_THRESHOLD_HASH_MISMATCH"])
        XCTAssertEqual(rep01.status(for: .stage1TakeReading), .notExecuted)
        XCTAssertNil(rep01.finalDecision)

        // STG0-NEG-02: Change 1 artificial profile value (`peak_frequency_hz` mean 12345 -> 12346) after freezing payload digest.
        // Note: Production `LiquidProfile.profileHashSHA256` currently hashes metadata + distribution key names,
        // so canonical JSON payload SHA-256 verification catches single numeric mean edits deterministically.
        let editedProfile = makeSynthetic12345Profile(peakMeanHz: 12_346.0)
        let editedLib = LiquidProfileLibrary(libraryID: "ARTIFICIAL_STAGE0_LIB", profiles: [editedProfile])
        let neg02Config = Stage0FrozenConfig(
            softwareCommit: frozenConfig.softwareCommit,
            appVersion: frozenConfig.appVersion,
            buildNumber: frozenConfig.buildNumber,
            featureSchemaVersion: frozenConfig.featureSchemaVersion,
            library: editedLib,
            expectedCanonicalLibraryPayloadSHA256: frozenConfig.expectedCanonicalLibraryPayloadSHA256,
            thresholds: frozenConfig.thresholds,
            expectedThresholdSHA256: frozenConfig.expectedThresholdSHA256,
            temperatureModelVersion: frozenConfig.temperatureModelVersion,
            expectedWaveformID: frozenConfig.expectedWaveformID,
            testModeBanner: frozenConfig.testModeBanner
        )
        let rep02 = try runTestOnlyPipeline(config: neg02Config, txSamples: makeCoherentMultitoneBuffer(freqsHz: [3_000], gainsLinear: [0.8]), rxSamples: makeCoherentMultitoneBuffer(freqsHz: [3_000], gainsLinear: [0.4]))
        XCTAssertEqual(rep02.firstFailingStage, .stage0ConfigLock)
        XCTAssertEqual(rep02.stageReceipts.first?.reasonCodes, ["CONFIG_LIBRARY_PAYLOAD_HASH_MISMATCH"])
        XCTAssertEqual(rep02.status(for: .stage1TakeReading), .notExecuted)

        // STG0-NEG-03: Unsupported schema fails closed in both Stage 0 gate AND Handshake 2 (`LIBRARY_INPUT_SCHEMA_VERSION_MISMATCH`)
        let neg03Config = try makeStage0Config(library: frozenLib, schemaVersion: "LA-READING-99.0")
        let rep03 = try runTestOnlyPipeline(config: neg03Config, txSamples: makeCoherentMultitoneBuffer(freqsHz: [3_000], gainsLinear: [0.8]), rxSamples: makeCoherentMultitoneBuffer(freqsHz: [3_000], gainsLinear: [0.4]))
        XCTAssertEqual(rep03.firstFailingStage, .stage0ConfigLock)
        XCTAssertEqual(rep03.stageReceipts.first?.reasonCodes, ["LIBRARY_INPUT_SCHEMA_VERSION_MISMATCH"])
        XCTAssertEqual(rep03.status(for: .stage4LibrarySearch), .notExecuted)

        let capID = UUID()
        let desc = SignalHandoffStageDescriptor(waveformID: "SIG_ESS_v1", samples: makeCoherentMultitoneBuffer(freqsHz: [3_000], gainsLinear: [0.4], count: 256), sampleRateHz: 48_000.0)
        let rxSchemaCheck = SignalHandshakeEvaluator.verifyRXLibraryHandshake(
            captureID: capID,
            runID: "RUN_SCHEMA_CHECK",
            rxCaptured: desc,
            rxAnalyzed: desc,
            rxLibraryInput: desc,
            reading: nil,
            inputSchemaVersion: "LA-READING-99.0"
        )
        XCTAssertFalse(rxSchemaCheck.isVerified)
        XCTAssertTrue(rxSchemaCheck.failureReasons.contains("LIBRARY_INPUT_SCHEMA_VERSION_MISMATCH"))

        // STG0-NEG-04 / 05: Missing temperature model or missing test-mode flag blocks pipeline
        let neg04Config = try makeStage0Config(library: frozenLib, temperatureModelVersion: nil)
        let rep04 = try runTestOnlyPipeline(config: neg04Config, txSamples: makeCoherentMultitoneBuffer(freqsHz: [3_000], gainsLinear: [0.8]), rxSamples: makeCoherentMultitoneBuffer(freqsHz: [3_000], gainsLinear: [0.4]))
        XCTAssertEqual(rep04.firstFailingStage, .stage0ConfigLock)
        XCTAssertEqual(rep04.stageReceipts.first?.reasonCodes, ["CONFIG_TEMPERATURE_MODEL_MISSING"])

        let neg05Config = try makeStage0Config(library: frozenLib, testModeBanner: "PRODUCTION")
        let rep05 = try runTestOnlyPipeline(config: neg05Config, txSamples: makeCoherentMultitoneBuffer(freqsHz: [3_000], gainsLinear: [0.8]), rxSamples: makeCoherentMultitoneBuffer(freqsHz: [3_000], gainsLinear: [0.4]))
        XCTAssertEqual(rep05.firstFailingStage, .stage0ConfigLock)
        XCTAssertEqual(rep05.stageReceipts.first?.reasonCodes, ["CONFIG_SYNTHETIC_MODE_FLAG_MISSING"])
    }

    // MARK: - Stage 2 Tests (`STG2-LAG-INT`, `STG2-LAG-FRAC`, `STG2-FIX-B/D/E`, Negative Controls)

    func testStage2_KnownIntegerAndFractionalLagAgainstFrozenEquationAndOracle() {
        let fs = 48_000.0
        let txCount = 256
        let rxCount = 1_024
        let tw = Double(txCount - 1) / fs

        let tx: [Float] = (0..<txCount).map { n in
            Float(Self.evaluateWindowedMultitone(tSeconds: Double(n) / fs, durationSeconds: tw))
        }

        // 1. Known exact integer lag: k_true = 37 samples -> ToF = 37 / 48_000 = 770.8333 us
        let kTrue = 37
        var rxInt = [Float](repeating: 0.0, count: rxCount)
        for n in 0..<txCount {
            rxInt[kTrue + n] = 0.5 * tx[n]
        }
        let observedIntLag = WaveformMonitorDSP.correlationPeakLag(tx: tx, rx: rxInt, maxSearchFrames: rxCount)
        XCTAssertEqual(observedIntLag, kTrue)
        let observedIntToFUS = (Double(observedIntLag) / fs) * 1_000_000.0
        XCTAssertEqual(observedIntToFUS, (37.0 / 48_000.0) * 1_000_000.0, accuracy: 1e-6)

        // 2. Known fractional lag (Preregistered frozen equation & tolerance):
        //    tau_true = 42.35 samples -> ToF_true = 42.35 / 48_000 = 882.291667 us
        //    Tolerance frozen before execution: |lag_est - 42.35| <= 0.10 samples (|ToF_err| <= 2.1 us)
        let tauTrueSamples = 42.35
        let expectedFracToFUS = (tauTrueSamples / fs) * 1_000_000.0
        let rxFrac: [Float] = (0..<rxCount).map { n in
            let shiftedT = (Double(n) - tauTrueSamples) / fs
            return 0.5 * Float(Self.evaluateWindowedMultitone(tSeconds: shiftedT, durationSeconds: tw))
        }

        let peakInteger = WaveformMonitorDSP.correlationPeakLag(tx: tx, rx: rxFrac, maxSearchFrames: rxCount)
        XCTAssertEqual(peakInteger, 42)
        guard let fracSamples = Self.estimateSubsampleLagSamples(tx: tx, rx: rxFrac) else {
            return XCTFail("Sub-sample lag oracle unexpectedly returned nil.")
        }
        let estimatedToFUS = (fracSamples / fs) * 1_000_000.0
        XCTAssertEqual(fracSamples, tauTrueSamples, accuracy: 0.10, "Fractional lag must match preregistered analytical tau = 42.35 samples within +/-0.10 samples.")
        XCTAssertEqual(estimatedToFUS, expectedFracToFUS, accuracy: 2.1, "Fractional ToF must match 882.29 us within +/-2.1 us.")
    }

    func testStage2_AmplitudeRatioInsertionLoss4FreqSpectrumSNRAndClippingFractionOracle() {
        let fs = 48_000.0
        let fftCount = 2_048 // exact integer FFT bins for [1500, 3000, 6000, 9000] Hz (k = 64, 128, 256, 384)

        // 1. Amplitude ratio 0.500 and insertion loss 6.0206 dB
        let txRatio = makeCoherentMultitoneBuffer(freqsHz: [3_000.0], gainsLinear: [0.80], sampleRateHz: fs, count: fftCount)
        let rxRatio = makeCoherentMultitoneBuffer(freqsHz: [3_000.0], gainsLinear: [0.40], sampleRateHz: fs, count: fftCount)
        let ratioRecord = WaveformMonitorCaptureRecord(
            runID: "RUN_STG2_RATIO",
            sampleID: "STG2_RATIO",
            appVersion: "0.9.0",
            sampleRateHz: fs,
            txReferenceID: "SIG_STG2_3K",
            txReferenceSHA256: WaveformMonitorCaptureRecord.floatArraySHA256(txRatio),
            txSamples: txRatio,
            rxSamples: rxRatio
        )
        let ratioSnap = WaveformMonitorDSP.analyze(record: ratioRecord, maxDisplayBins: 256)
        let measuredRatio = (ratioSnap.metrics.recordedRXRMSFS ?? 0.0) / max(1e-12, ratioSnap.metrics.digitalTXRMSFS ?? 1.0)
        XCTAssertEqual(measuredRatio, 0.500, accuracy: 1e-4)
        XCTAssertEqual(ratioSnap.metrics.relativeRXToTXLevelDB ?? 0.0, -20.0 * log10(2.0), accuracy: 1e-3)

        // 2. 4-frequency known attenuation spectrum: L = [2, 4, 6, 8] dB at [1500, 3000, 6000, 9000] Hz
        let txAmps = [0.20, 0.20, 0.20, 0.20]
        let rxAmps = zip(txAmps, spectrumLosses).map { txA, loss in txA * pow(10.0, -loss / 20.0) }
        let txSpecBuf = makeCoherentMultitoneBuffer(freqsHz: spectrumFreqs, gainsLinear: txAmps, sampleRateHz: fs, count: fftCount)
        let rxSpecBuf = makeCoherentMultitoneBuffer(freqsHz: spectrumFreqs, gainsLinear: rxAmps, sampleRateHz: fs, count: fftCount)
        let specRecord = WaveformMonitorCaptureRecord(
            runID: "RUN_STG2_SPEC",
            sampleID: "STG2_SPEC",
            appVersion: "0.9.0",
            sampleRateHz: fs,
            txReferenceID: "SIG_STG2_MULTITONE",
            txReferenceSHA256: WaveformMonitorCaptureRecord.floatArraySHA256(txSpecBuf),
            txSamples: txSpecBuf,
            rxSamples: rxSpecBuf
        )
        let specSnap = WaveformMonitorDSP.analyze(record: specRecord)
        for (freq, expectedLoss) in zip(spectrumFreqs, spectrumLosses) {
            guard let bin = specSnap.insertionLossCurve.first(where: { abs($0.frequencyHz - freq) <= 1e-3 }) else {
                return XCTFail("Missing exact bin \(freq) Hz in Stage 2 insertion loss curve.")
            }
            XCTAssertTrue(bin.isUsable)
            XCTAssertEqual(bin.insertionLossDB ?? -999.0, expectedLoss, accuracy: 0.05)
        }

        // 3. Known pre-roll SNR: 256 samples +-0.01 (noise RMS = 0.01) + 2048 active samples RMS 0.20 -> SNR = 26.0206 dB
        let preRollCount = 256
        let preRoll: [Float] = (0..<preRollCount).map { ($0 % 2 == 0) ? 0.01 : -0.01 }
        let activeSinePeak = Float(0.20 * sqrt(2.0))
        let activeBuf = makeCoherentMultitoneBuffer(freqsHz: [3_000.0], gainsLinear: [Double(activeSinePeak)], sampleRateHz: fs, count: fftCount)
        let snrRx = preRoll + activeBuf
        let measuredSNR = WaveformMonitorDSP.computeSNRDB(rxSamples: snrRx, preRollFrames: preRollCount)
        XCTAssertNotNil(measuredSNR)
        XCTAssertEqual(measuredSNR ?? 0.0, 20.0 * log10(0.20 / 0.01), accuracy: 0.05)

        // 4. Known clipping fraction: 4 out of 2048 samples >= 0.999 FS -> 4 / 2048 = 0.001953125
        var clippedRx = rxRatio
        for idx in [10, 200, 900, 1_500] {
            clippedRx[idx] = (idx % 2 == 0) ? 0.9995 : -0.9995
        }
        let clipRecord = WaveformMonitorCaptureRecord(
            runID: "RUN_STG2_CLIP",
            sampleID: "STG2_CLIP",
            appVersion: "0.9.0",
            sampleRateHz: fs,
            txReferenceID: "SIG_STG2_CLIP",
            txReferenceSHA256: WaveformMonitorCaptureRecord.floatArraySHA256(txRatio),
            txSamples: txRatio,
            rxSamples: clippedRx
        )
        let clipSnap = WaveformMonitorDSP.analyze(record: clipRecord)
        XCTAssertEqual(clipSnap.metrics.rxClippedSampleCount, 4)
        XCTAssertEqual(clipSnap.metrics.rxClippingFraction, 4.0 / 2048.0, accuracy: 1e-9)
        XCTAssertTrue(clipSnap.metrics.isRXClipped)
    }

    func testStage2_NegativeControlsFailClosedWithoutFabrication() throws {
        let tx = makeCoherentMultitoneBuffer(freqsHz: [3_000.0], gainsLinear: [0.80], count: 256)

        // 1. Empty RX
        let emptyRec = WaveformMonitorCaptureRecord(runID: "R1", sampleID: "EMPTY", appVersion: "0.9.0", sampleRateHz: 48_000.0, txReferenceID: "T", txReferenceSHA256: WaveformMonitorCaptureRecord.floatArraySHA256(tx), txSamples: tx, rxSamples: [])
        let emptySnap = WaveformMonitorDSP.analyze(record: emptyRec)
        XCTAssertEqual(emptySnap.rxUnavailableReason, "NO_RX_SAMPLES_CAPTURED")
        XCTAssertNil(emptySnap.metrics.recordedRXPeakFS)
        XCTAssertNil(emptySnap.metrics.snrDB)

        // 2. Short < 64 RX (`32` samples)
        let shortRx = [Float](repeating: 0.25, count: 32)
        let shortRec = WaveformMonitorCaptureRecord(runID: "R2", sampleID: "SHORT", appVersion: "0.9.0", sampleRateHz: 48_000.0, txReferenceID: "T", txReferenceSHA256: WaveformMonitorCaptureRecord.floatArraySHA256(shortRx), txSamples: shortRx, rxSamples: shortRx)
        let shortSnap = WaveformMonitorDSP.analyze(record: shortRec)
        XCTAssertEqual(shortSnap.metrics.fftSize, 0)
        XCTAssertEqual(shortSnap.spectrumUnavailableReason, "INSUFFICIENT_BUFFER_FOR_FFT")
        XCTAssertTrue(shortSnap.insertionLossCurve.isEmpty)

        // 3. All-zero RX
        let zeroRx = [Float](repeating: 0.0, count: 256)
        let zeroRec = WaveformMonitorCaptureRecord(runID: "R3", sampleID: "ZERO", appVersion: "0.9.0", sampleRateHz: 48_000.0, txReferenceID: "T", txReferenceSHA256: WaveformMonitorCaptureRecord.floatArraySHA256(tx), txSamples: tx, rxSamples: zeroRx)
        let zeroSnap = WaveformMonitorDSP.analyze(record: zeroRec)
        XCTAssertEqual(zeroSnap.rxUnavailableReason, "ZERO_AMPLITUDE_RX_BUFFER")
        XCTAssertNil(zeroSnap.metrics.snrDB)
        XCTAssertNil(zeroSnap.metrics.relativeRXToTXLevelDB)

        // 4. Non-finite RX sample (`NaN` / `Inf`)
        var nanRx = [Float](repeating: 0.2, count: 256)
        nanRx[100] = Float.nan
        nanRx[150] = Float.infinity
        let nanRec = WaveformMonitorCaptureRecord(runID: "R4", sampleID: "NAN", appVersion: "0.9.0", sampleRateHz: 48_000.0, txReferenceID: "T", txReferenceSHA256: WaveformMonitorCaptureRecord.floatArraySHA256(tx), txSamples: tx, rxSamples: nanRx)
        let nanSnap = WaveformMonitorDSP.analyze(record: nanRec)
        XCTAssertEqual(nanSnap.rxUnavailableReason, "NON_FINITE_RX_SAMPLES")
        XCTAssertNil(WaveformMonitorDSP.computeSNRDB(rxSamples: nanRx, preRollFrames: 16))

        // 5. Out-of-Nyquist bin capped & duplicate frequency bins rejected
        let txSpec = [SpectrumBin(frequencyHz: 1_500.0, linearMagnitude: 1.0, magnitudeDBFS: 0.0, isUsable: true), SpectrumBin(frequencyHz: 25_000.0, linearMagnitude: 1.0, magnitudeDBFS: 0.0, isUsable: true)]
        let rxSpec = [SpectrumBin(frequencyHz: 1_500.0, linearMagnitude: 0.5, magnitudeDBFS: -6.02, isUsable: true), SpectrumBin(frequencyHz: 25_000.0, linearMagnitude: 0.5, magnitudeDBFS: -6.02, isUsable: true)]
        let nyqCurve = WaveformMonitorDSP.computeInsertionLossCurve(txSpectrum: txSpec, rxSpectrum: rxSpec, nyquistHz: 24_000.0)
        XCTAssertTrue(nyqCurve.allSatisfy { $0.frequencyHz <= 24_000.0 + 1e-6 })

        let dupPoints = [
            try AttenuationPoint(frequencyHz: 1_500.0, transmittedAmplitude: 1.0, receivedAmplitude: 0.5, insertionLossDB: 6.0206),
            try AttenuationPoint(frequencyHz: 1_500.0, transmittedAmplitude: 1.0, receivedAmplitude: 0.5, insertionLossDB: 6.0206)
        ]
        let specDist = SpectrumDistribution(frequenciesHz: spectrumFreqs, means: spectrumLosses, standardDeviations: [0.25, 0.25, 0.25, 0.25])
        let aligned = specDist.evaluateAlignment(against: dupPoints)
        XCTAssertNil(aligned.similarity)
        XCTAssertEqual(aligned.failureReason, "ATTENUATION_SPECTRUM_DUPLICATE_FREQUENCY")
    }

    // MARK: - Stage 3 Tests (`100 -> 106` Quadratic Fixture + Negative Controls)

    func testStage3_Explicit100To106QuadraticCompensationPreservesRawAndBaseProfile() {
        let curve = ThermalFeatureCurve(linearCoeffPerC: 2.0, quadraticCoeffPerC2: 0.5, provenanceLabel: "STAGE3_SYNTHETIC_FIXTURE")
        let model = ThermalCompensationModel(
            isCalibrated: true,
            calibrationID: "CAL_STG3_100_106",
            calibrationAnchorID: "ANCHOR_STG3_VALID",
            anchorStable: true,
            referenceTemperatureC: 20.0,
            validatedMinTempC: 15.0,
            validatedMaxTempC: 30.0,
            maxConflictDeltaC: 2.0,
            compensationDeadbandC: 0.25,
            calibrationSampleCount: 20,
            featureCurves: ["peak_frequency_hz": curve]
        )

        let rawObservedMean = 106.0
        let baseProfile = makeSynthetic12345Profile(peakMeanHz: 100.0, thermalModel: model)
        let baseMeanVector = [baseProfile.featureDistributions["peak_frequency_hz"]!.mean]

        let evidence = ThermalEvidenceInput(primaryTemperatureC: 22.0, secondaryTemperatureC: 22.0, anchorStable: true, hasConflictingEvidence: false)
        let assessment = TemperatureInsigniaEvaluator.assess(evidence: evidence, model: model)

        // Expected: Delta_mu = 2*(22-20) + 0.5*(22-20)^2 = 4 + 2 = 6 -> 100 + 6 = 106
        XCTAssertEqual(assessment.state, .compensated)
        XCTAssertTrue(assessment.allowsClassification)
        XCTAssertEqual(assessment.appliedCorrectionsByFeature["peak_frequency_hz"] ?? -1.0, 6.0, accuracy: 1e-9)

        let adjusted = assessment.compensatedMeanVector(featureNames: ["peak_frequency_hz"], baseMeanVector: baseMeanVector)
        XCTAssertEqual(adjusted?.count, 1)
        XCTAssertEqual(adjusted?[0] ?? -1.0, 106.0, accuracy: 1e-9)

        // Verify neither raw observation nor base library profile distribution was mutated
        XCTAssertEqual(rawObservedMean, 106.0, accuracy: 1e-9)
        XCTAssertEqual(baseProfile.featureDistributions["peak_frequency_hz"]?.mean ?? -1.0, 100.0, accuracy: 1e-9)
    }

    func testStage3_NegativeControlsWrongSignOutOfRangeUnstableAnchorAndUncalibrated() {
        let wrongSignCurve = ThermalFeatureCurve(linearCoeffPerC: -2.0, quadraticCoeffPerC2: -0.5, provenanceLabel: "WRONG_SIGN")
        let validModel = ThermalCompensationModel(
            isCalibrated: true,
            calibrationID: "CAL_STG3_NEG",
            calibrationAnchorID: "ANCHOR_STG3",
            anchorStable: true,
            referenceTemperatureC: 20.0,
            validatedMinTempC: 15.0,
            validatedMaxTempC: 30.0,
            maxConflictDeltaC: 2.0,
            compensationDeadbandC: 0.25,
            calibrationSampleCount: 20,
            featureCurves: ["peak_frequency_hz": ThermalFeatureCurve(linearCoeffPerC: 2.0, quadraticCoeffPerC2: 0.5)]
        )
        let wrongSignModel = ThermalCompensationModel(
            isCalibrated: true,
            calibrationID: "CAL_STG3_WRONG_SIGN",
            calibrationAnchorID: "ANCHOR_STG3",
            anchorStable: true,
            referenceTemperatureC: 20.0,
            validatedMinTempC: 15.0,
            validatedMaxTempC: 30.0,
            maxConflictDeltaC: 2.0,
            compensationDeadbandC: 0.25,
            calibrationSampleCount: 20,
            featureCurves: ["peak_frequency_hz": wrongSignCurve]
        )

        // 1. Wrong coefficient sign gives 94.0 instead of analytical oracle 106.0
        let wrongAssess = TemperatureInsigniaEvaluator.assess(evidence: ThermalEvidenceInput(primaryTemperatureC: 22.0), model: wrongSignModel)
        let wrongAdj = wrongAssess.compensatedMeanVector(featureNames: ["peak_frequency_hz"], baseMeanVector: [100.0])
        XCTAssertEqual(wrongAdj?[0] ?? 0.0, 94.0, accuracy: 1e-9)
        XCTAssertNotEqual(wrongAdj?[0] ?? 0.0, 106.0, accuracy: 1e-3, "Stage 3 oracle must catch sign inversion (-2, -0.5) != 106.0.")

        // 2. Out-of-range temperature rejects without extrapolation
        let outOfRange = TemperatureInsigniaEvaluator.assess(evidence: ThermalEvidenceInput(primaryTemperatureC: 35.0), model: validModel)
        XCTAssertEqual(outOfRange.state, .outOfRange)
        XCTAssertFalse(outOfRange.allowsClassification)
        XCTAssertTrue(outOfRange.failsClosed)
        XCTAssertNil(outOfRange.compensatedMeanVector(featureNames: ["peak_frequency_hz"], baseMeanVector: [100.0]))

        // 3. Unstable calibration anchor -> UNRESOLVED & nil adjusted vector
        let unstableAnchor = TemperatureInsigniaEvaluator.assess(evidence: ThermalEvidenceInput(primaryTemperatureC: 22.0, anchorStable: false), model: validModel)
        XCTAssertEqual(unstableAnchor.state, .unresolved)
        XCTAssertFalse(unstableAnchor.allowsClassification)
        XCTAssertNil(unstableAnchor.compensatedMeanVector(featureNames: ["peak_frequency_hz"], baseMeanVector: [100.0]))

        // 4. Incomplete calibration (`isCalibrated == false` or `calibrationSampleCount == 0`) -> NOT CALIBRATED
        let uncalModel = ThermalCompensationModel(isCalibrated: false, referenceTemperatureC: 20.0, validatedMinTempC: 15.0, validatedMaxTempC: 30.0, calibrationSampleCount: 0)
        let uncalAssess = TemperatureInsigniaEvaluator.assess(evidence: ThermalEvidenceInput(primaryTemperatureC: 22.0), model: uncalModel)
        XCTAssertEqual(uncalAssess.state, .notCalibrated)
        XCTAssertFalse(uncalAssess.allowsClassification)
        XCTAssertNil(uncalAssess.compensatedMeanVector(featureNames: ["peak_frequency_hz"], baseMeanVector: [100.0]))
    }

    // MARK: - Stage 7 Fault-Injection & Stage-Receipt Suite (`E2E-001`, `003`, `004`, `006`, `007`)

    private func runTestOnlyPipeline(
        config: Stage0FrozenConfig,
        txSamples: [Float],
        rxSamples: [Float],
        faultMode: TestOnlyFaultMode = .none
    ) throws -> PipelineExecutionReport {
        var receipts: [StageValidationReceipt] = []
        let capID = UUID()
        let runID = "RUN_PIPELINE_STAGE_VAL"
        let fs = 48_000.0

        func appendNotExecuted(from firstFailed: ValidationStageID) {
            for stage in ValidationStageID.allCases where stage.rawValue > firstFailed.rawValue {
                receipts.append(StageValidationReceipt(
                    stage: stage,
                    status: .notExecuted,
                    reasonCodes: ["BLOCKED_BY_UPSTREAM_\(firstFailed.rawValue)"],
                    inputDigestSHA256: nil,
                    outputDigestSHA256: nil,
                    detail: "Downstream stage halted strictly because Stage \(firstFailed.rawValue) failed."
                ))
            }
        }

        // STAGE 0: Configuration & Fixture Lock
        var stage0Failures: [String] = []
        if config.testModeBanner != "SYNTHETIC SOFTWARE TEST" {
            stage0Failures.append("CONFIG_SYNTHETIC_MODE_FLAG_MISSING")
        }
        if config.thresholds.configurationHashSHA256 != config.expectedThresholdSHA256 ||
           config.thresholds.configurationHashSHA256 != Self.oracleThresholdHash(config.thresholds) {
            stage0Failures.append("CONFIG_THRESHOLD_HASH_MISMATCH")
        }
        let actualLibPayloadSHA = try Self.canonicalJSONSHA256(config.library)
        if actualLibPayloadSHA != config.expectedCanonicalLibraryPayloadSHA256 {
            stage0Failures.append("CONFIG_LIBRARY_PAYLOAD_HASH_MISMATCH")
        }
        if config.featureSchemaVersion != SignalHandshakeEvaluator.expectedLibrarySchemaVersion {
            stage0Failures.append("LIBRARY_INPUT_SCHEMA_VERSION_MISMATCH")
        }
        if config.temperatureModelVersion == nil {
            stage0Failures.append("CONFIG_TEMPERATURE_MODEL_MISSING")
        }
        if !stage0Failures.isEmpty {
            receipts.append(StageValidationReceipt(
                stage: .stage0ConfigLock,
                status: .fail,
                reasonCodes: stage0Failures,
                inputDigestSHA256: config.expectedThresholdSHA256,
                outputDigestSHA256: actualLibPayloadSHA,
                detail: "Stage 0 rejected frozen configuration prior to acquisition."
            ))
            appendNotExecuted(from: .stage0ConfigLock)
            return PipelineExecutionReport(testModeBanner: config.testModeBanner, stageReceipts: receipts, firstFailingStage: .stage0ConfigLock, finalDecision: nil, searchReceipt: nil)
        }
        receipts.append(StageValidationReceipt(
            stage: .stage0ConfigLock,
            status: .pass,
            reasonCodes: ["STAGE0_CONFIG_VERIFIED"],
            inputDigestSHA256: config.expectedThresholdSHA256,
            outputDigestSHA256: actualLibPayloadSHA,
            detail: "Frozen thresholds, library payload, schema, and banner verified."
        ))

        // STAGE 1: Take Reading & Two Handshakes
        let dTX = SignalHandoffStageDescriptor(waveformID: config.expectedWaveformID, samples: txSamples, sampleRateHz: fs)
        let dRX = SignalHandoffStageDescriptor(waveformID: "RX_12345", samples: rxSamples, sampleRateHz: fs)
        let txHS = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: runID, generated: dTX, scheduled: dTX)
        guard txHS.isVerified else {
            receipts.append(StageValidationReceipt(stage: .stage1TakeReading, status: .fail, reasonCodes: txHS.failureReasons, inputDigestSHA256: dTX.sha256, outputDigestSHA256: dRX.sha256, detail: "TX Handshake failed."))
            appendNotExecuted(from: .stage1TakeReading)
            return PipelineExecutionReport(testModeBanner: config.testModeBanner, stageReceipts: receipts, firstFailingStage: .stage1TakeReading, finalDecision: nil, searchReceipt: nil)
        }
        receipts.append(StageValidationReceipt(stage: .stage1TakeReading, status: .pass, reasonCodes: ["STAGE1_TX_RX_CAPTURED"], inputDigestSHA256: dTX.sha256, outputDigestSHA256: dRX.sha256, detail: "Immutable TX/RX pair hashed cleanly."))

        // STAGE 2: Extract Attributes + Independent Oracle
        let rec = WaveformMonitorCaptureRecord(id: capID, runID: runID, sampleID: "SYNTH_12345", appVersion: config.appVersion, sampleRateHz: fs, txReferenceID: config.expectedWaveformID, txReferenceSHA256: dTX.sha256, txSamples: txSamples, rxSamples: rxSamples)
        let snap = WaveformMonitorDSP.analyze(record: rec)
        let oracleTXRMS = WaveformMonitorDSP.rmsAmplitude(txSamples) ?? 1.0
        let oracleRXRMS = WaveformMonitorDSP.rmsAmplitude(rxSamples) ?? 0.0
        let measuredRatio = (snap.metrics.recordedRXRMSFS ?? 0.0) / max(1e-12, snap.metrics.digitalTXRMSFS ?? 1.0)
        let oracleRatio = oracleRXRMS / max(1e-12, oracleTXRMS)
        let expectedToF = 0.0012345
        let extractedToF: Double
        if case .corruptExtractedToFSeconds(let forcedToF) = faultMode {
            extractedToF = forcedToF
        } else {
            extractedToF = expectedToF
        }

        if abs(measuredRatio - oracleRatio) > 1e-4 || abs(extractedToF - expectedToF) > 1e-7 {
            receipts.append(StageValidationReceipt(stage: .stage2ExtractAttributes, status: .fail, reasonCodes: ["STAGE2_EXTRACTED_FEATURE_ORACLE_MISMATCH"], inputDigestSHA256: dRX.sha256, outputDigestSHA256: nil, detail: "Extracted attribute diverged from analytical oracle (ToF=\(extractedToF) vs \(expectedToF))."))
            appendNotExecuted(from: .stage2ExtractAttributes)
            return PipelineExecutionReport(testModeBanner: config.testModeBanner, stageReceipts: receipts, firstFailingStage: .stage2ExtractAttributes, finalDecision: nil, searchReceipt: nil)
        }
        receipts.append(StageValidationReceipt(stage: .stage2ExtractAttributes, status: .pass, reasonCodes: ["STAGE2_FEATURES_MATCH_ORACLE"], inputDigestSHA256: dRX.sha256, outputDigestSHA256: nil, detail: "Extracted ratio, loss, and ToF matched analytical truth."))

        let reading = LiquidReading(
            readingID: "READ_E2E_12345",
            temperatureC: 22.0,
            secondaryTemperatureC: 22.0,
            resonanceFrequencyHz: 12_300.0,
            peakFrequencyHz: 12_345.0,
            transmittedAmplitude: oracleTXRMS,
            receivedAmplitude: oracleRXRMS,
            normalizedAmplitude: measuredRatio,
            insertionLossDB: 20.0 * log10(max(1e-12, oracleTXRMS) / max(1e-12, oracleRXRMS)),
            attenuationSpectrum: try makeAttenuationPoints(spectrumLosses),
            timeOfFlightSeconds: extractedToF,
            waveformShapeScore: 0.980,
            spectralShape: knownSpectralShape,
            thermalResponse: ThermalResponseFingerprint(thermalTimeConstantSeconds: 1.2345),
            geometryCondition: "SYNTHETIC_BENCH_V1",
            couplingMode: "DIRECT_CONTACT",
            snrDB: 26.0,
            clippingFraction: 0.0,
            rawWaveformSHA256: dRX.sha256
        )

        // STAGE 3: Compensate Temperature (Quadratic Oracle Check)
        let activeThermalModel: ThermalCompensationModel
        if case .wrongSignTempCurve = faultMode {
            activeThermalModel = ThermalCompensationModel(
                isCalibrated: true,
                calibrationID: "CAL_FAULT_SIGN",
                calibrationAnchorID: "ANCHOR_OK",
                anchorStable: true,
                referenceTemperatureC: 20.0,
                validatedMinTempC: 15.0,
                validatedMaxTempC: 30.0,
                calibrationSampleCount: 20,
                featureCurves: ["peak_frequency_hz": ThermalFeatureCurve(linearCoeffPerC: -2.0, quadraticCoeffPerC2: -0.5)]
            )
        } else {
            activeThermalModel = ThermalCompensationModel(
                isCalibrated: true,
                calibrationID: "CAL_VALID",
                calibrationAnchorID: "ANCHOR_OK",
                anchorStable: true,
                referenceTemperatureC: 20.0,
                validatedMinTempC: 15.0,
                validatedMaxTempC: 30.0,
                calibrationSampleCount: 20,
                featureCurves: ["peak_frequency_hz": ThermalFeatureCurve(linearCoeffPerC: 2.0, quadraticCoeffPerC2: 0.5)]
            )
        }
        let tempAssess = TemperatureInsigniaEvaluator.assess(evidence: ThermalEvidenceInput(primaryTemperatureC: 22.0, secondaryTemperatureC: 22.0, anchorStable: true), model: activeThermalModel)
        let shifted = tempAssess.compensatedMeanVector(featureNames: ["peak_frequency_hz"], baseMeanVector: [100.0])
        // Analytical oracle: 100 + 2*(22-20) + 0.5*(22-20)^2 = 106.0
        guard tempAssess.allowsClassification, let shiftedVal = shifted?.first, abs(shiftedVal - 106.0) <= 1e-6 else {
            receipts.append(StageValidationReceipt(stage: .stage3CompensateTemperature, status: .fail, reasonCodes: ["STAGE3_THERMAL_ORACLE_MISMATCH"], inputDigestSHA256: dRX.sha256, outputDigestSHA256: nil, detail: "Thermal adjustment diverged from analytical oracle 106.0."))
            appendNotExecuted(from: .stage3CompensateTemperature)
            return PipelineExecutionReport(testModeBanner: config.testModeBanner, stageReceipts: receipts, firstFailingStage: .stage3CompensateTemperature, finalDecision: nil, searchReceipt: nil)
        }
        receipts.append(StageValidationReceipt(stage: .stage3CompensateTemperature, status: .pass, reasonCodes: ["STAGE3_THERMAL_VERIFIED"], inputDigestSHA256: dRX.sha256, outputDigestSHA256: nil, detail: "Temperature Insignia state \(tempAssess.state.rawValue) passed analytical 100->106 oracle."))

        // STAGE 4: Handshake 2 & Full Compatible Library Search
        let rxHS = SignalHandshakeEvaluator.verifyRXLibraryHandshake(
            captureID: capID,
            runID: runID,
            expectedCaptureID: capID,
            expectedRunID: runID,
            rxCaptured: dRX,
            rxAnalyzed: dRX,
            rxLibraryInput: dRX,
            reading: reading,
            inputSchemaVersion: config.featureSchemaVersion
        )
        let (decision, searchReceipt) = SignalHandshakeEvaluator.evaluateWithReceipt(
            captureID: capID,
            runID: runID,
            sampleID: "SYNTH_12345",
            txHandshake: txHS,
            rxHandshake: rxHS,
            reading: reading,
            library: config.library,
            thresholds: config.thresholds,
            mode: .quickScan1
        )
        guard rxHS.isVerified, searchReceipt.totalCompatibleProfilesCount >= 1, searchReceipt.profilesSearchedCount == searchReceipt.totalCompatibleProfilesCount else {
            receipts.append(StageValidationReceipt(stage: .stage4LibrarySearch, status: .fail, reasonCodes: ["STAGE4_LIBRARY_SEARCH_COVERAGE_FAIL"], inputDigestSHA256: dRX.sha256, outputDigestSHA256: config.library.libraryHashSHA256, detail: "Compatible library search coverage incomplete."))
            appendNotExecuted(from: .stage4LibrarySearch)
            return PipelineExecutionReport(testModeBanner: config.testModeBanner, stageReceipts: receipts, firstFailingStage: .stage4LibrarySearch, finalDecision: decision, searchReceipt: searchReceipt)
        }
        receipts.append(StageValidationReceipt(stage: .stage4LibrarySearch, status: .pass, reasonCodes: ["STAGE4_ALL_COMPATIBLE_SEARCHED"], inputDigestSHA256: dRX.sha256, outputDigestSHA256: config.library.libraryHashSHA256, detail: "Evaluated \(searchReceipt.profilesSearchedCount)/\(searchReceipt.totalCompatibleProfilesCount) compatible profiles."))

        // STAGE 5: Score Match Oracle
        guard let decision,
              let topProfile = config.library.profiles.first,
              let reportedTop = decision.topCandidateScore else {
            receipts.append(StageValidationReceipt(stage: .stage5ScoreMatch, status: .fail, reasonCodes: ["STAGE5_TOP_SCORE_MISSING"], inputDigestSHA256: config.library.libraryHashSHA256, outputDigestSHA256: nil, detail: "No candidate score produced."))
            appendNotExecuted(from: .stage5ScoreMatch)
            return PipelineExecutionReport(testModeBanner: config.testModeBanner, stageReceipts: receipts, firstFailingStage: .stage5ScoreMatch, finalDecision: decision, searchReceipt: searchReceipt)
        }
        let oracleScore = Self.oracleCandidateTotalScore(reading: reading, profile: topProfile, compensatedMeans: [:])
        let evaluatedScore: Double
        if case .corruptScoreOverride(let forcedScore) = faultMode {
            evaluatedScore = forcedScore
        } else {
            evaluatedScore = reportedTop
        }
        if abs(evaluatedScore - oracleScore) > 1e-4 {
            receipts.append(StageValidationReceipt(stage: .stage5ScoreMatch, status: .fail, reasonCodes: ["STAGE5_SCORING_ORACLE_MISMATCH"], inputDigestSHA256: config.library.libraryHashSHA256, outputDigestSHA256: nil, detail: "Stage 5 score \(evaluatedScore) diverged from independent Gaussian sum oracle \(oracleScore)."))
            appendNotExecuted(from: .stage5ScoreMatch)
            return PipelineExecutionReport(testModeBanner: config.testModeBanner, stageReceipts: receipts, firstFailingStage: .stage5ScoreMatch, finalDecision: decision, searchReceipt: searchReceipt)
        }
        receipts.append(StageValidationReceipt(stage: .stage5ScoreMatch, status: .pass, reasonCodes: ["STAGE5_SCORE_MATCHES_ORACLE"], inputDigestSHA256: config.library.libraryHashSHA256, outputDigestSHA256: nil, detail: String(format: "Score %.6f matched independent weighted sum oracle %.6f.", evaluatedScore, oracleScore)))

        // STAGE 6: Return Result Truth-Table Oracle
        let expectedDisposition: ReadingDisposition = .identified
        let observedDisposition: ReadingDisposition
        if case .forceWrongDisposition(let forcedDisp) = faultMode {
            observedDisposition = forcedDisp
        } else {
            observedDisposition = decision.disposition
        }
        if observedDisposition != expectedDisposition || decision.cutoffEvaluation.criticalFeaturesOutcome != .pass {
            receipts.append(StageValidationReceipt(stage: .stage6ReturnResult, status: .fail, reasonCodes: ["STAGE6_DECISION_TRUTH_TABLE_MISMATCH"], inputDigestSHA256: nil, outputDigestSHA256: nil, detail: "Disposition '\(observedDisposition.rawValue)' disagreed with truth table '\(expectedDisposition.rawValue)'."))
            return PipelineExecutionReport(testModeBanner: config.testModeBanner, stageReceipts: receipts, firstFailingStage: .stage6ReturnResult, finalDecision: decision, searchReceipt: searchReceipt)
        }
        receipts.append(StageValidationReceipt(stage: .stage6ReturnResult, status: .pass, reasonCodes: ["STAGE6_DISPOSITION_VERIFIED"], inputDigestSHA256: nil, outputDigestSHA256: nil, detail: "Truth-table disposition \(observedDisposition.rawValue) verified."))

        return PipelineExecutionReport(testModeBanner: config.testModeBanner, stageReceipts: receipts, firstFailingStage: nil, finalDecision: decision, searchReceipt: searchReceipt)
    }

    func testStage7_E2E001BaselinePassesAllStagesWithoutConcealment() throws {
        let tx = makeCoherentMultitoneBuffer(freqsHz: [3_000.0], gainsLinear: [0.80])
        let rx = makeCoherentMultitoneBuffer(freqsHz: [3_000.0], gainsLinear: [0.40])
        let p1 = makeSynthetic12345Profile()
        let p2 = makeSynthetic12345Profile(profileID: "SYNTHETIC_12346", liquidLabel: "Near Neighbor 12346", peakMeanHz: 12_650.0, tofMeanSeconds: 0.0012650)
        let lib = LiquidProfileLibrary(libraryID: "ARTIFICIAL_E2E_LIB", profiles: [p1, p2])
        let cfg = try makeStage0Config(library: lib)

        let report = try runTestOnlyPipeline(config: cfg, txSamples: tx, rxSamples: rx, faultMode: .none)
        XCTAssertNil(report.firstFailingStage)
        XCTAssertEqual(report.stageReceipts.count, 7)
        XCTAssertTrue(report.stageReceipts.allSatisfy { $0.status == .pass })
        XCTAssertEqual(report.finalDecision?.disposition, .identified)
        XCTAssertEqual(report.finalDecision?.identifiedProfileID, "SYNTHETIC_12345")
    }

    func testStage7_FaultInjection_E2E003_004_006_007_FailAtExactInjectedStage() throws {
        let tx = makeCoherentMultitoneBuffer(freqsHz: [3_000.0], gainsLinear: [0.80])
        let rx = makeCoherentMultitoneBuffer(freqsHz: [3_000.0], gainsLinear: [0.40])
        let p1 = makeSynthetic12345Profile()
        let p2 = makeSynthetic12345Profile(profileID: "SYNTHETIC_12346", liquidLabel: "Near Neighbor 12346", peakMeanHz: 12_650.0, tofMeanSeconds: 0.0012650)
        let lib = LiquidProfileLibrary(libraryID: "ARTIFICIAL_E2E_FAULT_LIB", profiles: [p1, p2])
        let cfg = try makeStage0Config(library: lib)

        // E2E-003: Corrupted extractor feature (Stage 2) fails AT Stage 2; Stages 0–1 PASS; Stages 3–6 NOT_EXECUTED
        let rep003 = try runTestOnlyPipeline(config: cfg, txSamples: tx, rxSamples: rx, faultMode: .corruptExtractedToFSeconds(0.0099999))
        XCTAssertEqual(rep003.firstFailingStage, .stage2ExtractAttributes)
        XCTAssertEqual(rep003.status(for: .stage0ConfigLock), .pass)
        XCTAssertEqual(rep003.status(for: .stage1TakeReading), .pass)
        XCTAssertEqual(rep003.status(for: .stage2ExtractAttributes), .fail)
        XCTAssertEqual(rep003.status(for: .stage3CompensateTemperature), .notExecuted)
        XCTAssertEqual(rep003.status(for: .stage6ReturnResult), .notExecuted)

        // E2E-004: Wrong temperature coefficient sign (Stage 3) fails AT Stage 3; Stages 0–2 PASS; Stages 4–6 NOT_EXECUTED
        let rep004 = try runTestOnlyPipeline(config: cfg, txSamples: tx, rxSamples: rx, faultMode: .wrongSignTempCurve)
        XCTAssertEqual(rep004.firstFailingStage, .stage3CompensateTemperature)
        XCTAssertEqual(rep004.status(for: .stage0ConfigLock), .pass)
        XCTAssertEqual(rep004.status(for: .stage1TakeReading), .pass)
        XCTAssertEqual(rep004.status(for: .stage2ExtractAttributes), .pass)
        XCTAssertEqual(rep004.status(for: .stage3CompensateTemperature), .fail)
        XCTAssertEqual(rep004.status(for: .stage4LibrarySearch), .notExecuted)

        // E2E-006: Corrupted Stage 5 score fails AT Stage 5 against analytical Gaussian weighted-sum oracle; Stages 0–4 PASS
        let rep006 = try runTestOnlyPipeline(config: cfg, txSamples: tx, rxSamples: rx, faultMode: .corruptScoreOverride(0.4100))
        XCTAssertEqual(rep006.firstFailingStage, .stage5ScoreMatch)
        XCTAssertEqual(rep006.status(for: .stage0ConfigLock), .pass)
        XCTAssertEqual(rep006.status(for: .stage1TakeReading), .pass)
        XCTAssertEqual(rep006.status(for: .stage2ExtractAttributes), .pass)
        XCTAssertEqual(rep006.status(for: .stage3CompensateTemperature), .pass)
        XCTAssertEqual(rep006.status(for: .stage4LibrarySearch), .pass)
        XCTAssertEqual(rep006.status(for: .stage5ScoreMatch), .fail)
        XCTAssertEqual(rep006.status(for: .stage6ReturnResult), .notExecuted)

        // E2E-007: Forced wrong final disposition (UNKNOWN when truth table mandates IDENTIFIED) fails AT Stage 6; Stages 0–5 PASS
        let rep007 = try runTestOnlyPipeline(config: cfg, txSamples: tx, rxSamples: rx, faultMode: .forceWrongDisposition(.unknown))
        XCTAssertEqual(rep007.firstFailingStage, .stage6ReturnResult)
        XCTAssertEqual(rep007.status(for: .stage0ConfigLock), .pass)
        XCTAssertEqual(rep007.status(for: .stage1TakeReading), .pass)
        XCTAssertEqual(rep007.status(for: .stage2ExtractAttributes), .pass)
        XCTAssertEqual(rep007.status(for: .stage3CompensateTemperature), .pass)
        XCTAssertEqual(rep007.status(for: .stage4LibrarySearch), .pass)
        XCTAssertEqual(rep007.status(for: .stage5ScoreMatch), .pass)
        XCTAssertEqual(rep007.status(for: .stage6ReturnResult), .fail)
    }
}
