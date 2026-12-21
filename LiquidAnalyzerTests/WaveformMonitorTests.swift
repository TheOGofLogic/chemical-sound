import Foundation
import XCTest
@testable import LiquidAnalyzer

final class WaveformMonitorTests: XCTestCase {

    private func makeSine(frequencyHz: Double, amplitude: Float, sampleRateHz: Double = 48_000.0, count: Int = 2_048) -> [Float] {
        (0..<count).map { idx in
            let t = Double(idx) / sampleRateHz
            return amplitude * Float(sin(2.0 * .pi * frequencyHz * t))
        }
    }

    private func makeRecord(
        tx: [Float],
        rx: [Float],
        sampleRateHz: Double = 48_000.0,
        preRollFrames: Int = 0,
        tempInsignia: TemperatureInsigniaAssessment? = nil
    ) -> WaveformMonitorCaptureRecord {
        WaveformMonitorCaptureRecord(
            runID: "TEST_RUN_001",
            sampleID: "TEST_SAMPLE_01",
            appVersion: "0.9.0 (45)",
            sampleRateHz: sampleRateHz,
            channelCount: 1,
            txReferenceID: "SYNTH_TX_REF",
            txReferenceSHA256: WaveformMonitorCaptureRecord.floatArraySHA256(tx),
            txSamples: tx,
            rxSamples: rx,
            preRollFrames: preRollFrames,
            temperatureInsignia: tempInsignia
        )
    }

    func testSentVsReturnedMetricsWithDeterministicSineAndNyquistBound() {
        let tx = makeSine(frequencyHz: 4_000.0, amplitude: 0.80)
        let rx = makeSine(frequencyHz: 4_000.0, amplitude: 0.40)
        let record = makeRecord(tx: tx, rx: rx, sampleRateHz: 48_000.0)

        let snap = WaveformMonitorDSP.analyze(record: record, displayScale: .rawFullScale)

        XCTAssertNil(snap.rxUnavailableReason)
        XCTAssertNil(snap.spectrumUnavailableReason)
        XCTAssertEqual(snap.metrics.digitalTXPeakFS ?? -1, 0.80, accuracy: 0.01)
        XCTAssertEqual(snap.metrics.recordedRXPeakFS ?? -1, 0.40, accuracy: 0.01)
        XCTAssertEqual(snap.metrics.digitalTXRMSFS ?? -1, 0.80 / sqrt(2.0), accuracy: 0.01)
        XCTAssertEqual(snap.metrics.recordedRXRMSFS ?? -1, 0.40 / sqrt(2.0), accuracy: 0.01)
        XCTAssertEqual(snap.metrics.relativeRXToTXLevelDB ?? 0.0, -6.0206, accuracy: 0.15)
        XCTAssertFalse(snap.metrics.isRXClipped)
        XCTAssertEqual(snap.metrics.rxClippingFraction, 0.0, accuracy: 1e-9)
        XCTAssertEqual(snap.metrics.nyquistHz, 24_000.0, accuracy: 1e-6)
        XCTAssertTrue(snap.rxSpectrum.allSatisfy { $0.frequencyHz <= 24_000.0 + 1e-6 })
        XCTAssertEqual(snap.rxSpectrum.first?.frequencyHz ?? -1, 0.0, accuracy: 1e-6)
        XCTAssertEqual(snap.rxSpectrum.last?.frequencyHz ?? -1, 24_000.0, accuracy: 1e-6)
        XCTAssertEqual(snap.diagnosticComparison.timeOfFlightDisplay, "UNAVAILABLE (P2-G0 NOT_RUN)")
    }

    func testZeroInputAndInsufficientBufferFailClosed() {
        let tx = makeSine(frequencyHz: 4_000.0, amplitude: 0.60, count: 1_024)
        let zeroRX = [Float](repeating: 0.0, count: 1_024)
        let zeroSnap = WaveformMonitorDSP.analyze(record: makeRecord(tx: tx, rx: zeroRX))

        XCTAssertEqual(zeroSnap.rxUnavailableReason, "ZERO_AMPLITUDE_RX_BUFFER")
        XCTAssertNotNil(zeroSnap.spectrumUnavailableReason)
        XCTAssertNil(zeroSnap.metrics.relativeRXToTXLevelDB)
        XCTAssertNil(zeroSnap.metrics.snrDB)
        XCTAssertEqual(zeroSnap.diagnosticComparison.observationalSummary, .unavailable)

        let shortRX: [Float] = [0.1, -0.1, 0.05]
        let shortSnap = WaveformMonitorDSP.analyze(record: makeRecord(tx: tx, rx: shortRX))
        XCTAssertEqual(shortSnap.spectrumUnavailableReason, "INSUFFICIENT_BUFFER_FOR_FFT")
        XCTAssertTrue(shortSnap.rxSpectrum.isEmpty)
        XCTAssertTrue(shortSnap.insertionLossCurve.isEmpty)
    }

    func testClippingDetectionAndMarkerFlagging() {
        let tx = makeSine(frequencyHz: 3_000.0, amplitude: 0.50, count: 512)
        var rx = makeSine(frequencyHz: 3_000.0, amplitude: 0.30, count: 512)
        rx[100] = 1.0
        rx[101] = -1.0
        rx[102] = 0.9995

        let snap = WaveformMonitorDSP.analyze(record: makeRecord(tx: tx, rx: rx), maxDisplayBins: 128)
        XCTAssertTrue(snap.metrics.isRXClipped)
        XCTAssertEqual(snap.metrics.rxClippedSampleCount, 3)
        XCTAssertEqual(snap.metrics.rxClippingFraction, 3.0 / 512.0, accuracy: 1e-6)
        XCTAssertTrue(snap.rxTimeSeries.contains(where: { $0.isClipped }))
        XCTAssertTrue(snap.diagnosticComparison.criticalFailureFlags.contains("RX_CLIPPING_DETECTED"))
    }

    func testInsertionLossFormulaAndInvalidLogBinsHandledExplicitly() {
        let tx = makeSine(frequencyHz: 4_000.0, amplitude: 0.80, count: 2_048)
        let rx = makeSine(frequencyHz: 4_000.0, amplitude: 0.40, count: 2_048)
        let lib = WaveformLibraryReference(
            id: "LIB_TEST",
            displayName: "Test Ref",
            sampleRateHz: 48_000.0,
            attenuationFrequenciesHz: [4_000.0],
            attenuationMeanLossDB: [6.0],
            attenuationStdDB: [0.5]
        )

        let snap = WaveformMonitorDSP.analyze(record: makeRecord(tx: tx, rx: rx), libraryReference: lib)
        // Find usable bin nearest 4000 Hz
        let near4k = snap.insertionLossCurve.min(by: { abs($0.frequencyHz - 4_000.0) < abs($1.frequencyHz - 4_000.0) })
        XCTAssertNotNil(near4k)
        XCTAssertEqual(near4k?.isUsable, true)
        XCTAssertEqual(near4k?.insertionLossDB ?? -99, 6.0206, accuracy: 0.25)

        // Quiet distant bins should fail cleanly with explicit unusableReason instead of fabricating log ratios
        XCTAssertTrue(snap.insertionLossCurve.contains(where: { !$0.isUsable && $0.unusableReason != nil }))
        XCTAssertGreaterThan(snap.metrics.usableBinCount, 0)
        XCTAssertLessThan(snap.metrics.usableBinCount, snap.metrics.totalBinCount)
    }

    func testSampleRateMismatchAndMissingLibraryFailClosedWithoutStretching() {
        let tx = makeSine(frequencyHz: 2_500.0, amplitude: 0.5, sampleRateHz: 48_000.0, count: 1_024)
        let rx = makeSine(frequencyHz: 2_500.0, amplitude: 0.25, sampleRateHz: 48_000.0, count: 1_024)
        let mismatchLib = WaveformLibraryReference(
            id: "LIB_44K",
            displayName: "44.1 kHz Mismatch",
            sampleRateHz: 44_100.0,
            representativeWaveform: [0.1, 0.2, 0.3, 0.4]
        )

        let mismatchSnap = WaveformMonitorDSP.analyze(record: makeRecord(tx: tx, rx: rx), libraryReference: mismatchLib)
        XCTAssertTrue(mismatchSnap.libraryTimeSeries.isEmpty)
        XCTAssertTrue(mismatchSnap.diagnosticComparison.alignmentStatusMessage?.contains("SAMPLE_RATE_MISMATCH") == true)
        XCTAssertNil(mismatchSnap.diagnosticComparison.waveformShapeSimilarity)

        let emptyLib = WaveformLibraryReference(id: "EMPTY_LIB", displayName: "Empty Ref", sampleRateHz: 48_000.0)
        let emptySnap = WaveformMonitorDSP.analyze(record: makeRecord(tx: tx, rx: rx), libraryReference: emptyLib)
        XCTAssertEqual(emptySnap.diagnosticComparison.alignmentStatusMessage, "LIBRARY_PROFILE_MISSING_WAVEFORM_AND_SPECTRUM")
        XCTAssertEqual(emptySnap.diagnosticComparison.observationalSummary, .unresolved)
    }

    @MainActor
    func testDisplayNormalizationPreservesRawSamplesAndSHA256AcrossExport() {
        let tx = makeSine(frequencyHz: 3_000.0, amplitude: 0.60, count: 512)
        let rx = makeSine(frequencyHz: 3_000.0, amplitude: 0.20, count: 512)
        let record = makeRecord(tx: tx, rx: rx)
        let originalSHA = record.rxSamplesSHA256

        let controller = WaveformMonitorLiveController(initialRecord: record)
        controller.displayScaleMode = .displayNormalized
        controller.alignMode = .peakCorrelationLandmark

        XCTAssertEqual(controller.currentRecord.rxSamplesSHA256, originalSHA)
        XCTAssertEqual(controller.currentRecord.rxSamples, rx)
        XCTAssertEqual(controller.snapshot.preservedRXSHA256, originalSHA)

        let maxNormalizedRX = controller.snapshot.rxTimeSeries.map { abs($0.maxVal) }.max() ?? 0.0
        XCTAssertEqual(maxNormalizedRX, 1.0, accuracy: 0.05)

        let bundle = controller.exportBundle()
        XCTAssertEqual(bundle.captureRecord.rxSamplesSHA256, originalSHA)
        XCTAssertEqual(bundle.captureRecord.rxSamples, rx)
        XCTAssertEqual(bundle.displayScaleAtExport, .displayNormalized)
    }

    @MainActor
    func testMonitorLifecycleStatesAndBoundedRingBuffer() async {
        let tx = makeSine(frequencyHz: 3_000.0, amplitude: 0.5, count: 512)
        let record = makeRecord(tx: tx, rx: [])
        let controller = WaveformMonitorLiveController(
            initialRecord: record,
            ringCapacityFrames: 512,
            permissionRequester: { false }
        )

        XCTAssertEqual(controller.lifecycleState, .idle)
        await controller.startMonitoring()
        if case .permissionDenied = controller.lifecycleState {
            // expected
        } else {
            XCTFail("Expected .permissionDenied when mic permission returns false, got \(controller.lifecycleState)")
        }

        controller.simulateRouteOrInterruptionEvent("Route changed")
        XCTAssertEqual(controller.lifecycleState, .interrupted("Route changed"))

        controller.stopMonitoring()
        XCTAssertEqual(controller.lifecycleState, .stopped)

        // Bounded ring buffer maintains exact capacity ceiling across repeated pushes
        let ring = BoundedMonitorRingBuffer(capacity: 512)
        for batchIdx in 0..<10 {
            let chunk = [Float](repeating: Float(batchIdx), count: 256)
            ring.appendArray(chunk)
        }
        let snap = ring.snapshot()
        XCTAssertEqual(snap.samples.count, 512)
        XCTAssertGreaterThan(snap.overwrittenFrames, 0)
        XCTAssertEqual(snap.samples.last, 9.0)
    }

    @MainActor
    func testMonitorReadOnlyCannotModifyLibraryComparatorDecisionsOrThresholds() throws {
        let thresholds = AppliedThresholds(
            thresholdSetID: "FROZEN_MONITOR_GUARD_TEST",
            thresholdVersion: "1.0.0",
            frozenAtISO: "2026-12-11T00:00:00Z"
        )
        let waterProfile = LiquidProfile(
            profileID: "WATER_FROZEN",
            liquidLabel: "Water",
            featureDistributions: [
                "resonance_frequency_hz": GaussianFeatureDistribution(mean: 40_000.0, standardDeviation: 400.0, weight: 0.25),
                "peak_frequency_hz": GaussianFeatureDistribution(mean: 40_000.0, standardDeviation: 400.0, weight: 0.25),
                "normalized_amplitude": GaussianFeatureDistribution(mean: 1.0, standardDeviation: 0.1, weight: 0.25),
                "time_of_flight_seconds": GaussianFeatureDistribution(mean: 0.00059, standardDeviation: 0.000005, weight: 0.25)
            ]
        )
        let library = LiquidProfileLibrary(libraryID: "LIB_READONLY_TEST", profiles: [waterProfile])
        let reading = LiquidReading(
            readingID: "IMMUTABLE_READ",
            temperatureC: 20.0,
            resonanceFrequencyHz: 40_050.0,
            peakFrequencyHz: 40_020.0,
            transmittedAmplitude: 1.0,
            receivedAmplitude: 0.99,
            insertionLossDB: 0.1,
            timeOfFlightSeconds: 0.00059,
            waveformShapeScore: 0.96,
            thermalResponse: ThermalResponseFingerprint(),
            snrDB: 25.0
        )

        let decisionBefore = LiquidLibraryComparator.evaluateSingleReading(
            reading: reading,
            library: library,
            thresholds: thresholds,
            mode: .quickScan1
        )
        let libraryHashBefore = library.libraryHashSHA256
        let thresholdHashBefore = thresholds.configurationHashSHA256

        let tx = makeSine(frequencyHz: 4_000.0, amplitude: 0.75, count: 1_024)
        let rx = makeSine(frequencyHz: 4_000.0, amplitude: 0.35, count: 1_024)
        let monitorController = WaveformMonitorLiveController(
            initialRecord: makeRecord(tx: tx, rx: rx),
            libraryReferences: WaveformMonitorLiveController.defaultLibraryReferences()
        )
        monitorController.displayScaleMode = .displayNormalized
        monitorController.alignMode = .peakCorrelationLandmark
        _ = monitorController.exportBundle()

        let decisionAfter = LiquidLibraryComparator.evaluateSingleReading(
            reading: reading,
            library: library,
            thresholds: thresholds,
            mode: .quickScan1
        )

        XCTAssertEqual(decisionBefore, decisionAfter)
        XCTAssertEqual(library.libraryHashSHA256, libraryHashBefore)
        XCTAssertEqual(thresholds.configurationHashSHA256, thresholdHashBefore)
    }

    func testExactScanTXRXPairingPreventsCrossScanAndGenericSubstitution() {
        let store = WaveformScanPairStore(capacity: 20)
        let scan16ID = UUID()
        let scan17ID = UUID()

        let tx16 = makeSine(frequencyHz: 2_000.0, amplitude: 0.70, count: 512)
        let rx16 = makeSine(frequencyHz: 2_000.0, amplitude: 0.35, count: 512)
        let tx17 = makeSine(frequencyHz: 5_000.0, amplitude: 0.85, count: 512)
        let rx17 = makeSine(frequencyHz: 5_000.0, amplitude: 0.42, count: 512)

        let rec16 = WaveformMonitorCaptureRecord(
            id: scan16ID,
            runID: "R1_20X_TEST",
            sampleID: "SCAN_0016",
            scanSequenceNumber: 16,
            batchScanIndex: 16,
            appVersion: "0.9.0 (45)",
            sampleRateHz: 48_000.0,
            txReferenceID: "SIG_ESS_v1",
            txReferenceSHA256: "SHA_16",
            txBufferProvenance: .scheduledExactScanBuffer,
            txScheduledStartUptimeSec: 100.00,
            txScheduledEndUptimeSec: 100.25,
            txSamples: tx16,
            rxSamples: rx16
        )
        let rec17 = WaveformMonitorCaptureRecord(
            id: scan17ID,
            runID: "R1_20X_TEST",
            sampleID: "SCAN_0017",
            scanSequenceNumber: 17,
            batchScanIndex: 17,
            appVersion: "0.9.0 (45)",
            sampleRateHz: 48_000.0,
            txReferenceID: "SIG_ESS_v1",
            txReferenceSHA256: "SHA_17",
            txBufferProvenance: .scheduledExactScanBuffer,
            txScheduledStartUptimeSec: 101.20,
            txScheduledEndUptimeSec: 101.45,
            txSamples: tx17,
            rxSamples: rx17
        )

        store.store(rec16)
        store.store(rec17)

        // Exact 1:1 retrieval by scanID & runID returns matched scan buffers without cross-scan leakage
        let loaded16 = store.record(forScanID: scan16ID, expectedRunID: "R1_20X_TEST", idlePreviewBuilder: { WaveformMonitorCaptureRecord.missingRawCapture(forScanID: UUID(), runID: "", sampleID: "", scanSequenceNumber: nil, batchScanIndex: nil, appVersion: "", geometryCondition: nil, temperatureInsignia: nil) })
        let loaded17 = store.record(forScanID: scan17ID, expectedRunID: "R1_20X_TEST", idlePreviewBuilder: { WaveformMonitorCaptureRecord.missingRawCapture(forScanID: UUID(), runID: "", sampleID: "", scanSequenceNumber: nil, batchScanIndex: nil, appVersion: "", geometryCondition: nil, temperatureInsignia: nil) })

        XCTAssertEqual(loaded16.id, scan16ID)
        XCTAssertEqual(loaded16.txSamples, tx16)
        XCTAssertEqual(loaded16.rxSamples, rx16)
        XCTAssertEqual(loaded17.id, scan17ID)
        XCTAssertEqual(loaded17.txSamples, tx17)
        XCTAssertEqual(loaded17.rxSamples, rx17)
        XCTAssertNotEqual(loaded16.capturePairDigestSHA256, loaded17.capturePairDigestSHA256)

        // Provenance check fails if expectedScanID or expectedRunID mismatches, or if TX timestamps invert
        XCTAssertTrue(rec17.verifyPairIntegrity(expectedScanID: scan17ID, expectedRunID: "R1_20X_TEST"))
        XCTAssertFalse(rec17.verifyPairIntegrity(expectedScanID: scan16ID, expectedRunID: "R1_20X_TEST"))
        XCTAssertFalse(rec17.verifyPairIntegrity(expectedScanID: scan17ID, expectedRunID: "WRONG_RUN"))

        let invertedUptime = WaveformMonitorCaptureRecord(
            id: UUID(),
            runID: "R1_20X_TEST",
            sampleID: "SCAN_BAD_TIME",
            appVersion: "0.9.0 (45)",
            sampleRateHz: 48_000.0,
            txReferenceID: "SIG_ESS_v1",
            txReferenceSHA256: "SHA_BAD",
            txBufferProvenance: .scheduledExactScanBuffer,
            txScheduledStartUptimeSec: 200.5,
            txScheduledEndUptimeSec: 200.1,
            txSamples: tx17,
            rxSamples: rx17
        )
        let badSnap = WaveformMonitorDSP.analyze(record: invertedUptime)
        XCTAssertEqual(badSnap.rxUnavailableReason, "TX_RX_PAIR_INTEGRITY_MISMATCH")
        XCTAssertTrue(badSnap.rxSpectrum.isEmpty)
        XCTAssertTrue(badSnap.insertionLossCurve.isEmpty)
    }

    func testUncachedHistoricalScanFailsClosedInsteadOfSubstitutingLatestOrGenericTX() {
        let store = WaveformScanPairStore(capacity: 1)
        let oldScanID = UUID()
        let newerScanID = UUID()

        let oldRec = WaveformMonitorCaptureRecord(
            id: oldScanID,
            runID: "RUN_A",
            sampleID: "SCAN_0001",
            appVersion: "0.9.0 (45)",
            sampleRateHz: 48_000.0,
            txReferenceID: "SIG_ESS_v1",
            txReferenceSHA256: "SHA_OLD",
            txBufferProvenance: .scheduledExactScanBuffer,
            txSamples: makeSine(frequencyHz: 2_000.0, amplitude: 0.5, count: 256),
            rxSamples: makeSine(frequencyHz: 2_000.0, amplitude: 0.2, count: 256)
        )
        let newRec = WaveformMonitorCaptureRecord(
            id: newerScanID,
            runID: "RUN_A",
            sampleID: "SCAN_0002",
            appVersion: "0.9.0 (45)",
            sampleRateHz: 48_000.0,
            txReferenceID: "SIG_ESS_v1",
            txReferenceSHA256: "SHA_NEW",
            txBufferProvenance: .scheduledExactScanBuffer,
            txSamples: makeSine(frequencyHz: 4_000.0, amplitude: 0.8, count: 256),
            rxSamples: makeSine(frequencyHz: 4_000.0, amplitude: 0.4, count: 256)
        )
        store.store(oldRec)
        store.store(newRec)

        // Evicted scan MUST fail closed rather than borrowing newerScanID's TX/RX buffers!
        let lookedUpOld = store.record(
            forScanID: oldScanID,
            expectedRunID: "RUN_A",
            sampleID: "SCAN_0001",
            scanSequenceNumber: 1,
            batchScanIndex: 1,
            idlePreviewBuilder: { newRec }
        )
        XCTAssertEqual(lookedUpOld.id, oldScanID)
        XCTAssertEqual(lookedUpOld.txBufferProvenance, .unavailableMissingRawCapture)
        XCTAssertTrue(lookedUpOld.txSamples.isEmpty)
        XCTAssertTrue(lookedUpOld.rxSamples.isEmpty)

        let snap = WaveformMonitorDSP.analyze(record: lookedUpOld)
        XCTAssertEqual(snap.rxUnavailableReason, "PAIRED_RAW_BUFFERS_UNAVAILABLE_NO_SUBSTITUTION")
        XCTAssertEqual(snap.diagnosticComparison.observationalSummary, .unavailable)
    }

    func testRXBoundaryIdenticalProducesZeroDifferenceAndMatchingDigests() {
        let tx = makeSine(frequencyHz: 4_000.0, amplitude: 0.8, count: 512)
        let rx = makeSine(frequencyHz: 2_400.0, amplitude: 0.25, count: 512)
        let rec = WaveformMonitorCaptureRecord(
            runID: "TEST_3A_IDENTICAL",
            sampleID: "SCAN_0001",
            appVersion: "0.9.0 (46)",
            sampleRateHz: 48_000.0,
            txReferenceID: "SIG_ESS_v1",
            txReferenceSHA256: WaveformMonitorCaptureRecord.floatArraySHA256(tx),
            txSamples: tx,
            rxSamples: rx,
            rxAnalyzedSamples: rx,
            rxAnalyzedSampleRateHz: 48_000.0
        )

        let snap = WaveformMonitorDSP.analyze(record: rec)
        let b = snap.rxBoundaryComparison
        XCTAssertEqual(b.status, .identical)
        XCTAssertEqual(b.capturedSampleCount, 512)
        XCTAssertEqual(b.analyzedSampleCount, 512)
        XCTAssertEqual(b.sampleRateHz, 48_000.0, accuracy: 1e-6)
        XCTAssertEqual(b.analyzedSampleRateHz ?? -1, 48_000.0, accuracy: 1e-6)
        XCTAssertEqual(b.capturedSHA256, b.analyzedSHA256)
        XCTAssertNil(b.firstMismatchSampleIndex)
        XCTAssertEqual(b.maxAbsoluteDifference ?? -1, 0.0, accuracy: 1e-12)
        XCTAssertFalse(snap.rxDifferenceBoundarySeries.isEmpty)
        XCTAssertTrue(snap.rxDifferenceBoundarySeries.allSatisfy { $0.minVal == 0.0 && $0.maxVal == 0.0 })
    }

    func testRXBoundaryMismatchesReportExactSampleIndexCountAndMaxDifference() {
        let tx = makeSine(frequencyHz: 4_000.0, amplitude: 0.8, count: 256)
        let rx = makeSine(frequencyHz: 2_400.0, amplitude: 0.30, count: 256)

        // Case A: Truncated reload (count mismatch, matching prefix) -> firstMismatchSampleIndex == 200
        let truncated = Array(rx.prefix(200))
        let truncRec = WaveformMonitorCaptureRecord(
            runID: "TEST_3A_TRUNC",
            sampleID: "SCAN_0002",
            appVersion: "0.9.0 (46)",
            sampleRateHz: 48_000.0,
            txReferenceID: "SIG_ESS_v1",
            txReferenceSHA256: WaveformMonitorCaptureRecord.floatArraySHA256(tx),
            txSamples: tx,
            rxSamples: rx,
            rxAnalyzedSamples: truncated,
            rxAnalyzedSampleRateHz: 48_000.0
        )
        let truncSnap = WaveformMonitorDSP.analyze(record: truncRec)
        XCTAssertEqual(truncSnap.rxBoundaryComparison.status, .mismatch)
        XCTAssertEqual(truncSnap.rxBoundaryComparison.capturedSampleCount, 256)
        XCTAssertEqual(truncSnap.rxBoundaryComparison.analyzedSampleCount, 200)
        XCTAssertEqual(truncSnap.rxBoundaryComparison.firstMismatchSampleIndex, 200)
        XCTAssertGreaterThan(truncSnap.rxBoundaryComparison.maxAbsoluteDifference ?? 0.0, 0.01)
        XCTAssertNotEqual(truncSnap.rxBoundaryComparison.capturedSHA256, truncSnap.rxBoundaryComparison.analyzedSHA256)

        // Case B: Sample value drift at exact index 42
        var drifted = rx
        drifted[42] += 0.025
        let driftRec = WaveformMonitorCaptureRecord(
            runID: "TEST_3A_DRIFT",
            sampleID: "SCAN_0003",
            appVersion: "0.9.0 (46)",
            sampleRateHz: 48_000.0,
            txReferenceID: "SIG_ESS_v1",
            txReferenceSHA256: WaveformMonitorCaptureRecord.floatArraySHA256(tx),
            txSamples: tx,
            rxSamples: rx,
            rxAnalyzedSamples: drifted,
            rxAnalyzedSampleRateHz: 48_000.0
        )
        let driftSnap = WaveformMonitorDSP.analyze(record: driftRec)
        XCTAssertEqual(driftSnap.rxBoundaryComparison.status, .mismatch)
        XCTAssertEqual(driftSnap.rxBoundaryComparison.firstMismatchSampleIndex, 42)
        XCTAssertEqual(driftSnap.rxBoundaryComparison.maxAbsoluteDifference ?? -1, 0.025, accuracy: 1e-5)

        // Case C: Missing post-reload RX array -> UNAVAILABLE (no silent substitution)
        let unattachedSnap = WaveformMonitorDSP.analyze(record: makeRecord(tx: tx, rx: rx))
        XCTAssertEqual(unattachedSnap.rxBoundaryComparison.status, .unavailable)
        XCTAssertNil(unattachedSnap.rxBoundaryComparison.analyzedSampleCount)
        XCTAssertTrue(unattachedSnap.rxAnalyzedBoundarySeries.isEmpty)
        XCTAssertTrue(unattachedSnap.rxDifferenceBoundarySeries.isEmpty)
    }

    func testRXBoundaryStorageRoundTripWriteCommitAndReadBack() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("la_test3a_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = AcquisitionStore(rootDirectoryURL: tempRoot)
        let rxCaptured = makeSine(frequencyHz: 2_336.5, amplitude: 0.18, sampleRateHz: 48_000.0, count: 27_000)
        let sessionID = "TEST_3A_SESS"
        let sampleID = "SCAN_0001"
        let tempURL = try await store.temporaryRecordingURL(sessionID: sessionID, sampleID: sampleID, repetition: 1)

        try WarmBatchAudioEngine.writeLosslessMonoWAV(
            samples: rxCaptured,
            sampleRateHz: 48_000.0,
            to: tempURL
        )
        let committed = try await store.commitRecordingFile(
            temporaryURL: tempURL,
            sessionID: sessionID,
            sampleID: sampleID,
            repetition: 1
        )
        let reloaded = try OnDeviceAcousticClassifier.readMonoFloatSamplesAndRate(from: committed.finalURL)

        let captureID = UUID()
        let capturedDesc = SignalHandoffStageDescriptor(waveformID: sampleID, samples: rxCaptured, sampleRateHz: 48_000.0)
        let analyzedDesc = SignalHandoffStageDescriptor(waveformID: sampleID, samples: reloaded.samples, sampleRateHz: reloaded.sampleRateHz)
        let handshake = SignalHandshakeEvaluator.verifyRXLibraryHandshake(
            captureID: captureID,
            runID: "TEST_3A_ROUNDTRIP",
            expectedCaptureID: captureID,
            expectedRunID: "TEST_3A_ROUNDTRIP",
            rxCaptured: capturedDesc,
            rxAnalyzed: analyzedDesc,
            rxLibraryInput: analyzedDesc,
            reading: nil
        )
        let rec = WaveformMonitorCaptureRecord(
            id: captureID,
            runID: "TEST_3A_ROUNDTRIP",
            sampleID: sampleID,
            appVersion: "0.9.0 (46)",
            sampleRateHz: 48_000.0,
            txReferenceID: "SIG_ESS_v1",
            txReferenceSHA256: "SYNTH",
            txSamples: [],
            rxSamples: rxCaptured,
            rxAnalyzedSamples: reloaded.samples,
            rxAnalyzedSampleRateHz: reloaded.sampleRateHz,
            rxHandshake: handshake
        )
        let snap = WaveformMonitorDSP.analyze(record: rec)
        XCTAssertTrue(handshake.isVerified, "Expected clean Float32 WAV round-trip but got: \(handshake.failureReasons)")
        XCTAssertEqual(snap.rxBoundaryComparison.status, .identical)
        XCTAssertEqual(snap.rxBoundaryComparison.capturedSampleCount, 27_000)
        XCTAssertEqual(snap.rxBoundaryComparison.analyzedSampleCount, 27_000)
        XCTAssertEqual(snap.rxBoundaryComparison.sampleRateHz, 48_000.0, accuracy: 1e-6)
        XCTAssertEqual(snap.rxBoundaryComparison.analyzedSampleRateHz ?? -1, 48_000.0, accuracy: 1e-6)
        XCTAssertEqual(snap.rxBoundaryComparison.capturedSHA256, snap.rxBoundaryComparison.analyzedSHA256)
        XCTAssertNil(snap.rxBoundaryComparison.firstMismatchSampleIndex)
        XCTAssertEqual(snap.rxBoundaryComparison.maxAbsoluteDifference ?? -1, 0.0, accuracy: 1e-12)
        XCTAssertTrue(snap.rxDifferenceBoundarySeries.allSatisfy { $0.minVal == 0.0 && $0.maxVal == 0.0 })
    }

    func testRXBoundaryStorageRoundTripAcrossAlignedAndUnalignedBlockLengths() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("la_test3a_bounds_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = AcquisitionStore(rootDirectoryURL: tempRoot)
        let boundaryCases: [(count: Int, sampleRateHz: Double)] = [
            (1, 48_000.0),
            (1_023, 48_000.0),
            (1_024, 48_000.0),
            (1_025, 48_000.0),
            (26_624, 48_000.0),
            (27_000, 48_000.0),
            (48_000, 48_000.0),
            (27_137, 44_100.0)
        ]

        for (idx, tc) in boundaryCases.enumerated() {
            let rxCaptured = makeSine(frequencyHz: 2_336.5, amplitude: 0.22, sampleRateHz: tc.sampleRateHz, count: tc.count)
            let sessionID = "TEST_3A_BOUNDS"
            let sampleID = String(format: "BOUND_%02d", idx + 1)
            let tempURL = try await store.temporaryRecordingURL(sessionID: sessionID, sampleID: sampleID, repetition: 1)

            try WarmBatchAudioEngine.writeLosslessMonoWAV(
                samples: rxCaptured,
                sampleRateHz: tc.sampleRateHz,
                to: tempURL
            )
            let committed = try await store.commitRecordingFile(
                temporaryURL: tempURL,
                sessionID: sessionID,
                sampleID: sampleID,
                repetition: 1
            )
            let reloaded = try OnDeviceAcousticClassifier.readMonoFloatSamplesAndRate(from: committed.finalURL)

            XCTAssertEqual(reloaded.samples.count, tc.count, "Sample count mismatch for case \(tc)")
            XCTAssertEqual(reloaded.sampleRateHz, tc.sampleRateHz, accuracy: 1e-6, "Rate mismatch for case \(tc)")
            for sIdx in 0..<tc.count {
                XCTAssertEqual(
                    reloaded.samples[sIdx].bitPattern,
                    rxCaptured[sIdx].bitPattern,
                    "Float32 bitPattern mismatch at sample \(sIdx) for case \(tc)"
                )
            }

            let captureID = UUID()
            let capturedDesc = SignalHandoffStageDescriptor(waveformID: sampleID, samples: rxCaptured, sampleRateHz: tc.sampleRateHz)
            let analyzedDesc = SignalHandoffStageDescriptor(waveformID: sampleID, samples: reloaded.samples, sampleRateHz: reloaded.sampleRateHz)
            let handshake = SignalHandshakeEvaluator.verifyRXLibraryHandshake(
                captureID: captureID,
                runID: "TEST_3A_BOUNDS",
                expectedCaptureID: captureID,
                expectedRunID: "TEST_3A_BOUNDS",
                rxCaptured: capturedDesc,
                rxAnalyzed: analyzedDesc,
                rxLibraryInput: analyzedDesc,
                reading: nil
            )
            XCTAssertTrue(handshake.isVerified, "Case \(tc) failed handshake: \(handshake.failureReasons)")

            let rec = WaveformMonitorCaptureRecord(
                id: captureID,
                runID: "TEST_3A_BOUNDS",
                sampleID: sampleID,
                appVersion: "0.9.0 (46)",
                sampleRateHz: tc.sampleRateHz,
                txReferenceID: "SIG_ESS_v1",
                txReferenceSHA256: "SYNTH",
                txSamples: [],
                rxSamples: rxCaptured,
                rxAnalyzedSamples: reloaded.samples,
                rxAnalyzedSampleRateHz: reloaded.sampleRateHz,
                rxHandshake: handshake
            )
            let snap = WaveformMonitorDSP.analyze(record: rec)
            let b = snap.rxBoundaryComparison
            XCTAssertEqual(b.status, .identical, "Case \(tc) failed Test 3A status")
            XCTAssertEqual(b.capturedSampleCount, tc.count)
            XCTAssertEqual(b.analyzedSampleCount, tc.count)
            XCTAssertEqual(b.capturedSHA256, b.analyzedSHA256)
            XCTAssertNil(b.firstMismatchSampleIndex)
            XCTAssertEqual(b.maxAbsoluteDifference ?? -1, 0.0, accuracy: 1e-12)
            XCTAssertFalse(snap.rxDifferenceBoundarySeries.isEmpty)
            XCTAssertTrue(snap.rxDifferenceBoundarySeries.allSatisfy { $0.minVal == 0.0 && $0.maxVal == 0.0 })
        }
    }

    func testRXBoundaryStorageReaderFailsClosedOnTruncatedWAVFile() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("la_test3a_trunc_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let wavURL = tempDir.appendingPathComponent("truncated.wav")
        let samples = makeSine(frequencyHz: 2_336.5, amplitude: 0.25, sampleRateHz: 48_000.0, count: 2_048)
        try WarmBatchAudioEngine.writeLosslessMonoWAV(samples: samples, sampleRateHz: 48_000.0, to: wavURL)

        let fullData = try Data(contentsOf: wavURL)
        XCTAssertEqual(fullData.count, 56 + 2_048 * 4)

        // Frame-aligned (-400 B = 100 frames), non-4B-multiple / mixed (-364 B = 91 frames), and sub-frame (-1 B) truncations all fail closed
        for cutBytes in [400, 364, 1] {
            let truncatedData = fullData.prefix(max(56, fullData.count - cutBytes))
            try Data(truncatedData).write(to: wavURL, options: [.atomic])
            XCTAssertThrowsError(
                try OnDeviceAcousticClassifier.readMonoFloatSamplesAndRate(from: wavURL),
                "Expected fail-closed throw when \(cutBytes) bytes are truncated from WAV"
            )
        }
    }

    func testRXBoundaryByteLevelContainerAndSingleBitCorruptionHandshake() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("la_test3a_bytes_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let wavURL = tempDir.appendingPathComponent("byte_exact.wav")
        let rxCaptured = makeSine(frequencyHz: 2_336.5, amplitude: 0.25, sampleRateHz: 48_000.0, count: 512)
        try WarmBatchAudioEngine.writeLosslessMonoWAV(samples: rxCaptured, sampleRateHz: 48_000.0, to: wavURL)

        var diskBytes = try Data(contentsOf: wavURL)
        XCTAssertEqual(diskBytes.count, 56 + 512 * 4)
        XCTAssertEqual(String(decoding: diskBytes[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: diskBytes[8..<12], as: UTF8.self), "WAVE")
        XCTAssertEqual(String(decoding: diskBytes[12..<16], as: UTF8.self), "fmt ")
        XCTAssertEqual(String(decoding: diskBytes[36..<40], as: UTF8.self), "fact")
        XCTAssertEqual(String(decoding: diskBytes[48..<52], as: UTF8.self), "data")

        // Verify disk Float32 payload bytes [56...] match memory samples bit-for-bit
        var expectedPayload = Data(capacity: rxCaptured.count * 4)
        for sample in rxCaptured {
            var le = sample.bitPattern.littleEndian
            withUnsafeBytes(of: &le) { expectedPayload.append(contentsOf: $0) }
        }
        XCTAssertEqual(Data(diskBytes[56...]), expectedPayload)

        let cleanReloaded = try OnDeviceAcousticClassifier.readMonoFloatSamplesAndRate(from: wavURL)
        let captureID = UUID()
        let capturedDesc = SignalHandoffStageDescriptor(waveformID: "BYTE_TEST", samples: rxCaptured, sampleRateHz: 48_000.0)
        let cleanDesc = SignalHandoffStageDescriptor(waveformID: "BYTE_TEST", samples: cleanReloaded.samples, sampleRateHz: cleanReloaded.sampleRateHz)
        let cleanHandshake = SignalHandshakeEvaluator.verifyRXLibraryHandshake(
            captureID: captureID,
            runID: "TEST_3A_BYTE_CLEAN",
            expectedCaptureID: captureID,
            expectedRunID: "TEST_3A_BYTE_CLEAN",
            rxCaptured: capturedDesc,
            rxAnalyzed: cleanDesc,
            rxLibraryInput: cleanDesc,
            reading: nil
        )
        XCTAssertTrue(cleanHandshake.isVerified)

        // Flip 1 LSB bit in sample index 123 (byte 56 + 123 * 4) on disk; counts match, byte-level SHA-256 & index catch it
        let corruptedByteOffset = 56 + 123 * 4
        diskBytes[corruptedByteOffset] ^= 0x01
        try diskBytes.write(to: wavURL, options: [.atomic])

        let corruptedReloaded = try OnDeviceAcousticClassifier.readMonoFloatSamplesAndRate(from: wavURL)
        let corruptedDesc = SignalHandoffStageDescriptor(waveformID: "BYTE_TEST", samples: corruptedReloaded.samples, sampleRateHz: corruptedReloaded.sampleRateHz)
        let corruptedHandshake = SignalHandshakeEvaluator.verifyRXLibraryHandshake(
            captureID: captureID,
            runID: "TEST_3A_BYTE_FLIP",
            expectedCaptureID: captureID,
            expectedRunID: "TEST_3A_BYTE_FLIP",
            rxCaptured: capturedDesc,
            rxAnalyzed: corruptedDesc,
            rxLibraryInput: corruptedDesc,
            reading: nil
        )
        XCTAssertFalse(corruptedHandshake.isVerified)
        XCTAssertEqual(corruptedHandshake.failureReasons, ["RX_CAPTURE_VS_ANALYZED_SHA256_MISMATCH"])

        let rec = WaveformMonitorCaptureRecord(
            id: captureID,
            runID: "TEST_3A_BYTE_FLIP",
            sampleID: "BYTE_TEST",
            appVersion: "0.9.0 (46)",
            sampleRateHz: 48_000.0,
            txReferenceID: "SIG_ESS_v1",
            txReferenceSHA256: "SYNTH",
            txSamples: [],
            rxSamples: rxCaptured,
            rxAnalyzedSamples: corruptedReloaded.samples,
            rxAnalyzedSampleRateHz: corruptedReloaded.sampleRateHz,
            rxHandshake: corruptedHandshake
        )
        let snap = WaveformMonitorDSP.analyze(record: rec)
        XCTAssertEqual(snap.rxBoundaryComparison.status, .mismatch)
        XCTAssertEqual(snap.rxBoundaryComparison.firstMismatchSampleIndex, 123)
    }
}
