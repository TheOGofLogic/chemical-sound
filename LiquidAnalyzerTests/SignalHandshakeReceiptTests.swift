import Foundation
import XCTest
@testable import LiquidAnalyzer

final class SignalHandshakeReceiptTests: XCTestCase {

    private func makeSine(freq: Double, amp: Float, sampleRateHz: Double = 48_000.0, count: Int = 512) -> [Float] {
        (0..<count).map { idx in
            let t = Double(idx) / sampleRateHz
            return amp * Float(sin(2.0 * .pi * freq * t))
        }
    }

    private func makeSpectrum(_ losses: [Double], freqs: [Double]? = nil) throws -> [AttenuationPoint] {
        let fs = freqs ?? (0..<losses.count).map { 1_000.0 * Double($0 + 1) }
        return try zip(fs, losses).map { f, loss in
            try AttenuationPoint(
                frequencyHz: f,
                transmittedAmplitude: 1.0,
                receivedAmplitude: max(0.05, 1.0 - 0.1 * loss),
                insertionLossDB: loss,
                snrDB: 22.0,
                qualityOutcome: .pass
            )
        }
    }

    private func makeTestLibrary() throws -> LiquidProfileLibrary {
        let water = LiquidProfile(
            profileID: "WATER_PRO",
            liquidLabel: "Water",
            geometryCondition: "FIXED_JIG_V1",
            couplingMode: "DIRECT_CONTACT",
            featureDistributions: [
                "resonance_frequency_hz": GaussianFeatureDistribution(mean: 40_100.0, standardDeviation: 500.0, weight: 0.15, critical: false, minimumSimilarity: 0.50),
                "peak_frequency_hz": GaussianFeatureDistribution(mean: 40_000.0, standardDeviation: 500.0, weight: 0.10, critical: false, minimumSimilarity: 0.50),
                "normalized_amplitude": GaussianFeatureDistribution(mean: 1.0, standardDeviation: 0.08, weight: 0.10, critical: true, minimumSimilarity: 0.65),
                "insertion_loss_db": GaussianFeatureDistribution(mean: 0.40, standardDeviation: 0.10, weight: 0.10, critical: false, minimumSimilarity: 0.50),
                "time_of_flight_seconds": GaussianFeatureDistribution(mean: 0.000590, standardDeviation: 0.000003, weight: 0.15, critical: true, minimumSimilarity: 0.60),
                "waveform_shape_score": GaussianFeatureDistribution(mean: 0.95, standardDeviation: 0.04, weight: 0.15, critical: true, minimumSimilarity: 0.85)
            ],
            attenuationSpectrum: SpectrumDistribution(
                frequenciesHz: [1_000.0, 2_000.0, 3_000.0, 4_000.0],
                means: [0.3, 0.4, 0.5, 0.6],
                standardDeviations: [0.1, 0.1, 0.1, 0.1],
                weight: 0.25,
                critical: true,
                minimumSimilarity: 0.80
            )
        )
        let milk = LiquidProfile(
            profileID: "MILK_PRO",
            liquidLabel: "Milk",
            geometryCondition: "FIXED_JIG_V1",
            couplingMode: "DIRECT_CONTACT",
            featureDistributions: [
                "resonance_frequency_hz": GaussianFeatureDistribution(mean: 38_000.0, standardDeviation: 500.0, weight: 0.15),
                "peak_frequency_hz": GaussianFeatureDistribution(mean: 38_000.0, standardDeviation: 500.0, weight: 0.10),
                "normalized_amplitude": GaussianFeatureDistribution(mean: 0.55, standardDeviation: 0.08, weight: 0.15),
                "time_of_flight_seconds": GaussianFeatureDistribution(mean: 0.000620, standardDeviation: 0.000005, weight: 0.20),
                "waveform_shape_score": GaussianFeatureDistribution(mean: 0.65, standardDeviation: 0.05, weight: 0.15)
            ],
            attenuationSpectrum: SpectrumDistribution(
                frequenciesHz: [1_000.0, 2_000.0, 3_000.0, 4_000.0],
                means: [3.2, 4.1, 5.0, 6.0],
                standardDeviations: [0.3, 0.3, 0.3, 0.3],
                weight: 0.25,
                critical: true,
                minimumSimilarity: 0.80
            )
        )
        let incompatible = LiquidProfile(
            profileID: "OIL_AIRGAP",
            liquidLabel: "Oil (Airgap Rig)",
            geometryCondition: "AIRGAP_30CM",
            couplingMode: "AIR_COUPLED",
            featureDistributions: [
                "peak_frequency_hz": GaussianFeatureDistribution(mean: 20_000.0, standardDeviation: 500.0, weight: 1.0)
            ]
        )
        return LiquidProfileLibrary(libraryID: "LIB_HANDSHAKE_TEST", profiles: [water, milk, incompatible])
    }

    func test01IdenticalTXHandoffPassesAndOneChangedTXSampleFails() {
        let capID = UUID()
        let tx = makeSine(freq: 4_000.0, amp: 0.8)
        let gen = SignalHandoffStageDescriptor(waveformID: "SIG_ESS_v1", waveformVersion: "1.0", samples: tx, sampleRateHz: 48_000.0)
        let sched = SignalHandoffStageDescriptor(waveformID: "SIG_ESS_v1", waveformVersion: "1.0", samples: tx, sampleRateHz: 48_000.0)

        let ok = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: "RUN_01", generated: gen, scheduled: sched)
        XCTAssertTrue(ok.isVerified)
        XCTAssertEqual(ok.status, .verifiedIdentical)
        XCTAssertTrue(ok.failureReasons.isEmpty)

        var alteredTX = tx
        alteredTX[100] += 0.0005
        let schedMutated = SignalHandoffStageDescriptor(waveformID: "SIG_ESS_v1", waveformVersion: "1.0", samples: alteredTX, sampleRateHz: 48_000.0)
        let fail = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: "RUN_01", generated: gen, scheduled: schedMutated)
        XCTAssertFalse(fail.isVerified)
        XCTAssertEqual(fail.status, .txHandshakeFailed)
        XCTAssertTrue(fail.failureReasons.contains("TX_SHA256_MISMATCH"))
    }

    func test02TXSampleCountAndRateMismatchFail() {
        let capID = UUID()
        let tx = makeSine(freq: 4_000.0, amp: 0.8, sampleRateHz: 48_000.0, count: 512)
        let gen = SignalHandoffStageDescriptor(waveformID: "SIG_ESS_v1", waveformVersion: "1.0", samples: tx, sampleRateHz: 48_000.0)

        let shortSched = SignalHandoffStageDescriptor(waveformID: "SIG_ESS_v1", waveformVersion: "1.0", samples: Array(tx.prefix(500)), sampleRateHz: 48_000.0)
        let countFail = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: "RUN_01", generated: gen, scheduled: shortSched)
        XCTAssertFalse(countFail.isVerified)
        XCTAssertTrue(countFail.failureReasons.contains("TX_SAMPLE_COUNT_MISMATCH"))

        let rateSched = SignalHandoffStageDescriptor(waveformID: "SIG_ESS_v1", waveformVersion: "1.0", samples: tx, sampleRateHz: 44_100.0)
        let rateFail = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: "RUN_01", generated: gen, scheduled: rateSched)
        XCTAssertFalse(rateFail.isVerified)
        XCTAssertTrue(rateFail.failureReasons.contains("TX_SAMPLE_RATE_MISMATCH"))
    }

    func test03RXCaptureToAnalysisToLibraryHandoffPassesAndOneChangedSampleFails() throws {
        let capID = UUID()
        let rx = makeSine(freq: 3_500.0, amp: 0.35, sampleRateHz: 48_000.0, count: 512)
        let dCap = SignalHandoffStageDescriptor(waveformID: "SCAN_0001", samples: rx, sampleRateHz: 48_000.0)
        let dAna = SignalHandoffStageDescriptor(waveformID: "SCAN_0001", samples: rx, sampleRateHz: 48_000.0)
        let dLib = SignalHandoffStageDescriptor(waveformID: "SCAN_0001", samples: rx, sampleRateHz: 48_000.0)

        let reading = LiquidReading(
            readingID: "READ_001",
            temperatureC: 21.0,
            resonanceFrequencyHz: 40_100.0,
            peakFrequencyHz: 40_000.0,
            normalizedAmplitude: 1.0,
            insertionLossDB: 0.4,
            attenuationSpectrum: try makeSpectrum([0.3, 0.4, 0.5, 0.6]),
            timeOfFlightSeconds: 0.000590,
            waveformShapeScore: 0.95,
            rawWaveformSHA256: dCap.sha256
        )

        let ok = SignalHandshakeEvaluator.verifyRXLibraryHandshake(
            captureID: capID,
            runID: "RUN_02",
            expectedCaptureID: capID,
            expectedRunID: "RUN_02",
            rxCaptured: dCap,
            rxAnalyzed: dAna,
            rxLibraryInput: dLib,
            reading: reading
        )
        XCTAssertTrue(ok.isVerified)
        XCTAssertEqual(ok.status, .verifiedIdenticalToCapture)
        XCTAssertEqual(ok.rxCapturedSHA256, ok.rxAnalyzedSHA256)
        XCTAssertEqual(ok.rxAnalyzedSHA256, ok.rxLibraryInputSHA256)

        var alteredRX = rx
        alteredRX[25] -= 0.001
        let dLibMutated = SignalHandoffStageDescriptor(waveformID: "SCAN_0001", samples: alteredRX, sampleRateHz: 48_000.0)
        let fail = SignalHandshakeEvaluator.verifyRXLibraryHandshake(
            captureID: capID,
            runID: "RUN_02",
            expectedCaptureID: capID,
            expectedRunID: "RUN_02",
            rxCaptured: dCap,
            rxAnalyzed: dAna,
            rxLibraryInput: dLibMutated,
            reading: reading
        )
        XCTAssertFalse(fail.isVerified)
        XCTAssertEqual(fail.status, .libraryInputHandshakeFailed)
        XCTAssertTrue(fail.failureReasons.contains("RX_ANALYZED_VS_LIBRARY_SHA256_MISMATCH"))
    }

    func test04CaptureOrRunIDMismatchFailsAndBlocksClassification() throws {
        let capID = UUID()
        let wrongCapID = UUID()
        let library = try makeTestLibrary()
        let tx = makeSine(freq: 4_000.0, amp: 0.8)
        let rx = makeSine(freq: 4_000.0, amp: 0.4)

        let gen = SignalHandoffStageDescriptor(waveformID: "SIG_ESS_v1", samples: tx, sampleRateHz: 48_000.0)
        let txOK = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: "RUN_A", generated: gen, scheduled: gen)

        let dRX = SignalHandoffStageDescriptor(waveformID: "SCAN_1", samples: rx, sampleRateHz: 48_000.0)
        let reading = LiquidReading(
            readingID: "READ_WATER",
            temperatureC: 21.0,
            resonanceFrequencyHz: 40_100.0,
            peakFrequencyHz: 40_000.0,
            normalizedAmplitude: 1.0,
            insertionLossDB: 0.4,
            attenuationSpectrum: try makeSpectrum([0.3, 0.4, 0.5, 0.6]),
            timeOfFlightSeconds: 0.000590,
            waveformShapeScore: 0.95,
            rawWaveformSHA256: dRX.sha256
        )

        let rxMismatch = SignalHandshakeEvaluator.verifyRXLibraryHandshake(
            captureID: capID,
            runID: "RUN_A",
            expectedCaptureID: wrongCapID,
            expectedRunID: "RUN_B",
            rxCaptured: dRX,
            rxAnalyzed: dRX,
            rxLibraryInput: dRX,
            reading: reading
        )
        XCTAssertFalse(rxMismatch.isVerified)
        XCTAssertTrue(rxMismatch.failureReasons.contains("CAPTURE_ID_MISMATCH"))
        XCTAssertTrue(rxMismatch.failureReasons.contains("RUN_ID_MISMATCH"))

        let (decision, receipt) = SignalHandshakeEvaluator.evaluateWithReceipt(
            captureID: capID,
            runID: "RUN_A",
            sampleID: "SCAN_1",
            txHandshake: txOK,
            rxHandshake: rxMismatch,
            reading: reading,
            library: library
        )
        XCTAssertNil(decision)
        XCTAssertEqual(receipt.finalDisposition, .invalidMeasurement)
        XCTAssertTrue(receipt.compatibleProfilesSearched.isEmpty)
        XCTAssertTrue(receipt.reasonCodes.contains("LIBRARY_INPUT_HANDSHAKE_FAILED"))
    }

    func test05FailedTXHandshakePreventsClassificationAndSearchesZeroProfiles() throws {
        let capID = UUID()
        let library = try makeTestLibrary()
        let tx = makeSine(freq: 4_000.0, amp: 0.8)
        let mutTX = makeSine(freq: 4_000.0, amp: 0.79)
        let rx = makeSine(freq: 4_000.0, amp: 0.4)

        let dGen = SignalHandoffStageDescriptor(waveformID: "SIG_ESS_v1", samples: tx, sampleRateHz: 48_000.0)
        let dSched = SignalHandoffStageDescriptor(waveformID: "SIG_ESS_v1", samples: mutTX, sampleRateHz: 48_000.0)
        let txFail = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: "RUN_TX", generated: dGen, scheduled: dSched)

        let dRX = SignalHandoffStageDescriptor(waveformID: "SCAN_TXFAIL", samples: rx, sampleRateHz: 48_000.0)
        let reading = LiquidReading(
            readingID: "READ_TXFAIL",
            temperatureC: 21.0,
            resonanceFrequencyHz: 40_100.0,
            peakFrequencyHz: 40_000.0,
            normalizedAmplitude: 1.0,
            insertionLossDB: 0.4,
            attenuationSpectrum: try makeSpectrum([0.3, 0.4, 0.5, 0.6]),
            timeOfFlightSeconds: 0.000590,
            waveformShapeScore: 0.95,
            rawWaveformSHA256: dRX.sha256
        )
        let rxOK = SignalHandshakeEvaluator.verifyRXLibraryHandshake(
            captureID: capID,
            runID: "RUN_TX",
            rxCaptured: dRX,
            rxAnalyzed: dRX,
            rxLibraryInput: dRX,
            reading: reading
        )

        let (decision, receipt) = SignalHandshakeEvaluator.evaluateWithReceipt(
            captureID: capID,
            runID: "RUN_TX",
            sampleID: "SCAN_TXFAIL",
            txHandshake: txFail,
            rxHandshake: rxOK,
            reading: reading,
            library: library
        )
        XCTAssertNil(decision)
        XCTAssertEqual(receipt.finalDisposition, .invalidMeasurement)
        XCTAssertTrue(receipt.compatibleProfilesSearched.isEmpty)
        XCTAssertTrue(receipt.reasonCodes.contains("TX_HANDSHAKE_FAILED"))
    }

    func test06PhysicalTXvsRXDifferenceAnalyzedMissingFeatureReportedAndAllCompatibleSearched() throws {
        let capID = UUID()
        let library = try makeTestLibrary()
        // TX != RX intentionally (lower RMS and phase-shifted return across physical path)
        let tx = makeSine(freq: 4_000.0, amp: 0.85, count: 512)
        let rx = makeSine(freq: 4_000.0, amp: 0.28, count: 512)
        XCTAssertNotEqual(tx, rx)

        let dTX = SignalHandoffStageDescriptor(waveformID: "SIG_ESS_v1", samples: tx, sampleRateHz: 48_000.0)
        let txOK = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: "RUN_PHYS", generated: dTX, scheduled: dTX)

        let dRX = SignalHandoffStageDescriptor(waveformID: "SCAN_PHYS", samples: rx, sampleRateHz: 48_000.0)
        // Missing attenuationSpectrum & thermalResponse deliberately so missingFields reports them
        let readingMissing = LiquidReading(
            readingID: "READ_MISSING_SPEC",
            temperatureC: 21.0,
            resonanceFrequencyHz: 40_100.0,
            peakFrequencyHz: 40_000.0,
            normalizedAmplitude: 1.0,
            insertionLossDB: 0.4,
            attenuationSpectrum: [],
            timeOfFlightSeconds: 0.000590,
            waveformShapeScore: 0.95,
            thermalResponse: nil,
            rawWaveformSHA256: dRX.sha256
        )
        let rxOK = SignalHandshakeEvaluator.verifyRXLibraryHandshake(
            captureID: capID,
            runID: "RUN_PHYS",
            rxCaptured: dRX,
            rxAnalyzed: dRX,
            rxLibraryInput: dRX,
            reading: readingMissing
        )

        let (decision, receipt) = SignalHandshakeEvaluator.evaluateWithReceipt(
            captureID: capID,
            runID: "RUN_PHYS",
            sampleID: "SCAN_PHYS",
            txHandshake: txOK,
            rxHandshake: rxOK,
            reading: readingMissing,
            library: library
        )

        XCTAssertNotNil(decision)
        XCTAssertTrue(receipt.txHandshake.isVerified)
        XCTAssertTrue(receipt.rxHandshake.isVerified)
        XCTAssertTrue(receipt.missingFields.contains("attenuation_spectrum"))
        XCTAssertTrue(receipt.missingFields.contains("thermal_response"))
        // Both compatible profiles (WATER_PRO & MILK_PRO) searched; OIL_AIRGAP skipped with geometry/coupling reason
        XCTAssertEqual(receipt.compatibleProfilesSearched.count, 2)
        XCTAssertEqual(receipt.profilesSkipped.count, 1)
        XCTAssertEqual(receipt.profilesSkipped.first?.profileID, "OIL_AIRGAP")
        XCTAssertTrue(receipt.profilesSkipped.first?.skipReason.contains("GEOMETRY_MISMATCH") == true)
    }

    func test07AntiPeakOnlyIntactInsideReceiptAndReadOnlyBoundaryVerified() throws {
        let capID = UUID()
        let library = try makeTestLibrary()
        let thresholds = AppliedThresholds.provisionalDefault
        let libHashBefore = library.libraryHashSHA256
        let thHashBefore = thresholds.configurationHashSHA256

        let tx = makeSine(freq: 4_000.0, amp: 0.80)
        let rx = makeSine(freq: 4_000.0, amp: 0.30)
        let dTX = SignalHandoffStageDescriptor(waveformID: "SIG_ESS_v1", samples: tx, sampleRateHz: 48_000.0)
        let dRX = SignalHandoffStageDescriptor(waveformID: "SCAN_FOOL_PEAK", samples: rx, sampleRateHz: 48_000.0)

        // Fool-the-peak synthetic sample: resonance & peak match WATER, while critical features contradict WATER
        let foolPeak = LiquidReading(
            readingID: "AT001_RECEIPT",
            temperatureC: 21.0,
            resonanceFrequencyHz: 40_100.0,
            peakFrequencyHz: 40_000.0,
            normalizedAmplitude: 0.25,
            insertionLossDB: 5.5,
            attenuationSpectrum: try makeSpectrum([4.0, 5.2, 6.4, 7.6]),
            timeOfFlightSeconds: 0.000700,
            waveformShapeScore: 0.30,
            thermalResponse: ThermalResponseFingerprint(thermalTimeConstantSeconds: 3.5),
            rawWaveformSHA256: dRX.sha256
        )

        let txOK = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: "RUN_AT001", generated: dTX, scheduled: dTX)
        let rxOK = SignalHandshakeEvaluator.verifyRXLibraryHandshake(captureID: capID, runID: "RUN_AT001", rxCaptured: dRX, rxAnalyzed: dRX, rxLibraryInput: dRX, reading: foolPeak)

        let directDecision = LiquidLibraryComparator.evaluateSingleReading(
            reading: foolPeak,
            library: library,
            thresholds: thresholds,
            mode: .quickScan1
        )
        let (receiptDecision, receipt) = SignalHandshakeEvaluator.evaluateWithReceipt(
            captureID: capID,
            runID: "RUN_AT001",
            sampleID: "SCAN_FOOL_PEAK",
            txHandshake: txOK,
            rxHandshake: rxOK,
            reading: foolPeak,
            library: library,
            thresholds: thresholds,
            mode: .quickScan1
        )

        XCTAssertEqual(receiptDecision, directDecision)
        XCTAssertNotEqual(receipt.finalDisposition, .identified)
        XCTAssertNotEqual(receiptDecision?.identifiedLabel, "Water")
        XCTAssertEqual(library.libraryHashSHA256, libHashBefore)
        XCTAssertEqual(thresholds.configurationHashSHA256, thHashBefore)
        let waterRow = receipt.compatibleProfilesSearched.first(where: { $0.profileID == "WATER_PRO" })
        XCTAssertNotNil(waterRow)
        XCTAssertFalse(waterRow?.criticalFailures.isEmpty ?? true)
    }
}
