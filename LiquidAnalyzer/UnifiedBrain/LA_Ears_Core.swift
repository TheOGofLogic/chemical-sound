import Foundation

// LA-BRAIN-EYES-EARS-001 / LA-BRAIN-EARS-001 / LA-BRAIN-DECISION-001
// Integrated Eyes (thin wrapper around existing VisualLiquidContextAnalyzer),
// Ears (speech + confirmation + keyboard fallback), shared LAAudioLease,
// persistent LAMemoryStore, and Intelligent Stopping Rule connected to
// LA_Predictive_Wave_Brain / LA_Wave_Thermal_Regression / LA_Thermal_Linear_Estimator.
// Preserves Builds 53–56, M2, existing Eyes implementation, and frozen chemical policy untouched.

public enum LABrainResult: String, Codable, Equatable, Sendable {
    case identified
    case provisional
    case unknown
}

public enum LAEvidenceSource: String, Codable, Equatable, Sendable {
    case acoustic
    case thermal
    case eyes
    case barcode
    case memory
    case spokenUser
    case typedUser
}

public enum LALabelStatus: String, Codable, Equatable, Sendable {
    case userConfirmedProvisional
    case independentlyValidated
}

public enum LAAudioMode: String, Codable, Equatable, Sendable {
    case idle
    case acousticCapture
    case voiceListening
}

public struct LACandidate: Codable, Equatable, Sendable {
    public let name: String
    /// Only independently validated calibrated probabilities may be placed here; raw scores stay nil.
    public let calibratedScore: Double?
    public let regressionScore: Double?

    public init(name: String, calibratedScore: Double?, regressionScore: Double? = nil) {
        self.name = name
        self.calibratedScore = calibratedScore
        self.regressionScore = regressionScore
    }
}

public struct LAEvidence: Codable, Equatable, Sendable {
    public let source: LAEvidenceSource
    public let description: String
    public let sourceID: String?
    public let contradictsCandidateName: String?
    public let supportsCandidateName: String?
    public let isIndependentPhysicalProof: Bool

    public init(
        source: LAEvidenceSource,
        description: String,
        sourceID: String? = nil,
        contradictsCandidateName: String? = nil,
        supportsCandidateName: String? = nil,
        isIndependentPhysicalProof: Bool = false
    ) {
        self.source = source
        self.description = description
        self.sourceID = sourceID
        self.contradictsCandidateName = contradictsCandidateName
        self.supportsCandidateName = supportsCandidateName
        self.isIndependentPhysicalProof = isIndependentPhysicalProof
    }
}

// MARK: - Structured Eyes Observation (Thin Wrapper Over Existing VisualLiquidContextAnalyzer)

public enum LACameraAuthorizationState: String, Codable, Equatable, Sendable {
    case authorized
    case denied
    case unavailable
}

public struct LAEyesObservation: Codable, Equatable, Sendable {
    public let cameraState: LACameraAuthorizationState
    public let initialized: Bool
    public let labelText: String?
    public let extractedIngredients: [String]
    public let barcodePayload: String?
    public let barcodeMatchedProduct: String?
    public let visualHint: String?
    public let contradictsCandidateName: String?
    public let sourceID: String

    public init(
        cameraState: LACameraAuthorizationState,
        initialized: Bool,
        labelText: String? = nil,
        extractedIngredients: [String] = [],
        barcodePayload: String? = nil,
        barcodeMatchedProduct: String? = nil,
        visualHint: String? = nil,
        contradictsCandidateName: String? = nil,
        sourceID: String = "existing-eyes-adapter"
    ) {
        self.cameraState = cameraState
        self.initialized = initialized
        self.labelText = labelText
        self.extractedIngredients = extractedIngredients
        self.barcodePayload = barcodePayload
        self.barcodeMatchedProduct = barcodeMatchedProduct
        self.visualHint = visualHint
        self.contradictsCandidateName = contradictsCandidateName
        self.sourceID = sourceID
    }
}

public enum LAEyesTextParser {
    /// Extracts readable ingredient tokens ONLY when explicit readable label text is present.
    /// Never invents ingredients when text is empty, garbled, or unreadable (EE03, EE04).
    public static func extractIngredients(from rawText: String?) -> [String] {
        guard let raw = rawText?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.count >= 3 else { return [] }
        let letters = raw.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        guard letters >= 3 else { return [] }
        let lower = raw.lowercased()
        let catalog: [(keyword: String, canonical: String)] = [
            ("purified water", "purified water"),
            ("spring water", "spring water"),
            ("water", "water"),
            ("hydrogen peroxide", "hydrogen peroxide 3%"),
            ("whole milk", "milk"),
            ("milk", "milk"),
            ("vitamin d3", "vitamin d3"),
            ("soybean oil", "soybean oil"),
            ("vegetable oil", "vegetable oil"),
            ("sodium chloride", "sodium chloride"),
            ("acetic acid", "acetic acid"),
            ("isopropyl alcohol", "isopropyl alcohol"),
            ("citric acid", "citric acid")
        ]
        var found: [String] = []
        for item in catalog where lower.contains(item.keyword) {
            if !found.contains(item.canonical) {
                found.append(item.canonical)
            }
        }
        return found
    }

    /// Maps known barcode payloads to product descriptors; unknown barcodes remain strictly unknown (EE05, EE06).
    public static func lookupBarcode(_ payload: String?, knownCatalog: [String: String]) -> String? {
        guard let p = payload?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty else {
            return nil
        }
        return knownCatalog[p]
    }
}

/// Thin adapter preserving the existing `VisualLiquidContextAnalyzer` without rebuilding or replacing it.
public struct LAExistingVisualAnalyzerEyesAdapter: LAExistingEyesAdapter, Sendable {
    private let analyzer = VisualLiquidContextAnalyzer()
    private let cameraState: LACameraAuthorizationState
    private let jpegData: Data?
    private let sceneContextJPEGData: Data?
    private let ocrTextOverride: String?
    private let barcodeOverride: String?
    private let barcodeCatalog: [String: String]
    private let contradictsCandidateName: String?

    public init(
        cameraState: LACameraAuthorizationState = .authorized,
        jpegData: Data? = nil,
        sceneContextJPEGData: Data? = nil,
        ocrTextOverride: String? = nil,
        barcodeOverride: String? = nil,
        barcodeCatalog: [String: String] = [:],
        contradictsCandidateName: String? = nil
    ) {
        self.cameraState = cameraState
        self.jpegData = jpegData
        self.sceneContextJPEGData = sceneContextJPEGData
        self.ocrTextOverride = ocrTextOverride
        self.barcodeOverride = barcodeOverride
        self.barcodeCatalog = barcodeCatalog
        self.contradictsCandidateName = contradictsCandidateName
    }

    public func inspectObservation() async throws -> LAEyesObservation {
        guard cameraState == .authorized else {
            return LAEyesObservation(
                cameraState: cameraState,
                initialized: false,
                visualHint: "camera_\(cameraState.rawValue)",
                sourceID: "existing-eyes-denied-or-unavailable"
            )
        }
        let summary = analyzer.analyze(jpegData: jpegData, sceneContextJPEGData: sceneContextJPEGData)
        let ingredients = LAEyesTextParser.extractIngredients(from: ocrTextOverride)
        let cleanLabel = (ocrTextOverride?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        let cleanBarcode = (barcodeOverride?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        let matched = LAEyesTextParser.lookupBarcode(cleanBarcode, knownCatalog: barcodeCatalog)
        return LAEyesObservation(
            cameraState: .authorized,
            initialized: true,
            labelText: cleanLabel,
            extractedIngredients: ingredients,
            barcodePayload: cleanBarcode,
            barcodeMatchedProduct: matched,
            visualHint: summary.hint.rawValue,
            contradictsCandidateName: contradictsCandidateName,
            sourceID: "VisualLiquidContextAnalyzer"
        )
    }

    public func inspect() async throws -> [LAEvidence] {
        let obs = try await inspectObservation()
        return Self.evidence(from: obs)
    }

    public static func evidence(from obs: LAEyesObservation) -> [LAEvidence] {
        guard obs.initialized else {
            return [LAEvidence(
                source: .eyes,
                description: "Eyes unavailable (\(obs.cameraState.rawValue))",
                sourceID: obs.sourceID
            )]
        }
        var out: [LAEvidence] = []
        if let hint = obs.visualHint {
            out.append(LAEvidence(
                source: .eyes,
                description: "visual_hint=\(hint)",
                sourceID: obs.sourceID,
                contradictsCandidateName: obs.contradictsCandidateName
            ))
        }
        if let label = obs.labelText, !obs.extractedIngredients.isEmpty {
            let ing = obs.extractedIngredients.joined(separator: "; ")
            out.append(LAEvidence(
                source: .eyes,
                description: "label=\(label) | ingredients=\(ing)",
                sourceID: obs.sourceID,
                contradictsCandidateName: obs.contradictsCandidateName,
                supportsCandidateName: obs.extractedIngredients.first
            ))
        } else if obs.labelText != nil {
            out.append(LAEvidence(
                source: .eyes,
                description: "label_unreadable_no_ingredients",
                sourceID: obs.sourceID
            ))
        }
        if let code = obs.barcodePayload {
            if let product = obs.barcodeMatchedProduct {
                out.append(LAEvidence(
                    source: .barcode,
                    description: "barcode=\(code) | product=\(product)",
                    sourceID: code,
                    supportsCandidateName: product
                ))
            } else {
                out.append(LAEvidence(
                    source: .barcode,
                    description: "barcode=\(code) | product=unknown",
                    sourceID: code
                ))
            }
        }
        return out
    }
}

// MARK: - Memory Record & Persistent Store (Prompt §5)

public struct LAMemoryRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let sampleID: String
    public let timestamp: Date
    public let acousticSummary: String?
    public let acousticProvenanceSHA256: String?
    public let temperatureC: Double?
    public let temperatureUncertaintyC: Double?
    public let temperatureSource: String?
    public let opticalSummary: String?
    public let proposedName: String?
    public let labelStatus: LALabelStatus?
    public let result: LABrainResult
    public let evidence: [LAEvidence]
    public let modelVersion: String
    public let enrolledInClassifier: Bool

    public init(
        id: UUID = UUID(),
        sampleID: String = UUID().uuidString,
        timestamp: Date = Date(),
        acousticSummary: String? = nil,
        acousticProvenanceSHA256: String? = nil,
        temperatureC: Double? = nil,
        temperatureUncertaintyC: Double? = nil,
        temperatureSource: String? = nil,
        opticalSummary: String? = nil,
        proposedName: String?,
        labelStatus: LALabelStatus?,
        result: LABrainResult,
        evidence: [LAEvidence],
        modelVersion: String
    ) {
        self.id = id
        self.sampleID = sampleID
        self.timestamp = timestamp
        self.acousticSummary = acousticSummary
        self.acousticProvenanceSHA256 = acousticProvenanceSHA256
        self.temperatureC = temperatureC
        self.temperatureUncertaintyC = temperatureUncertaintyC
        self.temperatureSource = temperatureSource
        self.opticalSummary = opticalSummary
        self.proposedName = proposedName
        self.labelStatus = labelStatus
        self.result = result
        self.evidence = evidence
        self.modelVersion = modelVersion
        // Memory distinguishes recognition from laboratory verification; user labels never auto-enroll.
        self.enrolledInClassifier = false
    }
}

// MARK: - Core Protocols & Shared Audio Lease

public protocol LAExistingEyesAdapter: Sendable {
    func inspect() async throws -> [LAEvidence]
}

public protocol LAVoiceInput: Sendable {
    func transcribeOnce() async throws -> String
}

public protocol LAKeyboardFallbackInput: Sendable {
    func requestTypedIdentity() async throws -> String?
}

public protocol LAMemoryStore: Sendable {
    func save(_ record: LAMemoryRecord) async throws
    func allRecords() async throws -> [LAMemoryRecord]
}

public extension LAMemoryStore {
    func allRecords() async throws -> [LAMemoryRecord] { [] }
}

public protocol LAPredictiveBrainAdapter: Sendable {
    /// Invokes existing frozen decision policy; no invented thresholds.
    func decide(evidence: [LAEvidence]) async throws -> (LABrainResult, LACandidate?)
}

/// Explicit shared audio-session controller enforcing:
///   ACOUSTIC_CAPTURE -> IDLE -> VOICE_LISTENING -> IDLE
/// Guarantees no overlapping microphone sessions and clean recovery after interruptions (EE11, EE12).
public actor LAAudioLease {
    private var mode: LAAudioMode = .idle
    private var interruptionCount: Int = 0

    public init() {}

    public func begin(_ requested: LAAudioMode) -> Bool {
        guard mode == .idle && requested != .idle else { return false }
        mode = requested
        return true
    }

    public func end(_ expected: LAAudioMode) {
        if mode == expected {
            mode = .idle
        }
    }

    public func handleAudioInterruption() {
        interruptionCount += 1
        mode = .idle
    }

    public func current() -> LAAudioMode { mode }
    public func totalInterruptions() -> Int { interruptionCount }
}

public enum LAFlowError: Error, Equatable, Sendable {
    case audioBusy
    case emptyUtterance
    case confirmationDeclined
    case audioInterrupted
    case speechUnavailable
    case storageFailed(String)
}

public enum LAConfirmation: Equatable, Sendable {
    case yes
    case no
    case retry
}

public func parseConfirmation(_ text: String) -> LAConfirmation {
    let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if ["yes", "yeah", "yep", "correct", "that's correct", "confirm"].contains(normalized) {
        return .yes
    }
    if ["no", "nope", "incorrect", "wrong", "cancel"].contains(normalized) {
        return .no
    }
    return .retry
}

// MARK: - Persistent File-Backed Memory Store (EE13, EE14, EE15, EE19)

public actor LAFileMemoryStore: LAMemoryStore {
    private let fileURL: URL
    private var records: [LAMemoryRecord] = []

    public init(fileURL: URL) throws {
        self.fileURL = fileURL
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            self.records = try decoder.decode([LAMemoryRecord].self, from: data)
        }
    }

    public func save(_ record: LAMemoryRecord) async throws {
        // Guard against uncontrolled duplicate enrollment for identical sampleID + identical provenance (EE14).
        if let existingIdx = records.firstIndex(where: {
            $0.sampleID == record.sampleID &&
            $0.acousticProvenanceSHA256 == record.acousticProvenanceSHA256 &&
            $0.proposedName == record.proposedName
        }) {
            records[existingIdx] = record
        } else {
            records.append(record)
        }
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(records)
        try data.write(to: fileURL, options: .atomic)
    }

    public func allRecords() async throws -> [LAMemoryRecord] {
        records
    }

    public func retrieveMatching(sampleID: String? = nil, proposedName: String? = nil) -> [LAMemoryRecord] {
        records.filter { rec in
            let matchSample = sampleID == nil || rec.sampleID == sampleID
            let matchName = proposedName == nil || rec.proposedName?.lowercased() == proposedName?.lowercased()
            return matchSample && matchName
        }
    }
}

// MARK: - Real Predictive Wave Brain Adapter (Connects to LA_Predictive_Wave_Brain)

public struct LARealPredictiveWaveBrainAdapter: LAPredictiveBrainAdapter, Sendable {
    public let wavData: Data
    public let captureID: String
    public let setupID: String
    public let routeID: String
    public let thermalInput: ThermalContextInput
    public let profiles: [LiquidWaveLinearProfile]
    public let config: PredictiveWaveBrainConfig

    public init(
        wavData: Data,
        captureID: String,
        setupID: String,
        routeID: String,
        thermalInput: ThermalContextInput,
        profiles: [LiquidWaveLinearProfile],
        config: PredictiveWaveBrainConfig = .defaultEvaluation
    ) {
        self.wavData = wavData
        self.captureID = captureID
        self.setupID = setupID
        self.routeID = routeID
        self.thermalInput = thermalInput
        self.profiles = profiles
        self.config = config
    }

    public func decide(evidence: [LAEvidence]) async throws -> (LABrainResult, LACandidate?) {
        var scratchQueue = QuarantinedEvidenceQueue()
        let trace = PredictiveWaveBrain.run(
            wavData: wavData,
            captureID: captureID,
            setupID: setupID,
            routeID: routeID,
            thermalInput: thermalInput,
            profiles: profiles,
            config: config,
            quarantineQueue: &scratchQueue
        )

        // Check if any optical evidence explicitly contradicts the leading candidate (EE16).
        let contradictions = Set(evidence.compactMap { $0.contradictsCandidateName?.lowercased() })

        switch trace.decisionOutcome {
        case .boundedCandidate(let winner):
            if contradictions.contains(winner.liquidID.lowercased()) {
                return (.provisional, LACandidate(name: winner.liquidID, calibratedScore: nil, regressionScore: winner.score))
            }
            return (.identified, LACandidate(name: winner.liquidID, calibratedScore: nil, regressionScore: winner.score))

        case .abstain:
            // If acoustic ranking produced overlapping/ambiguous candidates, check whether
            // optical product/label evidence uniquely narrows to ONE validated eligible candidate
            // without any contradiction (Scenario B — never bypassing unknown/invalid captures!).
            if case .ranked(let ranked) = trace.rankingResult, !ranked.isEmpty {
                let validWithinBound = ranked.filter { $0.score <= config.maxAcceptedScore }
                if !validWithinBound.isEmpty {
                    let supportedTokens = evidence
                        .filter { $0.source == .eyes || $0.source == .barcode }
                        .compactMap { $0.supportsCandidateName?.lowercased() }
                    let narrowed = validWithinBound.filter { cand in
                        let cname = cand.liquidID.lowercased()
                        guard !contradictions.contains(cname) else { return false }
                        return supportedTokens.contains(where: { cname.contains($0) || $0.contains(cname) })
                    }
                    if narrowed.count == 1 {
                        let chosen = narrowed[0]
                        return (.identified, LACandidate(name: chosen.liquidID, calibratedScore: nil, regressionScore: chosen.score))
                    }
                    // Leading provisional candidate exists even if not confirmed.
                    let top = validWithinBound[0]
                    return (.provisional, LACandidate(name: top.liquidID, calibratedScore: nil, regressionScore: top.score))
                }
            }
            // Spoken/typed user label never turns an unknown liquid into a laboratory-verified identification;
            // it yields a provisional user-confirmed observation.
            if let userEv = evidence.last(where: { $0.source == .spokenUser || $0.source == .typedUser }) {
                return (.provisional, LACandidate(name: userEv.description, calibratedScore: nil))
            }
            return (.unknown, nil)
        }
    }
}

// MARK: - Multimodal Coordinator with Intelligent Stopping Rule (LA-BRAIN-DECISION-001)

public struct LAFlowOutput: Equatable, Sendable {
    public let result: LABrainResult
    public let candidate: LACandidate?
    public let record: LAMemoryRecord
    public let eyesInvoked: Bool
    public let earsInvoked: Bool
    public let usedKeyboardFallback: Bool
    public let dialogueLog: [String]

    public init(
        result: LABrainResult,
        candidate: LACandidate?,
        record: LAMemoryRecord,
        eyesInvoked: Bool,
        earsInvoked: Bool,
        usedKeyboardFallback: Bool,
        dialogueLog: [String]
    ) {
        self.result = result
        self.candidate = candidate
        self.record = record
        self.eyesInvoked = eyesInvoked
        self.earsInvoked = earsInvoked
        self.usedKeyboardFallback = usedKeyboardFallback
        self.dialogueLog = dialogueLog
    }
}

public final class LAMultimodalCoordinator: @unchecked Sendable {
    private let eyes: LAExistingEyesAdapter
    private let voice: LAVoiceInput
    private let keyboardFallback: LAKeyboardFallbackInput?
    private let brain: LAPredictiveBrainAdapter
    private let store: LAMemoryStore
    private let lease: LAAudioLease
    private let modelVersion: String

    public init(
        eyes: LAExistingEyesAdapter,
        voice: LAVoiceInput,
        keyboardFallback: LAKeyboardFallbackInput? = nil,
        brain: LAPredictiveBrainAdapter,
        store: LAMemoryStore,
        lease: LAAudioLease,
        modelVersion: String
    ) {
        self.eyes = eyes
        self.voice = voice
        self.keyboardFallback = keyboardFallback
        self.brain = brain
        self.store = store
        self.lease = lease
        self.modelVersion = modelVersion
    }

    /// Executes the Intelligent Stopping Rule:
    ///   Acoustic + Thermal (+ Memory context) -> Brain Decision
    ///   -> STOP if satisfied (no unnecessary Eyes or Ears)
    ///   -> Otherwise Eyes -> Brain Decision -> STOP if satisfied (no unnecessary Ears)
    ///   -> Otherwise Ears (with LAAudioLease + Yes/No confirmation + keyboard fallback)
    ///   -> Re-evaluate -> Store observation in Memory -> STOP (guaranteed termination).
    public func run(
        sampleID: String = UUID().uuidString,
        initialEvidence: [LAEvidence],
        acousticSummary: String? = nil,
        acousticProvenanceSHA256: String? = nil,
        temperatureC: Double? = nil,
        temperatureUncertaintyC: Double? = nil,
        temperatureSource: String? = nil,
        timestamp: Date = Date()
    ) async throws -> LAFlowOutput {
        var evidence = initialEvidence
        var dialogue: [String] = []
        var eyesInvoked = false
        var earsInvoked = false
        var usedKeyboardFallback = false

        // Step 0: Retrieve relevant prior memory context (advisory — never treated as independent physical proof).
        let priorRecords = (try? await store.allRecords()) ?? []
        if !priorRecords.isEmpty {
            let matches = priorRecords.filter { rec in
                if let sha = acousticProvenanceSHA256, let prevSha = rec.acousticProvenanceSHA256, sha == prevSha {
                    return true
                }
                return rec.sampleID == sampleID
            }
            for m in matches.prefix(2) {
                if let name = m.proposedName {
                    evidence.append(LAEvidence(
                        source: .memory,
                        description: "prior_memory=\(name) (\(m.result.rawValue))",
                        sourceID: m.sampleID,
                        isIndependentPhysicalProof: false
                    ))
                }
            }
        }

        // Step 1: Decide using already available acoustic + thermal evidence.
        var (decision, candidate) = try await brain.decide(evidence: evidence)

        // Intelligent Stopping Rule: if already satisfied, STOP immediately (no Eyes, no Ears!).
        if decision != .identified {
            // Step 2: Invoke existing Eyes adapter once.
            eyesInvoked = true
            do {
                let eyesEv = try await eyes.inspect()
                evidence += eyesEv
            } catch {
                evidence.append(LAEvidence(source: .eyes, description: "eyes_error_safe_fallback"))
            }
            (decision, candidate) = try await brain.decide(evidence: evidence)
        }

        // Step 3: If still not identified, invoke Ears (bounded single request + confirmation, or keyboard fallback).
        var confirmedName: String? = nil
        if decision != .identified {
            earsInvoked = true
            dialogue.append("I couldn't identify this liquid. Can you tell me what it is?")

            guard await lease.begin(.voiceListening) else {
                throw LAFlowError.audioBusy
            }

            var speechFailed = false
            do {
                let spoken = try await voice.transcribeOnce().trimmingCharacters(in: .whitespacesAndNewlines)
                if !spoken.isEmpty {
                    dialogue.append("I heard \(spoken). Is that correct?")
                    let response = try await voice.transcribeOnce()
                    switch parseConfirmation(response) {
                    case .yes:
                        confirmedName = spoken
                        dialogue.append("Thank you. I'll remember this sample as \(spoken).")
                        evidence.append(LAEvidence(source: .spokenUser, description: spoken))
                        (decision, candidate) = try await brain.decide(evidence: evidence)
                    case .no:
                        dialogue.append("Okay, I will not save that name.")
                    case .retry:
                        // Bounded single retry for correction; never endless.
                        let retryText = try await voice.transcribeOnce().trimmingCharacters(in: .whitespacesAndNewlines)
                        if parseConfirmation(retryText) == .yes {
                            confirmedName = spoken
                            dialogue.append("Thank you. I'll remember this sample as \(spoken).")
                            evidence.append(LAEvidence(source: .spokenUser, description: spoken))
                            (decision, candidate) = try await brain.decide(evidence: evidence)
                        }
                    }
                }
                await lease.end(.voiceListening)
            } catch {
                await lease.end(.voiceListening)
                if let flowErr = error as? LAFlowError, flowErr == .audioInterrupted {
                    await lease.handleAudioInterruption()
                }
                speechFailed = true
            }

            // Keyboard fallback when speech recognition fails or is unavailable (EE10).
            if speechFailed, confirmedName == nil, let kb = keyboardFallback {
                if let typed = try? await kb.requestTypedIdentity()?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !typed.isEmpty {
                    usedKeyboardFallback = true
                    confirmedName = typed
                    dialogue.append("Thank you. I'll remember this sample as \(typed).")
                    evidence.append(LAEvidence(source: .typedUser, description: typed))
                    (decision, candidate) = try await brain.decide(evidence: evidence)
                }
            }
        }

        // Step 4: Final bounded decision (user-confirmed labels never bypass validated classifier gates).
        let finalResult: LABrainResult = decision == .identified
            ? .identified
            : ((confirmedName != nil || candidate != nil) ? .provisional : .unknown)

        let labelStatus: LALabelStatus? = {
            if finalResult == .identified { return .independentlyValidated }
            if confirmedName != nil { return .userConfirmedProvisional }
            return nil
        }()

        let opticalDesc = evidence
            .filter { $0.source == .eyes || $0.source == .barcode }
            .map(\.description)
            .joined(separator: "; ")

        let record = LAMemoryRecord(
            sampleID: sampleID,
            timestamp: timestamp,
            acousticSummary: acousticSummary,
            acousticProvenanceSHA256: acousticProvenanceSHA256,
            temperatureC: temperatureC,
            temperatureUncertaintyC: temperatureUncertaintyC,
            temperatureSource: temperatureSource,
            opticalSummary: opticalDesc.isEmpty ? nil : opticalDesc,
            proposedName: confirmedName ?? candidate?.name,
            labelStatus: labelStatus,
            result: finalResult,
            evidence: evidence,
            modelVersion: modelVersion
        )

        try await store.save(record)
        return LAFlowOutput(
            result: finalResult,
            candidate: candidate,
            record: record,
            eyesInvoked: eyesInvoked,
            earsInvoked: earsInvoked,
            usedKeyboardFallback: usedKeyboardFallback,
            dialogueLog: dialogue
        )
    }
}
