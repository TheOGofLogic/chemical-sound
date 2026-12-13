import CryptoKit
import Foundation

// MARK: - Read-Only Waveform Monitor / Oscilloscope Models (`chemical-sound`)
// Architectural Boundary:
// - Diagnostic observer ONLY. Reads immutable TX/RX capture buffers and frozen library profiles.
// - Never mutates raw samples, classifier weights, thresholds, picker windows, or library entries.
// - Zero P2-G0 capture authorization, zero calibrated acoustic pressure/power claims,
//   and zero ultrasonic hardware claims.

public enum WaveformDisplayScaleMode: String, Codable, Equatable, CaseIterable, Sendable {
    case rawFullScale = "RAW_FS"
    case displayNormalized = "DISPLAY_NORMALIZED"

    public var displayTitle: String {
        switch self {
        case .rawFullScale: return "Raw Digital FS"
        case .displayNormalized: return "Display-Normalized (Preview Only)"
        }
    }
}

public enum WaveformAlignMode: String, Codable, Equatable, CaseIterable, Sendable {
    case txStart = "TX_START"
    case peakCorrelationLandmark = "PEAK_CORRELATION_LANDMARK"

    public var displayTitle: String {
        switch self {
        case .txStart: return "TX Start"
        case .peakCorrelationLandmark: return "Correlation Peak"
        }
    }
}

public enum WaveformTraceProvenanceKind: String, Codable, Equatable, Sendable {
    case rawCaptured = "RAW_CAPTURED"
    case commandedDigitalReference = "COMMANDED_DIGITAL_REFERENCE"
    case displayNormalizedPreviewOnly = "DISPLAY_NORMALIZED_PREVIEW_ONLY"
    case libraryProfileMean = "LIBRARY_PROFILE_MEAN"
}

public enum WaveformTXBufferProvenance: String, Codable, Equatable, Sendable {
    case scheduledExactScanBuffer = "SCHEDULED_EXACT_SCAN_BUFFER"
    case rxOnlyLiveMicMonitor = "RX_ONLY_LIVE_MIC_MONITOR"
    case idleDiagnosticPreviewOnly = "IDLE_DIAGNOSTIC_PREVIEW_ONLY"
    case unavailableMissingRawCapture = "UNAVAILABLE_MISSING_RAW_CAPTURE"
}

public enum WaveformMonitorLifecycleState: Equatable, Sendable {
    case idle
    case unavailable(String)
    case permissionDenied(String)
    case active
    case stopped
    case interrupted(String)

    public var statusBadgeText: String {
        switch self {
        case .idle: return "IDLE"
        case .unavailable: return "UNAVAILABLE"
        case .permissionDenied: return "MIC PERMISSION DENIED"
        case .active: return "MONITORING ACTIVE"
        case .stopped: return "STOPPED"
        case .interrupted: return "INTERRUPTED"
        }
    }

    public var detailMessage: String {
        switch self {
        case .idle:
            return "Ready. Tap Start Monitoring to observe incoming microphone buffers or inspect a saved capture."
        case .unavailable(let reason):
            return reason
        case .permissionDenied(let reason):
            return reason
        case .active:
            return "Live bounded-buffer monitoring active (read-only observer)."
        case .stopped:
            return "Audio capture stopped and input tap removed cleanly."
        case .interrupted(let reason):
            return "Monitoring suspended: \(reason)"
        }
    }
}

public enum WaveformPickerGateStatus: Codable, Equatable, Sendable {
    case notRunGated(String)
    case permitted(timeOfFlightUS: Double)

    public var displayText: String {
        switch self {
        case .notRunGated(let reason):
            return "UNAVAILABLE (\(reason))"
        case .permitted(let tof):
            return String(format: "%.2f us (Provenance Permitted)", tof)
        }
    }
}

public enum WaveformObservationSummaryState: String, Codable, Equatable, Sendable {
    case consistentRegion = "CONSISTENT REGION"
    case measurableDifference = "MEASURABLE DIFFERENCE"
    case unavailable = "UNAVAILABLE"
    case unresolved = "UNRESOLVED"

    public var disclaimerText: String {
        "Observational summary only. Visualization does not determine the physical reason for any difference."
    }
}

public enum RXBoundaryTraceMode: String, CaseIterable, Codable, Sendable {
    case overlayAB = "Overlay A+B"
    case traceA = "Trace A: RX Captured"
    case traceB = "Trace B: RX Analyzed"
    case traceC = "Trace C: Diff (B - A)"

    public var shortTabTitle: String {
        switch self {
        case .overlayAB: return "Overlay A+B"
        case .traceA: return "Trace A"
        case .traceB: return "Trace B"
        case .traceC: return "Diff B−A"
        }
    }
}

public enum RXBoundaryHandshakeStatus: String, Codable, Equatable, Sendable {
    case identical = "IDENTICAL"
    case mismatch = "MISMATCH"
    case unavailable = "UNAVAILABLE"
}

public struct RXBoundaryComparisonMetrics: Equatable, Sendable {
    public let status: RXBoundaryHandshakeStatus
    public let capturedSampleCount: Int
    public let analyzedSampleCount: Int?
    public let sampleRateHz: Double
    public let analyzedSampleRateHz: Double?
    public let capturedSHA256: String
    public let analyzedSHA256: String?
    public let firstMismatchSampleIndex: Int?
    public let maxAbsoluteDifference: Double?
    public let capturedDurationMs: Double
    public let analyzedDurationMs: Double?
    public let sharedPlotPeakAmplitude: Double
    public let differencePlotPeakAmplitude: Double
    public let statusDetail: String

    public init(
        status: RXBoundaryHandshakeStatus,
        capturedSampleCount: Int,
        analyzedSampleCount: Int?,
        sampleRateHz: Double,
        analyzedSampleRateHz: Double?,
        capturedSHA256: String,
        analyzedSHA256: String?,
        firstMismatchSampleIndex: Int?,
        maxAbsoluteDifference: Double?,
        capturedDurationMs: Double,
        analyzedDurationMs: Double?,
        sharedPlotPeakAmplitude: Double,
        differencePlotPeakAmplitude: Double,
        statusDetail: String
    ) {
        self.status = status
        self.capturedSampleCount = capturedSampleCount
        self.analyzedSampleCount = analyzedSampleCount
        self.sampleRateHz = sampleRateHz
        self.analyzedSampleRateHz = analyzedSampleRateHz
        self.capturedSHA256 = capturedSHA256
        self.analyzedSHA256 = analyzedSHA256
        self.firstMismatchSampleIndex = firstMismatchSampleIndex
        self.maxAbsoluteDifference = maxAbsoluteDifference
        self.capturedDurationMs = capturedDurationMs
        self.analyzedDurationMs = analyzedDurationMs
        self.sharedPlotPeakAmplitude = sharedPlotPeakAmplitude
        self.differencePlotPeakAmplitude = differencePlotPeakAmplitude
        self.statusDetail = statusDetail
    }
}

/// Immutable raw signal snapshot fed into both the frozen classifier branch and this read-only monitor.
public struct WaveformMonitorCaptureRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let capturedAt: Date
    public let runID: String
    public let sampleID: String
    public let scanSequenceNumber: Int?
    public let batchScanIndex: Int?
    public let appVersion: String
    public let instrumentID: String
    public let sampleRateHz: Double
    public let channelCount: Int
    public let txReferenceID: String
    public let txReferenceSHA256: String
    public let txBufferProvenance: WaveformTXBufferProvenance
    public let txScheduledStartUptimeSec: Double?
    public let txScheduledEndUptimeSec: Double?
    public let txSamples: [Float]
    public let txSamplesSHA256: String
    public let rxSamples: [Float]
    public let rxSamplesSHA256: String
    public let rxAnalyzedSamples: [Float]?
    public let rxAnalyzedSamplesSHA256: String?
    public let rxAnalyzedSampleRateHz: Double?
    public let capturePairDigestSHA256: String
    public let preRollFrames: Int
    public let expectedEchoWindowUS: [Double]?
    public let pickerGateStatus: WaveformPickerGateStatus
    public let audioRouteSummary: String
    public let outputGainSetting: Double?
    public let droppedBufferCount: Int
    public let discontinuityFlagged: Bool
    public let temperatureInsignia: TemperatureInsigniaAssessment?
    public let geometryCondition: String?
    public let txHandshake: TXHandshakeVerification?
    public let rxHandshake: RXLibraryHandshakeVerification?
    public let librarySearchReceipt: LibrarySearchReceipt?
    public let displayTraceNote: String

    public init(
        id: UUID = UUID(),
        capturedAt: Date = Date(),
        runID: String,
        sampleID: String,
        scanSequenceNumber: Int? = nil,
        batchScanIndex: Int? = nil,
        appVersion: String,
        instrumentID: String = "IPHONE_BUILTIN_AUDIO",
        sampleRateHz: Double,
        channelCount: Int = 1,
        txReferenceID: String,
        txReferenceSHA256: String,
        txBufferProvenance: WaveformTXBufferProvenance = .scheduledExactScanBuffer,
        txScheduledStartUptimeSec: Double? = nil,
        txScheduledEndUptimeSec: Double? = nil,
        txSamples: [Float],
        rxSamples: [Float],
        rxAnalyzedSamples: [Float]? = nil,
        rxAnalyzedSampleRateHz: Double? = nil,
        preRollFrames: Int = 0,
        expectedEchoWindowUS: [Double]? = nil,
        pickerGateStatus: WaveformPickerGateStatus = .notRunGated("P2-G0 NOT_RUN"),
        audioRouteSummary: String = "Built-in Speaker -> Built-in Mic",
        outputGainSetting: Double? = nil,
        droppedBufferCount: Int = 0,
        discontinuityFlagged: Bool = false,
        temperatureInsignia: TemperatureInsigniaAssessment? = nil,
        geometryCondition: String? = nil,
        txHandshake: TXHandshakeVerification? = nil,
        rxHandshake: RXLibraryHandshakeVerification? = nil,
        librarySearchReceipt: LibrarySearchReceipt? = nil,
        displayTraceNote: String = "Immutable paired TX/RX scan capture buffers preserved verbatim."
    ) {
        self.id = id
        self.capturedAt = capturedAt
        self.runID = runID
        self.sampleID = sampleID
        self.scanSequenceNumber = scanSequenceNumber
        self.batchScanIndex = batchScanIndex
        self.appVersion = appVersion
        self.instrumentID = instrumentID
        self.sampleRateHz = sampleRateHz
        self.channelCount = channelCount
        self.txReferenceID = txReferenceID
        self.txReferenceSHA256 = txReferenceSHA256
        self.txBufferProvenance = txBufferProvenance
        self.txScheduledStartUptimeSec = txScheduledStartUptimeSec
        self.txScheduledEndUptimeSec = txScheduledEndUptimeSec
        self.txSamples = txSamples
        let txDigest = Self.floatArraySHA256(txSamples)
        let rxDigest = Self.floatArraySHA256(rxSamples)
        self.txSamplesSHA256 = txDigest
        self.rxSamples = rxSamples
        self.rxSamplesSHA256 = rxDigest
        self.rxAnalyzedSamples = rxAnalyzedSamples
        self.rxAnalyzedSamplesSHA256 = rxAnalyzedSamples.map { Self.floatArraySHA256($0) }
        self.rxAnalyzedSampleRateHz = rxAnalyzedSamples != nil ? (rxAnalyzedSampleRateHz ?? sampleRateHz) : nil
        self.capturePairDigestSHA256 = Self.computePairDigest(
            scanID: id,
            runID: runID,
            sampleID: sampleID,
            txProvenance: txBufferProvenance,
            txDigest: txDigest,
            rxDigest: rxDigest,
            txStartUptime: txScheduledStartUptimeSec,
            txEndUptime: txScheduledEndUptimeSec
        )
        self.preRollFrames = max(0, preRollFrames)
        self.expectedEchoWindowUS = expectedEchoWindowUS
        self.pickerGateStatus = pickerGateStatus
        self.audioRouteSummary = audioRouteSummary
        self.outputGainSetting = outputGainSetting
        self.droppedBufferCount = max(0, droppedBufferCount)
        self.discontinuityFlagged = discontinuityFlagged || droppedBufferCount > 0
        self.temperatureInsignia = temperatureInsignia
        self.geometryCondition = geometryCondition
        self.txHandshake = txHandshake
        self.rxHandshake = rxHandshake
        self.librarySearchReceipt = librarySearchReceipt
        self.displayTraceNote = displayTraceNote
    }

    /// Fail-closed missing-capture record tied strictly to a specific scan ID (never borrows another scan's buffers).
    public static func missingRawCapture(
        forScanID scanID: UUID,
        runID: String,
        sampleID: String,
        scanSequenceNumber: Int?,
        batchScanIndex: Int?,
        appVersion: String,
        geometryCondition: String?,
        temperatureInsignia: TemperatureInsigniaAssessment?
    ) -> WaveformMonitorCaptureRecord {
        WaveformMonitorCaptureRecord(
            id: scanID,
            capturedAt: Date(),
            runID: runID,
            sampleID: sampleID,
            scanSequenceNumber: scanSequenceNumber,
            batchScanIndex: batchScanIndex,
            appVersion: appVersion,
            sampleRateHz: 48_000.0,
            channelCount: 1,
            txReferenceID: "UNAVAILABLE (Raw Scan Buffers Not Cached)",
            txReferenceSHA256: "UNAVAILABLE",
            txBufferProvenance: .unavailableMissingRawCapture,
            txScheduledStartUptimeSec: nil,
            txScheduledEndUptimeSec: nil,
            txSamples: [],
            rxSamples: [],
            preRollFrames: 0,
            expectedEchoWindowUS: nil,
            pickerGateStatus: .notRunGated("P2-G0 NOT_RUN"),
            audioRouteSummary: "Unavailable",
            temperatureInsignia: temperatureInsignia,
            geometryCondition: geometryCondition,
            displayTraceNote: "Raw TX/RX buffers for scan \(scanID.uuidString) are unavailable; cross-scan or generic substitution disabled."
        )
    }

    public func verifyPairIntegrity(
        expectedScanID: UUID? = nil,
        expectedRunID: String? = nil
    ) -> Bool {
        if let expectedScanID, id != expectedScanID { return false }
        if let expectedRunID, runID != expectedRunID { return false }
        if let s = txScheduledStartUptimeSec, let e = txScheduledEndUptimeSec, e < s { return false }
        if let txH = txHandshake, txH.captureID != id { return false }
        if let rxH = rxHandshake, rxH.captureID != id { return false }
        guard txSamplesSHA256 == Self.floatArraySHA256(txSamples),
              rxSamplesSHA256 == Self.floatArraySHA256(rxSamples) else {
            return false
        }
        if let analyzed = rxAnalyzedSamples,
           rxAnalyzedSamplesSHA256 != Self.floatArraySHA256(analyzed) {
            return false
        }
        let expectedPairDigest = Self.computePairDigest(
            scanID: id,
            runID: runID,
            sampleID: sampleID,
            txProvenance: txBufferProvenance,
            txDigest: txSamplesSHA256,
            rxDigest: rxSamplesSHA256,
            txStartUptime: txScheduledStartUptimeSec,
            txEndUptime: txScheduledEndUptimeSec
        )
        return capturePairDigestSHA256 == expectedPairDigest
    }

    private static func computePairDigest(
        scanID: UUID,
        runID: String,
        sampleID: String,
        txProvenance: WaveformTXBufferProvenance,
        txDigest: String,
        rxDigest: String,
        txStartUptime: Double?,
        txEndUptime: Double?
    ) -> String {
        let startStr = txStartUptime.map { String(format: "%.6f", $0) } ?? "nil"
        let endStr = txEndUptime.map { String(format: "%.6f", $0) } ?? "nil"
        let raw = "\(scanID.uuidString)|\(runID)|\(sampleID)|\(txProvenance.rawValue)|\(txDigest)|\(rxDigest)|\(startStr)|\(endStr)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func floatArraySHA256(_ samples: [Float]) -> String {
        var bytes = Data(capacity: samples.count * MemoryLayout<UInt32>.size)
        for sample in samples {
            var le = sample.bitPattern.littleEndian
            withUnsafeBytes(of: &le) { bytes.append(contentsOf: $0) }
        }
        let digest = SHA256.hash(data: bytes)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// Bounded per-scan store guaranteeing strict 1:1 TX/RX pairing with zero cross-scan substitution.
public final class WaveformScanPairStore: @unchecked Sendable {
    private let lock = NSLock()
    private let capacity: Int
    private var recordsByScanID: [UUID: WaveformMonitorCaptureRecord] = [:]
    private var insertionOrder: [UUID] = []
    private var latestRecord: WaveformMonitorCaptureRecord?

    public init(capacity: Int = 20) {
        self.capacity = max(1, capacity)
    }

    public func store(_ record: WaveformMonitorCaptureRecord) {
        lock.lock()
        defer { lock.unlock() }
        if recordsByScanID[record.id] == nil {
            insertionOrder.append(record.id)
        }
        recordsByScanID[record.id] = record
        latestRecord = record
        while insertionOrder.count > capacity {
            let evicted = insertionOrder.removeFirst()
            recordsByScanID.removeValue(forKey: evicted)
        }
    }

    public func record(
        forScanID scanID: UUID?,
        expectedRunID: String? = nil,
        sampleID: String? = nil,
        scanSequenceNumber: Int? = nil,
        batchScanIndex: Int? = nil,
        appVersion: String = "0.9.0 (45)",
        geometryCondition: String? = nil,
        temperatureInsignia: TemperatureInsigniaAssessment? = nil,
        idlePreviewBuilder: () -> WaveformMonitorCaptureRecord
    ) -> WaveformMonitorCaptureRecord {
        lock.lock()
        defer { lock.unlock() }

        if let scanID {
            if let matched = recordsByScanID[scanID],
               matched.verifyPairIntegrity(expectedScanID: scanID, expectedRunID: expectedRunID) {
                return matched
            }
            return WaveformMonitorCaptureRecord.missingRawCapture(
                forScanID: scanID,
                runID: expectedRunID ?? "UNATTRIBUTED_RUN",
                sampleID: sampleID ?? "UNKNOWN_SAMPLE",
                scanSequenceNumber: scanSequenceNumber,
                batchScanIndex: batchScanIndex,
                appVersion: appVersion,
                geometryCondition: geometryCondition,
                temperatureInsignia: temperatureInsignia
            )
        }
        return latestRecord ?? idlePreviewBuilder()
    }
}

/// Read-only representation of one selected library profile or drink baseline for waveform/spectral overlay.
public struct WaveformLibraryReference: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let displayName: String
    public let categoryLabel: String
    public let traceProvenance: WaveformTraceProvenanceKind
    public let sampleRateHz: Double
    public let representativeWaveform: [Double]
    public let waveformVariabilityBand: [Double]
    public let spectrumFrequenciesHz: [Double]
    public let spectrumMeanDBFS: [Double]
    public let attenuationFrequenciesHz: [Double]
    public let attenuationMeanLossDB: [Double]
    public let attenuationStdDB: [Double]
    public let requiresTemperatureValidation: Bool

    public init(
        id: String,
        displayName: String,
        categoryLabel: String = "Library Profile Mean (Not Raw Historical Capture)",
        traceProvenance: WaveformTraceProvenanceKind = .libraryProfileMean,
        sampleRateHz: Double = 48_000.0,
        representativeWaveform: [Double] = [],
        waveformVariabilityBand: [Double] = [],
        spectrumFrequenciesHz: [Double] = [],
        spectrumMeanDBFS: [Double] = [],
        attenuationFrequenciesHz: [Double] = [],
        attenuationMeanLossDB: [Double] = [],
        attenuationStdDB: [Double] = [],
        requiresTemperatureValidation: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.categoryLabel = categoryLabel
        self.traceProvenance = traceProvenance
        self.sampleRateHz = sampleRateHz
        self.representativeWaveform = representativeWaveform
        self.waveformVariabilityBand = waveformVariabilityBand
        self.spectrumFrequenciesHz = spectrumFrequenciesHz
        self.spectrumMeanDBFS = spectrumMeanDBFS
        self.attenuationFrequenciesHz = attenuationFrequenciesHz
        self.attenuationMeanLossDB = attenuationMeanLossDB
        self.attenuationStdDB = attenuationStdDB
        self.requiresTemperatureValidation = requiresTemperatureValidation
    }
}

public struct TimeSeriesPoint: Equatable, Sendable {
    public let timeMs: Double
    public let minVal: Double
    public let maxVal: Double
    public let isClipped: Bool
}

public struct SpectrumBin: Equatable, Sendable {
    public let frequencyHz: Double
    public let linearMagnitude: Double
    public let magnitudeDBFS: Double
    public let isUsable: Bool
}

public struct InsertionLossBin: Equatable, Sendable {
    public let frequencyHz: Double
    public let txMagnitude: Double
    public let rxMagnitude: Double
    public let insertionLossDB: Double?
    public let isUsable: Bool
    public let unusableReason: String?
    public let libraryExpectedLossDB: Double?
    public let libraryLossStdDB: Double?
}

public struct WaveformSignalMetrics: Equatable, Sendable {
    public let digitalTXPeakFS: Double?
    public let digitalTXRMSFS: Double?
    public let recordedRXPeakFS: Double?
    public let recordedRXRMSFS: Double?
    public let relativeRXToTXLevelDB: Double?
    public let snrDB: Double?
    public let rxClippingFraction: Double
    public let rxClippedSampleCount: Int
    public let isRXClipped: Bool
    public let usableBinCount: Int
    public let totalBinCount: Int
    public let usableBinPercentage: Double
    public let sampleRateHz: Double
    public let nyquistHz: Double
    public let channelCount: Int
    public let rxFrameCount: Int
    public let captureDurationMs: Double
    public let fftSize: Int
    public let windowName: String

    public static let strengthDisclaimer =
        "Relative digital/recorded comparison. Not calibrated acoustic power or sound pressure."
    public static let insertionLossDisclaimer =
        "Complete-path insertion loss = 20*log10(A_TX / A_RX). Includes speaker, mic, coupling, geometry, and path — NOT intrinsic liquid attenuation."
}

public struct DiagnosticComparisonMetrics: Equatable, Sendable {
    public let selectedLibraryID: String?
    public let selectedLibraryName: String?
    public let alignmentStatusMessage: String?
    public let waveformShapeSimilarity: Double?
    public let attenuationSpectrumSimilarity: Double?
    public let normalizedAmplitudeSimilarity: Double?
    public let timeOfFlightDisplay: String
    public let temperatureInsigniaState: TemperatureInsigniaState
    public let criticalFailureFlags: [String]
    public let observationalSummary: WaveformObservationSummaryState
}

public struct WaveformMonitorAnalysisSnapshot: Equatable, Sendable {
    public let metrics: WaveformSignalMetrics
    public let txTimeSeries: [TimeSeriesPoint]
    public let rxTimeSeries: [TimeSeriesPoint]
    public let libraryTimeSeries: [TimeSeriesPoint]
    public let libraryVariabilityUpper: [TimeSeriesPoint]
    public let libraryVariabilityLower: [TimeSeriesPoint]
    public let txSpectrum: [SpectrumBin]
    public let rxSpectrum: [SpectrumBin]
    public let librarySpectrum: [SpectrumBin]
    public let insertionLossCurve: [InsertionLossBin]
    public let diagnosticComparison: DiagnosticComparisonMetrics
    public let correlationLandmarkOffsetFrames: Int
    public let rxUnavailableReason: String?
    public let spectrumUnavailableReason: String?
    public let displayScaleApplied: WaveformDisplayScaleMode
    public let alignModeApplied: WaveformAlignMode
    public let preservedRXSHA256: String
    public let rxCapturedBoundarySeries: [TimeSeriesPoint]
    public let rxAnalyzedBoundarySeries: [TimeSeriesPoint]
    public let rxDifferenceBoundarySeries: [TimeSeriesPoint]
    public let rxBoundaryComparison: RXBoundaryComparisonMetrics
}

/// Exportable read-only diagnostic record preserving immutable samples, metadata, and provenance flags.
public struct WaveformMonitorExportBundle: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let exportedAt: Date
    public let captureRecord: WaveformMonitorCaptureRecord
    public let displayScaleAtExport: WaveformDisplayScaleMode
    public let alignModeAtExport: WaveformAlignMode
    public let visibleTraces: [String]
    public let selectedLibraryID: String?
    public let traceProvenances: [String: WaveformTraceProvenanceKind]
    public let observationalDisclaimer: String
}
