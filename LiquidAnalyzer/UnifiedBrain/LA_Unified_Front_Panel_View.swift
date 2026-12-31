import AVFAudio
import Foundation
import SwiftUI

// LA-FRONT-PANEL-001 | Redesigned Liquid Analyzer Main Panel (Antigravity Concept C v2)
//
// Preserves all 3 core scan modes (1 Scan, 20 Scans Repeatability, Train Scan) while adding:
//   1. "Tell the Brain (Optional Hint)": Type liquid name, Speak name (Ears via LAAudioLease),
//      Scan Label/Barcode (Eyes), or Unknown Liquid — strictly advisory, never overrides physics.
//   2. Dedicated "Measure Acoustic Distance & Temp" button + instrument readout displaying:
//      - Acoustic Distance (mm ± uncertainty, direct-path echo measurement)
//      - Acoustic Temperature (°C ± °C derived from acoustic propagation/liquid response —
//        explicitly NOT ambient room air temperature, preserving LA-THERM-STAT-001 separation).
//   3. Honest v1.1.0 / LA-SECURE-SENSOR-001 Typed Outcomes:
//      LIQUID_IDENTIFIED (verified live probe), SIGNATURE_MATCH (WAV replay),
//      NOTE_MATCH (musical-note replay), or PROVISIONAL / UNKNOWN (never auto-enrolled).
//   4. Dual Audio Exploration ("Choose What to Hear"):
//      - Hear Liquid Acoustic Sound (stored raw measured acoustic WAV)
//      - Hear Musical Note (authoritative note from read-only Existing Molecular Note Library)
//      - View 3D Molecular Reference (strictly separated from future 3D acoustic reconstruction).
//   5. Isolated additive view in UnifiedBrain/ — zero edits to frozen Builds 53–56, Info.plist,
//      Compiler/, or Consumer/ until PI explicitly authorizes Build 57 wiring.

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

    public var subtitle: String {
        switch self {
        case .singleScan: return "Quick Assessment"
        case .repeatability20x: return "Repeatability Avg"
        case .trainScan: return "Validation Queue"
        }
    }

    public var iconName: String {
        switch self {
        case .singleScan: return "waveform"
        case .repeatability20x: return "repeat.circle.fill"
        case .trainScan: return "graduationcap.fill"
        }
    }
}

public enum LAFrontPanelAudioChoice: String, Equatable, Sendable {
    case none
    case measuredAcousticWaveform
    case molecularMusicalNote
}

/// Explicit status for liquid temperature readout — preserves air-vs-liquid separation (Copilot audit).
/// An air-path acoustic distance measurement NEVER automatically establishes liquid temperature.
public enum LALiquidTemperatureStatus: String, Codable, Equatable, Sendable {
    case measured = "Measured"
    case estimated = "Estimated"
    case unavailable = "Unavailable"
}

/// Acoustic distance & strictly gated liquid-temperature readout.
/// Enforces fail-closed scientific invariants:
///   - Air-path distance measurement (`isAirPathOnly == true`) forces `estimatedLiquidTempC = nil` and `.unavailable`.
///   - `.estimated` requires `isValidatedLiquidTempEstimator == true`; unvalidated estimators fail closed to `.unavailable`.
public struct LAAcousticDistanceAndTempReading: Equatable, Sendable {
    public let distanceMM: Double
    public let distanceUncertaintyMM: Double
    public let estimatedLiquidTempC: Double?
    public let estimatedLiquidTempUncertaintyC: Double?
    public let temperatureStatus: LALiquidTemperatureStatus
    public let isValidatedLiquidTempEstimator: Bool
    public let isAirPathOnly: Bool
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
        provenanceLabel: String = "Air-Path Acoustic Distance (Liquid Temperature Unavailable)",
        measuredAt: Date = Date()
    ) {
        self.distanceMM = distanceMM
        self.distanceUncertaintyMM = distanceUncertaintyMM
        self.isValidatedLiquidTempEstimator = isValidatedLiquidTempEstimator
        self.isAirPathOnly = isAirPathOnly
        self.provenanceLabel = provenanceLabel
        self.measuredAt = measuredAt

        // Fail-closed invariant: air-path travel alone NEVER establishes liquid temperature,
        // and unvalidated estimators NEVER display an estimated liquid temperature.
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
}

// MARK: - ViewModel (Test-Verifiable State, Acoustic Distance/Temp, & Dual Audio Choice)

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

    public func selectUnknownLiquid() {
        selectedInputMethod = .unknown
        typedLiquidHint = ""
        spokenTranscript = ""
        scannedLabelHint = ""
        statusBanner = "Set to Unknown Liquid (no pre-scan hint)."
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
                statusBanner = "Heard \"\(text)\" (saved as suggested hint only — not a verified result)."
            }
        } catch {
            statusBanner = "Speech unavailable — switch to Type Name or Unknown Liquid."
        }
        isListeningForVoiceHint = false
        await audioLease.end(.voiceListening)
    }

    /// Measures acoustic distance and acoustic temperature (strictly excluding ambient air temperature)
    /// under the exclusive `LAAudioLease`.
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
            // Never retain an old temperature reading when a new probe fails (Copilot Rec #1).
            acousticDistanceAndTemp = nil
            statusBanner = "Acoustic distance probe failed — Estimated Liquid Temp: Unavailable."
        }
        isMeasuringDistance = false
        await audioLease.end(.acousticCapture)
    }

    /// Plays the stored raw measured acoustic WAV recording (User Choice #1).
    public func togglePlayMeasuredAcousticSound() {
        if activeAudioPlayback == .measuredAcousticWaveform {
            stopAudioPlayback()
            return
        }
        guard let url = latestResult?.measuredWAVURL else {
            statusBanner = "No stored acoustic waveform available yet. Run a scan first."
            return
        }
        stopAudioPlayback()
        do {
            let player = try AVAudioPlayer(contentsOf: url)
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
            statusBanner = "No authoritative molecular note available — musical playback stays silent."
            return
        }
        stopAudioPlayback()
        do {
            let wav = LAMusicalReplayRecognizer.synthesizeNotePlaybackWAV(
                frequenciesHz: note.authoritativeFrequenciesHz,
                timbre: .warmBell,
                durationSeconds: 1.8
            )
            let tmpURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("LA_FrontPanel_Note_\(note.existingNoteID).wav")
            try wav.write(to: tmpURL, options: .atomic)
            let player = try AVAudioPlayer(contentsOf: tmpURL)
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

    /// Applies a typed `LASecureDecisionOutcome` using ONLY the current scan's validated liquid-temperature
    /// estimator or qualified liquid thermometer. NEVER retains a stale previous temperature reading when
    /// the current estimator returns `.unavailable` (Copilot Rec #1).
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
            // Fail closed: clear stale temperature rather than retaining an old reading.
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
                acousticStatusSummary: "Verified Live Probe • Predictive Brain Accepted",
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

    /// Prepares a quarantined training-queue submission from `Train Scan` mode (Copilot Rec #3).
    /// Strictly preserves `enrolledInClassifier = false` and `identityStatus = .provisional` so a
    /// user-entered liquid name never bypasses the existing compiler validation queue.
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

// MARK: - Redesigned Front Panel View (Antigravity Concept C v2 — Dark Acoustic Glass)

public struct LAUnifiedFrontPanelView: View {
    @ObservedObject public var viewModel: LAUnifiedFrontPanelViewModel
    public let onTriggerScan: (LAFrontPanelScanMode, String?) -> Void
    public let onTriggerDistanceAndTemp: () -> Void
    public let onTriggerVoiceHint: () -> Void
    public let onTriggerLabelScan: () -> Void
    public let onConfirmAndSave: () -> Void
    public let onOpenLibrary: () -> Void

    public init(
        viewModel: LAUnifiedFrontPanelViewModel,
        onTriggerScan: @escaping (LAFrontPanelScanMode, String?) -> Void = { _, _ in },
        onTriggerDistanceAndTemp: @escaping () -> Void = {},
        onTriggerVoiceHint: @escaping () -> Void = {},
        onTriggerLabelScan: @escaping () -> Void = {},
        onConfirmAndSave: @escaping () -> Void = {},
        onOpenLibrary: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.onTriggerScan = onTriggerScan
        self.onTriggerDistanceAndTemp = onTriggerDistanceAndTemp
        self.onTriggerVoiceHint = onTriggerVoiceHint
        self.onTriggerLabelScan = onTriggerLabelScan
        self.onConfirmAndSave = onConfirmAndSave
        self.onOpenLibrary = onOpenLibrary
    }

    private var accentCyan: Color { Color(red: 0.16, green: 0.78, blue: 0.96) }
    private var accentGreen: Color { Color(red: 0.12, green: 0.78, blue: 0.48) }
    private var accentPurple: Color { Color(red: 0.54, green: 0.38, blue: 0.96) }
    private var accentAmber: Color { Color(red: 0.98, green: 0.68, blue: 0.22) }
    private var cardSurface: Color { Color(red: 0.08, green: 0.13, blue: 0.24).opacity(0.92) }

    public var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.03, green: 0.06, blue: 0.14),
                    Color(red: 0.05, green: 0.09, blue: 0.20),
                    Color(red: 0.03, green: 0.05, blue: 0.12)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 14) {
                    headerBar
                    tellTheBrainCard
                    acousticDistanceAndTempCard
                    scanModeCard
                    primaryScanHeroButton
                    if let result = viewModel.latestResult {
                        resultsAndExploreCard(result)
                    } else {
                        awaitingScanPlaceholderCard
                    }
                    footerStatusBar
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
        }
        .sheet(isPresented: $viewModel.show3DReferenceSheet) {
            molecular3DReferenceSheet
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(accentCyan.opacity(0.18))
                    .frame(width: 44, height: 44)
                Image(systemName: "drop.degreesign.fill")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(accentCyan)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Liquid Analyzer")
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                Text("Acoustic • Distance • Acoustic Temp • Eyes • Ears")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.68))
            }
            Spacer()
            HStack(spacing: 6) {
                Circle()
                    .fill((viewModel.isScanning || viewModel.isMeasuringDistance) ? Color.orange : accentGreen)
                    .frame(width: 8, height: 8)
                Text(viewModel.isScanning ? "Scanning" : (viewModel.isMeasuringDistance ? "Ranging" : "Brain Ready"))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.white.opacity(0.10)))
        }
    }

    // MARK: - 1. Tell the Brain (Optional Hint)

    private var tellTheBrainCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                stepBadge("1")
                Text("Tell the Brain")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Text("(Optional Hint)")
                    .font(.caption)
                    .foregroundStyle(accentCyan)
                Spacer()
                if viewModel.selectedInputMethod != .unknown {
                    Button("Clear") {
                        viewModel.selectUnknownLiquid()
                    }
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(accentCyan)
                }
            }

            HStack(spacing: 8) {
                ForEach(LAFrontPanelInputMethod.allCases) { method in
                    let isSelected = viewModel.selectedInputMethod == method
                    Button {
                        viewModel.selectedInputMethod = method
                        if method == .spoken {
                            onTriggerVoiceHint()
                        } else if method == .labelBarcode {
                            onTriggerLabelScan()
                        } else if method == .unknown {
                            viewModel.selectUnknownLiquid()
                        }
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: method.iconName)
                                .font(.system(size: 15, weight: .semibold))
                            Text(method == .unknown ? "Unknown" : method.rawValue.replacingOccurrences(of: " Name", with: ""))
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.70))
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(isSelected ? accentCyan.opacity(0.28) : Color.white.opacity(0.06))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(isSelected ? accentCyan : Color.white.opacity(0.10), lineWidth: 1.2)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            if viewModel.selectedInputMethod == .typed {
                TextField("Type possible liquid (e.g., Water, Milk, Oil)...", text: $viewModel.typedLiquidHint)
                    .textFieldStyle(.roundedBorder)
                    .font(.subheadline)
            } else if viewModel.selectedInputMethod == .spoken {
                HStack(spacing: 8) {
                    Image(systemName: viewModel.isListeningForVoiceHint ? "waveform" : "mic.fill")
                        .foregroundStyle(accentPurple)
                    Text(
                        viewModel.spokenTranscript.isEmpty
                            ? (viewModel.isListeningForVoiceHint ? "Listening for liquid name..." : "Tap Speak to name the unknown liquid")
                            : "Heard: \"\(viewModel.spokenTranscript)\""
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.9))
                    Spacer()
                }
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 10).fill(accentPurple.opacity(0.16)))
            } else if viewModel.selectedInputMethod == .labelBarcode {
                HStack(spacing: 8) {
                    Image(systemName: "barcode.viewfinder")
                        .foregroundStyle(accentCyan)
                    Text(
                        viewModel.scannedLabelHint.isEmpty
                            ? "Tap Scan Label to capture product label or barcode with Eyes"
                            : "Eyes label hint: \(viewModel.scannedLabelHint)"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.9))
                    Spacer()
                }
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 10).fill(accentCyan.opacity(0.14)))
            }

            Text("Pre-scan name is treated strictly as a suggested hint — never as confirmed physical identity.")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.58))
        }
        .padding(14)
        .background(cardBackground)
    }

    // MARK: - 2. Acoustic Distance & Acoustic Temperature (Not Ambient Air)

    private var acousticDistanceAndTempCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                stepBadge("2")
                Text("Acoustic Distance & Temp")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Spacer()
                Button(action: onTriggerDistanceAndTemp) {
                    HStack(spacing: 5) {
                        Image(systemName: "ruler.fill")
                            .font(.system(size: 12, weight: .bold))
                        Text(viewModel.isMeasuringDistance ? "Measuring..." : "Measure Distance")
                            .font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(accentCyan))
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isMeasuringDistance)
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Acoustic Distance", systemImage: "arrow.left.and.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.68))
                    if let reading = viewModel.acousticDistanceAndTemp {
                        Text(String(format: "%.1f mm (±%.1f)", reading.distanceMM, reading.distanceUncertaintyMM))
                            .font(.subheadline.weight(.heavy).monospacedDigit())
                            .foregroundStyle(accentCyan)
                    } else {
                        Text("Tap Measure")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white.opacity(0.50))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.05)))

                VStack(alignment: .leading, spacing: 3) {
                    Label("Estimated Liquid Temp", systemImage: "thermometer.medium")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.68))
                    if let reading = viewModel.acousticDistanceAndTemp,
                       let tempC = reading.estimatedLiquidTempC,
                       reading.temperatureStatus != .unavailable {
                        let unc = reading.estimatedLiquidTempUncertaintyC.map { String(format: " ±%.1f", $0) } ?? ""
                        Text(String(format: "%.1f °C%@", tempC, unc))
                            .font(.subheadline.weight(.heavy).monospacedDigit())
                            .foregroundStyle(accentAmber)
                    } else {
                        Text("Unavailable")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white.opacity(0.50))
                    }
                    let statusText = viewModel.acousticDistanceAndTemp?.temperatureStatus.rawValue ?? LALiquidTemperatureStatus.unavailable.rawValue
                    Text("Temperature Status: \(statusText)")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(statusText == "Unavailable" ? .white.opacity(0.52) : accentAmber)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.05)))
            }

            Text("Air-path acoustic distance does not automatically establish liquid temperature. Estimated Liquid Temperature displays only when supported by a validated liquid-temperature estimator or qualified measurement.")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.56))
        }
        .padding(14)
        .background(cardBackground)
    }

    // MARK: - 3. Choose Scan Mode (1 Scan / 20 Scans / Train Scan)

    private var scanModeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                stepBadge("3")
                Text("Choose Scan Mode")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Spacer()
            }

            HStack(spacing: 8) {
                ForEach(LAFrontPanelScanMode.allCases) { mode in
                    let isSelected = viewModel.selectedScanMode == mode
                    Button {
                        viewModel.selectedScanMode = mode
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: mode.iconName)
                                .font(.system(size: 16, weight: .bold))
                            Text(mode.rawValue)
                                .font(.caption.weight(.bold))
                            Text(mode.subtitle)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.white.opacity(0.68))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.76))
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(isSelected ? accentCyan.opacity(0.26) : Color.white.opacity(0.06))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(isSelected ? accentCyan : Color.white.opacity(0.10), lineWidth: 1.3)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    // MARK: - Primary Scan Liquid CTA

    private var primaryScanHeroButton: some View {
        Button {
            onTriggerScan(viewModel.selectedScanMode, viewModel.activeSuggestedHint)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 22, weight: .bold))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Scan Liquid (\(viewModel.selectedScanMode.rawValue))")
                        .font(.system(size: 18, weight: .heavy, design: .rounded))
                    Text("Active Probe • Acoustic Temp • Eyes/Ears When Needed")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.white.opacity(0.86))
                }
                Spacer()
                Image(systemName: "play.fill")
                    .font(.system(size: 16, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 15)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [accentGreen, Color(red: 0.06, green: 0.60, blue: 0.52)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .shadow(color: accentGreen.opacity(0.40), radius: 14, y: 5)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - 4. Results & Dual Audio Exploration

    private func resultsAndExploreCard(_ result: LAFrontPanelResultState) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                stepBadge("4")
                Text("Result & Sound Choice")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Spacer()
                outcomeBadge(result.outcome)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(result.displayTitle)
                    .font(.system(size: 24, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                if let formula = result.formulaDisplay, !formula.isEmpty {
                    Text("Composition Key: \(formula)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accentCyan)
                }
                Text(result.acousticStatusSummary)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.75))

                HStack(spacing: 12) {
                    if let tempC = result.estimatedLiquidTempC, result.temperatureStatus != .unavailable {
                        let unc = result.estimatedLiquidTempUncertaintyC.map { String(format: " (±%.1f °C)", $0) } ?? ""
                        Label(String(format: "Liquid Temp: %.1f °C%@ • %@", tempC, unc, result.temperatureStatus.rawValue), systemImage: "thermometer.medium")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accentAmber)
                    } else {
                        Label("Temperature Status: \(result.temperatureStatus.rawValue)", systemImage: "thermometer.medium")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.60))
                    }
                    if let note = result.authoritativeNote {
                        Label(note.displayNoteName, systemImage: "music.note")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accentPurple)
                    } else {
                        Label("Note Unavailable", systemImage: "speaker.slash")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
            }

            Divider().overlay(Color.white.opacity(0.12))

            VStack(spacing: 10) {
                audioChoiceButton(
                    title: "Hear Liquid Acoustic Sound",
                    subtitle: "Play stored measured acoustic waveform (WAV)",
                    icon: viewModel.activeAudioPlayback == .measuredAcousticWaveform ? "stop.circle.fill" : "waveform.circle.fill",
                    accent: accentCyan,
                    enabled: result.canPlayMeasuredAcousticSound,
                    action: { viewModel.togglePlayMeasuredAcousticSound() }
                )

                audioChoiceButton(
                    title: "Hear Musical Note",
                    subtitle: result.authoritativeNote.map { "Existing Molecular Library: \($0.displayNoteName)" } ?? "Silent until validated composition maps to library note",
                    icon: viewModel.activeAudioPlayback == .molecularMusicalNote ? "stop.circle.fill" : "music.note.list",
                    accent: accentPurple,
                    enabled: result.canPlayMusicalNote,
                    action: { viewModel.togglePlayMolecularMusicalNote() }
                )

                Button {
                    viewModel.show3DReferenceSheet = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "cube.transparent")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white.opacity(0.88))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("View 3D Molecular Model")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                            Text("Reference structure only (3D acoustic imaging is a separate research track)")
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.62))
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    .padding(11)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                    )
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                Button(action: onConfirmAndSave) {
                    Label("Confirm & Save", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .foregroundStyle(.white)
                        .background(RoundedRectangle(cornerRadius: 12).fill(accentGreen.opacity(0.85)))
                }
                .buttonStyle(.plain)

                Button(action: onOpenLibrary) {
                    Label("Library Queue", systemImage: "books.vertical.fill")
                        .font(.caption.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .foregroundStyle(.white)
                        .background(RoundedRectangle(cornerRadius: 12).fill(accentPurple.opacity(0.75)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    private var awaitingScanPlaceholderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                stepBadge("4")
                Text("Explore the Sound")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Spacer()
            }
            Text("After scanning, choose whether to hear the liquid's stored measured acoustic waveform or its authoritative musical note from the Molecular Note Library.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.72))

            if let banner = viewModel.statusBanner {
                Text(banner)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(accentCyan)
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    private var footerStatusBar: some View {
        HStack {
            Label("Validated Library: \(viewModel.validatedLibraryCount)", systemImage: "cylinder.split.1x2.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.72))
            Spacer()
            Label("Provenance Gate Active", systemImage: "checkmark.shield.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(accentGreen)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.05)))
    }

    private var molecular3DReferenceSheet: some View {
        VStack(spacing: 16) {
            Image(systemName: "cube.transparent")
                .font(.system(size: 48))
                .foregroundStyle(accentCyan)
            Text("3D Molecular Reference")
                .font(.title3.weight(.bold))
            Text("Displays reference molecular structure associated with a validated composition key. Spatial 3D acoustic reconstruction (LA-ACOUSTIC-3D-001) remains a separate multi-path research program and is not inferred from a single WAV or musical note.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Button("Done") {
                viewModel.show3DReferenceSheet = false
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(24)
    }

    private func stepBadge(_ num: String) -> some View {
        Text(num)
            .font(.caption2.weight(.black))
            .foregroundStyle(.black)
            .frame(width: 20, height: 20)
            .background(Circle().fill(accentCyan))
    }

    private func outcomeBadge(_ outcome: LASecureDecisionOutcome) -> some View {
        let color: Color
        let label: String
        switch outcome {
        case .liquidIdentified:
            color = accentGreen
            label = "LIQUID IDENTIFIED"
        case .signatureMatch:
            color = accentCyan
            label = "SIGNATURE MATCH • UNVERIFIED"
        case .noteMatch(_, _, _, let isAmb, _, _, _):
            color = accentPurple
            label = isAmb ? "AMBIGUOUS NOTE" : "NOTE MATCH • UNVERIFIED"
        case .provisionalOrUnknown:
            color = Color.orange
            label = "PROVISIONAL / UNKNOWN"
        }
        return Text(label)
            .font(.system(size: 10, weight: .black))
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.85)))
    }

    private func audioChoiceButton(
        title: String,
        subtitle: String,
        icon: String,
        accent: Color,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(enabled ? accent : .white.opacity(0.35))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(enabled ? .white : .white.opacity(0.45))
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(enabled ? .white.opacity(0.74) : .white.opacity(0.38))
                        .lineLimit(2)
                }
                Spacer()
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(enabled ? accent : .white.opacity(0.25))
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(enabled ? accent.opacity(0.15) : Color.white.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(enabled ? accent.opacity(0.55) : Color.white.opacity(0.08), lineWidth: 1.2)
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(cardSurface)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.white.opacity(0.10), lineWidth: 1)
            )
    }
}
