import CryptoKit
import Foundation

// LA-IDENTITY-NOTE-LINK-001 | Version 1.0.0
// Identity-Linked Acoustic Archive and Existing Molecular Note Library Integration.
//
// Governing invariant:
//   - The existing Atomic/Molecular Note Library determines each element or compound musical
//     identity strictly from its validated compositionKey / formulation ID.
//   - Measured liquid waveforms NEVER determine, modify, or fabricate that musical note.
//   - A stable Substance ID is the ONLY join key linking:
//       (a) many variable immutable measured AcousticWave records (with external SHA-256 verified WAVs)
//       (b) the authoritative read-only NoteLink record from the existing note library.
//   - Acoustic replay and musical-note replay are explicitly separated from live physical substance
//     identification and never establish physical presence or independent chemical proof.
//   - Preserves Builds 53–56, frozen chemical validation thresholds, M2 envelope detector,
//     ReferenceLiquidProfile.fusionLibrary (read-only), and Info.plist completely untouched.

// MARK: - Schema Version & 3D Research Separation Boundary

public enum LAIdentityNoteArchiveSchema {
    public static let version = "LA-IDENTITY-NOTE-LINK-001/1.0.0"
    public static let defaultExistingNoteLibraryVersion = "ChemicalSound-MolecularNoteLib-v1.0"
}

/// Section 7: Three-dimensional research separation boundary (`LA-ACOUSTIC-3D-001` is separate).
/// A note ID is a label/index, not a spatial measurement; a single WAV or note never establishes 3D structure.
public enum LA3DResearchPhase: String, Codable, Equatable, Sendable {
    case phaseA_ValidateAcousticRecordsAndReplay = "PHASE_A_VALIDATE_ACOUSTIC_RECORDS_AND_REPLAY"
    case phaseB_ControlledAcousticProperties = "PHASE_B_CONTROLLED_ACOUSTIC_PROPERTIES"
    case phaseC_MultiPathSpatialGeometry = "PHASE_C_MULTIPATH_SPATIAL_GEOMETRY"
    case phaseD_SpatialInversePhantomValidation = "PHASE_D_SPATIAL_INVERSE_PHANTOM_VALIDATION"
    case phaseE_MaterialAware3DRendering = "PHASE_E_MATERIAL_AWARE_3D_RENDERING"
}

public struct LA3DResearchBoundary: Codable, Equatable, Sendable {
    public let currentPhase: LA3DResearchPhase
    public let noteIDIsLabelIndexOnly: Bool
    public let singleWaveOrNoteEstablishes3DStructure: Bool

    public static let enforced = LA3DResearchBoundary(
        currentPhase: .phaseA_ValidateAcousticRecordsAndReplay,
        noteIDIsLabelIndexOnly: true,
        singleWaveOrNoteEstablishes3DStructure: false
    )
}

// MARK: - Section 2: Independent Storage Schema Entities

public enum LASubstanceIdentityStatus: String, Codable, Equatable, Sendable {
    case validated
    case provisional
    case unknown
}

/// Entity 1: Substance — Stable ID; only validated identity resolves an authoritative note.
public struct LASubstanceRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let compositionKey: String
    public let formulaDisplay: String?
    public let concentrationNote: String?
    public let identityStatus: LASubstanceIdentityStatus
    public let provenance: String
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: String,
        name: String,
        compositionKey: String,
        formulaDisplay: String? = nil,
        concentrationNote: String? = nil,
        identityStatus: LASubstanceIdentityStatus,
        provenance: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.compositionKey = compositionKey
        self.formulaDisplay = formulaDisplay
        self.concentrationNote = concentrationNote
        self.identityStatus = identityStatus
        self.provenance = provenance
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Entity 2: AcousticWave — Many waves per substance; immutable measurement evidence.
/// Original WAV bytes remain external on disk and must be SHA-256 verified before storage.
public struct LAAcousticWaveRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String { waveID }
    public let waveID: String
    public let substanceID: String
    public let originalWAVPath: String
    public let wavSHA256: String
    public let sampleRateHz: Double
    public let featuresVersion: String
    public let featureNames: [String]
    public let extractedFeatures: [Double]
    public let temperatureC: Double?
    public let temperatureUncertaintyC: Double?
    public let temperatureSource: String
    public let setupID: String
    public let modelVersion: String
    public let validationStatus: String
    public let timestamp: Date

    public init(
        waveID: String,
        substanceID: String,
        originalWAVPath: String,
        wavSHA256: String,
        sampleRateHz: Double,
        featuresVersion: String,
        featureNames: [String] = [],
        extractedFeatures: [Double] = [],
        temperatureC: Double? = nil,
        temperatureUncertaintyC: Double? = nil,
        temperatureSource: String,
        setupID: String,
        modelVersion: String = "PWB-CFG-001",
        validationStatus: String = "qualified",
        timestamp: Date = Date()
    ) {
        self.waveID = waveID
        self.substanceID = substanceID
        self.originalWAVPath = originalWAVPath
        self.wavSHA256 = wavSHA256.lowercased()
        self.sampleRateHz = sampleRateHz
        self.featuresVersion = featuresVersion
        self.featureNames = featureNames
        self.extractedFeatures = extractedFeatures
        self.temperatureC = temperatureC
        self.temperatureUncertaintyC = temperatureUncertaintyC
        self.temperatureSource = temperatureSource
        self.setupID = setupID
        self.modelVersion = modelVersion
        self.validationStatus = validationStatus
        self.timestamp = timestamp
    }
}

/// Entity 3: NoteLink — One authoritative active note mapping per substance for the library version;
/// contains ZERO waveform inputs. Prior library versions are retained historically (never overwritten).
public struct LANoteLinkRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String { linkID }
    public let linkID: String
    public let substanceID: String
    public let existingNoteID: String
    public let noteLibraryVersion: String
    public let compositionKey: String
    public let displayNoteName: String
    public let authoritativeFrequenciesHz: [Double]
    public let isActive: Bool
    public let linkedAt: Date
    public let supersededAt: Date?
    public let generatedFromClaimedIdentity: Bool

    public init(
        linkID: String = UUID().uuidString,
        substanceID: String,
        existingNoteID: String,
        noteLibraryVersion: String,
        compositionKey: String,
        displayNoteName: String,
        authoritativeFrequenciesHz: [Double],
        isActive: Bool = true,
        linkedAt: Date = Date(),
        supersededAt: Date? = nil,
        generatedFromClaimedIdentity: Bool = false
    ) {
        self.linkID = linkID
        self.substanceID = substanceID
        self.existingNoteID = existingNoteID
        self.noteLibraryVersion = noteLibraryVersion
        self.compositionKey = compositionKey
        self.displayNoteName = displayNoteName
        self.authoritativeFrequenciesHz = authoritativeFrequenciesHz
        self.isActive = isActive
        self.linkedAt = linkedAt
        self.supersededAt = supersededAt
        self.generatedFromClaimedIdentity = generatedFromClaimedIdentity
    }

    public func markedSuperseded(at date: Date) -> LANoteLinkRecord {
        LANoteLinkRecord(
            linkID: linkID,
            substanceID: substanceID,
            existingNoteID: existingNoteID,
            noteLibraryVersion: noteLibraryVersion,
            compositionKey: compositionKey,
            displayNoteName: displayNoteName,
            authoritativeFrequenciesHz: authoritativeFrequenciesHz,
            isActive: false,
            linkedAt: linkedAt,
            supersededAt: date,
            generatedFromClaimedIdentity: generatedFromClaimedIdentity
        )
    }
}

/// Entity 4: RecognitionEvent — Explicitly distinguishes live substance identification,
/// acoustic WAV replay, and musical-note replay.
public enum LARecognitionMode: String, Codable, Equatable, Sendable {
    case liveSubstanceIdentification = "LIVE_SUBSTANCE_IDENTIFICATION"
    case acousticWavReplay = "ACOUSTIC_WAV_REPLAY"
    case musicalNoteReplay = "MUSICAL_NOTE_REPLAY"
}

public enum LARecognitionChannel: String, Codable, Equatable, Sendable {
    case livePhysicalCapture = "LIVE_PHYSICAL_CAPTURE"
    case digitalReplay = "DIGITAL_REPLAY"
    case loudspeakerToMicrophoneRecapture = "LOUDSPEAKER_TO_MICROPHONE_RECAPTURE"
}

public enum LARecognitionDecision: String, Codable, Equatable, Sendable {
    case matched = "MATCHED"
    case abstained = "ABSTAINED"
    case rejected = "REJECTED"
    case ambiguousCollision = "AMBIGUOUS_COLLISION"
}

/// Uncalibrated candidate similarity/distance score — NEVER labeled as calibrated probability.
public struct LARecognitionScoreEntry: Codable, Equatable, Sendable {
    public let candidateID: String
    public let substanceID: String
    public let uncalibratedSimilarityScore: Double
    public let distance: Double
    public let isCalibratedProbability: Bool

    public init(
        candidateID: String,
        substanceID: String,
        uncalibratedSimilarityScore: Double,
        distance: Double
    ) {
        self.candidateID = candidateID
        self.substanceID = substanceID
        self.uncalibratedSimilarityScore = uncalibratedSimilarityScore
        self.distance = distance
        // Section 4 Calibration rule: do not label uncalibrated similarity as probability.
        self.isCalibratedProbability = false
    }
}

public struct LARecognitionEvent: Codable, Equatable, Identifiable, Sendable {
    public var id: String { eventID }
    public let eventID: String
    public let mode: LARecognitionMode
    public let channel: LARecognitionChannel
    public let queryHashSHA256: String
    public let matchedID: String?
    public let matchedSubstanceID: String?
    public let collidingSubstanceIDs: [String]
    public let scores: [LARecognitionScoreEntry]
    public let decision: LARecognitionDecision
    public let decisionReason: String
    /// Strictly false for acoustic replay and musical replay; only physical live measurements may evaluate presence.
    public let establishesPhysicalPresence: Bool
    /// Strictly false for replay recognition or identity-generated notes (IN09).
    public let validAsIndependentChemicalEvidence: Bool
    public let latencyMs: Double
    public let modelVersion: String
    public let timestamp: Date

    public init(
        eventID: String = UUID().uuidString,
        mode: LARecognitionMode,
        channel: LARecognitionChannel,
        queryHashSHA256: String,
        matchedID: String?,
        matchedSubstanceID: String?,
        collidingSubstanceIDs: [String] = [],
        scores: [LARecognitionScoreEntry],
        decision: LARecognitionDecision,
        decisionReason: String,
        establishesPhysicalPresence: Bool,
        validAsIndependentChemicalEvidence: Bool,
        latencyMs: Double,
        modelVersion: String,
        timestamp: Date = Date()
    ) {
        self.eventID = eventID
        self.mode = mode
        self.channel = channel
        self.queryHashSHA256 = queryHashSHA256
        self.matchedID = matchedID
        self.matchedSubstanceID = matchedSubstanceID
        self.collidingSubstanceIDs = collidingSubstanceIDs
        self.scores = scores
        self.decision = decision
        self.decisionReason = decisionReason
        // Hard invariant: replay modes NEVER establish physical presence or independent chemical evidence.
        if mode == .acousticWavReplay || mode == .musicalNoteReplay {
            self.establishesPhysicalPresence = false
            self.validAsIndependentChemicalEvidence = false
        } else {
            self.establishesPhysicalPresence = establishesPhysicalPresence
            self.validAsIndependentChemicalEvidence = validAsIndependentChemicalEvidence
        }
        self.latencyMs = latencyMs
        self.modelVersion = modelVersion
        self.timestamp = timestamp
    }
}

/// Entity 5: Audit — Append-only mutation history with schema version and SHA-256 hashes (no silent retroactive overwrite).
public struct LAAuditEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String { entryID }
    public let entryID: String
    public let schemaVersion: String
    public let action: String
    public let targetID: String
    public let fileHashes: [String: String]
    public let actor: String
    public let previousRecordHash: String?
    public let newRecordHash: String
    public let timestamp: Date
    public let notes: String?

    public init(
        entryID: String = UUID().uuidString,
        schemaVersion: String = LAIdentityNoteArchiveSchema.version,
        action: String,
        targetID: String,
        fileHashes: [String: String],
        actor: String,
        previousRecordHash: String? = nil,
        newRecordHash: String,
        timestamp: Date = Date(),
        notes: String? = nil
    ) {
        self.entryID = entryID
        self.schemaVersion = schemaVersion
        self.action = action
        self.targetID = targetID
        self.fileHashes = fileHashes
        self.actor = actor
        self.previousRecordHash = previousRecordHash
        self.newRecordHash = newRecordHash
        self.timestamp = timestamp
        self.notes = notes
    }
}

public struct LAIdentityNoteArchiveSnapshot: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public var substances: [String: LASubstanceRecord]
    public var waves: [String: LAAcousticWaveRecord]
    public var wavesBySubstance: [String: [String]]
    public var noteLinks: [LANoteLinkRecord]
    public var recognitionEvents: [LARecognitionEvent]
    public var auditLog: [LAAuditEntry]

    public init(
        schemaVersion: String = LAIdentityNoteArchiveSchema.version,
        substances: [String: LASubstanceRecord] = [:],
        waves: [String: LAAcousticWaveRecord] = [:],
        wavesBySubstance: [String: [String]] = [:],
        noteLinks: [LANoteLinkRecord] = [],
        recognitionEvents: [LARecognitionEvent] = [],
        auditLog: [LAAuditEntry] = []
    ) {
        self.schemaVersion = schemaVersion
        self.substances = substances
        self.waves = waves
        self.wavesBySubstance = wavesBySubstance
        self.noteLinks = noteLinks
        self.recognitionEvents = recognitionEvents
        self.auditLog = auditLog
    }
}

// MARK: - Section 1 & 5: Read-Only Existing Atomic/Molecular Note Library Interface & Adapter

public struct LAExistingNoteDescriptor: Codable, Equatable, Sendable {
    public let existingNoteID: String
    public let noteLibraryVersion: String
    public let compositionKey: String
    public let displayNoteName: String
    public let baseFrequenciesHz: [Double]
    public let shimmerMultiplier: Double
    public let warmthDecayPerSec: Double

    public init(
        existingNoteID: String,
        noteLibraryVersion: String,
        compositionKey: String,
        displayNoteName: String,
        baseFrequenciesHz: [Double],
        shimmerMultiplier: Double = 1.0,
        warmthDecayPerSec: Double = 1.6
    ) {
        self.existingNoteID = existingNoteID
        self.noteLibraryVersion = noteLibraryVersion
        self.compositionKey = compositionKey
        self.displayNoteName = displayNoteName
        self.baseFrequenciesHz = baseFrequenciesHz
        self.shimmerMultiplier = shimmerMultiplier
        self.warmthDecayPerSec = warmthDecayPerSec
    }
}

public enum LAExistingNoteLookupResult: Equatable, Sendable {
    case found(LAExistingNoteDescriptor)
    case unavailable(reason: String)
}

/// Read-only injected lookup into the existing Atomic/Molecular Note Library.
/// Deliberately takes ONLY `compositionKey` — NEVER accepts waveforms, temperatures, or audio buffers.
public protocol LAExistingNoteLibraryLookup: Sendable {
    var libraryVersion: String { get }
    func lookupNote(forCompositionKey compositionKey: String) -> LAExistingNoteLookupResult
    func allKnownNotes() -> [LAExistingNoteDescriptor]
}

/// Read-only adapter over the existing `ReferenceLiquidProfile.fusionLibrary` in Liquid Analyzer.
/// Maps validated composition / formulation keys to authoritative pre-defined `ChemicalTuneProfile`
/// assignments without modifying the existing library and without fabricating notes for unknown keys (IN03).
public struct LAExistingMolecularNoteLibraryAdapter: LAExistingNoteLibraryLookup, Sendable {
    public let libraryVersion: String
    private let entriesByNormalizedKey: [String: LAExistingNoteDescriptor]
    private let orderedDescriptors: [LAExistingNoteDescriptor]

    /// Canonical formulation aliases mapping exact chemical composition / formulation IDs
    /// to existing read-only `ReferenceLiquidProfile.id` entries.
    /// Explicitly distinguishes H2O vs H2O2 (and NEVER maps "H+O2" to H2O2).
    private static let formulationKeyAliases: [String: [String]] = [
        "H2O_DIST": ["H2O_DIST", "H2O", "H₂O", "PURE_WATER", "DISTILLED_WATER"],
        "NACL_AQ": ["NACL_AQ", "H2O+NACL", "H₂O + NaCl", "SALINE_AQ"],
        "H2O2_AQ": ["H2O2_AQ", "H2O2", "H₂O₂", "H2O2_3PCT_AQ", "H2O_H2O2_3PCT", "H2O+H2O2"],
        "VIN_WHITE": ["VIN_WHITE", "H2O+CH3COOH", "CH3COOH_5PCT_AQ"],
        "SUC_AQ": ["SUC_AQ", "SUC_SIMPLE_SYRUP", "H2O+C12H22O11", "SUCROSE_AQ"],
        "MILK_DAIRY": ["MILK_DAIRY", "MILK_WHOLE", "H2O+LACTOSE_LIPIDS"],
        "COFFEE_DARK": ["COFFEE_DARK", "H2O+C8H10N4O2"],
        "CITRUS_JUICE": ["CITRUS_JUICE", "H2O+C6H8O7"],
        "AQUA_SURFACTANT": ["AQUA_SURFACTANT", "H2O+SOLUTES"],
        "ISOPROPYL_ALC": ["ISOPROPYL_ALC", "H2O+C3H8O", "C3H8O_70PCT_AQ"],
        "OIL_VEG": ["OIL_VEG", "OIL_VEG_SOY", "TRIGLYCERIDE_SOY"],
        "SELTZER_CARBONATED": ["SELTZER_CARBONATED", "H2O+CO2_AQ"],
        "COLA_CARBONATED": ["COLA_CARBONATED", "H2O+CO2+H3PO4"],
        "WINE_RED": ["WINE_RED", "H2O+C2H5OH_POLYPHENOLS"],
        "TEA_AMBER": ["TEA_AMBER", "H2O+TANNINS"]
    ]

    public init(
        libraryVersion: String = LAIdentityNoteArchiveSchema.defaultExistingNoteLibraryVersion,
        profiles: [ReferenceLiquidProfile] = ReferenceLiquidProfile.fusionLibrary
    ) {
        self.libraryVersion = libraryVersion
        var map: [String: LAExistingNoteDescriptor] = [:]
        var ordered: [LAExistingNoteDescriptor] = []

        for profile in profiles {
            let noteID = "NOTE-\(profile.id)-\(libraryVersion)"
            let primaryFreq = profile.tuneProfile.baseFrequenciesHz.first ?? 0.0
            let noteLabel = primaryFreq > 0
                ? "\(SignalMusicalNote.from(peakHz: primaryFreq).noteName) (\(profile.formulaDisplay))"
                : profile.formulaDisplay

            let descriptor = LAExistingNoteDescriptor(
                existingNoteID: noteID,
                noteLibraryVersion: libraryVersion,
                compositionKey: profile.id,
                displayNoteName: noteLabel,
                baseFrequenciesHz: profile.tuneProfile.baseFrequenciesHz,
                shimmerMultiplier: profile.tuneProfile.shimmerMultiplier,
                warmthDecayPerSec: profile.tuneProfile.warmthDecayPerSec
            )
            ordered.append(descriptor)

            let aliases = Self.formulationKeyAliases[profile.id] ?? [profile.id]
            for alias in aliases {
                map[Self.normalizeKey(alias)] = descriptor
            }
        }
        self.entriesByNormalizedKey = map
        self.orderedDescriptors = ordered
    }

    public static func normalizeKey(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .uppercased()
    }

    public func lookupNote(forCompositionKey compositionKey: String) -> LAExistingNoteLookupResult {
        let normalized = Self.normalizeKey(compositionKey)
        guard !normalized.isEmpty else {
            return .unavailable(reason: "EMPTY_COMPOSITION_KEY")
        }
        guard let descriptor = entriesByNormalizedKey[normalized] else {
            return .unavailable(reason: "NOTE_UNAVAILABLE_FOR_COMPOSITION_KEY(\(compositionKey))")
        }
        return .found(descriptor)
    }

    public func allKnownNotes() -> [LAExistingNoteDescriptor] {
        orderedDescriptors
    }
}

// MARK: - Errors & Outcomes

public enum LAArchiveError: Error, Equatable, Sendable {
    case invalidSubstanceID(String)
    case substanceNotFound(String)
    case provisionalIdentityCannotLinkNote(substanceID: String, status: LASubstanceIdentityStatus)
    case duplicateWaveID(String)
    case wavFileMissing(String)
    case invalidExpectedSHA256(String)
    case wavSHA256Mismatch(waveID: String, expected: String, actual: String)
    case persistenceFailed(String)
}

public enum LANoteLinkOutcome: Equatable, Sendable {
    case linked(LANoteLinkRecord)
    case alreadyLinkedUnchanged(LANoteLinkRecord)
    case supersededAndLinked(previous: LANoteLinkRecord, current: LANoteLinkRecord)
    case unavailable(reason: String)
}

public enum LAIndependentEvidenceCheck: Equatable, Sendable {
    case invalidCircularEvidence(reason: String)
    case notIndependentEvidence(reason: String)
}

// MARK: - Section 2 & 5: Concurrent, Atomic, Transactional Archive Store

public actor LAIdentityNoteArchiveStore {
    public let snapshotURL: URL
    private var snapshot: LAIdentityNoteArchiveSnapshot
    private let shaVerifier = SHA256Verifier()

    public init(snapshotURL: URL) throws {
        self.snapshotURL = snapshotURL
        if FileManager.default.fileExists(atPath: snapshotURL.path) {
            let data = try Data(contentsOf: snapshotURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            self.snapshot = try decoder.decode(LAIdentityNoteArchiveSnapshot.self, from: data)
        } else {
            self.snapshot = LAIdentityNoteArchiveSnapshot()
        }
    }

    public func currentSnapshot() -> LAIdentityNoteArchiveSnapshot {
        snapshot
    }

    public func substance(id: String) -> LASubstanceRecord? {
        snapshot.substances[id]
    }

    public func waves(forSubstanceID substanceID: String) -> [LAAcousticWaveRecord] {
        let ids = snapshot.wavesBySubstance[substanceID] ?? []
        return ids.compactMap { snapshot.waves[$0] }
    }

    public func activeNoteLink(forSubstanceID substanceID: String) -> LANoteLinkRecord? {
        snapshot.noteLinks.last(where: { $0.substanceID == substanceID && $0.isActive })
    }

    public func noteLinkHistory(forSubstanceID substanceID: String) -> [LANoteLinkRecord] {
        snapshot.noteLinks.filter { $0.substanceID == substanceID }
    }

    public func allActiveNoteLinks() -> [LANoteLinkRecord] {
        snapshot.noteLinks.filter(\.isActive)
    }

    public func allWaves() -> [LAAcousticWaveRecord] {
        snapshot.waves.values.sorted { $0.waveID < $1.waveID }
    }

    public func recognitionEvents() -> [LARecognitionEvent] {
        snapshot.recognitionEvents
    }

    public func auditEntries() -> [LAAuditEntry] {
        snapshot.auditLog
    }

    /// Registers or updates a substance identity record with atomic persistence and full audit trail.
    @discardableResult
    public func upsertSubstance(
        _ record: LASubstanceRecord,
        actor: String = "system",
        now: Date = Date()
    ) throws -> LASubstanceRecord {
        guard !record.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LAArchiveError.invalidSubstanceID(record.id)
        }
        let previous = snapshot.substances[record.id]
        let prevHash = previous.map { Self.canonicalHash($0) }
        let newHash = Self.canonicalHash(record)

        try performTransactionalMutation { draft in
            draft.substances[record.id] = record
            if draft.wavesBySubstance[record.id] == nil {
                draft.wavesBySubstance[record.id] = []
            }
            draft.auditLog.append(LAAuditEntry(
                action: previous == nil ? "CREATE_SUBSTANCE" : "UPDATE_SUBSTANCE",
                targetID: record.id,
                fileHashes: [:],
                actor: actor,
                previousRecordHash: prevHash,
                newRecordHash: newHash,
                timestamp: now,
                notes: "status=\(record.identityStatus.rawValue), compositionKey=\(record.compositionKey)"
            ))
        }
        return record
    }

    /// Appends an immutable measured acoustic wave record under an existing Substance ID.
    /// Strictly verifies that:
    ///   1. Substance exists
    ///   2. `waveID` is unique (never overwrites existing wave records — IN10)
    ///   3. External WAV file exists on disk and its computed SHA-256 matches `record.wavSHA256` (IN04)
    /// Does NOT touch, modify, or recalculate any NoteLink.
    @discardableResult
    public func appendAcousticWave(
        _ record: LAAcousticWaveRecord,
        actor: String = "system",
        now: Date = Date()
    ) throws -> LAAcousticWaveRecord {
        guard snapshot.substances[record.substanceID] != nil else {
            throw LAArchiveError.substanceNotFound(record.substanceID)
        }
        guard snapshot.waves[record.waveID] == nil else {
            throw LAArchiveError.duplicateWaveID(record.waveID)
        }

        let normalizedExpected = record.wavSHA256.lowercased()
        let hexChars = CharacterSet(charactersIn: "0123456789abcdef")
        guard normalizedExpected.count == 64,
              normalizedExpected.unicodeScalars.allSatisfy({ hexChars.contains($0) }) else {
            throw LAArchiveError.invalidExpectedSHA256(record.wavSHA256)
        }

        let wavURL = URL(fileURLWithPath: record.originalWAVPath)
        guard FileManager.default.fileExists(atPath: wavURL.path) else {
            throw LAArchiveError.wavFileMissing(record.originalWAVPath)
        }
        let actualSHA: String
        do {
            actualSHA = try shaVerifier.sha256Hex(of: wavURL).lowercased()
        } catch {
            throw LAArchiveError.wavFileMissing(record.originalWAVPath)
        }
        guard actualSHA == normalizedExpected else {
            throw LAArchiveError.wavSHA256Mismatch(
                waveID: record.waveID,
                expected: normalizedExpected,
                actual: actualSHA
            )
        }

        let newHash = Self.canonicalHash(record)
        try performTransactionalMutation { draft in
            draft.waves[record.waveID] = record
            var list = draft.wavesBySubstance[record.substanceID] ?? []
            list.append(record.waveID)
            draft.wavesBySubstance[record.substanceID] = list
            draft.auditLog.append(LAAuditEntry(
                action: "APPEND_ACOUSTIC_WAVE",
                targetID: record.waveID,
                fileHashes: ["wav:\(record.waveID)": actualSHA],
                actor: actor,
                previousRecordHash: nil,
                newRecordHash: newHash,
                timestamp: now,
                notes: "substanceID=\(record.substanceID), tempC=\(record.temperatureC.map { String(format: "%.2f", $0) } ?? "nil")"
            ))
        }
        return record
    }

    /// Resolves and links the authoritative musical note from the injected read-only existing note library.
    /// Rules:
    ///   - Provisional or unknown substances are strictly rejected (IN02).
    ///   - Unknown composition keys return `.unavailable` and NEVER fabricate a note (IN03).
    ///   - Same library version returns the existing authoritative link unchanged (IN01, IN11).
    ///   - New library version retains the historical link intact (marked inactive) and appends the new link explicitly (IN05).
    @discardableResult
    public func linkAuthoritativeNote(
        forSubstanceID substanceID: String,
        using noteLibrary: LAExistingNoteLibraryLookup,
        actor: String = "system",
        generatedFromClaimedIdentity: Bool = false,
        now: Date = Date()
    ) throws -> LANoteLinkOutcome {
        guard let substance = snapshot.substances[substanceID] else {
            throw LAArchiveError.substanceNotFound(substanceID)
        }
        // IN02: Only validated identities may create an authoritative note link.
        guard substance.identityStatus == .validated else {
            throw LAArchiveError.provisionalIdentityCannotLinkNote(
                substanceID: substanceID,
                status: substance.identityStatus
            )
        }

        // Lookup depends ONLY on compositionKey (zero waveform inputs).
        switch noteLibrary.lookupNote(forCompositionKey: substance.compositionKey) {
        case .unavailable(let reason):
            // IN03: Record audit of unavailable lookup; never fabricate a note.
            try performTransactionalMutation { draft in
                draft.auditLog.append(LAAuditEntry(
                    action: "NOTE_LOOKUP_UNAVAILABLE",
                    targetID: substanceID,
                    fileHashes: [:],
                    actor: actor,
                    previousRecordHash: nil,
                    newRecordHash: Self.sha256String("\(substanceID)|\(substance.compositionKey)|\(reason)"),
                    timestamp: now,
                    notes: reason
                ))
            }
            return .unavailable(reason: reason)

        case .found(let descriptor):
            if let existingActive = snapshot.noteLinks.last(where: { $0.substanceID == substanceID && $0.isActive }) {
                // Same library version and same authoritative note -> invariant, idempotent (IN01, IN11).
                if existingActive.noteLibraryVersion == descriptor.noteLibraryVersion &&
                    existingActive.existingNoteID == descriptor.existingNoteID &&
                    existingActive.compositionKey == substance.compositionKey {
                    return .alreadyLinkedUnchanged(existingActive)
                }

                // IN05: Library version (or explicit versioned remapping) changed -> retain historical link and record new version explicitly.
                let superseded = existingActive.markedSuperseded(at: now)
                let newLink = LANoteLinkRecord(
                    substanceID: substanceID,
                    existingNoteID: descriptor.existingNoteID,
                    noteLibraryVersion: descriptor.noteLibraryVersion,
                    compositionKey: substance.compositionKey,
                    displayNoteName: descriptor.displayNoteName,
                    authoritativeFrequenciesHz: descriptor.baseFrequenciesHz,
                    isActive: true,
                    linkedAt: now,
                    supersededAt: nil,
                    generatedFromClaimedIdentity: generatedFromClaimedIdentity
                )

                try performTransactionalMutation { draft in
                    if let idx = draft.noteLinks.lastIndex(where: { $0.linkID == existingActive.linkID }) {
                        draft.noteLinks[idx] = superseded
                    }
                    draft.noteLinks.append(newLink)
                    draft.auditLog.append(LAAuditEntry(
                        action: "SUPERSEDE_NOTE_LINK",
                        targetID: newLink.linkID,
                        fileHashes: [:],
                        actor: actor,
                        previousRecordHash: Self.canonicalHash(existingActive),
                        newRecordHash: Self.canonicalHash(newLink),
                        timestamp: now,
                        notes: "oldVersion=\(existingActive.noteLibraryVersion) -> newVersion=\(newLink.noteLibraryVersion), oldNote=\(existingActive.existingNoteID) -> newNote=\(newLink.existingNoteID)"
                    ))
                }
                return .supersededAndLinked(previous: superseded, current: newLink)
            }

            let newLink = LANoteLinkRecord(
                substanceID: substanceID,
                existingNoteID: descriptor.existingNoteID,
                noteLibraryVersion: descriptor.noteLibraryVersion,
                compositionKey: substance.compositionKey,
                displayNoteName: descriptor.displayNoteName,
                authoritativeFrequenciesHz: descriptor.baseFrequenciesHz,
                isActive: true,
                linkedAt: now,
                supersededAt: nil,
                generatedFromClaimedIdentity: generatedFromClaimedIdentity
            )

            try performTransactionalMutation { draft in
                draft.noteLinks.append(newLink)
                draft.auditLog.append(LAAuditEntry(
                    action: "LINK_AUTHORITATIVE_NOTE",
                    targetID: newLink.linkID,
                    fileHashes: [:],
                    actor: actor,
                    previousRecordHash: nil,
                    newRecordHash: Self.canonicalHash(newLink),
                    timestamp: now,
                    notes: "substanceID=\(substanceID), noteID=\(newLink.existingNoteID), libVersion=\(newLink.noteLibraryVersion)"
                ))
            }
            return .linked(newLink)
        }
    }

    /// Appends a recognition event (live, acoustic replay, or musical replay) to the archive and audit log.
    @discardableResult
    public func recordRecognitionEvent(
        _ event: LARecognitionEvent,
        actor: String = "system",
        now: Date = Date()
    ) throws -> LARecognitionEvent {
        let newHash = Self.canonicalHash(event)
        try performTransactionalMutation { draft in
            draft.recognitionEvents.append(event)
            draft.auditLog.append(LAAuditEntry(
                action: "RECORD_RECOGNITION_EVENT",
                targetID: event.eventID,
                fileHashes: ["query": event.queryHashSHA256],
                actor: actor,
                previousRecordHash: nil,
                newRecordHash: newHash,
                timestamp: now,
                notes: "mode=\(event.mode.rawValue), channel=\(event.channel.rawValue), decision=\(event.decision.rawValue)"
            ))
        }
        return event
    }

    /// IN09 Guard: Evaluates whether a musical note may be used as independent chemical evidence.
    /// A note generated from a claimed identity is circular and can NEVER serve as independent chemical proof.
    /// Even a replayed library note only identifies the library index, never physical chemical composition.
    public static func validateNoteAsIndependentChemicalEvidence(
        noteLink: LANoteLinkRecord,
        claimedSubstanceID: String
    ) -> LAIndependentEvidenceCheck {
        if noteLink.generatedFromClaimedIdentity || noteLink.substanceID == claimedSubstanceID {
            return .invalidCircularEvidence(
                reason: "CIRCULAR_EVIDENCE_BLOCKED: Note '\(noteLink.existingNoteID)' was derived from claimed identity '\(claimedSubstanceID)' and cannot serve as independent chemical proof."
            )
        }
        return .notIndependentEvidence(
            reason: "NOTE_IS_INDEX_NOT_PHYSICAL_PROOF: Musical note '\(noteLink.existingNoteID)' is a library index, never an independent physical or chemical measurement."
        )
    }

    /// Transactional atomic mutation with strict rollback on persistence failure.
    private func performTransactionalMutation(_ mutate: (inout LAIdentityNoteArchiveSnapshot) throws -> Void) throws {
        var draft = snapshot
        try mutate(&draft)

        let dir = snapshotURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(draft)
            try data.write(to: snapshotURL, options: .atomic)
            snapshot = draft
        } catch {
            // Rollback: in-memory `snapshot` remains untouched on any encoding or disk write error.
            throw LAArchiveError.persistenceFailed(error.localizedDescription)
        }
    }

    public static func canonicalHash<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(value)) ?? Data()
        return WaveAudioIngestion.sha256Hex(data)
    }

    private static func sha256String(_ text: String) -> String {
        WaveAudioIngestion.sha256Hex(Data(text.utf8))
    }
}

// MARK: - Section 3: Independent Acoustic WAV Replay Recognizer (IN06, IN07)

public struct LAAcousticReplayConfig: Codable, Equatable, Sendable {
    public let modelVersion: String
    public let maxAcceptedDistance: Double
    public let minimumSeparationMargin: Double
    public let minimumRMSDB: Double
    public let enforceHeldOutNoLeakage: Bool

    public static let defaultEvaluation = LAAcousticReplayConfig(
        modelVersion: "LA-ACOUSTIC-REPLAY-v1.0",
        maxAcceptedDistance: 4.5,
        minimumSeparationMargin: 0.75,
        minimumRMSDB: -68.0,
        enforceHeldOutNoLeakage: true
    )

    public init(
        modelVersion: String = "LA-ACOUSTIC-REPLAY-v1.0",
        maxAcceptedDistance: Double = 4.5,
        minimumSeparationMargin: Double = 0.75,
        minimumRMSDB: Double = -68.0,
        enforceHeldOutNoLeakage: Bool = true
    ) {
        self.modelVersion = modelVersion
        self.maxAcceptedDistance = maxAcceptedDistance
        self.minimumSeparationMargin = minimumSeparationMargin
        self.minimumRMSDB = minimumRMSDB
        self.enforceHeldOutNoLeakage = enforceHeldOutNoLeakage
    }
}

/// Acoustic WAV replay -> Acoustic fingerprint recognizer -> Wave record -> Substance ID.
/// Operates exclusively on the Acoustic Archive; never invokes or modifies the Note Library.
public enum LAAcousticReplayRecognizer {
    public static func recognize(
        queryWAVData: Data,
        channel: LARecognitionChannel,
        archiveWaves: [LAAcousticWaveRecord],
        config: LAAcousticReplayConfig = .defaultEvaluation,
        waveBrainConfig: PredictiveWaveBrainConfig = .defaultEvaluation,
        now: Date = Date()
    ) -> LARecognitionEvent {
        let start = Date()
        let queryHash = WaveAudioIngestion.sha256Hex(queryWAVData)

        // Filter to waves that have non-empty extracted feature fingerprints.
        let eligibleWaves = archiveWaves.filter { !$0.extractedFeatures.isEmpty }
        guard !eligibleWaves.isEmpty else {
            return LARecognitionEvent(
                mode: .acousticWavReplay,
                channel: channel,
                queryHashSHA256: queryHash,
                matchedID: nil,
                matchedSubstanceID: nil,
                scores: [],
                decision: .abstained,
                decisionReason: "EMPTY_ACOUSTIC_ARCHIVE",
                establishesPhysicalPresence: false,
                validAsIndependentChemicalEvidence: false,
                latencyMs: max(0.001, Date().timeIntervalSince(start) * 1000.0),
                modelVersion: config.modelVersion,
                timestamp: now
            )
        }

        // Leakage check (IN06): if held-out evaluation requires no exact-file leakage, exclude
        // exact byte-identical WAV hashes from being treated as a held-out match.
        let candidateWaves: [LAAcousticWaveRecord]
        if config.enforceHeldOutNoLeakage {
            candidateWaves = eligibleWaves.filter { $0.wavSHA256.lowercased() != queryHash.lowercased() }
            if candidateWaves.isEmpty {
                return LARecognitionEvent(
                    mode: .acousticWavReplay,
                    channel: channel,
                    queryHashSHA256: queryHash,
                    matchedID: nil,
                    matchedSubstanceID: nil,
                    scores: [],
                    decision: .abstained,
                    decisionReason: "TRAINING_LEAKAGE_GUARD_ONLY_EXACT_RECORDING_PRESENT",
                    establishesPhysicalPresence: false,
                    validAsIndependentChemicalEvidence: false,
                    latencyMs: max(0.001, Date().timeIntervalSince(start) * 1000.0),
                    modelVersion: config.modelVersion,
                    timestamp: now
                )
            }
        } else {
            candidateWaves = eligibleWaves
        }

        // Ingest query WAV and extract deterministic acoustic fingerprint.
        let ingestion = WaveAudioIngestion.ingestWAV(
            data: queryWAVData,
            captureID: "replay-query",
            setupID: "replay",
            routeID: channel.rawValue,
            expectedSampleRate: waveBrainConfig.expectedSampleRate,
            minimumSamples: waveBrainConfig.minimumSamples
        )
        let capture: IngestedWaveCapture
        switch ingestion {
        case .success(let cap):
            capture = cap
        case .failure(let err):
            return LARecognitionEvent(
                mode: .acousticWavReplay,
                channel: channel,
                queryHashSHA256: queryHash,
                matchedID: nil,
                matchedSubstanceID: nil,
                scores: [],
                decision: .rejected,
                decisionReason: "INVALID_QUERY_WAV: \(err.description)",
                establishesPhysicalPresence: false,
                validAsIndependentChemicalEvidence: false,
                latencyMs: max(0.001, Date().timeIntervalSince(start) * 1000.0),
                modelVersion: config.modelVersion,
                timestamp: now
            )
        }

        let extracted = PredictiveWaveFeatureExtractor.extract(from: capture, config: waveBrainConfig)
        if extracted.isRejectedForQuality || extracted.totalRMSDB < config.minimumRMSDB {
            return LARecognitionEvent(
                mode: .acousticWavReplay,
                channel: channel,
                queryHashSHA256: queryHash,
                matchedID: nil,
                matchedSubstanceID: nil,
                scores: [],
                decision: .abstained,
                decisionReason: "DEGRADED_OR_SILENT_REPLAY_SIGNAL(rmsDB=\(String(format: "%.1f", extracted.totalRMSDB)))",
                establishesPhysicalPresence: false,
                validAsIndependentChemicalEvidence: false,
                latencyMs: max(0.001, Date().timeIntervalSince(start) * 1000.0),
                modelVersion: config.modelVersion,
                timestamp: now
            )
        }

        // Score against every candidate wave using feature-normalized RMS distance (weighting band ratios & contrast).
        let featureScales: [Double] = [1.5, 1.5, 1.5, 2.0, 20.0]
        var scored: [LARecognitionScoreEntry] = []
        for wave in candidateWaves {
            let dim = min(extracted.values.count, wave.extractedFeatures.count)
            guard dim >= 3 else { continue }
            var sqSum = 0.0
            var used = 0
            for i in 0..<dim {
                if i < extracted.validMask.count && !extracted.validMask[i] { continue }
                let q = extracted.values[i]
                let r = wave.extractedFeatures[i]
                guard q.isFinite, r.isFinite else { continue }
                let scale = i < featureScales.count ? featureScales[i] : 1.0
                let diff = (q - r) / scale
                sqSum += diff * diff
                used += 1
            }
            guard used >= 3 else { continue }
            let dist = sqrt(sqSum / Double(used))
            let sim = 1.0 / (1.0 + dist)
            scored.append(LARecognitionScoreEntry(
                candidateID: wave.waveID,
                substanceID: wave.substanceID,
                uncalibratedSimilarityScore: sim,
                distance: dist
            ))
        }

        // Deterministic sort: lowest distance first, tie-broken by candidateID.
        scored.sort {
            if abs($0.distance - $1.distance) > 1e-12 { return $0.distance < $1.distance }
            return $0.candidateID < $1.candidateID
        }

        let elapsedMs = max(0.001, Date().timeIntervalSince(start) * 1000.0)
        guard let best = scored.first else {
            return LARecognitionEvent(
                mode: .acousticWavReplay,
                channel: channel,
                queryHashSHA256: queryHash,
                matchedID: nil,
                matchedSubstanceID: nil,
                scores: [],
                decision: .abstained,
                decisionReason: "NO_SCORABLE_ARCHIVE_WAVES",
                establishesPhysicalPresence: false,
                validAsIndependentChemicalEvidence: false,
                latencyMs: elapsedMs,
                modelVersion: config.modelVersion,
                timestamp: now
            )
        }

        // Check acceptance bound.
        guard best.distance <= config.maxAcceptedDistance else {
            return LARecognitionEvent(
                mode: .acousticWavReplay,
                channel: channel,
                queryHashSHA256: queryHash,
                matchedID: nil,
                matchedSubstanceID: nil,
                scores: scored,
                decision: .abstained,
                decisionReason: "OUTSIDE_ACOUSTIC_REPLAY_BOUND(dist=\(String(format: "%.3f", best.distance)))",
                establishesPhysicalPresence: false,
                validAsIndependentChemicalEvidence: false,
                latencyMs: elapsedMs,
                modelVersion: config.modelVersion,
                timestamp: now
            )
        }

        // Check separation margin against best runner-up belonging to a DIFFERENT substanceID.
        if let competing = scored.first(where: { $0.substanceID != best.substanceID }) {
            let margin = competing.distance - best.distance
            if margin < config.minimumSeparationMargin {
                return LARecognitionEvent(
                    mode: .acousticWavReplay,
                    channel: channel,
                    queryHashSHA256: queryHash,
                    matchedID: nil,
                    matchedSubstanceID: nil,
                    collidingSubstanceIDs: [best.substanceID, competing.substanceID].sorted(),
                    scores: scored,
                    decision: .abstained,
                    decisionReason: "AMBIGUOUS_ACOUSTIC_REPLAY_MARGIN(margin=\(String(format: "%.3f", margin)))",
                    establishesPhysicalPresence: false,
                    validAsIndependentChemicalEvidence: false,
                    latencyMs: elapsedMs,
                    modelVersion: config.modelVersion,
                    timestamp: now
                )
            }
        }

        return LARecognitionEvent(
            mode: .acousticWavReplay,
            channel: channel,
            queryHashSHA256: queryHash,
            matchedID: best.candidateID,
            matchedSubstanceID: best.substanceID,
            scores: scored,
            decision: .matched,
            decisionReason: "RECOGNIZED_RECORDED_ACOUSTIC_SIGNATURE",
            establishesPhysicalPresence: false,
            validAsIndependentChemicalEvidence: false,
            latencyMs: elapsedMs,
            modelVersion: config.modelVersion,
            timestamp: now
        )
    }
}

// MARK: - Section 3: Independent Musical-Note Library Replay Recognizer (IN08)

public struct LAMusicalReplayConfig: Codable, Equatable, Sendable {
    public let modelVersion: String
    public let minMatchRatio: Double
    public let collisionTolerance: Double
    public let pitchToleranceCents: Double
    public let minimumRMSDB: Double

    public static let defaultEvaluation = LAMusicalReplayConfig(
        modelVersion: "LA-MUSICAL-REPLAY-v1.0",
        minMatchRatio: 0.60,
        collisionTolerance: 0.08,
        pitchToleranceCents: 35.0,
        minimumRMSDB: -60.0
    )

    public init(
        modelVersion: String = "LA-MUSICAL-REPLAY-v1.0",
        minMatchRatio: Double = 0.60,
        collisionTolerance: Double = 0.08,
        pitchToleranceCents: Double = 35.0,
        minimumRMSDB: Double = -60.0
    ) {
        self.modelVersion = modelVersion
        self.minMatchRatio = minMatchRatio
        self.collisionTolerance = collisionTolerance
        self.pitchToleranceCents = pitchToleranceCents
        self.minimumRMSDB = minimumRMSDB
    }
}

/// Musical-note replay -> Musical library recognizer -> Note ID -> Substance ID.
/// Uses pitch-class chroma / fundamental spectral energy so alternate instruments (different harmonic
/// timbre over the same musical notes) match the authoritative note ID while explicitly reporting
/// collisions when distinct substances share the same or indistinguishable note representation (IN08).
public enum LAMusicalReplayRecognizer {
    /// Synthesizes deterministic test or playback audio for a note descriptor with selectable timbre/instrument.
    public enum InstrumentTimbre: String, Sendable {
        case pureSine
        case warmBell
        case bowedString
        case reedOrgan
    }

    public static func synthesizeNotePlaybackWAV(
        frequenciesHz: [Double],
        timbre: InstrumentTimbre = .pureSine,
        sampleRate: Int = 48_000,
        durationSeconds: Double = 0.5
    ) -> Data {
        let count = max(1_024, Int(round(Double(sampleRate) * durationSeconds)))
        var buf = [Double](repeating: 0.0, count: count)
        let activeFreqs = frequenciesHz.filter { $0.isFinite && $0 > 40.0 }
        let harmonics: [(multiple: Double, amp: Double)]
        switch timbre {
        case .pureSine:
            harmonics = [(1.0, 1.0)]
        case .warmBell:
            harmonics = [(1.0, 0.85), (2.0, 0.30), (3.0, 0.12)]
        case .bowedString:
            harmonics = [(1.0, 0.70), (2.0, 0.45), (3.0, 0.25), (4.0, 0.12)]
        case .reedOrgan:
            harmonics = [(1.0, 0.75), (3.0, 0.40), (5.0, 0.20)]
        }

        for f in activeFreqs {
            for n in 0..<count {
                let t = Double(n) / Double(sampleRate)
                for h in harmonics {
                    buf[n] += h.amp * sin(2.0 * Double.pi * (f * h.multiple) * t)
                }
            }
        }
        var peak = 1e-9
        for v in buf where abs(v) > peak { peak = abs(v) }
        let floats = buf.map { Float($0 / peak * 0.7) }
        return WaveAudioIngestion.encodePCM16WAV(samples: floats, sampleRate: sampleRate)
    }

    /// Evaluates narrow-band Goertzel power at an exact frequency `freqHz` in `samples`.
    public static func goertzelPower(samples: [Float], sampleRate: Double, freqHz: Double) -> Double {
        let n = samples.count
        guard n > 0, freqHz > 0, freqHz < sampleRate * 0.49 else { return 0.0 }
        let omega = 2.0 * Double.pi * freqHz / sampleRate
        let coeff = 2.0 * cos(omega)
        var sPrev = 0.0
        var sPrev2 = 0.0
        for i in 0..<n {
            let s = Double(samples[i]) + coeff * sPrev - sPrev2
            sPrev2 = sPrev
            sPrev = s
        }
        let power = sPrev2 * sPrev2 + sPrev * sPrev - coeff * sPrev * sPrev2
        return max(0.0, power) / Double(n * n)
    }

    /// Computes a 12-bin pitch-class chroma vector (invariant to octave/instrument harmonic richness)
    /// over octaves 3..6 (`130 Hz – 1976 Hz`) for robust cross-instrument musical recognition.
    public static func extractChromaVector(samples: [Float], sampleRate: Double) -> [Double] {
        // Use up to 16,384 samples (~0.34 s at 48 kHz) for crisp ~3 Hz bin resolution and fast latency.
        let window = samples.count > 16_384 ? Array(samples.prefix(16_384)) : samples
        var chroma = [Double](repeating: 0.0, count: 12)
        for pc in 0..<12 {
            var energy = 0.0
            for octave in 3...6 {
                let midi = (octave + 1) * 12 + pc
                let hz = 440.0 * pow(2.0, Double(midi - 69) / 12.0)
                if hz >= 120.0 && hz <= 2_100.0 {
                    energy += goertzelPower(samples: window, sampleRate: sampleRate, freqHz: hz)
                }
            }
            chroma[pc] = energy
        }
        let norm = sqrt(chroma.reduce(0.0) { $0 + $1 * $1 })
        guard norm > 1e-12 else { return chroma }
        return chroma.map { $0 / norm }
    }

    /// Builds the expected 12-bin pitch-class chroma vector purely from a NoteLink's authoritative frequencies.
    public static func expectedChromaVector(forFrequenciesHz freqs: [Double]) -> [Double] {
        var chroma = [Double](repeating: 0.0, count: 12)
        for f in freqs where f.isFinite && f > 20.0 {
            let midi = Int(round(69.0 + 12.0 * log2(f / 440.0)))
            let pc = ((midi % 12) + 12) % 12
            chroma[pc] += 1.0
        }
        let norm = sqrt(chroma.reduce(0.0) { $0 + $1 * $1 })
        guard norm > 1e-12 else { return chroma }
        return chroma.map { $0 / norm }
    }

    public static func recognize(
        queryWAVData: Data,
        channel: LARecognitionChannel,
        activeNoteLinks: [LANoteLinkRecord],
        config: LAMusicalReplayConfig = .defaultEvaluation,
        expectedSampleRate: Double = 48_000.0,
        now: Date = Date()
    ) -> LARecognitionEvent {
        let start = Date()
        let queryHash = WaveAudioIngestion.sha256Hex(queryWAVData)

        let links = activeNoteLinks.filter { $0.isActive && !$0.authoritativeFrequenciesHz.isEmpty }
        guard !links.isEmpty else {
            return LARecognitionEvent(
                mode: .musicalNoteReplay,
                channel: channel,
                queryHashSHA256: queryHash,
                matchedID: nil,
                matchedSubstanceID: nil,
                scores: [],
                decision: .abstained,
                decisionReason: "NO_ACTIVE_NOTE_LINKS",
                establishesPhysicalPresence: false,
                validAsIndependentChemicalEvidence: false,
                latencyMs: max(0.001, Date().timeIntervalSince(start) * 1000.0),
                modelVersion: config.modelVersion,
                timestamp: now
            )
        }

        let ingestion = WaveAudioIngestion.ingestWAV(
            data: queryWAVData,
            captureID: "musical-replay",
            setupID: "musical-library",
            routeID: channel.rawValue,
            expectedSampleRate: expectedSampleRate,
            minimumSamples: 1_024
        )
        let capture: IngestedWaveCapture
        switch ingestion {
        case .success(let cap):
            capture = cap
        case .failure(let err):
            return LARecognitionEvent(
                mode: .musicalNoteReplay,
                channel: channel,
                queryHashSHA256: queryHash,
                matchedID: nil,
                matchedSubstanceID: nil,
                scores: [],
                decision: .rejected,
                decisionReason: "INVALID_MUSICAL_WAV: \(err.description)",
                establishesPhysicalPresence: false,
                validAsIndependentChemicalEvidence: false,
                latencyMs: max(0.001, Date().timeIntervalSince(start) * 1000.0),
                modelVersion: config.modelVersion,
                timestamp: now
            )
        }

        // Check signal level.
        let meanSq = capture.samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(capture.samples.count)
        let rmsDB = 10.0 * log10(max(meanSq, 1e-12))
        guard rmsDB >= config.minimumRMSDB else {
            return LARecognitionEvent(
                mode: .musicalNoteReplay,
                channel: channel,
                queryHashSHA256: queryHash,
                matchedID: nil,
                matchedSubstanceID: nil,
                scores: [],
                decision: .abstained,
                decisionReason: "SILENT_OR_LOW_LEVEL_MUSICAL_PLAYBACK(rmsDB=\(String(format: "%.1f", rmsDB)))",
                establishesPhysicalPresence: false,
                validAsIndependentChemicalEvidence: false,
                latencyMs: max(0.001, Date().timeIntervalSince(start) * 1000.0),
                modelVersion: config.modelVersion,
                timestamp: now
            )
        }

        let queryChroma = extractChromaVector(samples: capture.samples, sampleRate: capture.sampleRate)
        let queryWindow = capture.samples.count > 16_384 ? Array(capture.samples.prefix(16_384)) : capture.samples
        let totalQueryEnergy = max(1e-12, queryWindow.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(queryWindow.count))

        var scores: [LARecognitionScoreEntry] = []
        for link in links {
            let refChroma = expectedChromaVector(forFrequenciesHz: link.authoritativeFrequenciesHz)
            // Cosine similarity over 12 pitch classes (robust to alternate-instrument overtones).
            let chromaCos = zip(queryChroma, refChroma).reduce(0.0) { $0 + $1.0 * $1.1 }

            // Direct fundamental tone presence fraction across the authoritative frequencies.
            var hitCount = 0
            for f in link.authoritativeFrequenciesHz {
                let p = goertzelPower(samples: queryWindow, sampleRate: capture.sampleRate, freqHz: f)
                if p / totalQueryEnergy >= 0.015 {
                    hitCount += 1
                }
            }
            let fundamentalFraction = Double(hitCount) / Double(max(1, link.authoritativeFrequenciesHz.count))
            let combinedSim = 0.65 * chromaCos + 0.35 * fundamentalFraction
            let dist = max(0.0, 1.0 - combinedSim)

            scores.append(LARecognitionScoreEntry(
                candidateID: link.existingNoteID,
                substanceID: link.substanceID,
                uncalibratedSimilarityScore: combinedSim,
                distance: dist
            ))
        }

        scores.sort {
            if abs($0.uncalibratedSimilarityScore - $1.uncalibratedSimilarityScore) > 1e-12 {
                return $0.uncalibratedSimilarityScore > $1.uncalibratedSimilarityScore
            }
            if $0.candidateID != $1.candidateID { return $0.candidateID < $1.candidateID }
            return $0.substanceID < $1.substanceID
        }

        let elapsedMs = max(0.001, Date().timeIntervalSince(start) * 1000.0)
        guard let best = scores.first, best.uncalibratedSimilarityScore >= config.minMatchRatio else {
            return LARecognitionEvent(
                mode: .musicalNoteReplay,
                channel: channel,
                queryHashSHA256: queryHash,
                matchedID: nil,
                matchedSubstanceID: nil,
                scores: scores,
                decision: .abstained,
                decisionReason: "NO_MUSICAL_NOTE_ABOVE_THRESHOLD",
                establishesPhysicalPresence: false,
                validAsIndependentChemicalEvidence: false,
                latencyMs: elapsedMs,
                modelVersion: config.modelVersion,
                timestamp: now
            )
        }

        // Collision / ambiguity detection (IN08, Section 4):
        // Distinct substance IDs resolving to the same note ID or indistinguishable similarity within tolerance.
        let nearTied = scores.filter {
            $0.substanceID != best.substanceID &&
            ($0.candidateID == best.candidateID ||
             (best.uncalibratedSimilarityScore - $0.uncalibratedSimilarityScore) <= config.collisionTolerance)
        }
        if !nearTied.isEmpty {
            let collidingSubstances = Array(Set([best.substanceID] + nearTied.map(\.substanceID))).sorted()
            return LARecognitionEvent(
                mode: .musicalNoteReplay,
                channel: channel,
                queryHashSHA256: queryHash,
                matchedID: best.candidateID,
                matchedSubstanceID: nil,
                collidingSubstanceIDs: collidingSubstances,
                scores: scores,
                decision: .ambiguousCollision,
                decisionReason: "MUSICAL_NOTE_COLLISION(\(collidingSubstances.joined(separator: ",")))",
                establishesPhysicalPresence: false,
                validAsIndependentChemicalEvidence: false,
                latencyMs: elapsedMs,
                modelVersion: config.modelVersion,
                timestamp: now
            )
        }

        return LARecognitionEvent(
            mode: .musicalNoteReplay,
            channel: channel,
            queryHashSHA256: queryHash,
            matchedID: best.candidateID,
            matchedSubstanceID: best.substanceID,
            scores: scores,
            decision: .matched,
            decisionReason: "RECOGNIZED_MUSICAL_NOTE_IDENTITY",
            establishesPhysicalPresence: false,
            validAsIndependentChemicalEvidence: false,
            latencyMs: elapsedMs,
            modelVersion: config.modelVersion,
            timestamp: now
        )
    }
}

// MARK: - Section 4: Replay Recognition Metrics & Evaluation Harness

public struct LAReplayEvaluationQuery: Equatable, Sendable {
    public let queryID: String
    /// Nil represents an unseen/unknown substance or unrelated audio (used for False Accept Rate).
    public let expectedSubstanceID: String?
    public let event: LARecognitionEvent

    public init(queryID: String, expectedSubstanceID: String?, event: LARecognitionEvent) {
        self.queryID = queryID
        self.expectedSubstanceID = expectedSubstanceID
        self.event = event
    }
}

public struct LAReplayEvaluationReport: Codable, Equatable, Sendable {
    public let mode: LARecognitionMode
    public let channel: LARecognitionChannel
    public let kForTopK: Int
    public let totalQueries: Int
    public let knownQueries: Int
    public let unknownQueries: Int
    public let top1IdentificationAccuracy: Double
    public let topKRetrieval: Double
    public let falseAcceptRate: Double
    public let falseRejectRate: Double
    public let abstentionRate: Double
    public let calibrationLabel: String
    public let medianLatencyMs: Double
    public let p95LatencyMs: Double
    public let librarySize: Int
    public let hardwareDescriptor: String
    public let noteMappingInvarianceRate: Double?
    public let collisionCount: Int
    public let collidingSubstanceGroups: [[String]]
    public let integrityVerificationRate: Double
    public let confusionMatrix: [String: [String: Int]]
}

public enum LAReplayEvaluator {
    public static func evaluate(
        queries: [LAReplayEvaluationQuery],
        mode: LARecognitionMode,
        channel: LARecognitionChannel,
        k: Int = 3,
        librarySize: Int,
        hardwareDescriptor: String = "software-ci-harness",
        noteMappingInvarianceRate: Double? = nil,
        integrityChecksPassed: Int = 0,
        integrityChecksTotal: Int = 0
    ) -> LAReplayEvaluationReport {
        let filtered = queries.filter { $0.event.mode == mode && $0.event.channel == channel }
        let total = filtered.count
        let known = filtered.filter { $0.expectedSubstanceID != nil }
        let unknown = filtered.filter { $0.expectedSubstanceID == nil }

        var top1Correct = 0
        var topKCorrect = 0
        var falseRejects = 0
        var falseAccepts = 0
        var falseAcceptDenominator = 0
        var abstentions = 0
        var collisionCount = 0
        var collisionGroups: [[String]] = []
        var confusion: [String: [String: Int]] = [:]

        for q in filtered {
            let expectedLabel = q.expectedSubstanceID ?? "UNKNOWN_OR_UNSEEN"
            let predictedLabel: String
            switch q.event.decision {
            case .matched:
                predictedLabel = q.event.matchedSubstanceID ?? "UNLABELED_MATCH"
            case .abstained:
                predictedLabel = "ABSTAINED"
                abstentions += 1
            case .rejected:
                predictedLabel = "REJECTED"
            case .ambiguousCollision:
                predictedLabel = "AMBIGUOUS_COLLISION"
                abstentions += 1
                collisionCount += 1
                if !q.event.collidingSubstanceIDs.isEmpty {
                    collisionGroups.append(q.event.collidingSubstanceIDs)
                }
            }
            var row = confusion[expectedLabel] ?? [:]
            row[predictedLabel, default: 0] += 1
            confusion[expectedLabel] = row

            if let expected = q.expectedSubstanceID {
                if q.event.decision == .matched && q.event.matchedSubstanceID == expected {
                    top1Correct += 1
                } else if q.event.decision == .matched && q.event.matchedSubstanceID != expected {
                    // Wrong-class acceptance counts in FAR.
                    falseAccepts += 1
                    falseAcceptDenominator += 1
                } else if q.event.decision == .rejected {
                    falseRejects += 1
                }

                // Top-k retrieval over unique substance IDs in ranked scores.
                var seen: [String] = []
                for entry in q.event.scores {
                    if !seen.contains(entry.substanceID) {
                        seen.append(entry.substanceID)
                    }
                    if seen.count >= max(1, k) { break }
                }
                if seen.contains(expected) {
                    topKCorrect += 1
                }
            } else {
                falseAcceptDenominator += 1
                if q.event.decision == .matched {
                    falseAccepts += 1
                }
            }
        }

        let latencies = filtered.map(\.event.latencyMs).sorted()
        let medianLatency = percentile(latencies, p: 0.50)
        let p95Latency = percentile(latencies, p: 0.95)
        let integrityRate = integrityChecksTotal > 0
            ? Double(integrityChecksPassed) / Double(integrityChecksTotal)
            : 1.0

        return LAReplayEvaluationReport(
            mode: mode,
            channel: channel,
            kForTopK: max(1, k),
            totalQueries: total,
            knownQueries: known.count,
            unknownQueries: unknown.count,
            top1IdentificationAccuracy: known.isEmpty ? 0.0 : Double(top1Correct) / Double(known.count),
            topKRetrieval: known.isEmpty ? 0.0 : Double(topKCorrect) / Double(known.count),
            falseAcceptRate: falseAcceptDenominator == 0 ? 0.0 : Double(falseAccepts) / Double(falseAcceptDenominator),
            falseRejectRate: known.isEmpty ? 0.0 : Double(falseRejects) / Double(known.count),
            abstentionRate: total == 0 ? 0.0 : Double(abstentions) / Double(total),
            calibrationLabel: "UNCALIBRATED_SIMILARITY_NOT_PROBABILITY",
            medianLatencyMs: medianLatency,
            p95LatencyMs: p95Latency,
            librarySize: librarySize,
            hardwareDescriptor: hardwareDescriptor,
            noteMappingInvarianceRate: noteMappingInvarianceRate,
            collisionCount: collisionCount,
            collidingSubstanceGroups: collisionGroups,
            integrityVerificationRate: integrityRate,
            confusionMatrix: confusion
        )
    }

    private static func percentile(_ sorted: [Double], p: Double) -> Double {
        guard !sorted.isEmpty else { return 0.0 }
        let idx = min(sorted.count - 1, max(0, Int(floor(p * Double(sorted.count - 1)))))
        return sorted[idx]
    }
}
