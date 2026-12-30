import Foundation
import Combine

// LA-SELF-MEASURE-UI-001 | Isolated diagnostic Calibration Lab controller & evidence exporter.
// Strictly separated from AcousticCompilerStore, Chemical Library activation, and frozen validation gates.
// Never auto-captures on init or app launch. Preserves 100% of failed measurements and abstentions.

public enum DiagnosticProbeWaveform: String, Codable, CaseIterable, Identifiable, Sendable {
    case w1ShortRaw = "W1_1MS_RAW"
    case w3ShortSubtracted = "W3_1MS_DIRECT_SUB"
    case w0LongRaw = "W0_18MS_RAW"
    case w2LongSubtracted = "W2_18MS_DIRECT_SUB"

    public var id: String { rawValue }

    public var shortCode: String {
        switch self {
        case .w1ShortRaw: return "W1"
        case .w3ShortSubtracted: return "W3"
        case .w0LongRaw: return "W0"
        case .w2LongSubtracted: return "W2"
        }
    }

    public var displayTitle: String {
        switch self {
        case .w1ShortRaw: return "W1 • 1.0 ms Short Chirp (Raw)"
        case .w3ShortSubtracted: return "W3 • 1.0 ms Short + Direct Sub"
        case .w0LongRaw: return "W0 • 18 ms Diagnostic (Raw)"
        case .w2LongSubtracted: return "W2 • 18 ms Diagnostic + Direct Sub"
        }
    }

    public var requiresOpenAirReference: Bool {
        switch self {
        case .w3ShortSubtracted, .w2LongSubtracted: return true
        case .w1ShortRaw, .w0LongRaw: return false
        }
    }

    public var signal: ProbeSignal {
        switch self {
        case .w1ShortRaw, .w3ShortSubtracted:
            return ProbeSignal.shortChirp()
        case .w0LongRaw, .w2LongSubtracted:
            return ProbeSignal.chirp()
        }
    }
}

public enum CalibrationCaptureRole: String, Codable, CaseIterable, Identifiable, Sendable {
    case openAirControl = "OPEN_AIR_CONTROL"
    case anchor1 = "ANCHOR_D1_300MM"
    case anchor2 = "ANCHOR_D2_600MM"
    case heldOutValidation = "HELDOUT_D3_450MM"
    case customDiagnostic = "CUSTOM_DIAGNOSTIC"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .openAirControl: return "Open-Air Control (No Reflector)"
        case .anchor1: return "Anchor 1 (d₁ = 300 mm)"
        case .anchor2: return "Anchor 2 (d₂ = 600 mm)"
        case .heldOutValidation: return "Held-Out Test (d₃ = 450 mm)"
        case .customDiagnostic: return "Custom Diagnostic"
        }
    }

    public var defaultDistanceMM: Double? {
        switch self {
        case .openAirControl: return 300.0 // timing gate checked for zero false locks
        case .anchor1: return 300.0
        case .anchor2: return 600.0
        case .heldOutValidation: return 450.0
        case .customDiagnostic: return nil
        }
    }
}

public struct CalibrationCaptureEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let sequenceNumber: Int
    public let capturedAt: Date
    public let role: CalibrationCaptureRole
    public let waveform: DiagnosticProbeWaveform
    public let operatorDistanceMM: Double?
    public let ambientTempC: Double?
    public let thermometerSource: String
    public let reflectorNote: String
    public let routeID: String
    public let sampleRate: Double
    public let recordedSamples: Int
    public let clippedSamples: Int
    public let phoneThermalState: String
    public let status: ProbeStatus
    public let reason: String
    public let userPrompt: String?
    public let acousticDistanceMM: Double?
    public let signedErrorMM: Double?
    public let predictedEchoMS: Double?
    public let observedEchoMS: Double?
    public let residualMS: Double?
    public let estimatedAirTemperatureC: Double?
    public let directCorrelation: Double?
    public let echoCorrelation: Double?
    public let competingEchoCount: Int
    public let competingEchoCorrelations: [Double]
    public let ringingDetected: Bool
    public let ringingTailDB: Double?
    public let usedDirectSubtraction: Bool
    public let rawWavFilename: String?
    public let calibrationIDUsed: UUID?
}

public struct CalibrationSessionSummary: Codable, Equatable, Sendable {
    public let totalCaptures: Int
    public let d1Total: Int
    public let d1Valid: Int
    public let d1TimingSDMS: Double?
    public let d2Total: Int
    public let d2Valid: Int
    public let d2TimingSDMS: Double?
    public let d3Total: Int
    public let d3Valid: Int
    public let d3MedianSignedErrorMM: Double?
    public let d3WorstAbsErrorMM: Double?
    public let d3TimingSDMS: Double?
    public let openAirTotal: Int
    public let openAirFalseLocks: Int
}

public struct CalibrationSessionReport: Codable, Equatable, Sendable {
    public let sessionID: UUID
    public let createdAt: Date
    public let exportedAt: Date
    public let note: String
    public let activeCalibration: ProbeCalibration?
    public let calibrationResidualLimitMS: Double
    public let summary: CalibrationSessionSummary
    public let entries: [CalibrationCaptureEntry]
}

public struct CalibrationExportArtifacts: Equatable, Sendable {
    public let csvURL: URL
    public let jsonURL: URL
    public let wavURLs: [URL]
}

/// Deterministic, fail-closed controller for the isolated Self-Measure Calibration Lab.
/// Never auto-runs probes, never touches Chemical Library signatures, and preserves all failures/abstentions.
@MainActor
public final class SelfMeasureCalibrationLabController: ObservableObject {
    @Published public var selectedWaveform: DiagnosticProbeWaveform = .w1ShortRaw
    @Published public var selectedRole: CalibrationCaptureRole = .anchor1
    @Published public var operatorDistanceText: String = "300"
    @Published public var ambientTempText: String = "21.0"
    @Published public var thermometerSource: String = "External Digital Thermometer"
    @Published public var reflectorNote: String = "R1 Flat Rigid Board"

    @Published public private(set) var entries: [CalibrationCaptureEntry] = []
    @Published public private(set) var activeCalibration: ProbeCalibration? = nil
    @Published public private(set) var openAirReferencesByWaveformID: [String: ProbeCapture] = [:]
    @Published public private(set) var isCapturing: Bool = false
    @Published public private(set) var statusMessage: String? = nil
    @Published public private(set) var lastExportArtifacts: CalibrationExportArtifacts? = nil
    @Published public private(set) var currentThermalState: String = IOSThermalContext.currentState()

    public let sessionID: UUID = UUID()
    public let sessionCreatedAt: Date = Date()
    public let provisionalResidualLimitMS: Double = 0.12

    private let exportDirectoryURL: URL
    private let thermalStateProvider: () -> String
    private var savedWavURLs: [URL] = []

    public init(
        exportDirectoryURL: URL? = nil,
        thermalStateProvider: @escaping () -> String = { IOSThermalContext.currentState() }
    ) {
        if let dir = exportDirectoryURL {
            self.exportDirectoryURL = dir
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.exportDirectoryURL = docs.appendingPathComponent("SelfMeasure_Exports", isDirectory: true)
        }
        self.thermalStateProvider = thermalStateProvider
        self.currentThermalState = thermalStateProvider()
    }

    public func refreshThermalState() {
        currentThermalState = thermalStateProvider()
    }

    public func applyDefaultDistance(for role: CalibrationCaptureRole) {
        selectedRole = role
        if let d = role.defaultDistanceMM {
            operatorDistanceText = String(format: "%.0f", d)
        }
    }

    public var latestEntry: CalibrationCaptureEntry? {
        entries.first
    }

    public var hasOpenAirReferenceForSelectedWaveform: Bool {
        openAirReferencesByWaveformID[selectedWaveform.signal.id] != nil
    }

    public func setCapturing(_ capturing: Bool) {
        isCapturing = capturing
    }

    public func recordCaptureFailure(
        errorDescription: String,
        recordedSamples: Int = 0,
        timestamp: Date = Date()
    ) {
        refreshThermalState()
        let seq = entries.count + 1
        let parsedDist = Double(operatorDistanceText.trimmingCharacters(in: .whitespacesAndNewlines))
        let parsedTemp = Double(ambientTempText.trimmingCharacters(in: .whitespacesAndNewlines))
        let entry = CalibrationCaptureEntry(
            id: UUID(),
            sequenceNumber: seq,
            capturedAt: timestamp,
            role: selectedRole,
            waveform: selectedWaveform,
            operatorDistanceMM: parsedDist,
            ambientTempC: parsedTemp,
            thermometerSource: thermometerSource,
            reflectorNote: reflectorNote,
            routeID: "CAPTURE_ERROR",
            sampleRate: selectedWaveform.signal.sampleRate,
            recordedSamples: recordedSamples,
            clippedSamples: 0,
            phoneThermalState: currentThermalState,
            status: .insufficientEvidence,
            reason: "HARDWARE_CAPTURE_ERROR: \(errorDescription)",
            userPrompt: nil,
            acousticDistanceMM: nil,
            signedErrorMM: nil,
            predictedEchoMS: nil,
            observedEchoMS: nil,
            residualMS: nil,
            estimatedAirTemperatureC: nil,
            directCorrelation: nil,
            echoCorrelation: nil,
            competingEchoCount: 0,
            competingEchoCorrelations: [],
            ringingDetected: false,
            ringingTailDB: nil,
            usedDirectSubtraction: false,
            rawWavFilename: nil,
            calibrationIDUsed: activeCalibration?.id
        )
        entries.insert(entry, at: 0)
        statusMessage = "Capture failed and preserved in log: \(errorDescription)"
    }

    /// Evaluates a completed raw probe capture, saves its immutable WAV file, and appends the entry
    /// (preserving all successes, failures, and abstentions without silent drops).
    @discardableResult
    public func ingestCapture(
        _ capture: ProbeCapture,
        roleOverride: CalibrationCaptureRole? = nil,
        waveformOverride: DiagnosticProbeWaveform? = nil,
        storeAsOpenAirReference: Bool = false
    ) -> CalibrationCaptureEntry {
        refreshThermalState()
        let role = roleOverride ?? selectedRole
        let wf = waveformOverride ?? selectedWaveform
        let sig = wf.signal
        let seq = entries.count + 1

        let parsedDist = Double(operatorDistanceText.trimmingCharacters(in: .whitespacesAndNewlines))
        let parsedTemp = Double(ambientTempText.trimmingCharacters(in: .whitespacesAndNewlines))
        let sampleCount = capture.samples.count
        let clipped = capture.samples.filter { !$0.isFinite || abs($0) >= 0.999 }.count

        let wavFilename = saveRawWAV(samples: capture.samples, sampleRate: capture.sampleRate, sequence: seq, role: role, waveform: wf)

        // LA-PROBE-ENGINE-001: Distinguish zero recorded samples vs truncated captures
        // BEFORE accepting any open-air reference so invalid buffers can never overwrite a valid reference.
        if sampleCount == 0 {
            let entry = CalibrationCaptureEntry(
                id: UUID(),
                sequenceNumber: seq,
                capturedAt: capture.timestamp,
                role: role,
                waveform: wf,
                operatorDistanceMM: parsedDist,
                ambientTempC: parsedTemp,
                thermometerSource: thermometerSource,
                reflectorNote: reflectorNote,
                routeID: capture.routeID,
                sampleRate: capture.sampleRate,
                recordedSamples: 0,
                clippedSamples: 0,
                phoneThermalState: currentThermalState,
                status: .insufficientEvidence,
                reason: "EMPTY_CAPTURE_BUFFER",
                userPrompt: nil,
                acousticDistanceMM: nil,
                signedErrorMM: nil,
                predictedEchoMS: nil,
                observedEchoMS: nil,
                residualMS: nil,
                estimatedAirTemperatureC: nil,
                directCorrelation: nil,
                echoCorrelation: nil,
                competingEchoCount: 0,
                competingEchoCorrelations: [],
                ringingDetected: false,
                ringingTailDB: nil,
                usedDirectSubtraction: false,
                rawWavFilename: wavFilename,
                calibrationIDUsed: activeCalibration?.id
            )
            entries.insert(entry, at: 0)
            statusMessage = "Capture #\(seq) rejected (EMPTY_CAPTURE_BUFFER: 0 samples) — preserved in log."
            return entry
        }

        if sampleCount < sig.samples.count {
            let entry = CalibrationCaptureEntry(
                id: UUID(),
                sequenceNumber: seq,
                capturedAt: capture.timestamp,
                role: role,
                waveform: wf,
                operatorDistanceMM: parsedDist,
                ambientTempC: parsedTemp,
                thermometerSource: thermometerSource,
                reflectorNote: reflectorNote,
                routeID: capture.routeID,
                sampleRate: capture.sampleRate,
                recordedSamples: sampleCount,
                clippedSamples: clipped,
                phoneThermalState: currentThermalState,
                status: .insufficientEvidence,
                reason: "INSUFFICIENT_CAPTURE_SAMPLES",
                userPrompt: nil,
                acousticDistanceMM: nil,
                signedErrorMM: nil,
                predictedEchoMS: nil,
                observedEchoMS: nil,
                residualMS: nil,
                estimatedAirTemperatureC: nil,
                directCorrelation: nil,
                echoCorrelation: nil,
                competingEchoCount: 0,
                competingEchoCorrelations: [],
                ringingDetected: false,
                ringingTailDB: nil,
                usedDirectSubtraction: false,
                rawWavFilename: wavFilename,
                calibrationIDUsed: activeCalibration?.id
            )
            entries.insert(entry, at: 0)
            statusMessage = "Capture #\(seq) rejected (INSUFFICIENT_CAPTURE_SAMPLES: \(sampleCount)/\(sig.samples.count)) — preserved in log."
            return entry
        }

        // Fail closed immediately on any clipped or non-finite sample (zero clipped samples allowed by protocol).
        if clipped > 0 {
            let entry = CalibrationCaptureEntry(
                id: UUID(),
                sequenceNumber: seq,
                capturedAt: capture.timestamp,
                role: role,
                waveform: wf,
                operatorDistanceMM: parsedDist,
                ambientTempC: parsedTemp,
                thermometerSource: thermometerSource,
                reflectorNote: reflectorNote,
                routeID: capture.routeID,
                sampleRate: capture.sampleRate,
                recordedSamples: sampleCount,
                clippedSamples: clipped,
                phoneThermalState: currentThermalState,
                status: .insufficientEvidence,
                reason: "CLIPPED_SAMPLES_DETECTED",
                userPrompt: nil,
                acousticDistanceMM: nil,
                signedErrorMM: nil,
                predictedEchoMS: nil,
                observedEchoMS: nil,
                residualMS: nil,
                estimatedAirTemperatureC: nil,
                directCorrelation: nil,
                echoCorrelation: nil,
                competingEchoCount: 0,
                competingEchoCorrelations: [],
                ringingDetected: false,
                ringingTailDB: nil,
                usedDirectSubtraction: false,
                rawWavFilename: wavFilename,
                calibrationIDUsed: activeCalibration?.id
            )
            entries.insert(entry, at: 0)
            statusMessage = "Capture #\(seq) rejected (clipped: \(clipped)) — preserved in log."
            return entry
        }

        // Only non-empty, full-length, unclipped recordings may be stored as an open-air reference.
        if storeAsOpenAirReference || role == .openAirControl {
            openAirReferencesByWaveformID[sig.id] = capture
        }

        let openAirRef: ProbeCapture? = wf.requiresOpenAirReference
            ? openAirReferencesByWaveformID[sig.id]
            : nil

        if wf.requiresOpenAirReference && openAirRef == nil {
            let entry = CalibrationCaptureEntry(
                id: UUID(),
                sequenceNumber: seq,
                capturedAt: capture.timestamp,
                role: role,
                waveform: wf,
                operatorDistanceMM: parsedDist,
                ambientTempC: parsedTemp,
                thermometerSource: thermometerSource,
                reflectorNote: reflectorNote,
                routeID: capture.routeID,
                sampleRate: capture.sampleRate,
                recordedSamples: sampleCount,
                clippedSamples: 0,
                phoneThermalState: currentThermalState,
                status: .insufficientEvidence,
                reason: "OPEN_AIR_REFERENCE_REQUIRED",
                userPrompt: nil,
                acousticDistanceMM: nil,
                signedErrorMM: nil,
                predictedEchoMS: nil,
                observedEchoMS: nil,
                residualMS: nil,
                estimatedAirTemperatureC: nil,
                directCorrelation: nil,
                echoCorrelation: nil,
                competingEchoCount: 0,
                competingEchoCorrelations: [],
                ringingDetected: false,
                ringingTailDB: nil,
                usedDirectSubtraction: false,
                rawWavFilename: wavFilename,
                calibrationIDUsed: activeCalibration?.id
            )
            entries.insert(entry, at: 0)
            statusMessage = "Capture Open-Air Reference first for \(wf.shortCode) direct-bleed subtraction."
            return entry
        }

        // During raw anchor collection prior to fitting two-distance calibration, use a provisional
        // zero-latency diagnostic calibration matching the active route so observed direct-to-echo
        // timing and correlations can be recorded without inventing a calibrated latency.
        let useCal: ProbeCalibration
        let calIDUsed: UUID?
        if let cal = activeCalibration, role != .anchor1, role != .anchor2 {
            useCal = cal
            calIDUsed = cal.id
        } else {
            useCal = ProbeCalibration(
                id: UUID(),
                routeID: capture.routeID,
                sampleRate: capture.sampleRate,
                knownDistance1MM: 300,
                knownDistance2MM: 600,
                calibratedLatencyMS: 0.0,
                referenceRoomTempC: parsedTemp ?? 20.0,
                maximumPathResidualMS: provisionalResidualLimitMS,
                createdAt: capture.timestamp
            )
            calIDUsed = nil
        }

        // Use a wider timing tolerance during raw anchor collection so systematic instrument latency
        // (up to ~1.5 ms) does not hide the anchor echo prior to latency calibration.
        let tolMM: Double = (calIDUsed == nil && (role == .anchor1 || role == .anchor2)) ? 120.0 : 30.0
        let measurement = ActiveMeasuringStick.evaluate(
            capture: capture,
            signal: sig,
            calibration: useCal,
            roomTempC: parsedTemp,
            operatorDistanceMM: parsedDist,
            phoneThermalState: currentThermalState,
            distanceToleranceMM: tolMM,
            openAirReference: openAirRef
        )

        let signedErr: Double? = {
            guard let a = measurement.acousticDistanceMM, let o = measurement.operatorDistanceMM else { return nil }
            return a - o
        }()

        let entry = CalibrationCaptureEntry(
            id: UUID(),
            sequenceNumber: seq,
            capturedAt: capture.timestamp,
            role: role,
            waveform: wf,
            operatorDistanceMM: parsedDist,
            ambientTempC: parsedTemp,
            thermometerSource: thermometerSource,
            reflectorNote: reflectorNote,
            routeID: capture.routeID,
            sampleRate: capture.sampleRate,
            recordedSamples: sampleCount,
            clippedSamples: 0,
            phoneThermalState: measurement.phoneThermalState,
            status: measurement.status,
            reason: measurement.reason,
            userPrompt: measurement.userPrompt,
            acousticDistanceMM: measurement.acousticDistanceMM,
            signedErrorMM: signedErr,
            predictedEchoMS: measurement.predictedEchoMS,
            observedEchoMS: measurement.observedEchoMS,
            residualMS: measurement.residualMS,
            estimatedAirTemperatureC: measurement.estimatedAirTemperatureC,
            directCorrelation: measurement.directCorrelation,
            echoCorrelation: measurement.echoCorrelation,
            competingEchoCount: measurement.echoCandidates.count,
            competingEchoCorrelations: measurement.echoCandidates.map(\.correlation),
            ringingDetected: measurement.ringingDetected,
            ringingTailDB: measurement.ringingTailDB,
            usedDirectSubtraction: measurement.usedDirectSubtraction,
            rawWavFilename: wavFilename,
            calibrationIDUsed: calIDUsed
        )
        entries.insert(entry, at: 0)
        if storeAsOpenAirReference || role == .openAirControl {
            statusMessage = "Open-Air capture #\(seq) saved (\(entry.status.rawValue): \(entry.reason))."
        } else {
            statusMessage = "Capture #\(seq) recorded (\(entry.status.rawValue): \(entry.reason))."
        }
        return entry
    }

    /// Fits a diagnostic two-distance `ProbeCalibration` from valid Anchor 1 (`d₁`) and Anchor 2 (`d₂`) captures.
    /// Fails closed if anchors are missing, inconsistent, or exceed the provisional 0.12 ms latency residual limit.
    /// Never modifies Chemical Library signatures or frozen validation thresholds.
    @discardableResult
    public func fitTwoDistanceCalibration(for waveform: DiagnosticProbeWaveform? = nil) -> ProbeCalibration? {
        let wf = waveform ?? selectedWaveform
        let d1Valid = entries.filter {
            $0.role == .anchor1 && $0.waveform == wf && $0.clippedSamples == 0 &&
            $0.observedEchoMS != nil && $0.operatorDistanceMM != nil && $0.ambientTempC != nil
        }
        let d2Valid = entries.filter {
            $0.role == .anchor2 && $0.waveform == wf && $0.clippedSamples == 0 &&
            $0.observedEchoMS != nil && $0.operatorDistanceMM != nil && $0.ambientTempC != nil
        }
        guard !d1Valid.isEmpty, !d2Valid.isEmpty else {
            statusMessage = "Need valid Anchor 1 (d₁) and Anchor 2 (d₂) captures for \(wf.shortCode) before fitting calibration."
            return nil
        }
        let route1 = d1Valid[0].routeID
        let sr1 = d1Valid[0].sampleRate
        guard d1Valid.allSatisfy({ $0.routeID == route1 && abs($0.sampleRate - sr1) < 1 }),
              d2Valid.allSatisfy({ $0.routeID == route1 && abs($0.sampleRate - sr1) < 1 }) else {
            statusMessage = "Calibration rejected: mixed audio routes or sample rates between d₁ and d₂."
            return nil
        }
        guard let d1MM = Self.median(d1Valid.compactMap(\.operatorDistanceMM)),
              let t1C = Self.median(d1Valid.compactMap(\.ambientTempC)),
              let ms1 = Self.median(d1Valid.compactMap(\.observedEchoMS)),
              let d2MM = Self.median(d2Valid.compactMap(\.operatorDistanceMM)),
              let t2C = Self.median(d2Valid.compactMap(\.ambientTempC)),
              let ms2 = Self.median(d2Valid.compactMap(\.observedEchoMS)) else {
            statusMessage = "Calibration rejected: incomplete anchor measurements."
            return nil
        }
        do {
            let cal = try CalibrationBuilder.create(
                CalibrationAnchor(knownDistanceMM: d1MM, roomTemperatureC: t1C, measuredDirectToEchoMS: ms1),
                CalibrationAnchor(knownDistanceMM: d2MM, roomTemperatureC: t2C, measuredDirectToEchoMS: ms2),
                routeID: route1,
                sampleRate: sr1,
                allowedSlopeRelativeError: 0.08,
                residualToleranceMS: provisionalResidualLimitMS
            )
            activeCalibration = cal
            statusMessage = String(
                format: "Diagnostic calibration fitted (t₀ = %.3f ms, residual limit ≤ %.2f ms). Next: test held-out d₃ = 450 mm.",
                cal.calibratedLatencyMS,
                cal.maximumPathResidualMS
            )
            return cal
        } catch {
            statusMessage = "Calibration rejected (fail-closed): slope, temperature, or latency residual exceeded limits."
            return nil
        }
    }

    public func clearActiveCalibration() {
        activeCalibration = nil
        statusMessage = "Active diagnostic calibration cleared (all recorded captures preserved)."
    }

    public func computeSummary() -> CalibrationSessionSummary {
        let d1All = entries.filter { $0.role == .anchor1 }
        let d1Valid = d1All.filter { $0.observedEchoMS != nil && $0.clippedSamples == 0 }
        let d2All = entries.filter { $0.role == .anchor2 }
        let d2Valid = d2All.filter { $0.observedEchoMS != nil && $0.clippedSamples == 0 }
        let d3All = entries.filter { $0.role == .heldOutValidation }
        let d3Valid = d3All.filter { $0.status == .consistent && $0.signedErrorMM != nil }
        let openAll = entries.filter { $0.role == .openAirControl }
        let openFalse = openAll.filter { $0.status == .consistent }.count

        let d3Errs = d3Valid.compactMap(\.signedErrorMM)
        return CalibrationSessionSummary(
            totalCaptures: entries.count,
            d1Total: d1All.count,
            d1Valid: d1Valid.count,
            d1TimingSDMS: Self.sampleSD(d1Valid.compactMap(\.observedEchoMS)),
            d2Total: d2All.count,
            d2Valid: d2Valid.count,
            d2TimingSDMS: Self.sampleSD(d2Valid.compactMap(\.observedEchoMS)),
            d3Total: d3All.count,
            d3Valid: d3Valid.count,
            d3MedianSignedErrorMM: Self.median(d3Errs),
            d3WorstAbsErrorMM: d3Errs.map { abs($0) }.max(),
            d3TimingSDMS: Self.sampleSD(d3Valid.compactMap(\.observedEchoMS)),
            openAirTotal: openAll.count,
            openAirFalseLocks: openFalse
        )
    }

    /// Exports immutable CSV + JSON report (+ references to all saved raw WAV captures), preserving 100% of failures.
    public func exportEvidenceBundle(now: Date = Date()) throws -> CalibrationExportArtifacts {
        try FileManager.default.createDirectory(at: exportDirectoryURL, withIntermediateDirectories: true)
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd_HHmmss"
        fmt.locale = Locale(identifier: "en_US_POSIX")
        let stamp = fmt.string(from: now)

        let report = CalibrationSessionReport(
            sessionID: sessionID,
            createdAt: sessionCreatedAt,
            exportedAt: now,
            note: "LA-SELF-MEASURE-UI-001 diagnostic export. Preserves all successes, failures, and abstentions. Does not activate any Chemical Library signature.",
            activeCalibration: activeCalibration,
            calibrationResidualLimitMS: provisionalResidualLimitMS,
            summary: computeSummary(),
            entries: entries.reversed()
        )

        let jsonURL = exportDirectoryURL.appendingPathComponent("LA_SelfMeasure_Cal_\(stamp).json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: jsonURL, options: .atomic)

        let csvURL = exportDirectoryURL.appendingPathComponent("LA_SelfMeasure_Cal_\(stamp).csv")
        let iso = ISO8601DateFormatter()
        var lines: [String] = [
            "seq,timestamp_iso,role,waveform,operator_distance_mm,ambient_temp_c,thermometer_source,reflector_note,route_id,sample_rate,recorded_samples,clipped_samples,thermal_state,status,reason,acoustic_distance_mm,signed_error_mm,predicted_echo_ms,observed_echo_ms,residual_ms,est_air_temp_c,direct_corr,echo_corr,competing_echo_count,competing_echo_corrs,ringing_detected,ringing_tail_db,used_direct_sub,calibration_id,raw_wav_file"
        ]
        for e in entries.reversed() {
            func opt(_ v: Double?, _ spec: String = "%.3f") -> String {
                guard let v, v.isFinite else { return "" }
                return String(format: spec, v)
            }
            func esc(_ s: String) -> String {
                s.replacingOccurrences(of: ",", with: ";").replacingOccurrences(of: "\n", with: " ")
            }
            let compTxt = e.competingEchoCorrelations.map { String(format: "%.3f", $0) }.joined(separator: ";")
            let row = [
                "\(e.sequenceNumber)",
                iso.string(from: e.capturedAt),
                e.role.rawValue,
                e.waveform.rawValue,
                opt(e.operatorDistanceMM, "%.1f"),
                opt(e.ambientTempC, "%.2f"),
                esc(e.thermometerSource),
                esc(e.reflectorNote),
                esc(e.routeID),
                String(format: "%.0f", e.sampleRate),
                "\(e.recordedSamples)",
                "\(e.clippedSamples)",
                e.phoneThermalState,
                e.status.rawValue,
                esc(e.reason),
                opt(e.acousticDistanceMM, "%.2f"),
                opt(e.signedErrorMM, "%.2f"),
                opt(e.predictedEchoMS, "%.4f"),
                opt(e.observedEchoMS, "%.4f"),
                opt(e.residualMS, "%.4f"),
                opt(e.estimatedAirTemperatureC, "%.2f"),
                opt(e.directCorrelation, "%.4f"),
                opt(e.echoCorrelation, "%.4f"),
                "\(e.competingEchoCount)",
                compTxt,
                e.ringingDetected ? "true" : "false",
                opt(e.ringingTailDB, "%.2f"),
                e.usedDirectSubtraction ? "true" : "false",
                e.calibrationIDUsed?.uuidString ?? "",
                e.rawWavFilename ?? ""
            ].joined(separator: ",")
            lines.append(row)
        }
        try lines.joined(separator: "\n").write(to: csvURL, atomically: true, encoding: .utf8)

        let artifacts = CalibrationExportArtifacts(csvURL: csvURL, jsonURL: jsonURL, wavURLs: savedWavURLs)
        lastExportArtifacts = artifacts
        statusMessage = "Exported \(entries.count) captures (CSV + JSON + \(savedWavURLs.count) WAV files)."
        return artifacts
    }

    // MARK: - Private Raw WAV & Stats Helpers

    private func saveRawWAV(
        samples: [Float],
        sampleRate: Double,
        sequence: Int,
        role: CalibrationCaptureRole,
        waveform: DiagnosticProbeWaveform
    ) -> String? {
        do {
            try FileManager.default.createDirectory(at: exportDirectoryURL, withIntermediateDirectories: true)
            let name = String(format: "LA_SM_%03d_%@_%@.wav", sequence, waveform.shortCode, role.rawValue)
            let url = exportDirectoryURL.appendingPathComponent(name)
            let wavData = Self.encodePCM16WAV(samples: samples, sampleRate: Int(sampleRate.rounded()))
            try wavData.write(to: url, options: .atomic)
            savedWavURLs.append(url)
            return name
        } catch {
            return nil
        }
    }

    public static func encodePCM16WAV(samples: [Float], sampleRate: Int) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate: UInt32 = UInt32(sampleRate) * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign: UInt16 = numChannels * (bitsPerSample / 8)
        let dataSize: UInt32 = UInt32(samples.count * 2)
        let chunkSize: UInt32 = 36 + dataSize

        var data = Data(capacity: Int(44 + dataSize))
        func appendLE<T: FixedWidthInteger>(_ value: T) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        data.append("RIFF".data(using: .ascii)!)
        appendLE(chunkSize)
        data.append("WAVE".data(using: .ascii)!)
        data.append("fmt ".data(using: .ascii)!)
        appendLE(UInt32(16))
        appendLE(UInt16(1)) // PCM
        appendLE(numChannels)
        appendLE(UInt32(sampleRate))
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bitsPerSample)
        data.append("data".data(using: .ascii)!)
        appendLE(dataSize)
        for s in samples {
            let clamped = s.isFinite ? max(-1.0, min(1.0, s)) : 0.0
            let int16 = Int16((clamped * 32767.0).rounded())
            appendLE(int16)
        }
        return data
    }

    private static func median(_ values: [Double]) -> Double? {
        let s = values.filter(\.isFinite).sorted()
        guard !s.isEmpty else { return nil }
        let mid = s.count / 2
        if s.count % 2 == 0 {
            return 0.5 * (s[mid - 1] + s[mid])
        }
        return s[mid]
    }

    private static func sampleSD(_ values: [Double]) -> Double? {
        let finite = values.filter(\.isFinite)
        guard finite.count >= 2 else { return nil }
        let mean = finite.reduce(0.0, +) / Double(finite.count)
        let sumSq = finite.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) }
        return sqrt(max(0.0, sumSq / Double(finite.count - 1)))
    }
}
