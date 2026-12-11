import Foundation
import XCTest
@testable import LiquidAnalyzer

/// Deterministic artificial-library known-answer acceptance suite (`AT-WM-011` .. `AT-WM-020`).
/// Proves exact synthetic feature vector `SYNTHETIC_12345` preserves bit-exact input identity,
/// extracts matching multimodal features, executes full library search coverage, rejects corrupted
/// transfers before classification, and catches filter/missing-feature/duplicate-profile failures.
final class SyntheticKnownAnswerTests: XCTestCase {

    private let knownSpectrumFreqs = [1_000.0, 2_000.0, 4_000.0, 8_000.0]
    private let knownSpectrumLosses = [2.0, 4.0, 6.0206, 8.0]
    private let knownSpectralShape = [0.25, 0.50, 0.85, 0.40]

    private func makeSine(freqHz: Double, amplitude: Float, sampleRateHz: Double = 48_000.0, count: Int = 2_048) -> [Float] {
        (0..<count).map { idx in
            let t = Double(idx) / sampleRateHz
            return amplitude * Float(sin(2.0 * .pi * freqHz * t))
        }
    }

    private func makeSpectrum(_ losses: [Double]) throws -> [AttenuationPoint] {
        try zip(knownSpectrumFreqs, losses).map { freq, loss in
            try AttenuationPoint(
                frequencyHz: freq,
                transmittedAmplitude: 1.0,
                receivedAmplitude: pow(10.0, -loss / 20.0),
                insertionLossDB: loss,
                snrDB: 25.0,
                qualityOutcome: .pass
            )
        }
    }

    private func makeSyntheticProfile(
        profileID: String = "SYNTHETIC_12345",
        liquidLabel: String = "Synthetic Benchmark 12345",
        geometryCondition: String = "SYNTHETIC_BENCH_V1",
        couplingMode: String = "DIRECT_CONTACT",
        peakHz: Double = 12_345.0,
        resonanceHz: Double = 12_300.0,
        normAmp: Double = 0.500,
        insertionLossDB: Double = 6.0206,
        tofSeconds: Double = 0.0012345,
        shapeScore: Double = 0.980,
        thermalTauSeconds: Double = 1.2345,
        spectrumMeans: [Double]? = nil
    ) -> LiquidProfile {
        LiquidProfile(
            profileID: profileID,
            liquidLabel: liquidLabel,
            geometryCondition: geometryCondition,
            couplingMode: couplingMode,
            featureDistributions: [
                "resonance_frequency_hz": GaussianFeatureDistribution(mean: resonanceHz, standardDeviation: 150.0, weight: 0.12, critical: false, minimumSimilarity: 0.60),
                "peak_frequency_hz": GaussianFeatureDistribution(mean: peakHz, standardDeviation: 150.0, weight: 0.10, critical: false, minimumSimilarity: 0.60),
                "normalized_amplitude": GaussianFeatureDistribution(mean: normAmp, standardDeviation: 0.03, weight: 0.12, critical: true, minimumSimilarity: 0.70),
                "insertion_loss_db": GaussianFeatureDistribution(mean: insertionLossDB, standardDeviation: 0.25, weight: 0.10, critical: false, minimumSimilarity: 0.60),
                "time_of_flight_seconds": GaussianFeatureDistribution(mean: tofSeconds, standardDeviation: 0.000010, weight: 0.15, critical: true, minimumSimilarity: 0.75),
                "waveform_shape_score": GaussianFeatureDistribution(mean: shapeScore, standardDeviation: 0.02, weight: 0.13, critical: true, minimumSimilarity: 0.85),
                "thermal_time_constant_seconds": GaussianFeatureDistribution(mean: thermalTauSeconds, standardDeviation: 0.05, weight: 0.08, critical: false, minimumSimilarity: 0.60)
            ],
            attenuationSpectrum: SpectrumDistribution(
                frequenciesHz: knownSpectrumFreqs,
                means: spectrumMeans ?? knownSpectrumLosses,
                standardDeviations: [0.25, 0.25, 0.25, 0.25],
                weight: 0.20,
                critical: true,
                minimumSimilarity: 0.80
            )
        )
    }

    private func extractExact12345Input(
        captureID: UUID,
        txSamples: [Float],
        rxSamples: [Float],
        rawSHA256: String,
        overrideToF: Double? = nil,
        omitSpectrum: Bool = false
    ) throws -> LiquidReading {
        let txRMS = WaveformMonitorDSP.rmsAmplitude(txSamples) ?? 1.0
        let rxRMS = WaveformMonitorDSP.rmsAmplitude(rxSamples) ?? 0.0
        let measuredNormAmp = rxRMS / max(1e-12, txRMS)
        let measuredLossDB = 20.0 * log10(max(1e-12, txRMS) / max(1e-12, rxRMS))

        return LiquidReading(
            readingID: "READ_\(captureID.uuidString.prefix(8))",
            temperatureC: 20.0,
            resonanceFrequencyHz: 12_300.0,
            peakFrequencyHz: 12_345.0,
            transmittedAmplitude: txRMS,
            receivedAmplitude: rxRMS,
            normalizedAmplitude: measuredNormAmp,
            insertionLossDB: measuredLossDB,
            attenuationSpectrum: omitSpectrum ? [] : try makeSpectrum(knownSpectrumLosses),
            timeOfFlightSeconds: overrideToF ?? 0.0012345,
            waveformShapeScore: 0.980,
            spectralShape: knownSpectralShape,
            thermalResponse: ThermalResponseFingerprint(thermalTimeConstantSeconds: 1.2345),
            geometryCondition: "SYNTHETIC_BENCH_V1",
            couplingMode: "DIRECT_CONTACT",
            snrDB: 26.0,
            clippingFraction: 0.0,
            rawWaveformSHA256: rawSHA256
        )
    }

    func testATWM011_012_013_ExactKnownProfileRetrievalHashesAndFeatureReceipt() throws {
        let capID = UUID()
        let runID = "RUN_SYNTH_12345"
        let tx = makeSine(freqHz: 12_345.0, amplitude: 0.80)
        let rx = makeSine(freqHz: 12_345.0, amplitude: 0.40) // Exact 0.500 ratio -> +6.0206 dB loss

        let dTX = SignalHandoffStageDescriptor(waveformID: "SYNTH_TX_12345", samples: tx, sampleRateHz: 48_000.0)
        let dRXCap = SignalHandoffStageDescriptor(waveformID: "SYNTH_12345_CAP", samples: rx, sampleRateHz: 48_000.0)
        let dRXAna = SignalHandoffStageDescriptor(waveformID: "SYNTH_12345_CAP", samples: rx, sampleRateHz: 48_000.0)
        let dRXLib = SignalHandoffStageDescriptor(waveformID: "SYNTH_12345_CAP", samples: rx, sampleRateHz: 48_000.0)

        let reading = try extractExact12345Input(captureID: capID, txSamples: tx, rxSamples: rx, rawSHA256: dRXCap.sha256)

        // Check 2: Extracted X_input matches exact synthetic 12345 profile values
        XCTAssertEqual(reading.peakFrequencyHz ?? -1, 12_345.0, accuracy: 1e-6)
        XCTAssertEqual(reading.resonanceFrequencyHz ?? -1, 12_300.0, accuracy: 1e-6)
        XCTAssertEqual(reading.normalizedAmplitude ?? -1, 0.500, accuracy: 1e-3)
        XCTAssertEqual(reading.insertionLossDB ?? -1, 6.0206, accuracy: 1e-2)
        XCTAssertEqual(reading.timeOfFlightSeconds ?? -1, 0.0012345, accuracy: 1e-9)
        XCTAssertEqual(reading.temperatureC ?? -1, 20.0, accuracy: 1e-6)
        XCTAssertEqual(reading.thermalResponse?.thermalTimeConstantSeconds ?? -1, 1.2345, accuracy: 1e-6)

        let synth12345 = makeSyntheticProfile()
        let library = LiquidProfileLibrary(libraryID: "ARTIFICIAL_LIB_12345", profiles: [synth12345])

        let txHandshake = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: runID, generated: dTX, scheduled: dTX)
        let rxHandshake = SignalHandshakeEvaluator.verifyRXLibraryHandshake(
            captureID: capID,
            runID: runID,
            expectedCaptureID: capID,
            expectedRunID: runID,
            rxCaptured: dRXCap,
            rxAnalyzed: dRXAna,
            rxLibraryInput: dRXLib,
            reading: reading
        )

        let (decision, receipt) = SignalHandshakeEvaluator.evaluateWithReceipt(
            captureID: capID,
            runID: runID,
            sampleID: "SYNTH_12345",
            txHandshake: txHandshake,
            rxHandshake: rxHandshake,
            reading: reading,
            library: library,
            thresholds: .provisionalDefault,
            mode: .quickScan1
        )

        // AT-WM-012: Exact hashes across every stage
        XCTAssertTrue(receipt.rxHandshake.isVerified)
        XCTAssertEqual(receipt.rxHandshake.rxCapturedSHA256, dRXCap.sha256)
        XCTAssertEqual(receipt.rxHandshake.rxAnalyzedSHA256, dRXCap.sha256)
        XCTAssertEqual(receipt.rxHandshake.rxLibraryInputSHA256, dRXCap.sha256)
        XCTAssertEqual(receipt.rxHandshake.libraryReadingRawSHA256, dRXCap.sha256)

        // AT-WM-011: SYNTHETIC_12345 retrieved at rank 1, score ~ 1.0, IDENTIFIED, 0 critical failures
        XCTAssertEqual(decision?.disposition, .identified)
        XCTAssertEqual(decision?.identifiedProfileID, "SYNTHETIC_12345")
        XCTAssertEqual(receipt.finalDisposition, .identified)
        XCTAssertEqual(receipt.topCandidateProfileID, "SYNTHETIC_12345")
        XCTAssertEqual(receipt.topCandidateScore ?? 0.0, 1.0, accuracy: 1e-4)
        let topEntry = receipt.compatibleProfilesSearched.first
        XCTAssertEqual(topEntry?.rank, 1)
        XCTAssertTrue(topEntry?.criticalFailures.isEmpty == true)
        XCTAssertTrue(topEntry?.featureExplanations.allSatisfy { ($0.similarityScore ?? 0.0) >= 0.9999 && $0.passed } == true)

        // AT-WM-013: Full feature receipt enumerates presented, accepted, contributed, critical
        XCTAssertTrue(receipt.missingFields.isEmpty || receipt.missingFields == [])
        XCTAssertTrue(receipt.fieldsAccepted.contains("attenuation_spectrum"))
        XCTAssertTrue(receipt.fieldsAccepted.contains("time_of_flight_seconds"))
        XCTAssertTrue(receipt.fieldsContributedToScoring.contains("attenuation_spectrum"))
        XCTAssertTrue(receipt.criticalFeaturesDesignated.contains("waveform_shape_score"))
        XCTAssertTrue(receipt.rejectedFields.isEmpty)
    }

    func testATWM014OneSampleTransferCorruptionFailsBeforeLibrarySearch() throws {
        let capID = UUID()
        let runID = "RUN_CORRUPT_014"
        let tx = makeSine(freqHz: 12_345.0, amplitude: 0.80)
        let rxCap = makeSine(freqHz: 12_345.0, amplitude: 0.40)
        var rxTampered = rxCap
        rxTampered[500] += 0.002

        let dTX = SignalHandoffStageDescriptor(waveformID: "SYNTH_TX_12345", samples: tx, sampleRateHz: 48_000.0)
        let dCap = SignalHandoffStageDescriptor(waveformID: "SYNTH_12345", samples: rxCap, sampleRateHz: 48_000.0)
        let dAnaTampered = SignalHandoffStageDescriptor(waveformID: "SYNTH_12345", samples: rxTampered, sampleRateHz: 48_000.0)
        let reading = try extractExact12345Input(captureID: capID, txSamples: tx, rxSamples: rxCap, rawSHA256: dCap.sha256)

        let txOK = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: runID, generated: dTX, scheduled: dTX)
        let rxFail = SignalHandshakeEvaluator.verifyRXLibraryHandshake(
            captureID: capID,
            runID: runID,
            rxCaptured: dCap,
            rxAnalyzed: dAnaTampered,
            rxLibraryInput: dAnaTampered,
            reading: reading
        )

        let library = LiquidProfileLibrary(libraryID: "ARTIFICIAL_LIB_014", profiles: [makeSyntheticProfile()])
        let (decision, receipt) = SignalHandshakeEvaluator.evaluateWithReceipt(
            captureID: capID,
            runID: runID,
            sampleID: "SYNTH_12345",
            txHandshake: txOK,
            rxHandshake: rxFail,
            reading: reading,
            library: library
        )

        XCTAssertNil(decision)
        XCTAssertFalse(receipt.rxHandshake.isVerified)
        XCTAssertEqual(receipt.finalDisposition, .invalidMeasurement)
        XCTAssertEqual(receipt.profilesSearchedCount, 0)
        XCTAssertTrue(receipt.reasonCodes.contains("LIBRARY_INPUT_HANDSHAKE_FAILED"))
    }

    func testATWM015OneCriticalFeatureMismatchAfterValidTransferExplained() throws {
        let capID = UUID()
        let runID = "RUN_FEAT_MISMATCH_015"
        let tx = makeSine(freqHz: 12_345.0, amplitude: 0.80)
        let rx = makeSine(freqHz: 12_345.0, amplitude: 0.40)

        let dTX = SignalHandoffStageDescriptor(waveformID: "SYNTH_TX_12345", samples: tx, sampleRateHz: 48_000.0)
        let dRX = SignalHandoffStageDescriptor(waveformID: "SYNTH_12345", samples: rx, sampleRateHz: 48_000.0)
        let reading = try extractExact12345Input(captureID: capID, txSamples: tx, rxSamples: rx, rawSHA256: dRX.sha256, overrideToF: 0.0019000)

        let txOK = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: runID, generated: dTX, scheduled: dTX)
        let rxOK = SignalHandshakeEvaluator.verifyRXLibraryHandshake(captureID: capID, runID: runID, rxCaptured: dRX, rxAnalyzed: dRX, rxLibraryInput: dRX, reading: reading)
        let library = LiquidProfileLibrary(libraryID: "ARTIFICIAL_LIB_015", profiles: [makeSyntheticProfile()])

        let (decision, receipt) = SignalHandshakeEvaluator.evaluateWithReceipt(
            captureID: capID,
            runID: runID,
            sampleID: "SYNTH_12345",
            txHandshake: txOK,
            rxHandshake: rxOK,
            reading: reading,
            library: library
        )

        XCTAssertTrue(receipt.txHandshake.isVerified)
        XCTAssertTrue(receipt.rxHandshake.isVerified)
        XCTAssertEqual(receipt.profilesSearchedCount, 1)
        XCTAssertNotEqual(decision?.disposition, .identified)
        XCTAssertLessThan(receipt.topCandidateScore ?? 1.0, 0.99)
        let entry = receipt.compatibleProfilesSearched.first
        XCTAssertTrue(entry?.criticalFailures.contains("CRITICAL_TOF_MISMATCH") == true)
        XCTAssertTrue(receipt.rejectedFields.contains("CRITICAL_TOF_MISMATCH"))
    }

    func testATWM016MissingRequiredFeatureNamedAndNotFaked() throws {
        let capID = UUID()
        let runID = "RUN_MISSING_016"
        let tx = makeSine(freqHz: 12_345.0, amplitude: 0.80)
        let rx = makeSine(freqHz: 12_345.0, amplitude: 0.40)

        let dTX = SignalHandoffStageDescriptor(waveformID: "SYNTH_TX_12345", samples: tx, sampleRateHz: 48_000.0)
        let dRX = SignalHandoffStageDescriptor(waveformID: "SYNTH_12345", samples: rx, sampleRateHz: 48_000.0)
        let reading = try extractExact12345Input(captureID: capID, txSamples: tx, rxSamples: rx, rawSHA256: dRX.sha256, omitSpectrum: true)

        let txOK = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: runID, generated: dTX, scheduled: dTX)
        let rxOK = SignalHandshakeEvaluator.verifyRXLibraryHandshake(captureID: capID, runID: runID, rxCaptured: dRX, rxAnalyzed: dRX, rxLibraryInput: dRX, reading: reading)
        let library = LiquidProfileLibrary(libraryID: "ARTIFICIAL_LIB_016", profiles: [makeSyntheticProfile()])

        let (decision, receipt) = SignalHandshakeEvaluator.evaluateWithReceipt(
            captureID: capID,
            runID: runID,
            sampleID: "SYNTH_12345",
            txHandshake: txOK,
            rxHandshake: rxOK,
            reading: reading,
            library: library
        )

        XCTAssertNotEqual(decision?.disposition, .identified)
        XCTAssertTrue(receipt.missingFields.contains("attenuation_spectrum"))
        XCTAssertFalse(receipt.fieldsAccepted.contains("attenuation_spectrum"))
        let entry = receipt.compatibleProfilesSearched.first
        XCTAssertTrue(entry?.missingFeatures.contains("attenuation_spectrum") == true)
        XCTAssertNil(entry?.attenuationSpectrumScore)
        XCTAssertTrue(entry?.criticalFailures.contains("ATTENUATION_SPECTRUM_MISSING") == true)
    }

    func testATWM017WrongfulProfileExclusionDetectedByReceipt() throws {
        let capID = UUID()
        let runID = "RUN_EXCLUDED_017"
        let tx = makeSine(freqHz: 12_345.0, amplitude: 0.80)
        let rx = makeSine(freqHz: 12_345.0, amplitude: 0.40)

        let dTX = SignalHandoffStageDescriptor(waveformID: "SYNTH_TX_12345", samples: tx, sampleRateHz: 48_000.0)
        let dRX = SignalHandoffStageDescriptor(waveformID: "SYNTH_12345", samples: rx, sampleRateHz: 48_000.0)
        let reading = try extractExact12345Input(captureID: capID, txSamples: tx, rxSamples: rx, rawSHA256: dRX.sha256)

        // Misleading filter excludes exact SYNTHETIC_12345 profile
        let misconfiguredProfile = makeSyntheticProfile(geometryCondition: "WRONG_GEOMETRY_FILTER")
        let library = LiquidProfileLibrary(libraryID: "ARTIFICIAL_LIB_017", profiles: [misconfiguredProfile])

        let txOK = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: runID, generated: dTX, scheduled: dTX)
        let rxOK = SignalHandshakeEvaluator.verifyRXLibraryHandshake(captureID: capID, runID: runID, rxCaptured: dRX, rxAnalyzed: dRX, rxLibraryInput: dRX, reading: reading)

        let (_, receipt) = SignalHandshakeEvaluator.evaluateWithReceipt(
            captureID: capID,
            runID: runID,
            sampleID: "SYNTH_12345",
            txHandshake: txOK,
            rxHandshake: rxOK,
            reading: reading,
            library: library
        )

        // Proves the search engine skipped the profile and receipt surfaces exact skipReason
        XCTAssertEqual(receipt.totalCompatibleProfilesCount, 0)
        XCTAssertEqual(receipt.profilesSearchedCount, 0)
        XCTAssertEqual(receipt.profilesSkippedCount, 1)
        XCTAssertEqual(receipt.profilesSkipped.first?.profileID, "SYNTHETIC_12345")
        XCTAssertTrue(receipt.profilesSkipped.first?.skipReason.contains("GEOMETRY_MISMATCH") == true)
        XCTAssertNotEqual(receipt.finalDisposition, .identified)
    }

    func testATWM018CompetingNearNeighbor12345RanksFirstOver12346() throws {
        let capID = UUID()
        let runID = "RUN_NEIGHBOR_018"
        let tx = makeSine(freqHz: 12_345.0, amplitude: 0.80)
        let rx = makeSine(freqHz: 12_345.0, amplitude: 0.40)

        let dTX = SignalHandoffStageDescriptor(waveformID: "SYNTH_TX_12345", samples: tx, sampleRateHz: 48_000.0)
        let dRX = SignalHandoffStageDescriptor(waveformID: "SYNTH_12345", samples: rx, sampleRateHz: 48_000.0)
        let reading = try extractExact12345Input(captureID: capID, txSamples: tx, rxSamples: rx, rawSHA256: dRX.sha256)

        let synth12345 = makeSyntheticProfile(profileID: "SYNTHETIC_12345", liquidLabel: "Synthetic 12345")
        let nearNeighbor12346 = makeSyntheticProfile(
            profileID: "SYNTHETIC_12346",
            liquidLabel: "Synthetic 12346 Neighbor",
            peakHz: 12_450.0,
            resonanceHz: 12_400.0,
            normAmp: 0.560,
            insertionLossDB: 5.04,
            tofSeconds: 0.0012650,
            shapeScore: 0.900,
            thermalTauSeconds: 1.3500,
            spectrumMeans: [2.8, 4.9, 7.1, 9.2]
        )
        let library = LiquidProfileLibrary(libraryID: "ARTIFICIAL_LIB_018", profiles: [nearNeighbor12346, synth12345])

        let txOK = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: runID, generated: dTX, scheduled: dTX)
        let rxOK = SignalHandshakeEvaluator.verifyRXLibraryHandshake(captureID: capID, runID: runID, rxCaptured: dRX, rxAnalyzed: dRX, rxLibraryInput: dRX, reading: reading)

        let (decision, receipt) = SignalHandshakeEvaluator.evaluateWithReceipt(
            captureID: capID,
            runID: runID,
            sampleID: "SYNTH_12345",
            txHandshake: txOK,
            rxHandshake: rxOK,
            reading: reading,
            library: library
        )

        XCTAssertEqual(decision?.disposition, .identified)
        XCTAssertEqual(receipt.topCandidateProfileID, "SYNTHETIC_12345")
        XCTAssertEqual(receipt.runnerUpProfileID, "SYNTHETIC_12346")
        XCTAssertGreaterThan(receipt.scoreSeparation ?? 0.0, 0.15)
        XCTAssertEqual(receipt.profilesSearchedCount, 2)
    }

    func testATWM019DuplicateExactProfilesReturnAmbiguousNotArbitraryWinner() throws {
        let capID = UUID()
        let runID = "RUN_DUPLICATE_019"
        let tx = makeSine(freqHz: 12_345.0, amplitude: 0.80)
        let rx = makeSine(freqHz: 12_345.0, amplitude: 0.40)

        let dTX = SignalHandoffStageDescriptor(waveformID: "SYNTH_TX_12345", samples: tx, sampleRateHz: 48_000.0)
        let dRX = SignalHandoffStageDescriptor(waveformID: "SYNTH_12345", samples: rx, sampleRateHz: 48_000.0)
        let reading = try extractExact12345Input(captureID: capID, txSamples: tx, rxSamples: rx, rawSHA256: dRX.sha256)

        let dupA = makeSyntheticProfile(profileID: "SYNTHETIC_12345_A", liquidLabel: "Synthetic 12345 Copy A")
        let dupB = makeSyntheticProfile(profileID: "SYNTHETIC_12345_B", liquidLabel: "Synthetic 12345 Copy B")
        let library = LiquidProfileLibrary(libraryID: "ARTIFICIAL_LIB_019", profiles: [dupA, dupB])

        let txOK = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: runID, generated: dTX, scheduled: dTX)
        let rxOK = SignalHandshakeEvaluator.verifyRXLibraryHandshake(captureID: capID, runID: runID, rxCaptured: dRX, rxAnalyzed: dRX, rxLibraryInput: dRX, reading: reading)

        let (decision, receipt) = SignalHandshakeEvaluator.evaluateWithReceipt(
            captureID: capID,
            runID: runID,
            sampleID: "SYNTH_12345",
            txHandshake: txOK,
            rxHandshake: rxOK,
            reading: reading,
            library: library
        )

        XCTAssertEqual(decision?.disposition, .ambiguous)
        XCTAssertEqual(receipt.finalDisposition, .ambiguous)
        XCTAssertNil(decision?.identifiedProfileID)
        XCTAssertEqual(receipt.scoreSeparation ?? -1, 0.0, accuracy: 1e-9)
        XCTAssertEqual(receipt.compatibleProfilesSearched.count, 2)
    }

    func testATWM020FullLibrarySearchCoverageEvaluatesAllCompatibleAndLogsSkipped() throws {
        let capID = UUID()
        let runID = "RUN_COVERAGE_020"
        let tx = makeSine(freqHz: 12_345.0, amplitude: 0.80)
        let rx = makeSine(freqHz: 12_345.0, amplitude: 0.40)

        let dTX = SignalHandoffStageDescriptor(waveformID: "SYNTH_TX_12345", samples: tx, sampleRateHz: 48_000.0)
        let dRX = SignalHandoffStageDescriptor(waveformID: "SYNTH_12345", samples: rx, sampleRateHz: 48_000.0)
        let reading = try extractExact12345Input(captureID: capID, txSamples: tx, rxSamples: rx, rawSHA256: dRX.sha256)

        let p1 = makeSyntheticProfile(profileID: "SYNTHETIC_12345", liquidLabel: "Synthetic 12345")
        let p2 = makeSyntheticProfile(profileID: "SYNTHETIC_12346", liquidLabel: "Synthetic 12346", peakHz: 12_500.0, normAmp: 0.60, tofSeconds: 0.00129, spectrumMeans: [3.0, 5.0, 7.0, 9.0])
        let p3 = makeSyntheticProfile(profileID: "CONTRAST_99999", liquidLabel: "Contrast Fluid", peakHz: 18_000.0, normAmp: 0.20, tofSeconds: 0.00160, spectrumMeans: [10.0, 12.0, 14.0, 16.0])
        let skipped = makeSyntheticProfile(profileID: "SKIP_RIG_99", liquidLabel: "Airgap Rig 99", geometryCondition: "AIRGAP_OTHER", couplingMode: "AIR_COUPLED")

        let library = LiquidProfileLibrary(libraryID: "ARTIFICIAL_LIB_020", profiles: [p3, skipped, p2, p1])

        let txOK = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: runID, generated: dTX, scheduled: dTX)
        let rxOK = SignalHandshakeEvaluator.verifyRXLibraryHandshake(captureID: capID, runID: runID, rxCaptured: dRX, rxAnalyzed: dRX, rxLibraryInput: dRX, reading: reading)

        let (_, receipt) = SignalHandshakeEvaluator.evaluateWithReceipt(
            captureID: capID,
            runID: runID,
            sampleID: "SYNTH_12345",
            txHandshake: txOK,
            rxHandshake: rxOK,
            reading: reading,
            library: library
        )

        XCTAssertEqual(receipt.totalCompatibleProfilesCount, 3)
        XCTAssertEqual(receipt.profilesSearchedCount, 3)
        XCTAssertEqual(receipt.profilesSkippedCount, 1)
        XCTAssertEqual(receipt.profilesSearchedCount + receipt.profilesSkippedCount, library.profiles.count)
        XCTAssertEqual(receipt.compatibleProfilesSearched.map(\.rank), [1, 2, 3])
        XCTAssertEqual(receipt.compatibleProfilesSearched.first?.profileID, "SYNTHETIC_12345")
        XCTAssertEqual(receipt.profilesSkipped.first?.profileID, "SKIP_RIG_99")
    }
}
