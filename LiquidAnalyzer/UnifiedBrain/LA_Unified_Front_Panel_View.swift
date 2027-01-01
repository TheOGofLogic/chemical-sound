import AVFAudio
import Foundation
import SwiftUI

// LA-FRONT-PANEL-001 | Build 58 Redesigned Liquid Analyzer Main Panel (Copilot Layout + Real 3D + Distance & Acoustic Thermometer)
//
// Matches the approved Copilot main-panel aesthetic & layout while adding ONLY:
//   - Acoustic Distance control & readout (mm ± unc)
//   - Acoustic Thermometer control & fail-closed liquid-temperature readout
//     (Estimated Liquid Temp + Temperature Status: Measured / Estimated / Unavailable — never ambient air)
//
// Every control on the screen is fully wired & functional:
//   - Top Nav Bar (Analyze | Library | Learn / Train | History | 3D View) + Info & Settings buttons
//   - Tell the Brain (Type Name + always-visible input, Speak Name via SFSpeechRecognizer + LAAudioLease,
//     Scan Label / Barcode via live iOS Camera + Vision OCR/Barcode, or Unknown Liquid)
//   - Choose Scan Mode (1 Scan | 20 Scans | Train Scan) + mode info sheet
//   - Acoustic Distance & Acoustic Thermometer strip
//   - Analyze the Liquid (glossy 3D glass beaker + glowing emerald Scan Liquid CTA)
//   - Always-visible Results & Actions panel with REAL live rotating 3D SceneKit molecular graphic,
//     Explore the Liquid (Hear Liquid Acoustic Sound | Hear Musical Note | View 3D Model),
//     and bottom action row (Confirm & Save | View Scan Data | Add to Library).
//
// Preserves Builds 51–57 tags, frozen CompilerValidationPolicy, and read-only Molecular Note Library untouched.

// MARK: - Front Panel Modes & Models

public enum LAFrontPanelInputMethod: String, CaseIterable, Identifiable, Sendable {
    case unknown = "Unknown Liquid"
    case typed = "Type Name"
    case spoken = "Speak Name"
    case labelBarcode = "Scan Label"

    public var id: String { rawValue }

    public var iconName: String {
        switch self {
        case .unknown: return "flask"
        case .typed: return "keyboard"
        case .spoken: return "mic.fill"
        case .labelBarcode: return "barcode.viewfinder"
        }
    }
}

public enum LAFrontPanelScanMode: String, CaseIterable, Identifiable, Sendable {
    case singleScan = "1 Scan"
    case repeatability20x = "20 Scans"
    case trainScan = "Train Scan"

    public var id: String { rawValue }

    public var primarySubtitle: String {
        switch self {
        case .singleScan: return "Quick ID"
        case .repeatability20x: return "High-Confidence Avg"
        case .trainScan: return "Learn & Add to Library"
        }
    }

    public var secondarySubtitle: String {
        switch self {
        case .singleScan: return "(Single Measure)"
        case .repeatability20x: return "(Reduced Uncertainty)"
        case .trainScan: return "(Multiple Captures)"
        }
    }

    public var subtitle: String { primarySubtitle }

    public var iconName: String {
        switch self {
        case .singleScan: return "flask"
        case .repeatability20x: return "flask.fill"
        case .trainScan: return "graduationcap.fill"
        }
    }
}

public enum LAFrontPanelAudioChoice: String, Equatable, Sendable {
    case none
    case measuredAcousticWaveform
    case molecularMusicalNote
}

/// Explicit status for liquid temperature readout — preserves air-vs-liquid separation.
public enum LALiquidTemperatureStatus: String, Codable, Equatable, Sendable {
    case measured = "Measured"
    case estimated = "Estimated"
    case unavailable = "Unavailable"
}

/// Acoustic distance & strictly gated liquid-temperature readout.
/// Air-path distance alone NEVER establishes liquid temperature; unvalidated estimators fail closed to `.unavailable`.
public struct LAAcousticDistanceAndTempReading: Equatable, Sendable {
    public let distanceMM: Double
    public let distanceUncertaintyMM: Double
    public let estimatedLiquidTempC: Double?
    public let estimatedLiquidTempUncertaintyC: Double?
    public let temperatureStatus: LALiquidTemperatureStatus
    public let isValidatedLiquidTempEstimator: Bool
    public let isAirPathOnly: Bool
    public let airPathAcousticTempC: Double?
    public let provenanceLabel: String
    public let measuredAt: Date

    public init(
        distanceMM: Double,
        distanceUncertaintyMM: Double,
        estimatedLiquidTempC: Double? = nil,
        estimatedLiquidTempUncertaintyC: Double? = nil,
        temperatureStatus: LALiquidTemperatureStatus = .unavailable,
        isValidatedLiquidTempEstimator: Bool = false,
        isAirPathOnly: Bool = true,
        airPathAcousticTempC: Double? = nil,
        provenanceLabel: String = "Air-Path Acoustic Distance (Liquid Temperature Unavailable)",
        measuredAt: Date = Date()
    ) {
        self.distanceMM = distanceMM
        self.distanceUncertaintyMM = distanceUncertaintyMM
        self.isValidatedLiquidTempEstimator = isValidatedLiquidTempEstimator
        self.isAirPathOnly = isAirPathOnly
        self.airPathAcousticTempC = airPathAcousticTempC
        self.provenanceLabel = provenanceLabel
        self.measuredAt = measuredAt

        if isAirPathOnly {
            self.estimatedLiquidTempC = nil
            self.estimatedLiquidTempUncertaintyC = nil
            self.temperatureStatus = .unavailable
        } else if temperatureStatus == .measured, let t = estimatedLiquidTempC, t.isFinite {
            self.estimatedLiquidTempC = t
            self.estimatedLiquidTempUncertaintyC = estimatedLiquidTempUncertaintyC
            self.temperatureStatus = .measured
        } else if temperatureStatus == .estimated, isValidatedLiquidTempEstimator, let t = estimatedLiquidTempC, t.isFinite {
            self.estimatedLiquidTempC = t
            self.estimatedLiquidTempUncertaintyC = estimatedLiquidTempUncertaintyC
            self.temperatureStatus = .estimated
        } else {
            self.estimatedLiquidTempC = nil
            self.estimatedLiquidTempUncertaintyC = nil
            self.temperatureStatus = .unavailable
        }
    }
}

public struct LAFrontPanelResultState: Equatable, Sendable {
    public let outcome: LASecureDecisionOutcome
    public let displayTitle: String
    public let formulaDisplay: String?
    public let estimatedLiquidTempC: Double?
    public let estimatedLiquidTempUncertaintyC: Double?
    public let temperatureStatus: LALiquidTemperatureStatus
    public let liquidTempSourceLabel: String
    public let acousticDistanceMM: Double?
    public let acousticStatusSummary: String
    public let measuredWAVURL: URL?
    public let authoritativeNote: LANoteLinkRecord?
    public let suggestedUserHint: String?
    public let scanMode: LAFrontPanelScanMode

    public init(
        outcome: LASecureDecisionOutcome,
        displayTitle: String,
        formulaDisplay: String? = nil,
        estimatedLiquidTempC: Double? = nil,
        estimatedLiquidTempUncertaintyC: Double? = nil,
        temperatureStatus: LALiquidTemperatureStatus = .unavailable,
        liquidTempSourceLabel: String = "Temperature Status: Unavailable",
        acousticDistanceMM: Double? = nil,
        acousticStatusSummary: String,
        measuredWAVURL: URL? = nil,
        authoritativeNote: LANoteLinkRecord? = nil,
        suggestedUserHint: String? = nil,
        scanMode: LAFrontPanelScanMode = .singleScan
    ) {
        self.outcome = outcome
        self.displayTitle = displayTitle
        self.formulaDisplay = formulaDisplay
        self.estimatedLiquidTempC = temperatureStatus == .unavailable ? nil : estimatedLiquidTempC
        self.estimatedLiquidTempUncertaintyC = temperatureStatus == .unavailable ? nil : estimatedLiquidTempUncertaintyC
        self.temperatureStatus = (estimatedLiquidTempC == nil) ? .unavailable : temperatureStatus
        self.liquidTempSourceLabel = liquidTempSourceLabel
        self.acousticDistanceMM = acousticDistanceMM
        self.acousticStatusSummary = acousticStatusSummary
        self.measuredWAVURL = measuredWAVURL
        self.authoritativeNote = authoritativeNote
        self.suggestedUserHint = suggestedUserHint
        self.scanMode = scanMode
    }

    public var canPlayMeasuredAcousticSound: Bool {
        measuredWAVURL != nil
    }

    public var canPlayMusicalNote: Bool {
        authoritativeNote != nil && !(authoritativeNote?.authoritativeFrequenciesHz.isEmpty ?? true)
    }

    public var resolvedMolecule3D: LAMolecule3DKind {
        LAMolecule3DKind.resolve(title: displayTitle, formula: formulaDisplay)
    }
}

// MARK: - ViewModel (Test-Verifiable State, Real Speaker Audio Playback, Distance & Acoustic Thermometer)

@MainActor
public final class LAUnifiedFrontPanelViewModel: ObservableObject {
    @Published public var selectedInputMethod: LAFrontPanelInputMethod = .unknown
    @Published public var typedLiquidHint: String = ""
    @Published public var spokenTranscript: String = ""
    @Published public var scannedLabelHint: String = ""
    @Published public var selectedScanMode: LAFrontPanelScanMode = .singleScan
    @Published public var isListeningForVoiceHint: Bool = false
    @Published public var isMeasuringDistance: Bool = false
    @Published public var isScanning: Bool = false
    @Published public var activeAudioPlayback: LAFrontPanelAudioChoice = .none
    @Published public var statusBanner: String?
    @Published public var acousticDistanceAndTemp: LAAcousticDistanceAndTempReading?
    @Published public var latestResult: LAFrontPanelResultState?
    @Published public var validatedLibraryCount: Int = 0
    @Published public var show3DReferenceSheet: Bool = false
    @Published public var showInfoSheet: Bool = false
    @Published public var showScanModeInfoSheet: Bool = false
    @Published public var showThermometerSheet: Bool = false

    private let audioLease: LAAudioLease
    private let noteLibrary: LAExistingNoteLibraryLookup
    private var audioPlayer: AVAudioPlayer?

    public init(
        audioLease: LAAudioLease = LAAudioLease(),
        noteLibrary: LAExistingNoteLibraryLookup = LAExistingMolecularNoteLibraryAdapter()
    ) {
        self.audioLease = audioLease
        self.noteLibrary = noteLibrary
    }

    public var activeSuggestedHint: String? {
        let raw: String
        switch selectedInputMethod {
        case .unknown:
            return nil
        case .typed:
            raw = typedLiquidHint
        case .spoken:
            raw = spokenTranscript
        case .labelBarcode:
            raw = scannedLabelHint
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Unified text box binding shown directly inside "Tell the Brain" just like Copilot's design.
    public var unifiedHintText: String {
        get {
            switch selectedInputMethod {
            case .unknown: return typedLiquidHint
            case .typed: return typedLiquidHint
            case .spoken: return spokenTranscript
            case .labelBarcode: return scannedLabelHint
            }
        }
        set {
            typedLiquidHint = newValue
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                selectedInputMethod = .unknown
            } else {
                selectedInputMethod = .typed
            }
        }
    }

    public var active3DMolecule: LAMolecule3DKind {
        if let res = latestResult {
            switch res.outcome {
            case .liquidIdentified, .signatureMatch, .noteMatch:
                return res.resolvedMolecule3D
            case .provisionalOrUnknown:
                if let hint = activeSuggestedHint {
                    return LAMolecule3DKind.resolve(title: hint, formula: nil)
                }
                return .unknown
            }
        }
        if let hint = activeSuggestedHint {
            return LAMolecule3DKind.resolve(title: hint, formula: nil)
        }
        return .water
    }

    public func selectUnknownLiquid() {
        selectedInputMethod = .unknown
        typedLiquidHint = ""
        spokenTranscript = ""
        scannedLabelHint = ""
        statusBanner = "Set to Unknown Liquid (no pre-scan hint)."
    }

    public func applyLabelScanResult(_ scan: LALabelScanResult) {
        selectedInputMethod = .labelBarcode
        let label = scan.suggestedLiquidHint ?? scan.rawText
        scannedLabelHint = label
        typedLiquidHint = label
        if let bc = scan.barcodePayload, !bc.isEmpty {
            statusBanner = "Eyes scanned label/barcode (\(bc)): \"\(label)\" — optional hint only."
        } else if !label.isEmpty {
            statusBanner = "Eyes read label: \"\(label)\" — optional hint only."
        } else {
            statusBanner = "No readable label text detected — you can type or choose Unknown Liquid."
        }
    }

    /// Captures a spoken liquid hint via Ears under the exclusive `LAAudioLease`.
    public func captureSpokenHint(using voiceInput: LAVoiceInput) async {
        selectedInputMethod = .spoken
        guard await audioLease.begin(.voiceListening) else {
            statusBanner = "Audio session busy — finish active acoustic measurement before speaking."
            return
        }
        isListeningForVoiceHint = true
        do {
            let text = try await voiceInput.transcribeOnce().trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                statusBanner = "No speech detected — you can type the liquid name or choose Unknown."
            } else {
                spokenTranscript = text
                typedLiquidHint = text
                statusBanner = "Heard \"\(text)\" (saved as suggested hint only — not a verified result)."
            }
        } catch {
            statusBanner = "Speech unavailable — switch to Type Name or Unknown Liquid."
        }
        isListeningForVoiceHint = false
        await audioLease.end(.voiceListening)
    }

    /// Measures acoustic distance and strictly gated liquid temperature under the exclusive `LAAudioLease`.
    public func measureAcousticDistanceAndTemperature(
        using measurementClosure: @Sendable () async throws -> LAAcousticDistanceAndTempReading
    ) async {
        guard await audioLease.begin(.acousticCapture) else {
            statusBanner = "Audio session busy — wait for voice or scan to finish."
            return
        }
        isMeasuringDistance = true
        do {
            let reading = try await measurementClosure()
            acousticDistanceAndTemp = reading
            let tempSummary: String
            if let t = reading.estimatedLiquidTempC, reading.temperatureStatus != .unavailable {
                let unc = reading.estimatedLiquidTempUncertaintyC.map { String(format: " ± %.1f °C", $0) } ?? ""
                tempSummary = String(format: "Estimated Liquid Temp: %.1f °C%@ (%@)", t, unc, reading.temperatureStatus.rawValue)
            } else {
                tempSummary = "Temperature Status: Unavailable"
            }
            statusBanner = String(
                format: "Acoustic Distance: %.1f mm (±%.1f mm) • %@",
                reading.distanceMM,
                reading.distanceUncertaintyMM,
                tempSummary
            )
        } catch {
            acousticDistanceAndTemp = nil
            statusBanner = "Acoustic distance probe failed — Estimated Liquid Temp: Unavailable."
        }
        isMeasuringDistance = false
        await audioLease.end(.acousticCapture)
    }

    /// Records a qualified direct liquid temperature reading or validated estimator value from the Acoustic Thermometer sheet.
    public func recordQualifiedLiquidTemperature(tempC: Double?, uncertaintyC: Double?, status: LALiquidTemperatureStatus, validatedEstimator: Bool) {
        let distMM = acousticDistanceAndTemp?.distanceMM ?? 0.0
        let distUnc = acousticDistanceAndTemp?.distanceUncertaintyMM ?? 0.0
        let reading = LAAcousticDistanceAndTempReading(
            distanceMM: distMM,
            distanceUncertaintyMM: distUnc,
            estimatedLiquidTempC: tempC,
            estimatedLiquidTempUncertaintyC: uncertaintyC,
            temperatureStatus: status,
            isValidatedLiquidTempEstimator: validatedEstimator,
            isAirPathOnly: false,
            provenanceLabel: status == .measured ? "Qualified Liquid Probe" : (status == .estimated ? "Validated Acoustic Thermal Estimator" : "Unavailable")
        )
        acousticDistanceAndTemp = reading
        if let t = reading.estimatedLiquidTempC, reading.temperatureStatus != .unavailable {
            statusBanner = String(format: "Liquid Temp recorded: %.1f °C (%@).", t, reading.temperatureStatus.rawValue)
        } else {
            statusBanner = "Temperature Status: Unavailable (air-path/ambient excluded)."
        }
    }

    private func activateSpeakerPlaybackSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.overrideOutputAudioPort(.none)
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
        #endif
    }

    /// Plays the stored raw measured acoustic WAV recording (User Choice #1).
    public func togglePlayMeasuredAcousticSound() {
        if activeAudioPlayback == .measuredAcousticWaveform {
            stopAudioPlayback()
            return
        }
        guard let url = latestResult?.measuredWAVURL else {
            statusBanner = "No stored acoustic waveform yet — tap Scan Liquid first."
            return
        }
        stopAudioPlayback()
        activateSpeakerPlaybackSession()
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.volume = 1.0
            player.prepareToPlay()
            player.play()
            audioPlayer = player
            activeAudioPlayback = .measuredAcousticWaveform
            statusBanner = "Playing stored measured acoustic waveform."
        } catch {
            statusBanner = "Unable to play stored acoustic waveform."
        }
    }

    /// Plays the authoritative note from the read-only Existing Molecular Note Library (User Choice #2).
    public func togglePlayMolecularMusicalNote() {
        if activeAudioPlayback == .molecularMusicalNote {
            stopAudioPlayback()
            return
        }
        guard let note = latestResult?.authoritativeNote,
              !note.authoritativeFrequenciesHz.isEmpty else {
            statusBanner = "No authoritative molecular note linked yet — identify a liquid first."
            return
        }
        stopAudioPlayback()
        activateSpeakerPlaybackSession()
        do {
            let wav = LAMusicalReplayRecognizer.synthesizeNotePlaybackWAV(
                frequenciesHz: note.authoritativeFrequenciesHz,
                timbre: .warmBell,
                durationSeconds: 2.2
            )
            let tmpURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("LA_FrontPanel_Note_\(note.existingNoteID).wav")
            try wav.write(to: tmpURL, options: .atomic)
            let player = try AVAudioPlayer(contentsOf: tmpURL)
            player.volume = 1.0
            player.prepareToPlay()
            player.play()
            audioPlayer = player
            activeAudioPlayback = .molecularMusicalNote
            statusBanner = "Playing authoritative molecular note: \(note.displayNoteName)."
        } catch {
            statusBanner = "Unable to play molecular musical note."
        }
    }

    public func stopAudioPlayback() {
        audioPlayer?.stop()
        audioPlayer = nil
        activeAudioPlayback = .none
    }

    /// Applies a typed `LASecureDecisionOutcome`, clearing any stale temperature when `.unavailable`.
    public func applySecureOutcome(
        _ outcome: LASecureDecisionOutcome,
        measuredWAVURL: URL?,
        estimatedLiquidTempC: Double?,
        estimatedLiquidTempUncertaintyC: Double?,
        temperatureStatus: LALiquidTemperatureStatus = .unavailable,
        liquidTempSourceLabel: String = "Temperature Status: Unavailable"
    ) {
        let distMM = acousticDistanceAndTemp?.distanceMM
        let resolvedStatus: LALiquidTemperatureStatus
        let resolvedTemp: Double?
        let resolvedUnc: Double?
        if let t = estimatedLiquidTempC, t.isFinite, temperatureStatus != .unavailable {
            resolvedStatus = temperatureStatus
            resolvedTemp = t
            resolvedUnc = estimatedLiquidTempUncertaintyC
        } else {
            resolvedStatus = .unavailable
            resolvedTemp = nil
            resolvedUnc = nil
            if let prior = acousticDistanceAndTemp, prior.estimatedLiquidTempC != nil {
                acousticDistanceAndTemp = LAAcousticDistanceAndTempReading(
                    distanceMM: prior.distanceMM,
                    distanceUncertaintyMM: prior.distanceUncertaintyMM,
                    estimatedLiquidTempC: nil,
                    estimatedLiquidTempUncertaintyC: nil,
                    temperatureStatus: .unavailable,
                    isValidatedLiquidTempEstimator: false,
                    isAirPathOnly: true,
                    provenanceLabel: "Temperature Status: Unavailable (Cleared Stale Reading)"
                )
            }
        }

        switch outcome {
        case .liquidIdentified(let subID, let compKey, _, _, _, let noteLink, _):
            latestResult = LAFrontPanelResultState(
                outcome: outcome,
                displayTitle: subID,
                formulaDisplay: compKey,
                estimatedLiquidTempC: resolvedTemp,
                estimatedLiquidTempUncertaintyC: resolvedUnc,
                temperatureStatus: resolvedStatus,
                liquidTempSourceLabel: resolvedStatus == .unavailable ? "Temperature Status: Unavailable" : liquidTempSourceLabel,
                acousticDistanceMM: distMM,
                acousticStatusSummary: "Verified Live Probe • Matched",
                measuredWAVURL: measuredWAVURL,
                authoritativeNote: noteLink,
                suggestedUserHint: activeSuggestedHint,
                scanMode: selectedScanMode
            )
        case .signatureMatch(let refID, let subID, let mode, _, _, _):
            let noteLink: LANoteLinkRecord? = subID.flatMap { id in
                if case .found(let d) = noteLibrary.lookupNote(forCompositionKey: id) {
                    return LANoteLinkRecord(
                        substanceID: id,
                        existingNoteID: d.existingNoteID,
                        noteLibraryVersion: d.noteLibraryVersion,
                        compositionKey: id,
                        displayNoteName: d.displayNoteName,
                        authoritativeFrequenciesHz: d.baseFrequenciesHz
                    )
                }
                return nil
            }
            latestResult = LAFrontPanelResultState(
                outcome: outcome,
                displayTitle: subID ?? refID,
                formulaDisplay: nil,
                estimatedLiquidTempC: nil,
                estimatedLiquidTempUncertaintyC: nil,
                temperatureStatus: .unavailable,
                liquidTempSourceLabel: "Temperature Status: Unavailable (Audio Replay)",
                acousticDistanceMM: distMM,
                acousticStatusSummary: "Audio Signature Match (\(mode.rawValue)) • Physical Presence Unverified",
                measuredWAVURL: measuredWAVURL,
                authoritativeNote: noteLink,
                suggestedUserHint: activeSuggestedHint,
                scanMode: selectedScanMode
            )
        case .noteMatch(let noteID, let subID, let colliding, let isAmb, _, _, _):
            let noteLink: LANoteLinkRecord? = (!isAmb ? subID : nil).flatMap { id in
                if case .found(let d) = noteLibrary.lookupNote(forCompositionKey: id) {
                    return LANoteLinkRecord(
                        substanceID: id,
                        existingNoteID: d.existingNoteID,
                        noteLibraryVersion: d.noteLibraryVersion,
                        compositionKey: id,
                        displayNoteName: d.displayNoteName,
                        authoritativeFrequenciesHz: d.baseFrequenciesHz
                    )
                }
                return nil
            }
            latestResult = LAFrontPanelResultState(
                outcome: outcome,
                displayTitle: isAmb ? "Ambiguous Note Collision (\(colliding.joined(separator: ", ")))" : (subID ?? noteID),
                formulaDisplay: nil,
                estimatedLiquidTempC: nil,
                estimatedLiquidTempUncertaintyC: nil,
                temperatureStatus: .unavailable,
                liquidTempSourceLabel: "Temperature Status: Unavailable (Musical Note Replay)",
                acousticDistanceMM: distMM,
                acousticStatusSummary: isAmb
                    ? "Ambiguous Musical Note Match • Physical Presence Unverified"
                    : "Musical Note Match Only (\(noteID)) • Physical Presence Unverified",
                measuredWAVURL: measuredWAVURL,
                authoritativeNote: noteLink,
                suggestedUserHint: activeSuggestedHint,
                scanMode: selectedScanMode
            )
        case .provisionalOrUnknown(let candidate, _, _, let reason, _, _):
            latestResult = LAFrontPanelResultState(
                outcome: outcome,
                displayTitle: candidate ?? activeSuggestedHint ?? "Unknown Liquid",
                formulaDisplay: nil,
                estimatedLiquidTempC: resolvedTemp,
                estimatedLiquidTempUncertaintyC: resolvedUnc,
                temperatureStatus: resolvedStatus,
                liquidTempSourceLabel: resolvedStatus == .unavailable ? "Temperature Status: Unavailable" : liquidTempSourceLabel,
                acousticDistanceMM: distMM,
                acousticStatusSummary: "Provisional / Unknown (\(reason)) • Not Enrolled",
                measuredWAVURL: measuredWAVURL,
                authoritativeNote: nil,
                suggestedUserHint: activeSuggestedHint,
                scanMode: selectedScanMode
            )
        }
    }

    /// Quarantined training/memory record — never auto-enrolls user-entered names into validated classifier.
    public func makeQuarantinedTrainSubmission(
        sampleID: String = UUID().uuidString,
        acousticProvenanceSHA256: String?
    ) -> LAMemoryRecord {
        LAMemoryRecord(
            sampleID: sampleID,
            acousticSummary: "Train Scan queued for validation compiler",
            acousticProvenanceSHA256: acousticProvenanceSHA256,
            temperatureC: latestResult?.estimatedLiquidTempC,
            temperatureUncertaintyC: latestResult?.estimatedLiquidTempUncertaintyC,
            temperatureSource: latestResult?.temperatureStatus.rawValue ?? LALiquidTemperatureStatus.unavailable.rawValue,
            proposedName: activeSuggestedHint,
            labelStatus: activeSuggestedHint != nil ? .userConfirmedProvisional : nil,
            result: .provisional,
            evidence: activeSuggestedHint.map { [LAEvidence(source: .typedUser, description: $0)] } ?? [],
            modelVersion: "LA-FRONT-PANEL-001-TRAIN-QUEUE"
        )
    }
}

// MARK: - Copilot-Matched Glowing Main Panel View (with Real 3D SceneKit + Distance & Acoustic Thermometer)

public struct LAUnifiedFrontPanelView: View {
    @ObservedObject public var viewModel: LAUnifiedFrontPanelViewModel
    public let onTriggerScan: (LAFrontPanelScanMode, String?) -> Void
    public let onTriggerDistanceAndTemp: () -> Void
    public let onTriggerVoiceHint: () -> Void
    public let onTriggerLabelScan: () -> Void
    public let onConfirmAndSave: () -> Void
    public let onViewScanData: () -> Void
    public let onAddToLibrary: () -> Void
    public let onOpenLibrary: () -> Void
    public let onOpenLearn: () -> Void
    public let onOpenHistory: () -> Void
    public let onOpenSettings: () -> Void

    @FocusState private var isHintFieldFocused: Bool

    public init(
        viewModel: LAUnifiedFrontPanelViewModel,
        onTriggerScan: @escaping (LAFrontPanelScanMode, String?) -> Void = { _, _ in },
        onTriggerDistanceAndTemp: @escaping () -> Void = {},
        onTriggerVoiceHint: @escaping () -> Void = {},
        onTriggerLabelScan: @escaping () -> Void = {},
        onConfirmAndSave: @escaping () -> Void = {},
        onViewScanData: @escaping () -> Void = {},
        onAddToLibrary: @escaping () -> Void = {},
        onOpenLibrary: @escaping () -> Void = {},
        onOpenLearn: @escaping () -> Void = {},
        onOpenHistory: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.onTriggerScan = onTriggerScan
        self.onTriggerDistanceAndTemp = onTriggerDistanceAndTemp
        self.onTriggerVoiceHint = onTriggerVoiceHint
        self.onTriggerLabelScan = onTriggerLabelScan
        self.onConfirmAndSave = onConfirmAndSave
        self.onViewScanData = onViewScanData
        self.onAddToLibrary = onAddToLibrary
        self.onOpenLibrary = onOpenLibrary
        self.onOpenLearn = onOpenLearn
        self.onOpenHistory = onOpenHistory
        self.onOpenSettings = onOpenSettings
    }

    // Luminous Copilot Navy-Blue Glass Palette
    private var glowCyan: Color { Color(red: 0.22, green: 0.80, blue: 1.00) }
    private var glowBlue: Color { Color(red: 0.14, green: 0.56, blue: 0.96) }
    private var glowGreen: Color { Color(red: 0.20, green: 0.88, blue: 0.52) }
    private var glowPurple: Color { Color(red: 0.56, green: 0.38, blue: 0.96) }
    private var glowAmber: Color { Color(red: 0.98, green: 0.72, blue: 0.24) }
    private var cardFillTop: Color { Color(red: 0.06, green: 0.15, blue: 0.29).opacity(0.92) }
    private var cardFillBottom: Color { Color(red: 0.04, green: 0.10, blue: 0.21).opacity(0.95) }

    public var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {
                headerBar
                topNavigationStrip
                tellTheBrainCard
                chooseScanModeCard
                acousticDistanceAndThermometerBar
                analyzeTheLiquidCard
                resultsAndActionsCard
                bottomStatusBar
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 98)
        }
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.02, green: 0.07, blue: 0.16),
                    Color(red: 0.04, green: 0.12, blue: 0.25),
                    Color(red: 0.02, green: 0.06, blue: 0.14)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        )
        .sheet(isPresented: $viewModel.show3DReferenceSheet) {
            LAMolecular3DViewerSheet(initialMolecule: viewModel.active3DMolecule)
        }
        .sheet(isPresented: $viewModel.showInfoSheet) {
            aboutBrainInfoSheet
        }
        .sheet(isPresented: $viewModel.showScanModeInfoSheet) {
            scanModeInfoSheet
        }
        .sheet(isPresented: $viewModel.showThermometerSheet) {
            LAAcousticThermometerSheet(viewModel: viewModel)
        }
    }

    // MARK: - Top Header Bar (Logo + Title + The Brain Ready + Info + Gear)

    private var headerBar: some View {
        HStack(spacing: 10) {
            // Glowing Water-Drop Acoustic Logo
            ZStack {
                Circle()
                    .fill(glowCyan.opacity(0.16))
                    .frame(width: 40, height: 40)
                Image(systemName: "drop.degreesign.fill")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(
                        LinearGradient(colors: [glowCyan, glowBlue], startPoint: .top, endPoint: .bottom)
                    )
                    .shadow(color: glowCyan.opacity(0.65), radius: 6)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .top, spacing: 2) {
                    Text("Liquid Analyzer")
                        .font(.system(size: 20, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                    Text("™")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.75))
                        .offset(y: 2)
                }
                Text("Acoustic • Thermal • Visual • Voice • Learning")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            // "The Brain / Ready" Pill
            HStack(spacing: 6) {
                Image(systemName: "brain.head.profile")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(glowCyan)
                VStack(alignment: .leading, spacing: 0) {
                    Text("The Brain")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                    Text(brainStatusText)
                        .font(.system(size: 9.5, weight: .heavy))
                        .foregroundStyle(brainStatusColor)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(red: 0.05, green: 0.14, blue: 0.27))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(glowCyan.opacity(0.55), lineWidth: 1)
                    )
            )

            Button { viewModel.showInfoSheet = true } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
            }
            .buttonStyle(.plain)

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
            }
            .buttonStyle(.plain)
        }
    }

    private var brainStatusText: String {
        if viewModel.isScanning { return "Scanning" }
        if viewModel.isListeningForVoiceHint { return "Listening" }
        if viewModel.isMeasuringDistance { return "Ranging" }
        return "Ready"
    }

    private var brainStatusColor: Color {
        (viewModel.isScanning || viewModel.isListeningForVoiceHint || viewModel.isMeasuringDistance)
            ? glowAmber
            : glowGreen
    }

    // MARK: - Top 5-Button Navigation Strip (Analyze | Library | Learn / Train | History | 3D View)

    private var topNavigationStrip: some View {
        HStack(spacing: 7) {
            topNavButton(title: "Analyze", icon: "flask", active: true, action: {})
            topNavButton(title: "Library", icon: "square.stack.3d.up", active: false, action: onOpenLibrary)
            topNavButton(title: "Learn / Train", icon: "book", active: false, action: onOpenLearn)
            topNavButton(title: "History", icon: "clock", active: false, action: onOpenHistory)
            topNavButton(title: "3D View", icon: "cube", active: false, action: { viewModel.show3DReferenceSheet = true })
        }
    }

    private func topNavButton(title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(.system(size: 10, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .foregroundStyle(active ? .white : .white.opacity(0.82))
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: active
                                ? [glowBlue.opacity(0.55), Color(red: 0.05, green: 0.24, blue: 0.48)]
                                : [Color(red: 0.07, green: 0.16, blue: 0.30), Color(red: 0.04, green: 0.11, blue: 0.22)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(active ? glowCyan : glowCyan.opacity(0.28), lineWidth: active ? 1.8 : 1)
                    )
                    .shadow(color: active ? glowCyan.opacity(0.40) : .clear, radius: 6)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Section 1: Tell the Brain (Optional)

    private var tellTheBrainCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                stepCircle("1")
                Text("Tell the Brain")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("(Optional)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(glowCyan)
                Spacer()
                if let banner = viewModel.statusBanner {
                    Text(banner)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(glowCyan)
                        .lineLimit(1)
                        .frame(maxWidth: 165, alignment: .trailing)
                }
            }

            HStack(spacing: 8) {
                // Left container: Type / Speak / Scan Label + Always-visible input box
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        hintMethodChip(
                            title: "Type Name",
                            icon: "keyboard",
                            selected: viewModel.selectedInputMethod == .typed,
                            accent: glowCyan,
                            action: {
                                viewModel.selectedInputMethod = .typed
                                isHintFieldFocused = true
                            }
                        )
                        hintMethodChip(
                            title: viewModel.isListeningForVoiceHint ? "Listening..." : "Speak Name",
                            icon: "mic.fill",
                            selected: viewModel.selectedInputMethod == .spoken,
                            accent: glowPurple,
                            action: {
                                viewModel.selectedInputMethod = .spoken
                                onTriggerVoiceHint()
                            }
                        )
                        hintMethodChip(
                            title: "Scan Label / Barcode",
                            icon: "barcode.viewfinder",
                            selected: viewModel.selectedInputMethod == .labelBarcode,
                            accent: glowCyan,
                            action: {
                                viewModel.selectedInputMethod = .labelBarcode
                                onTriggerLabelScan()
                            }
                        )
                    }

                    // Always-visible light input box matching Copilot's layout
                    TextField(
                        "e.g., Milk, Water, Oil ...",
                        text: Binding(
                            get: { viewModel.unifiedHintText },
                            set: { viewModel.unifiedHintText = $0 }
                        )
                    )
                    .focused($isHintFieldFocused)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(red: 0.12, green: 0.18, blue: 0.28))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(red: 0.86, green: 0.90, blue: 0.95))
                    )
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(red: 0.04, green: 0.10, blue: 0.20).opacity(0.85))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(glowCyan.opacity(0.28), lineWidth: 1)
                        )
                )

                Text("or")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white.opacity(0.75))

                // Right tall glowing "Unknown Liquid" button with checkmark badge
                let isUnknown = viewModel.selectedInputMethod == .unknown
                Button {
                    isHintFieldFocused = false
                    viewModel.selectUnknownLiquid()
                } label: {
                    ZStack(alignment: .topTrailing) {
                        VStack(spacing: 5) {
                            Image(systemName: "flask")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(.white)
                            Text("Unknown\nLiquid")
                                .font(.system(size: 11, weight: .bold))
                                .multilineTextAlignment(.center)
                                .foregroundStyle(.white)
                        }
                        .frame(width: 78)
                        .frame(maxHeight: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: isUnknown
                                            ? [glowBlue.opacity(0.45), Color(red: 0.05, green: 0.20, blue: 0.42)]
                                            : [Color(red: 0.05, green: 0.12, blue: 0.24), Color(red: 0.03, green: 0.08, blue: 0.18)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(isUnknown ? glowCyan : glowCyan.opacity(0.28), lineWidth: isUnknown ? 1.8 : 1)
                                )
                                .shadow(color: isUnknown ? glowCyan.opacity(0.40) : .clear, radius: 6)
                        )

                        if isUnknown {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(glowCyan)
                                .background(Circle().fill(Color.black))
                                .offset(x: 4, y: -4)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(glassCardBackground)
    }

    private func hintMethodChip(
        title: String,
        icon: String,
        selected: Bool,
        accent: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                Text(title)
                    .font(.system(size: 9.5, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.70)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .padding(.horizontal, 4)
            .foregroundStyle(.white)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? accent.opacity(0.32) : accent.opacity(0.11))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(selected ? accent : accent.opacity(0.35), lineWidth: selected ? 1.5 : 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Section 2: Choose Scan Mode (1 Scan | 20 Scans | Train Scan)

    private var chooseScanModeCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                stepCircle("2")
                Text("Choose Scan Mode")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Spacer()
                Button { viewModel.showScanModeInfoSheet = true } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.80))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                ForEach(LAFrontPanelScanMode.allCases) { mode in
                    let isSelected = viewModel.selectedScanMode == mode
                    Button {
                        viewModel.selectedScanMode = mode
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            HStack(spacing: 7) {
                                Image(systemName: mode.iconName)
                                    .font(.system(size: 19, weight: .semibold))
                                    .foregroundStyle(isSelected ? glowCyan : .white.opacity(0.85))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(mode.rawValue)
                                        .font(.system(size: 12.5, weight: .heavy))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text(mode.primarySubtitle)
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.80))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                    Text(mode.secondarySubtitle)
                                        .font(.system(size: 8.5))
                                        .foregroundStyle(.white.opacity(0.62))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(
                                        isSelected
                                            ? LinearGradient(colors: [glowBlue.opacity(0.42), Color(red: 0.05, green: 0.20, blue: 0.42)], startPoint: .top, endPoint: .bottom)
                                            : LinearGradient(colors: [Color(red: 0.05, green: 0.13, blue: 0.25), Color(red: 0.03, green: 0.09, blue: 0.19)], startPoint: .top, endPoint: .bottom)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .stroke(isSelected ? glowCyan : glowCyan.opacity(0.25), lineWidth: isSelected ? 1.8 : 1)
                                    )
                                    .shadow(color: isSelected ? glowCyan.opacity(0.35) : .clear, radius: 6)
                            )

                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(glowCyan)
                                    .background(Circle().fill(Color.black))
                                    .padding(4)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .background(glassCardBackground)
    }

    // MARK: - Added Instrument Strip: Acoustic Distance & Acoustic Thermometer

    private var acousticDistanceAndThermometerBar: some View {
        HStack(spacing: 8) {
            // Acoustic Distance Button + Readout
            Button(action: onTriggerDistanceAndTemp) {
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(glowCyan.opacity(0.20))
                            .frame(width: 32, height: 32)
                        Image(systemName: "ruler.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(glowCyan)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Acoustic Distance")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                        if let r = viewModel.acousticDistanceAndTemp, r.distanceMM > 0 {
                            Text(String(format: "%.1f mm (±%.1f)", r.distanceMM, r.distanceUncertaintyMM))
                                .font(.system(size: 12.5, weight: .heavy).monospacedDigit())
                                .foregroundStyle(glowCyan)
                        } else {
                            Text(viewModel.isMeasuringDistance ? "Measuring..." : "Tap to Measure")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(glowCyan)
                        }
                    }
                    Spacer(minLength: 2)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(red: 0.05, green: 0.14, blue: 0.27).opacity(0.92))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(glowCyan.opacity(0.48), lineWidth: 1.2)
                        )
                )
            }
            .buttonStyle(.plain)

            // Acoustic Thermometer Button + Fail-Closed Liquid Temp Readout
            Button {
                viewModel.showThermometerSheet = true
            } label: {
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(glowAmber.opacity(0.20))
                            .frame(width: 32, height: 32)
                        Image(systemName: "thermometer.medium")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(glowAmber)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Acoustic Thermometer")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        if let r = viewModel.acousticDistanceAndTemp,
                           let t = r.estimatedLiquidTempC,
                           r.temperatureStatus != .unavailable {
                            Text(String(format: "%.1f °C (%@)", t, r.temperatureStatus.rawValue))
                                .font(.system(size: 12, weight: .heavy).monospacedDigit())
                                .foregroundStyle(glowAmber)
                                .lineLimit(1)
                        } else if let t = viewModel.latestResult?.estimatedLiquidTempC,
                                  let st = viewModel.latestResult?.temperatureStatus,
                                  st != .unavailable {
                            Text(String(format: "%.1f °C (%@)", t, st.rawValue))
                                .font(.system(size: 12, weight: .heavy).monospacedDigit())
                                .foregroundStyle(glowAmber)
                                .lineLimit(1)
                        } else if let airT = viewModel.acousticDistanceAndTemp?.airPathAcousticTempC {
                            Text(String(format: "Air %.1f °C • Liq Unavail.", airT))
                                .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(glowAmber.opacity(0.92))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        } else {
                            Text("Tap to Measure")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(glowAmber.opacity(0.92))
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 2)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(red: 0.05, green: 0.14, blue: 0.27).opacity(0.92))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(glowAmber.opacity(0.48), lineWidth: 1.2)
                        )
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Section 3: Analyze the Liquid (3D Glass Beaker + Glowing Green Scan Liquid Pill)

    private var analyzeTheLiquidCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                stepCircle("3")
                Text("Analyze the Liquid")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Spacer()
            }

            HStack(spacing: 14) {
                LAGlossyBeakerGraphicView(isScanning: viewModel.isScanning)
                    .frame(width: 68, height: 66)

                Button {
                    isHintFieldFocused = false
                    onTriggerScan(viewModel.selectedScanMode, viewModel.activeSuggestedHint)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(Color(red: 0.65, green: 1.0, blue: 0.90))

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Scan Liquid")
                                .font(.system(size: 19, weight: .heavy, design: .rounded))
                                .foregroundStyle(.white)
                            Text("(\(viewModel.selectedScanMode.rawValue) • Acoustic + Thermal + Visual)")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.88))
                                .lineLimit(1)
                                .minimumScaleFactor(0.80)
                        }

                        Spacer(minLength: 4)

                        Image(systemName: "play.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.06, green: 0.56, blue: 0.44),
                                        Color(red: 0.12, green: 0.72, blue: 0.48),
                                        Color(red: 0.05, green: 0.46, blue: 0.38)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .stroke(Color(red: 0.45, green: 1.0, blue: 0.76), lineWidth: 2.0)
                            )
                            .shadow(color: glowGreen.opacity(0.55), radius: 12, y: 2)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(glassCardBackground)
    }

    // MARK: - Section 4: Results & Actions (Always Visible — 3 Columns + Live 3D SceneKit Molecule + 3 Bottom Actions)

    private var resultsAndActionsCard: some View {
        let result = viewModel.latestResult
        let molecule = viewModel.active3DMolecule

        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 7) {
                stepCircle("4")
                Text("Results & Actions")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Spacer()
                if let res = result {
                    typedOutcomePill(res.outcome)
                } else {
                    Text("AWAITING SCAN")
                        .font(.system(size: 9.5, weight: .black))
                        .foregroundStyle(glowCyan)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(glowCyan.opacity(0.18)))
                }
            }

            // Main 3-column section matching Copilot's layout: Telemetry | Live 3D Molecule | Explore the Liquid
            HStack(alignment: .top, spacing: 8) {
                // LEFT: Status & Real Telemetry
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) {
                        statusRingIcon(for: result?.outcome)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(result != nil ? "Result:" : "Reference Ready:")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.72))
                            Text(result?.displayTitle ?? (viewModel.activeSuggestedHint ?? "Ready to Scan"))
                                .font(.system(size: 15, weight: .heavy, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .minimumScaleFactor(0.80)
                        }
                    }

                    telemetryRow(
                        icon: "thermometer.medium",
                        label: "Liquid Temp:",
                        value: formattedLiquidTemp(result),
                        valueColor: (result?.estimatedLiquidTempC != nil || viewModel.acousticDistanceAndTemp?.estimatedLiquidTempC != nil)
                            ? glowAmber : .white.opacity(0.65)
                    )
                    telemetryRow(
                        icon: "ruler",
                        label: "Distance:",
                        value: formattedDistance,
                        valueColor: glowCyan
                    )
                    telemetryRow(
                        icon: "waveform",
                        label: "Acoustic Sig:",
                        value: result == nil ? "Awaiting" : (result!.outcome.isPhysicalLiquidIdentified ? "Matched" : "Recorded"),
                        valueColor: result?.outcome.isPhysicalLiquidIdentified == true ? glowGreen : .white.opacity(0.82)
                    )
                    telemetryRow(
                        icon: "music.note",
                        label: "Assigned Note:",
                        value: result?.authoritativeNote?.displayNoteName ?? "Unavailable",
                        valueColor: result?.authoritativeNote != nil ? glowCyan : .white.opacity(0.62)
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // CENTER: REAL LIVE ROTATING 3D SCENEKIT MOLECULAR GRAPHIC
                Button {
                    viewModel.show3DReferenceSheet = true
                } label: {
                    VStack(spacing: 2) {
                        LAMolecular3DSceneView(molecule: molecule, allowsCameraControl: false)
                            .frame(width: 86, height: 86)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Text(molecule.rawValue)
                            .font(.system(size: 12, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                        Text("Tap 3D")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(glowCyan.opacity(0.85))
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(0.03))
                    )
                }
                .buttonStyle(.plain)

                // RIGHT: Explore the Liquid (3 Stacked Working Buttons)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        Image(systemName: "music.note")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(glowCyan)
                        Text("Explore the Liquid")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.08)))

                    exploreButton(
                        title: "Hear Liquid Acoustic Sound",
                        subtitle: "Measured Waveform",
                        leftIcon: "waveform",
                        rightIcon: viewModel.activeAudioPlayback == .measuredAcousticWaveform ? "stop.circle.fill" : "play.circle.fill",
                        accent: glowCyan,
                        action: { viewModel.togglePlayMeasuredAcousticSound() }
                    )

                    exploreButton(
                        title: "Hear Musical Note",
                        subtitle: "Element/Compound Note",
                        leftIcon: "music.note",
                        rightIcon: viewModel.activeAudioPlayback == .molecularMusicalNote ? "stop.circle.fill" : "play.circle.fill",
                        accent: glowPurple,
                        action: { viewModel.togglePlayMolecularMusicalNote() }
                    )

                    exploreButton(
                        title: "View 3D Model",
                        subtitle: "Molecular Structure",
                        leftIcon: "cube",
                        rightIcon: "arrow.up.right.square",
                        accent: glowCyan,
                        action: { viewModel.show3DReferenceSheet = true }
                    )
                }
                .frame(maxWidth: .infinity)
            }

            // Prominent Larger "Add to Library" Hero Button (User Discretion — 1 Tap After Any Scan)
            Button(action: onAddToLibrary) {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.18))
                            .frame(width: 40, height: 40)
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Add to Library")
                            .font(.system(size: 16, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                        Text("Save Liquid, Acoustic Signature & 3D Model (User Discretion)")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.88))
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right.circle.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.90))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(LinearGradient(
                            colors: [
                                Color(red: 0.34, green: 0.22, blue: 0.72),
                                Color(red: 0.16, green: 0.38, blue: 0.78)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(glowCyan.opacity(0.85), lineWidth: 1.6)
                        )
                        .shadow(color: glowPurple.opacity(0.45), radius: 8, y: 2)
                )
            }
            .buttonStyle(.plain)

            // Secondary Action Buttons Row
            HStack(spacing: 8) {
                bottomActionButton(
                    title: "Confirm & Save",
                    subtitle: "Store with Evidence",
                    icon: "checkmark.circle",
                    gradient: [Color(red: 0.08, green: 0.50, blue: 0.30), Color(red: 0.05, green: 0.34, blue: 0.22)],
                    border: glowGreen.opacity(0.85),
                    action: onConfirmAndSave
                )
                bottomActionButton(
                    title: "View Scan Data",
                    subtitle: "Wave, Temp, Note",
                    icon: "book.pages",
                    gradient: [Color(red: 0.24, green: 0.16, blue: 0.52), Color(red: 0.15, green: 0.10, blue: 0.36)],
                    border: glowPurple.opacity(0.85),
                    action: onViewScanData
                )
            }
        }
        .padding(12)
        .background(glassCardBackground)
    }

    private func statusRingIcon(for outcome: LASecureDecisionOutcome?) -> some View {
        let icon: String
        let color: Color
        switch outcome {
        case .liquidIdentified:
            icon = "checkmark.circle"
            color = glowGreen
        case .signatureMatch:
            icon = "waveform.circle"
            color = glowCyan
        case .noteMatch:
            icon = "music.note"
            color = glowPurple
        case .provisionalOrUnknown:
            icon = "questionmark.circle"
            color = glowAmber
        case nil:
            icon = "flask"
            color = glowCyan
        }
        return Image(systemName: icon)
            .font(.system(size: 26, weight: .bold))
            .foregroundStyle(color)
            .shadow(color: color.opacity(0.55), radius: 6)
    }

    private func telemetryRow(icon: String, label: String, value: String, valueColor: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.68))
                .frame(width: 12)
            Text(label)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.70))
                .lineLimit(1)
            Text(value)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    private func exploreButton(
        title: String,
        subtitle: String,
        leftIcon: String,
        rightIcon: String,
        accent: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: leftIcon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(accent)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                    Text("(\(subtitle))")
                        .font(.system(size: 8))
                        .foregroundStyle(.white.opacity(0.66))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                }
                Spacer(minLength: 2)
                Image(systemName: rightIcon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(accent.opacity(0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(accent.opacity(0.55), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func bottomActionButton(
        title: String,
        subtitle: String,
        icon: String,
        gradient: [Color],
        border: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                    Text(subtitle)
                        .font(.system(size: 8))
                        .foregroundStyle(.white.opacity(0.78))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 7)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(LinearGradient(colors: gradient, startPoint: .top, endPoint: .bottom))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(border, lineWidth: 1.3)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Bottom Status Strip

    private var bottomStatusBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "cylinder.split.1x2.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(glowGreen)
                Text("Library: \(viewModel.validatedLibraryCount) Validated")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.90))
            }

            Spacer()

            Rectangle()
                .fill(Color.white.opacity(0.22))
                .frame(width: 1, height: 18)

            Spacer()

            HStack(spacing: 6) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(glowGreen)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Sensor Verified")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white)
                    Text("(Acoustic • Thermal • Visual • Voice)")
                        .font(.system(size: 8))
                        .foregroundStyle(.white.opacity(0.70))
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(glassCardBackground)
    }

    // MARK: - Helpers & Modal Info Sheets

    private func formattedLiquidTemp(_ result: LAFrontPanelResultState?) -> String {
        if let t = result?.estimatedLiquidTempC, let st = result?.temperatureStatus, st != .unavailable {
            return String(format: "%.1f °C (%@)", t, st.rawValue)
        }
        if let r = viewModel.acousticDistanceAndTemp, let t = r.estimatedLiquidTempC, r.temperatureStatus != .unavailable {
            return String(format: "%.1f °C (%@)", t, r.temperatureStatus.rawValue)
        }
        return "Unavailable"
    }

    private var formattedDistance: String {
        if let r = viewModel.acousticDistanceAndTemp, r.distanceMM > 0 {
            return String(format: "%.1f mm", r.distanceMM)
        }
        return "Tap Measure"
    }

    private func stepCircle(_ n: String) -> some View {
        Text(n)
            .font(.system(size: 11, weight: .black))
            .foregroundStyle(Color(red: 0.02, green: 0.08, blue: 0.16))
            .frame(width: 20, height: 20)
            .background(Circle().fill(glowCyan))
    }

    private func typedOutcomePill(_ outcome: LASecureDecisionOutcome) -> some View {
        let color: Color
        let label: String
        switch outcome {
        case .liquidIdentified:
            color = glowGreen
            label = "LIQUID IDENTIFIED"
        case .signatureMatch:
            color = glowCyan
            label = "SIGNATURE MATCH • UNVERIFIED"
        case .noteMatch(_, _, _, let isAmb, _, _, _):
            color = glowPurple
            label = isAmb ? "AMBIGUOUS NOTE" : "NOTE MATCH • UNVERIFIED"
        case .provisionalOrUnknown:
            color = glowAmber
            label = "PROVISIONAL / UNKNOWN"
        }
        return Text(label)
            .font(.system(size: 9, weight: .black))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.85)))
    }

    private var glassCardBackground: some View {
        RoundedRectangle(cornerRadius: 15, style: .continuous)
            .fill(LinearGradient(colors: [cardFillTop, cardFillBottom], startPoint: .top, endPoint: .bottom))
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(glowCyan.opacity(0.32), lineWidth: 1.1)
            )
    }

    private var aboutBrainInfoSheet: some View {
        NavigationStack {
            List {
                Section("Predictive Brain Architecture") {
                    Text("Combines active acoustic probing, thermal provenance tracking, optional Eyes (label/barcode), Ears (voice hints), and the read-only Atomic/Molecular Note Library.")
                        .font(.footnote)
                }
                Section("Scientific Safeguards") {
                    Text("• Pre-scan hints (typed, spoken, or scanned) never override physical measurements.")
                    Text("• Audio replay produces SIGNATURE MATCH or NOTE MATCH only — never LIQUID IDENTIFIED.")
                    Text("• Air-path acoustic distance never invents liquid temperature.")
                    Text("• Musical notes derive strictly from validated chemical composition, never waveform variations.")
                }
                .font(.footnote)
            }
            .navigationTitle("About The Brain")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { viewModel.showInfoSheet = false }
                }
            }
        }
    }

    private var scanModeInfoSheet: some View {
        NavigationStack {
            List {
                LabeledContent("1 Scan", value: "Single acoustic measurement and predictive assessment.")
                LabeledContent("20 Scans", value: "Repeatability workflow combining 20 controlled sweeps.")
                LabeledContent("Train Scan", value: "Collects training captures for the library validation compiler (never auto-enrolls unvalidated user labels).")
            }
            .navigationTitle("Scan Modes")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { viewModel.showScanModeInfoSheet = false }
                }
            }
        }
    }
}

// MARK: - Interactive Acoustic Thermometer Sheet (Air-vs-Liquid Separation Preserved)

public struct LAAcousticThermometerSheet: View {
    @ObservedObject public var viewModel: LAUnifiedFrontPanelViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var probeTempText: String = "21.0"
    @State private var probeUncText: String = "0.2"
    @State private var knownDistanceMMText: String = "150.0"
    @State private var isRunningPing: Bool = false
    @State private var pingStatusText: String?
    #if os(iOS)
    private let probe = IOSActiveAcousticProbe()
    #endif

    public init(viewModel: LAUnifiedFrontPanelViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("Current Temperature Status") {
                    let status = viewModel.acousticDistanceAndTemp?.temperatureStatus ?? .unavailable
                    LabeledContent("Liquid Temp Status", value: status.rawValue)
                    if let t = viewModel.acousticDistanceAndTemp?.estimatedLiquidTempC, status != .unavailable {
                        let unc = viewModel.acousticDistanceAndTemp?.estimatedLiquidTempUncertaintyC ?? 0.2
                        LabeledContent("Estimated Liquid Temp", value: String(format: "%.1f °C (±%.1f °C)", t, unc))
                    } else {
                        LabeledContent("Estimated Liquid Temp", value: "Unavailable")
                    }
                    if let airT = viewModel.acousticDistanceAndTemp?.airPathAcousticTempC {
                        LabeledContent("Air-Path Acoustic Temp", value: String(format: "%.1f °C (Air Path)", airT))
                    }
                    if let d = viewModel.acousticDistanceAndTemp, d.distanceMM > 0 {
                        LabeledContent("Acoustic Distance", value: String(format: "%.1f mm (±%.1f mm)", d.distanceMM, d.distanceUncertaintyMM))
                    }
                    Text("Runs automatically with every scan or independently below. Air-path acoustic temperature is displayed separately and never mislabeled as liquid temperature.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Standalone Acoustic Ping (No Liquid Scan Needed)") {
                    HStack {
                        Text("Known Reflector Distance (mm)")
                        Spacer()
                        TextField("150.0", text: $knownDistanceMMText)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }
                    Button {
                        runStandaloneThermalPing()
                    } label: {
                        HStack {
                            if isRunningPing { ProgressView().padding(.trailing, 6) }
                            Label(
                                isRunningPing ? "Running Acoustic Ping..." : "Measure Acoustic Thermometer & Distance Now",
                                systemImage: "thermometer.medium"
                            )
                            .font(.subheadline.weight(.bold))
                        }
                    }
                    .disabled(isRunningPing)

                    if let pingMsg = pingStatusText {
                        Text(pingMsg)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Record Qualified Direct Liquid Thermometer") {
                    HStack {
                        Text("Liquid Temp (°C)")
                        Spacer()
                        TextField("21.0", text: $probeTempText)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }
                    HStack {
                        Text("Uncertainty (±°C)")
                        Spacer()
                        TextField("0.2", text: $probeUncText)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }
                    Button("Save Qualified Measured Liquid Temp") {
                        if let t = Double(probeTempText), t.isFinite {
                            let u = Double(probeUncText) ?? 0.2
                            viewModel.recordQualifiedLiquidTemperature(
                                tempC: t,
                                uncertaintyC: max(0.05, u),
                                status: .measured,
                                validatedEstimator: false
                            )
                            dismiss()
                        }
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Clear Liquid Temp to Unavailable", role: .destructive) {
                        viewModel.recordQualifiedLiquidTemperature(
                            tempC: nil,
                            uncertaintyC: nil,
                            status: .unavailable,
                            validatedEstimator: false
                        )
                        dismiss()
                    }
                }
            }
            .navigationTitle("Acoustic Thermometer")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    private func runStandaloneThermalPing() {
        #if os(iOS)
        isRunningPing = true
        pingStatusText = "Running matched-filter acoustic ping..."
        let knownD = Double(knownDistanceMMText.trimmingCharacters(in: .whitespacesAndNewlines))
        let chirp = ProbeSignal.shortChirp()
        let regState = LABenchRegressionStore().load()
        probe.capture(signal: chirp) { result in
            Task { @MainActor in
                switch result {
                case .success(let capture):
                    let reading = LAAcousticSensorAutoEstimator.analyzeStandalonePing(
                        samples: capture.samples,
                        sampleRate: capture.sampleRate,
                        referenceKnownDistanceMM: knownD,
                        txSamples: chirp.samples,
                        regressionState: regState
                    )
                    let prior = viewModel.acousticDistanceAndTemp
                    let merged = LAAcousticDistanceAndTempReading(
                        distanceMM: reading.distanceMM,
                        distanceUncertaintyMM: reading.distanceUncertaintyMM,
                        estimatedLiquidTempC: prior?.estimatedLiquidTempC,
                        estimatedLiquidTempUncertaintyC: prior?.estimatedLiquidTempUncertaintyC,
                        temperatureStatus: prior?.temperatureStatus ?? .unavailable,
                        isValidatedLiquidTempEstimator: prior?.isValidatedLiquidTempEstimator ?? false,
                        isAirPathOnly: (prior?.estimatedLiquidTempC == nil),
                        airPathAcousticTempC: reading.airPathAcousticTempC,
                        provenanceLabel: reading.provenanceLabel
                    )
                    viewModel.acousticDistanceAndTemp = merged
                    if let airT = merged.airPathAcousticTempC {
                        pingStatusText = String(format: "Matched-filter ping: Distance %.1f mm • Air-Path Acoustic Temp %.1f °C (Liquid Temp stays separate).", merged.distanceMM, airT)
                    } else {
                        pingStatusText = String(format: "Matched-filter ping: Distance %.1f mm • %@", merged.distanceMM, merged.provenanceLabel)
                    }
                case .failure(let err):
                    pingStatusText = "Ping failed: \(err.localizedDescription)."
                }
                isRunningPing = false
            }
        }
        #else
        pingStatusText = "Live acoustic ping requires iPhone speaker & microphone."
        #endif
    }
}
