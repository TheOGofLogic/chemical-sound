import Foundation
import XCTest
@testable import LiquidAnalyzer

// LA-SELF-MEASURE-UI-001 regression tests (UI01–UI06).
// Deterministic software tests verifying the isolated Diagnostic Calibration Lab controller,
// W1/W3/W0/W2 support, failure preservation, WAV/CSV/JSON exports, and zero impact on the frozen classifier.
@MainActor
final class LASelfMeasureCalibrationLabTests: XCTestCase {
    private let rate = 48_000.0
    private let route = "BuiltInMic|BuiltInSpeaker"
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LA_SM_UI_Tests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    private func makeSyntheticCapture(
        signal: ProbeSignal,
        distanceMM: Double?,
        tempC: Double = 20.0,
        latencyMS: Double = 0.18,
        echoGain: Float = 0.08,
        addRinging: Bool = false,
        competingOffsetMM: Double? = nil,
        clipped: Bool = false
    ) -> ProbeCapture {
        let speed = ProbeMath.airSpeed(tempC)!
        let direct = 2000
        var data = [Float](repeating: 0, count: 6000)
        for i in signal.samples.indices {
            data[direct + i] += signal.samples[i] * 0.8
        }
        if addRinging {
            let tailStart = direct + signal.samples.count
            for k in 0..<140 {
                let t = Double(k) / rate
                data[tailStart + k] += Float(0.05 * exp(-t / 0.0012) * sin(2 * Double.pi * 3_400 * t))
            }
        }
        if let d = distanceMM {
            let delayMS = 2.0 * d / speed + latencyMS
            let off = Int((delayMS / 1000.0 * rate).rounded())
            for i in signal.samples.indices {
                data[direct + off + i] += signal.samples[i] * echoGain
            }
            if let mpMM = competingOffsetMM {
                let mpDelayMS = 2.0 * (d + mpMM) / speed + latencyMS
                let mpOff = Int((mpDelayMS / 1000.0 * rate).rounded())
                for i in signal.samples.indices {
                    data[direct + mpOff + i] += signal.samples[i] * (echoGain * 0.90)
                }
            }
        }
        if clipped {
            data[direct + 5] = 1.0
        }
        return ProbeCapture(
            samples: data,
            sampleRate: rate,
            routeID: route,
            timestamp: Date(timeIntervalSince1970: 1_798_600_000)
        )
    }

    func testUI01AllFourWaveformsConfiguredAndDirectSubRequiresOpenAirReference() {
        let ctrl = SelfMeasureCalibrationLabController(exportDirectoryURL: tempDir, thermalStateProvider: { "nominal" })
        XCTAssertEqual(DiagnosticProbeWaveform.allCases.count, 4)
        XCTAssertFalse(DiagnosticProbeWaveform.w1ShortRaw.requiresOpenAirReference)
        XCTAssertTrue(DiagnosticProbeWaveform.w3ShortSubtracted.requiresOpenAirReference)
        XCTAssertFalse(DiagnosticProbeWaveform.w0LongRaw.requiresOpenAirReference)
        XCTAssertTrue(DiagnosticProbeWaveform.w2LongSubtracted.requiresOpenAirReference)

        // Running W3 without an open-air reference must fail closed AND preserve the failed entry.
        ctrl.selectedWaveform = .w3ShortSubtracted
        ctrl.applyDefaultDistance(for: .anchor1)
        ctrl.ambientTempText = "20.0"
        let cap = makeSyntheticCapture(signal: DiagnosticProbeWaveform.w3ShortSubtracted.signal, distanceMM: 300)
        let entry = ctrl.ingestCapture(cap)
        XCTAssertEqual(entry.status, .insufficientEvidence)
        XCTAssertEqual(entry.reason, "OPEN_AIR_REFERENCE_REQUIRED")
        XCTAssertEqual(ctrl.entries.count, 1)
    }

    func testUI02W1TwoDistanceCalibrationAndHeldOut450mmValidationAndOpenAirControl() throws {
        let ctrl = SelfMeasureCalibrationLabController(exportDirectoryURL: tempDir, thermalStateProvider: { "nominal" })
        ctrl.selectedWaveform = .w1ShortRaw
        ctrl.ambientTempText = "20.0"
        let sig = DiagnosticProbeWaveform.w1ShortRaw.signal

        // Capture Open-Air negative control (no reflector -> 0 false locks).
        ctrl.applyDefaultDistance(for: .openAirControl)
        let openCap = makeSyntheticCapture(signal: sig, distanceMM: nil)
        let openEntry = ctrl.ingestCapture(openCap, storeAsOpenAirReference: true)
        XCTAssertEqual(openEntry.status, .requestVision)
        XCTAssertEqual(openEntry.userPrompt, "Can I see it?")

        // Capture Anchor 1 (300 mm) and Anchor 2 (600 mm) with true latency = 0.18 ms.
        ctrl.applyDefaultDistance(for: .anchor1)
        for _ in 0..<3 {
            let e = ctrl.ingestCapture(makeSyntheticCapture(signal: sig, distanceMM: 300, latencyMS: 0.18))
            XCTAssertNotNil(e.observedEchoMS)
        }
        ctrl.applyDefaultDistance(for: .anchor2)
        for _ in 0..<3 {
            let e = ctrl.ingestCapture(makeSyntheticCapture(signal: sig, distanceMM: 600, latencyMS: 0.18))
            XCTAssertNotNil(e.observedEchoMS)
        }

        // Fit two-distance calibration (provisional 0.12 ms residual limit).
        let cal = try XCTUnwrap(ctrl.fitTwoDistanceCalibration(for: .w1ShortRaw))
        XCTAssertEqual(cal.calibratedLatencyMS, 0.18, accuracy: 0.02)
        XCTAssertEqual(cal.maximumPathResidualMS, 0.12, accuracy: 1e-12)

        // Independent held-out validation at d3 = 450 mm.
        ctrl.applyDefaultDistance(for: .heldOutValidation)
        for _ in 0..<3 {
            let e = ctrl.ingestCapture(makeSyntheticCapture(signal: sig, distanceMM: 450, latencyMS: 0.18))
            XCTAssertEqual(e.status, .consistent)
            XCTAssertEqual(e.calibrationIDUsed, cal.id)
            XCTAssertLessThan(abs(try XCTUnwrap(e.signedErrorMM)), 5.0)
        }

        let summary = ctrl.computeSummary()
        XCTAssertEqual(summary.d1Valid, 3)
        XCTAssertEqual(summary.d2Valid, 3)
        XCTAssertEqual(summary.d3Valid, 3)
        XCTAssertEqual(summary.openAirFalseLocks, 0)
        XCTAssertLessThan(abs(try XCTUnwrap(summary.d3MedianSignedErrorMM)), 5.0)
    }

    func testUI03W3DirectSubtractionAndW2MultipathDiagnostics() throws {
        let ctrl = SelfMeasureCalibrationLabController(exportDirectoryURL: tempDir, thermalStateProvider: { "nominal" })
        ctrl.ambientTempText = "20.0"

        // W3: Open-air reference + ringed 300 mm echo -> clean recovery with direct subtraction.
        ctrl.selectedWaveform = .w3ShortSubtracted
        let sig3 = DiagnosticProbeWaveform.w3ShortSubtracted.signal
        ctrl.applyDefaultDistance(for: .openAirControl)
        _ = ctrl.ingestCapture(makeSyntheticCapture(signal: sig3, distanceMM: nil, addRinging: true), storeAsOpenAirReference: true)
        XCTAssertTrue(ctrl.hasOpenAirReferenceForSelectedWaveform)

        ctrl.applyDefaultDistance(for: .anchor1)
        let w3Entry = ctrl.ingestCapture(makeSyntheticCapture(signal: sig3, distanceMM: 300, latencyMS: 0.0, echoGain: 0.05, addRinging: true))
        XCTAssertTrue(w3Entry.usedDirectSubtraction)
        XCTAssertTrue(w3Entry.ringingDetected)
        XCTAssertEqual(w3Entry.status, .consistent)

        // W2: 18 ms diagnostic chirp + direct subtraction catches +28 mm competing multipath.
        ctrl.selectedWaveform = .w2LongSubtracted
        let sig2 = DiagnosticProbeWaveform.w2LongSubtracted.signal
        ctrl.applyDefaultDistance(for: .openAirControl)
        _ = ctrl.ingestCapture(makeSyntheticCapture(signal: sig2, distanceMM: nil), storeAsOpenAirReference: true)

        ctrl.applyDefaultDistance(for: .heldOutValidation)
        let mpEntry = ctrl.ingestCapture(
            makeSyntheticCapture(signal: sig2, distanceMM: 450, latencyMS: 0.0, echoGain: 0.08, competingOffsetMM: 28.0)
        )
        XCTAssertEqual(mpEntry.status, .requestVision)
        XCTAssertEqual(mpEntry.reason, "AMBIGUOUS_MULTIPATH_ECHO")
        XCTAssertGreaterThanOrEqual(mpEntry.competingEchoCount, 2)
        XCTAssertEqual(mpEntry.userPrompt, "Can I see it?")
    }

    func testUI04AllFailuresAndAbstentionsArePreservedNeverDropped() {
        var thermal = "nominal"
        let ctrl = SelfMeasureCalibrationLabController(exportDirectoryURL: tempDir, thermalStateProvider: { thermal })
        ctrl.selectedWaveform = .w1ShortRaw
        ctrl.applyDefaultDistance(for: .anchor1)
        ctrl.ambientTempText = "20.0"
        let sig = DiagnosticProbeWaveform.w1ShortRaw.signal

        // 1. Clipped capture preserved.
        let e1 = ctrl.ingestCapture(makeSyntheticCapture(signal: sig, distanceMM: 300, clipped: true))
        XCTAssertEqual(e1.reason, "CLIPPED_SAMPLES_DETECTED")
        XCTAssertGreaterThan(e1.clippedSamples, 0)

        // 2. Thermal constraint preserved.
        thermal = "serious"
        let e2 = ctrl.ingestCapture(makeSyntheticCapture(signal: sig, distanceMM: 300))
        XCTAssertEqual(e2.status, .insufficientEvidence)
        XCTAssertEqual(e2.reason, "DEVICE_THERMAL_CONSTRAINT")
        XCTAssertEqual(e2.phoneThermalState, "serious")

        // 3. Hardware error preserved.
        ctrl.recordCaptureFailure(errorDescription: "incompatibleRoute")

        XCTAssertEqual(ctrl.entries.count, 3, "Every failure and abstention must be preserved in session log")
    }

    func testUI05ExportBundleWritesValidCSVJSONAndPCM16WAVFiles() throws {
        let ctrl = SelfMeasureCalibrationLabController(exportDirectoryURL: tempDir, thermalStateProvider: { "nominal" })
        ctrl.selectedWaveform = .w1ShortRaw
        ctrl.applyDefaultDistance(for: .anchor1)
        ctrl.ambientTempText = "20.0"
        let sig = DiagnosticProbeWaveform.w1ShortRaw.signal

        _ = ctrl.ingestCapture(makeSyntheticCapture(signal: sig, distanceMM: 300, latencyMS: 0.0))
        _ = ctrl.ingestCapture(makeSyntheticCapture(signal: sig, distanceMM: nil)) // preserved abstention

        let artifacts = try ctrl.exportEvidenceBundle(now: Date(timeIntervalSince1970: 1_798_600_123))
        XCTAssertTrue(FileManager.default.fileExists(atPath: artifacts.csvURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: artifacts.jsonURL.path))
        XCTAssertEqual(artifacts.wavURLs.count, 2)

        // Verify CSV contains header + both captures (success + abstention).
        let csvLines = try String(contentsOf: artifacts.csvURL, encoding: .utf8)
            .split(separator: "\n")
        XCTAssertEqual(csvLines.count, 3)

        // Verify JSON decodes cleanly with ISO8601 dates.
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(CalibrationSessionReport.self, from: Data(contentsOf: artifacts.jsonURL))
        XCTAssertEqual(decoded.entries.count, 2)
        XCTAssertEqual(decoded.summary.totalCaptures, 2)

        // Verify raw WAV files carry valid RIFF/WAVE PCM headers.
        for wavURL in artifacts.wavURLs {
            let wav = try Data(contentsOf: wavURL)
            XCTAssertGreaterThan(wav.count, 44)
            XCTAssertEqual(String(data: wav.prefix(4), encoding: .ascii), "RIFF")
            XCTAssertEqual(String(data: wav.subdata(in: 8..<12), encoding: .ascii), "WAVE")
        }
    }

    func testUI06CalibrationLabNeverActivatesLibrarySignaturesOrAltersFrozenPolicy() throws {
        let storeDir = tempDir.appendingPathComponent("CompilerStore", isDirectory: true)
        let store = AcousticCompilerStore(directoryURL: storeDir, preloadBundledSignatures: false)
        XCTAssertTrue(store.loadAllSignatures().isEmpty)

        let ctrl = SelfMeasureCalibrationLabController(exportDirectoryURL: tempDir, thermalStateProvider: { "nominal" })
        ctrl.selectedWaveform = .w1ShortRaw
        ctrl.ambientTempText = "20.0"
        let sig = DiagnosticProbeWaveform.w1ShortRaw.signal
        ctrl.applyDefaultDistance(for: .anchor1)
        _ = ctrl.ingestCapture(makeSyntheticCapture(signal: sig, distanceMM: 300, latencyMS: 0.15))
        ctrl.applyDefaultDistance(for: .anchor2)
        _ = ctrl.ingestCapture(makeSyntheticCapture(signal: sig, distanceMM: 600, latencyMS: 0.15))
        XCTAssertNotNil(ctrl.fitTwoDistanceCalibration())
        _ = try ctrl.exportEvidenceBundle()

        // Compiler store & frozen policy remain 100% untouched.
        XCTAssertTrue(store.loadAllSignatures().isEmpty)
        XCTAssertEqual(CompilerValidationPolicy.frozen.acceptanceDistanceThreshold, 2.50, accuracy: 1e-12)
        XCTAssertEqual(CompilerValidationPolicy.frozen.maxNegativeFalseAccepts, 0)
        XCTAssertEqual(CompilerValidationPolicy.frozen.minimumPositiveRecall, 0.80, accuracy: 1e-12)
        XCTAssertEqual(CompilerValidationPolicy.frozen.minimumSeparationRatio, 1.50, accuracy: 1e-12)
        XCTAssertEqual(AcousticFeatureVector.defaultFeatureWeights, [1,1,1,1,1,1,1,1,1,1,1,0,0,0,0])
    }

    func testUI07EmptyAndShortBuffersDistinguishedAndNeverOverwriteOpenAirReference() throws {
        let ctrl = SelfMeasureCalibrationLabController(exportDirectoryURL: tempDir, thermalStateProvider: { "nominal" })
        ctrl.selectedWaveform = .w3ShortSubtracted
        ctrl.ambientTempText = "21.3"
        let sig = DiagnosticProbeWaveform.w3ShortSubtracted.signal

        // 1. Valid open-air capture (full buffer, no reflector) -> stored as valid reference,
        //    distinguishable by recordedSamples == 6000 and reason == NO_TIMING_CONSISTENT_ECHO.
        ctrl.applyDefaultDistance(for: .openAirControl)
        let validOpen = ctrl.ingestCapture(
            makeSyntheticCapture(signal: sig, distanceMM: nil, tempC: 21.3, addRinging: true),
            storeAsOpenAirReference: true
        )
        XCTAssertEqual(validOpen.recordedSamples, 6000)
        XCTAssertEqual(validOpen.status, .requestVision)
        XCTAssertEqual(validOpen.reason, "NO_TIMING_CONSISTENT_ECHO")
        XCTAssertTrue(ctrl.hasOpenAirReferenceForSelectedWaveform)

        // 2. Zero-sample empty buffer -> explicit EMPTY_CAPTURE_BUFFER, recordedSamples == 0,
        //    MUST NOT overwrite the valid open-air reference.
        let emptyCap = ProbeCapture(samples: [], sampleRate: rate, routeID: route, timestamp: Date(timeIntervalSince1970: 1_798_600_010))
        let emptyEntry = ctrl.ingestCapture(emptyCap, storeAsOpenAirReference: true)
        XCTAssertEqual(emptyEntry.recordedSamples, 0)
        XCTAssertEqual(emptyEntry.status, .insufficientEvidence)
        XCTAssertEqual(emptyEntry.reason, "EMPTY_CAPTURE_BUFFER")

        // 3. Too-few-samples truncated buffer (< 48 samples for 1 ms chirp) -> explicit INSUFFICIENT_CAPTURE_SAMPLES,
        //    recordedSamples == 16, MUST NOT overwrite the valid open-air reference.
        let shortCap = ProbeCapture(samples: [Float](repeating: 0.01, count: 16), sampleRate: rate, routeID: route, timestamp: Date(timeIntervalSince1970: 1_798_600_020))
        let shortEntry = ctrl.ingestCapture(shortCap, storeAsOpenAirReference: true)
        XCTAssertEqual(shortEntry.recordedSamples, 16)
        XCTAssertEqual(shortEntry.status, .insufficientEvidence)
        XCTAssertEqual(shortEntry.reason, "INSUFFICIENT_CAPTURE_SAMPLES")

        // 4. Subsequent W3 direct-subtraction capture at 300 mm MUST still succeed using capture #1's preserved open-air reference.
        ctrl.applyDefaultDistance(for: .anchor1)
        let w3Cap = makeSyntheticCapture(signal: sig, distanceMM: 300, tempC: 21.3, latencyMS: 0.0, echoGain: 0.06, addRinging: true)
        let w3Entry = ctrl.ingestCapture(w3Cap)
        XCTAssertEqual(w3Entry.recordedSamples, 6000)
        XCTAssertTrue(w3Entry.usedDirectSubtraction)
        XCTAssertEqual(w3Entry.status, .consistent)
        XCTAssertEqual(ctrl.entries.count, 4, "All valid, empty, and truncated captures must be preserved")
    }

    func testUI08HardwareFailureCodesAndRecordedSamplesExportIntegrity() throws {
        let ctrl = SelfMeasureCalibrationLabController(exportDirectoryURL: tempDir, thermalStateProvider: { "nominal" })
        ctrl.selectedWaveform = .w1ShortRaw
        ctrl.applyDefaultDistance(for: .anchor1)
        ctrl.ambientTempText = "21.3"
        let sig = DiagnosticProbeWaveform.w1ShortRaw.signal

        // Verify explicit hardware error codes remain distinct and human-readable.
        XCTAssertEqual(ActiveProbeHardwareError.emptyCaptureBuffer.description, "EMPTY_CAPTURE_BUFFER")
        XCTAssertEqual(
            ActiveProbeHardwareError.insufficientCaptureSamples(recorded: 12, required: 48).description,
            "INSUFFICIENT_CAPTURE_SAMPLES(12/48)"
        )
        XCTAssertEqual(ActiveProbeHardwareError.captureAlreadyInProgress.description, "CAPTURE_ALREADY_IN_PROGRESS")

        // Record explicit hardware failure (0 samples), truncated failure (12 samples), and a valid capture (6000 samples).
        ctrl.recordCaptureFailure(
            errorDescription: ActiveProbeHardwareError.emptyCaptureBuffer.description,
            recordedSamples: 0,
            timestamp: Date(timeIntervalSince1970: 1_798_600_100)
        )
        ctrl.recordCaptureFailure(
            errorDescription: ActiveProbeHardwareError.insufficientCaptureSamples(recorded: 12, required: 48).description,
            recordedSamples: 12,
            timestamp: Date(timeIntervalSince1970: 1_798_600_105)
        )
        _ = ctrl.ingestCapture(makeSyntheticCapture(signal: sig, distanceMM: nil, tempC: 21.3))

        let artifacts = try ctrl.exportEvidenceBundle(now: Date(timeIntervalSince1970: 1_798_600_200))
        let csv = try String(contentsOf: artifacts.csvURL, encoding: .utf8)
        let lines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 4, "Header + 3 distinct entries")

        let headerCols = lines[0].split(separator: ",").map(String.init)
        let recIdx = try XCTUnwrap(headerCols.firstIndex(of: "recorded_samples"))
        let reasonIdx = try XCTUnwrap(headerCols.firstIndex(of: "reason"))

        let row1 = lines[1].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        let row2 = lines[2].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        let row3 = lines[3].split(separator: ",", omittingEmptySubsequences: false).map(String.init)

        XCTAssertEqual(row1[recIdx], "0")
        XCTAssertTrue(row1[reasonIdx].contains("EMPTY_CAPTURE_BUFFER"))
        XCTAssertEqual(row2[recIdx], "12")
        XCTAssertTrue(row2[reasonIdx].contains("INSUFFICIENT_CAPTURE_SAMPLES"))
        XCTAssertEqual(row3[recIdx], "6000")
        XCTAssertEqual(row3[reasonIdx], "NO_TIMING_CONSISTENT_ECHO")

        // Verify JSON preserves exact recordedSamples for all three entries.
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(CalibrationSessionReport.self, from: Data(contentsOf: artifacts.jsonURL))
        XCTAssertEqual(decoded.entries.map(\.recordedSamples), [0, 12, 6000])
    }
}
