import Foundation
import SwiftUI

// LA-TRAIN-GUIDED-001 + Amendment A (Personal Library Sovereignty) + Clarifications A & B
//
// Strictly isolated module implementing:
//   - Human-centered guided Train Scan Assistant (Name -> 20 Scans -> User Choice -> Save / Optional Validation -> Ready)
//   - Personal Library Sovereignty ("Chocolate MOO-MOO"): users may freely name & save any liquid without scientific gates
//   - Clarification A: Honest recognition-readiness notice when 20 scans vary too much (still saves, never blocks!)
//   - Clarification B: Strict separation between Personal Signature Match, Validated Acoustic Classification (Compiler PASS),
//     and independently established chemical confirmation
//   - Range-based multi-scan acoustic learning (mean, median, IQR, stdDev, min–max) with single-scan overwrite protection
//   - Plain-English recognition diagnostics explaining why an unmatched scan did not match (TG09)
//   - Zero modifications to CompilerValidationPolicy.frozen, LiquidAnalyzer/Compiler/, Audio/, Waveforms/, or Build 62 UI.

// MARK: - 1. Multi-Scan Range Models & Provenance Types

public struct LAAcousticFeatureObservation: Codable, Equatable, Sendable {
    public let dominantPeakHz: Double
    public let spectralCentroidHz: Double
    public let decayDBPerSec: Double
    public let highFreqScatterDB: Double
    public let subBandShapeDB: [Double]
    public let acousticDistanceMM: Double?
    public let liquidTempC: Double?
    public let temperatureStatus: LALiquidTemperatureStatus
    public let rawWavSHA256: String?

    public init(
        dominantPeakHz: Double,
        spectralCentroidHz: Double,
        decayDBPerSec: Double,
        highFreqScatterDB: Double = 0.0,
        subBandShapeDB: [Double] = [],
        acousticDistanceMM: Double? = nil,
        liquidTempC: Double? = nil,
        temperatureStatus: LALiquidTemperatureStatus = .unavailable,
        rawWavSHA256: String? = nil
    ) {
        self.dominantPeakHz = dominantPeakHz
        self.spectralCentroidHz = spectralCentroidHz
        self.decayDBPerSec = decayDBPerSec
        self.highFreqScatterDB = highFreqScatterDB
        self.subBandShapeDB = subBandShapeDB
        self.acousticDistanceMM = acousticDistanceMM
        self.liquidTempC = liquidTempC
        self.temperatureStatus = temperatureStatus
        self.rawWavSHA256 = rawWavSHA256
    }
}

public struct LAFeatureRangeSummary: Codable, Equatable, Sendable {
    public let median: Double
    public let mean: Double
    public let iqr: Double
    public let stdDev: Double
    public let minVal: Double
    public let maxVal: Double
    public let sampleCount: Int

    public static func compute(from values: [Double]) -> LAFeatureRangeSummary {
        let finite = values.filter { $0.isFinite }.sorted()
        guard !finite.isEmpty else {
            return LAFeatureRangeSummary(median: 0, mean: 0, iqr: 0, stdDev: 0, minVal: 0, maxVal: 0, sampleCount: 0)
        }
        let n = finite.count
        let sum = finite.reduce(0.0, +)
        let meanVal = sum / Double(n)
        var varSum = 0.0
        for v in finite {
            let d = v - meanVal
            varSum += d * d
        }
        let stdVal = n > 1 ? sqrt(varSum / Double(n - 1)) : 0.0
        let medVal = percentile(finite, p: 0.50)
        let q1 = percentile(finite, p: 0.25)
        let q3 = percentile(finite, p: 0.75)
        return LAFeatureRangeSummary(
            median: medVal,
            mean: meanVal,
            iqr: max(0.0, q3 - q1),
            stdDev: stdVal,
            minVal: finite.first ?? 0,
            maxVal: finite.last ?? 0,
            sampleCount: n
        )
    }

    private static func percentile(_ sorted: [Double], p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        if sorted.count == 1 { return sorted[0] }
        let pos = max(0.0, min(1.0, p)) * Double(sorted.count - 1)
        let lo = Int(floor(pos))
        let hi = Int(ceil(pos))
        let frac = pos - Double(lo)
        return sorted[lo] * (1.0 - frac) + sorted[hi] * frac
    }
}

public enum LARecognitionReadiness: String, Codable, Equatable, Sendable {
    case readyForRecognition = "READY_FOR_RECOGNITION"
    case variableProfileSaved = "VARIABLE_PROFILE_SAVED"
    case limitedSamplesSaved = "LIMITED_SAMPLES_SAVED"
}

public enum LALibraryProvenanceBadge: String, Codable, Equatable, Sendable {
    case personalUserLabeled = "Personal Library (User-Labeled • Chemical Identity Unverified)"
    case validatedAcousticClassification = "Validated Acoustic Classification (Compiler PASS • Not Independent Chemical Confirmation)"
    case personalPendingValidation = "Personal Library (User-Labeled • Pending Scientific Validation)"
}

public enum LAScientificValidationOutcomeKind: String, Codable, Equatable, Sendable {
    case pass = "PASS"
    case fail = "FAIL"
    case inconclusive = "INCONCLUSIVE"
}

public struct LAScientificValidationSummary: Codable, Equatable, Sendable {
    public let outcome: LAScientificValidationOutcomeKind
    public let plainEnglishReason: String
    public let positiveRecall: Double?
    public let negativeFalseAcceptRate: Double?
    public let medianPositiveDistance: Double?
    public let medianNegativeDistance: Double?
    public let separationRatio: Double?
    public let establishesIndependentChemicalIdentity: Bool

    public init(
        outcome: LAScientificValidationOutcomeKind,
        plainEnglishReason: String,
        positiveRecall: Double? = nil,
        negativeFalseAcceptRate: Double? = nil,
        medianPositiveDistance: Double? = nil,
        medianNegativeDistance: Double? = nil,
        separationRatio: Double? = nil
    ) {
        self.outcome = outcome
        self.plainEnglishReason = plainEnglishReason
        self.positiveRecall = positiveRecall
        self.negativeFalseAcceptRate = negativeFalseAcceptRate
        self.medianPositiveDistance = medianPositiveDistance
        self.medianNegativeDistance = medianNegativeDistance
        self.separationRatio = separationRatio
        // Clarification B: Acoustic Compiler validation establishes acoustic classification, never independent chemical confirmation.
        self.establishesIndependentChemicalIdentity = false
    }
}

public struct LAPersonalRangeProfile: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public var updatedAt: Date
    public var displayName: String
    public var formulaHint: String?
    public var molecule3DRawValue: String
    public var provenance: LALibraryProvenanceBadge
    public var readiness: LARecognitionReadiness
    public var readinessMessage: String
    public var scientificValidation: LAScientificValidationSummary?
    public var observations: [LAAcousticFeatureObservation]
    public var peakHzRange: LAFeatureRangeSummary
    public var centroidHzRange: LAFeatureRangeSummary
    public var decayRange: LAFeatureRangeSummary
    public var scatterRange: LAFeatureRangeSummary
    public var subBandMedianDB: [Double]
    public var subBandIQRDB: [Double]
    public var medianDistanceMM: Double?
    public var medianLiquidTempC: Double?
    public var temperatureStatus: LALiquidTemperatureStatus
    public var assignedNoteDisplay: String?
    public var noteFrequenciesHz: [Double]
    public var wavFileName: String?
    public var isPrivateToUser: Bool

    public static func build(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        displayName: String,
        observations: [LAAcousticFeatureObservation],
        provenance: LALibraryProvenanceBadge = .personalUserLabeled,
        scientificValidation: LAScientificValidationSummary? = nil,
        assignedNoteDisplay: String? = nil,
        noteFrequenciesHz: [Double] = [],
        wavFileName: String? = nil,
        isPrivateToUser: Bool = true
    ) -> LAPersonalRangeProfile {
        let cleanName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let mol = LAMolecule3DKind.resolve(title: cleanName, formula: nil)
        let formula: String? = (mol != .unknown) ? mol.rawValue : nil

        let peakRange = LAFeatureRangeSummary.compute(from: observations.map(\.dominantPeakHz))
        let centroidRange = LAFeatureRangeSummary.compute(from: observations.map(\.spectralCentroidHz))
        let decayRange = LAFeatureRangeSummary.compute(from: observations.map(\.decayDBPerSec))
        let scatterRange = LAFeatureRangeSummary.compute(from: observations.map(\.highFreqScatterDB))

        let bandCount = observations.map { $0.subBandShapeDB.count }.min() ?? 0
        var sbMed: [Double] = []
        var sbIQR: [Double] = []
        if bandCount > 0 {
            for b in 0..<bandCount {
                let col = observations.map { $0.subBandShapeDB[b] }
                let summary = LAFeatureRangeSummary.compute(from: col)
                sbMed.append(summary.median)
                sbIQR.append(summary.iqr)
            }
        }

        let validDists = observations.compactMap(\.acousticDistanceMM).filter { $0.isFinite && $0 > 0 }
        let medDist: Double? = validDists.isEmpty ? nil : LAFeatureRangeSummary.compute(from: validDists).median

        let validTemps = observations.compactMap { obs -> Double? in
            guard obs.temperatureStatus != .unavailable, let t = obs.liquidTempC, t.isFinite else { return nil }
            return t
        }
        let medTemp: Double? = validTemps.isEmpty ? nil : LAFeatureRangeSummary.compute(from: validTemps).median
        let tempStatus: LALiquidTemperatureStatus = medTemp != nil ? .estimated : .unavailable

        let (readiness, readinessMsg) = evaluateReadiness(
            name: cleanName,
            sampleCount: observations.count,
            centroidRange: centroidRange,
            decayRange: decayRange,
            subBandIQR: sbIQR
        )

        return LAPersonalRangeProfile(
            id: id,
            createdAt: createdAt,
            updatedAt: Date(),
            displayName: cleanName,
            formulaHint: formula,
            molecule3DRawValue: mol.rawValue,
            provenance: provenance,
            readiness: readiness,
            readinessMessage: readinessMsg,
            scientificValidation: scientificValidation,
            observations: observations,
            peakHzRange: peakRange,
            centroidHzRange: centroidRange,
            decayRange: decayRange,
            scatterRange: scatterRange,
            subBandMedianDB: sbMed,
            subBandIQRDB: sbIQR,
            medianDistanceMM: medDist,
            medianLiquidTempC: medTemp,
            temperatureStatus: tempStatus,
            assignedNoteDisplay: assignedNoteDisplay,
            noteFrequenciesHz: noteFrequenciesHz,
            wavFileName: wavFileName,
            isPrivateToUser: isPrivateToUser
        )
    }

    /// Clarification A: Honest recognition readiness assessment without ever blocking personal saving.
    public static func evaluateReadiness(
        name: String,
        sampleCount: Int,
        centroidRange: LAFeatureRangeSummary,
        decayRange: LAFeatureRangeSummary,
        subBandIQR: [Double]
    ) -> (LARecognitionReadiness, String) {
        if sampleCount < 3 {
            return (
                .limitedSamplesSaved,
                "\(name) has been saved with \(sampleCount) scan(s). Capture a 20-scan profile later to improve recognition reliability."
            )
        }
        let centroidCV = centroidRange.median > 50 ? (centroidRange.iqr / centroidRange.median) : 0.0
        let decayCV = decayRange.median > 50 ? (decayRange.iqr / decayRange.median) : 0.0
        let maxBandIQR = subBandIQR.max() ?? 0.0

        let isTooVariable = (centroidCV > 0.18) || (decayCV > 0.35) || (maxBandIQR > 4.5)
        if isTooVariable {
            return (
                .variableProfileSaved,
                "\(name) has been saved. Its acoustic measurements vary too much for reliable recognition. You can improve its profile later."
            )
        }
        return (
            .readyForRecognition,
            "\(name) has been added to your personal library. \(name) is ready for future recognition."
        )
    }
}

// MARK: - 2. User-Controlled Personal Library Store (Amendment A + TG07 Sovereignty Safeguards)

public enum LAPersonalSaveConflictPolicy: Equatable, Sendable {
    case failIfExists
    case replaceWithUserConsent
    case mergeWithUserConsent
}

public enum LAPersonalLibrarySaveOutcome: Equatable, Sendable {
    case saved(LAPersonalRangeProfile)
    case requiresUserConfirmationToOverwrite(existingName: String, existingScanCount: Int)
    case blockedSingleScanOverwriteOfMultiScan(existingName: String, existingScanCount: Int)
    case invalidEmptyName
}

public final class LAPersonalLibraryStore: @unchecked Sendable {
    private let lock = NSLock()
    public let directoryURL: URL
    private let jsonURL: URL

    public init(directoryURL: URL? = nil) {
        let base = directoryURL ?? {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            return docs.appendingPathComponent("UnifiedBrain", isDirectory: true)
        }()
        self.directoryURL = base
        self.jsonURL = base.appendingPathComponent("personal_range_library.json")
    }

    public func loadAll() -> [LAPersonalRangeProfile] {
        lock.lock()
        defer { lock.unlock() }
        return loadUnlocked()
    }

    public func find(named name: String) -> LAPersonalRangeProfile? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return loadAll().first { $0.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key }
    }

    /// Saves a personal or validated range profile while enforcing TG02 (no scientific block),
    /// TG04 (never silently replace multi-scan with single scan), and TG07 (no silent overwrite).
    @discardableResult
    public func save(
        profile: LAPersonalRangeProfile,
        conflictPolicy: LAPersonalSaveConflictPolicy = .failIfExists
    ) -> LAPersonalLibrarySaveOutcome {
        lock.lock()
        defer { lock.unlock() }
        let cleanName = profile.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return .invalidEmptyName }

        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        var current = loadUnlocked()
        let key = cleanName.lowercased()

        if let existingIdx = current.firstIndex(where: { $0.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key }) {
            let existing = current[existingIdx]
            // TG04 + TG09: Never silently overwrite a multi-scan reference with a single scan
            if existing.observations.count > 1 && profile.observations.count <= 1 && conflictPolicy != .replaceWithUserConsent {
                return .blockedSingleScanOverwriteOfMultiScan(
                    existingName: existing.displayName,
                    existingScanCount: existing.observations.count
                )
            }
            switch conflictPolicy {
            case .failIfExists:
                return .requiresUserConfirmationToOverwrite(
                    existingName: existing.displayName,
                    existingScanCount: existing.observations.count
                )
            case .replaceWithUserConsent:
                current.remove(at: existingIdx)
                current.insert(profile, at: 0)
                persistUnlocked(current)
                return .saved(profile)
            case .mergeWithUserConsent:
                var combinedObs = existing.observations
                combinedObs.append(contentsOf: profile.observations)
                let merged = LAPersonalRangeProfile.build(
                    id: existing.id,
                    createdAt: existing.createdAt,
                    displayName: existing.displayName,
                    observations: combinedObs,
                    provenance: profile.provenance,
                    scientificValidation: profile.scientificValidation ?? existing.scientificValidation,
                    assignedNoteDisplay: profile.assignedNoteDisplay ?? existing.assignedNoteDisplay,
                    noteFrequenciesHz: profile.noteFrequenciesHz.isEmpty ? existing.noteFrequenciesHz : profile.noteFrequenciesHz,
                    wavFileName: profile.wavFileName ?? existing.wavFileName,
                    isPrivateToUser: existing.isPrivateToUser
                )
                current.remove(at: existingIdx)
                current.insert(merged, at: 0)
                persistUnlocked(current)
                return .saved(merged)
            }
        }

        current.insert(profile, at: 0)
        persistUnlocked(current)
        return .saved(profile)
    }

    @discardableResult
    public func delete(id: UUID, userAuthorized: Bool) -> Bool {
        guard userAuthorized else { return false }
        lock.lock()
        defer { lock.unlock() }
        var current = loadUnlocked()
        let before = current.count
        current.removeAll { $0.id == id }
        guard current.count != before else { return false }
        persistUnlocked(current)
        return true
    }

    @discardableResult
    public func rename(id: UUID, newName: String, userAuthorized: Bool) -> Bool {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard userAuthorized, !clean.isEmpty else { return false }
        lock.lock()
        defer { lock.unlock() }
        var current = loadUnlocked()
        guard let idx = current.firstIndex(where: { $0.id == id }) else { return false }
        current[idx].displayName = clean
        current[idx].updatedAt = Date()
        persistUnlocked(current)
        return true
    }

    @discardableResult
    public func setPrivacy(id: UUID, isPrivate: Bool, userAuthorized: Bool) -> Bool {
        guard userAuthorized else { return false }
        lock.lock()
        defer { lock.unlock() }
        var current = loadUnlocked()
        guard let idx = current.firstIndex(where: { $0.id == id }) else { return false }
        current[idx].isPrivateToUser = isPrivate
        current[idx].updatedAt = Date()
        persistUnlocked(current)
        return true
    }

    private func loadUnlocked() -> [LAPersonalRangeProfile] {
        guard let data = try? Data(contentsOf: jsonURL) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([LAPersonalRangeProfile].self, from: data)) ?? []
    }

    private func persistUnlocked(_ entries: [LAPersonalRangeProfile]) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(entries) {
            try? data.write(to: jsonURL, options: .atomic)
        }
    }
}

// MARK: - 3. Range-Based Multi-Scan Matcher & Plain-English Diagnostics (TG04, TG05, TG09, Clarification B)

public enum LARecognitionReportStatus: String, Equatable, Sendable {
    case validatedAcousticClassification = "VALIDATED_ACOUSTIC_CLASSIFICATION"
    case personalSignatureMatch = "PERSONAL_SIGNATURE_MATCH"
    case notIdentified = "NOT_IDENTIFIED"
}

public struct LAPersonalMatchEvaluation: Equatable, Sendable {
    public let status: LARecognitionReportStatus
    public let matchedProfileID: UUID?
    public let matchedProfileName: String?
    public let provenanceBadge: String
    public let screenHeadline: String
    public let spokenAnnouncement: String
    public let normalizedRangeDistance: Double?
    public let nearestCandidateName: String?
    public let plainEnglishReason: String
    public let claimsIndependentChemicalConfirmation: Bool
}

public enum LARangeBasedAcousticMatcher {
    public static let defaultRangeThreshold: Double = 1.65

    /// Evaluates a live observation against learned multi-scan ranges, weighting full-spectrum shape & centroid
    /// higher than volatile single dominant frequency peaks (TG04), and returning plain-English diagnostics (TG09).
    public static func evaluate(
        observation: LAAcousticFeatureObservation,
        profiles: [LAPersonalRangeProfile],
        maxRangeDistance: Double = defaultRangeThreshold
    ) -> LAPersonalMatchEvaluation {
        guard !profiles.isEmpty else {
            return LAPersonalMatchEvaluation(
                status: .notIdentified,
                matchedProfileID: nil,
                matchedProfileName: nil,
                provenanceBadge: "No Saved References",
                screenHeadline: "Liquid Not Identified",
                spokenAnnouncement: "Liquid not identified. May I see it?",
                normalizedRangeDistance: nil,
                nearestCandidateName: nil,
                plainEnglishReason: "No saved liquid references exist in your library yet. Use Train Scan to teach your first liquid.",
                claimsIndependentChemicalConfirmation: false
            )
        }

        struct CandidateScore {
            let profile: LAPersonalRangeProfile
            let distance: Double
            let worstFeatureNote: String
        }

        var scored: [CandidateScore] = []
        for profile in profiles {
            let (dist, worstNote) = rangeDistance(observation: observation, against: profile)
            if dist.isFinite {
                scored.append(CandidateScore(profile: profile, distance: dist, worstFeatureNote: worstNote))
            }
        }
        scored.sort { $0.distance < $1.distance }

        guard let best = scored.first else {
            return LAPersonalMatchEvaluation(
                status: .notIdentified,
                matchedProfileID: nil,
                matchedProfileName: nil,
                provenanceBadge: "Insufficient Acoustic Features",
                screenHeadline: "Liquid Not Identified",
                spokenAnnouncement: "Liquid not identified. May I see it?",
                normalizedRangeDistance: nil,
                nearestCandidateName: nil,
                plainEnglishReason: "The scan lacked comparable acoustic features against your saved library entries.",
                claimsIndependentChemicalConfirmation: false
            )
        }

        // Clarification A: Do not claim reliable match against a saved profile whose own training spread was too variable
        if best.profile.readiness == .variableProfileSaved {
            return LAPersonalMatchEvaluation(
                status: .notIdentified,
                matchedProfileID: nil,
                matchedProfileName: nil,
                provenanceBadge: "Saved Profile Too Variable",
                screenHeadline: "Liquid Not Identified",
                spokenAnnouncement: "Liquid not identified. May I see it?",
                normalizedRangeDistance: best.distance,
                nearestCandidateName: best.profile.displayName,
                plainEnglishReason: "Nearest saved entry '\(best.profile.displayName)' has inconsistent training measurements (marked variable). Retrain with a steady setup to improve recognition.",
                claimsIndependentChemicalConfirmation: false
            )
        }

        if best.distance <= maxRangeDistance {
            let isValidated = (best.profile.provenance == .validatedAcousticClassification)
                && (best.profile.scientificValidation?.outcome == .pass)
            if isValidated {
                // Clarification B: Report validated acoustic classification honestly — NOT independent chemical confirmation
                return LAPersonalMatchEvaluation(
                    status: .validatedAcousticClassification,
                    matchedProfileID: best.profile.id,
                    matchedProfileName: best.profile.displayName,
                    provenanceBadge: LALibraryProvenanceBadge.validatedAcousticClassification.rawValue,
                    screenHeadline: "\(best.profile.displayName) — Validated Acoustic Classification",
                    spokenAnnouncement: "Acoustic match: \(best.profile.displayName), validated acoustic profile.",
                    normalizedRangeDistance: best.distance,
                    nearestCandidateName: best.profile.displayName,
                    plainEnglishReason: String(format: "Matched validated %d-scan acoustic range for '%@' (distance %.2f ≤ %.2f). Acoustic classification only; not independent chemical confirmation.",
                                               best.profile.observations.count, best.profile.displayName, best.distance, maxRangeDistance),
                    claimsIndependentChemicalConfirmation: false
                )
            } else {
                // Amendment A: Personal Signature Match ("This sounds like your Chocolate MOO-MOO!")
                return LAPersonalMatchEvaluation(
                    status: .personalSignatureMatch,
                    matchedProfileID: best.profile.id,
                    matchedProfileName: best.profile.displayName,
                    provenanceBadge: "Personal Signature Match (User-Labeled • Chemical Identity Unverified)",
                    screenHeadline: "This sounds like your \(best.profile.displayName)!",
                    spokenAnnouncement: "This sounds like your \(best.profile.displayName)!",
                    normalizedRangeDistance: best.distance,
                    nearestCandidateName: best.profile.displayName,
                    plainEnglishReason: String(format: "Matched your personal %d-scan acoustic signature for '%@' (distance %.2f ≤ %.2f). User-labeled similarity only; chemical identity unverified.",
                                               best.profile.observations.count, best.profile.displayName, best.distance, maxRangeDistance),
                    claimsIndependentChemicalConfirmation: false
                )
            }
        }

        // TG09: Plain-English diagnostic reason when recognition fails
        let reason = String(
            format: "Closest saved profile was '%@' (distance %.2f > %.2f threshold). Main difference: %@.",
            best.profile.displayName,
            best.distance,
            maxRangeDistance,
            best.worstFeatureNote
        )
        return LAPersonalMatchEvaluation(
            status: .notIdentified,
            matchedProfileID: nil,
            matchedProfileName: nil,
            provenanceBadge: "Unmatched Acoustic Range",
            screenHeadline: "Liquid Not Identified",
            spokenAnnouncement: "Liquid not identified. May I see it?",
            normalizedRangeDistance: best.distance,
            nearestCandidateName: best.profile.displayName,
            plainEnglishReason: reason,
            claimsIndependentChemicalConfirmation: false
        )
    }

    public static func rangeDistance(
        observation: LAAcousticFeatureObservation,
        against profile: LAPersonalRangeProfile
    ) -> (distance: Double, worstFeatureNote: String) {
        var weightedSqSum = 0.0
        var totalWeight = 0.0
        var worstZ = -1.0
        var worstLabel = "overall acoustic spectrum"

        func addFeature(name: String, value: Double, range: LAFeatureRangeSummary, minFloor: Double, weight: Double) {
            guard value.isFinite, range.sampleCount > 0, range.median.isFinite else { return }
            let learnedSpread = max(range.stdDev, range.iqr * 1.15)
            let scale = max(minFloor, learnedSpread)
            let z = abs(value - range.median) / scale
            weightedSqSum += weight * z * z
            totalWeight += weight
            if z > worstZ {
                worstZ = z
                worstLabel = String(format: "%@ (measured %.0f vs saved range %.0f–%.0f)", name, value, range.minVal, range.maxVal)
            }
        }

        // Stability-weighted features (TG04): down-weight volatile single dominant peak (0.25),
        // prioritize learned full-spectrum shape (1.50), spectral centroid (1.00), decay (0.80), and scatter (0.70).
        if observation.dominantPeakHz > 50, profile.peakHzRange.median > 50 {
            let floor = max(180.0, profile.peakHzRange.median * 0.12)
            addFeature(name: "dominant peak Hz", value: observation.dominantPeakHz, range: profile.peakHzRange, minFloor: floor, weight: 0.25)
        }
        if observation.spectralCentroidHz > 50, profile.centroidHzRange.median > 50 {
            let floor = max(150.0, profile.centroidHzRange.median * 0.08)
            addFeature(name: "spectral centroid Hz", value: observation.spectralCentroidHz, range: profile.centroidHzRange, minFloor: floor, weight: 1.00)
        }
        if observation.decayDBPerSec > 50, profile.decayRange.median > 50 {
            let floor = max(300.0, profile.decayRange.median * 0.18)
            addFeature(name: "acoustic decay rate", value: observation.decayDBPerSec, range: profile.decayRange, minFloor: floor, weight: 0.80)
        }
        if observation.highFreqScatterDB.isFinite, profile.scatterRange.sampleCount > 0 {
            addFeature(name: "high-frequency scatter dB", value: observation.highFreqScatterDB, range: profile.scatterRange, minFloor: 3.5, weight: 0.70)
        }

        let sharedBands = min(observation.subBandShapeDB.count, profile.subBandMedianDB.count)
        if sharedBands >= 3 {
            var bandZSq = 0.0
            for i in 0..<sharedBands {
                let iqr = i < profile.subBandIQRDB.count ? profile.subBandIQRDB[i] : 0.0
                let scale = max(2.8, iqr * 1.25)
                let z = abs(observation.subBandShapeDB[i] - profile.subBandMedianDB[i]) / scale
                bandZSq += z * z
            }
            let bandRMSZ = sqrt(bandZSq / Double(sharedBands))
            weightedSqSum += 1.50 * bandRMSZ * bandRMSZ
            totalWeight += 1.50
            if bandRMSZ > worstZ {
                worstZ = bandRMSZ
                worstLabel = String(format: "multi-band spectral profile (%.1f× outside learned range)", bandRMSZ)
            }
        }

        guard totalWeight > 0 else { return (.infinity, "no comparable acoustic features") }
        return (sqrt(weightedSqSum / totalWeight), worstLabel)
    }
}

// MARK: - 4. Optional Scientific Validation Adapter (Strictly Wraps Frozen Compiler Policy — Zero Edits to Compiler/)

public enum LAOptionalScientificValidator {
    /// Evaluates held-out positive & negative observations using the exact frozen `CompilerValidationPolicy.frozen` thresholds
    /// without altering any frozen Compiler algorithm or policy constant.
    public static func evaluate(
        candidateProfile: LAPersonalRangeProfile,
        heldOutPositives: [LAAcousticFeatureObservation],
        negativeControls: [LAAcousticFeatureObservation]
    ) -> LAScientificValidationSummary {
        let policy = CompilerValidationPolicy.frozen
        if heldOutPositives.count < policy.minimumPositiveValidationScans {
            return LAScientificValidationSummary(
                outcome: .inconclusive,
                plainEnglishReason: "Need at least \(policy.minimumPositiveValidationScans) held-out positive scans of '\(candidateProfile.displayName)' (currently \(heldOutPositives.count))."
            )
        }
        if negativeControls.count < policy.minimumNegativeValidationScans {
            return LAScientificValidationSummary(
                outcome: .inconclusive,
                plainEnglishReason: "Need at least \(policy.minimumNegativeValidationScans) negative-control scans from another class (currently \(negativeControls.count))."
            )
        }

        let posDistances = heldOutPositives.map { LARangeBasedAcousticMatcher.rangeDistance(observation: $0, against: candidateProfile).distance }
        let negDistances = negativeControls.map { LARangeBasedAcousticMatcher.rangeDistance(observation: $0, against: candidateProfile).distance }

        let threshold = policy.acceptanceDistanceThreshold
        let posAccepted = posDistances.filter { $0 <= threshold }.count
        let negFalseAccepts = negDistances.filter { $0 <= threshold }.count

        let recall = Double(posAccepted) / Double(posDistances.count)
        let far = Double(negFalseAccepts) / Double(negDistances.count)
        let medPos = LAFeatureRangeSummary.compute(from: posDistances).median
        let medNeg = LAFeatureRangeSummary.compute(from: negDistances).median
        let ratio = medPos > 1e-6 ? (medNeg / medPos) : (medNeg > 0 ? 10.0 : 0.0)

        let passed = (recall >= policy.minimumPositiveRecall)
            && (negFalseAccepts <= policy.maxNegativeFalseAccepts)
            && (ratio >= policy.minimumSeparationRatio)

        if passed {
            return LAScientificValidationSummary(
                outcome: .pass,
                plainEnglishReason: String(format: "Passed frozen acoustic validation gate (recall %.0f%%, false accepts %.0f%%, separation %.2f×). Establishes validated acoustic classification, not independent chemical confirmation.",
                                           recall * 100.0, far * 100.0, ratio),
                positiveRecall: recall,
                negativeFalseAcceptRate: far,
                medianPositiveDistance: medPos,
                medianNegativeDistance: medNeg,
                separationRatio: ratio
            )
        } else {
            return LAScientificValidationSummary(
                outcome: .fail,
                plainEnglishReason: String(format: "Measurements did not meet frozen separation criteria (recall %.0f%%, false accepts %.0f%%, separation %.2f× vs ≥%.2f× required). You can still save to your personal library or try again.",
                                           recall * 100.0, far * 100.0, ratio, policy.minimumSeparationRatio),
                positiveRecall: recall,
                negativeFalseAcceptRate: far,
                medianPositiveDistance: medPos,
                medianNegativeDistance: medNeg,
                separationRatio: ratio
            )
        }
    }
}

// MARK: - 5. Human-Centered Guided Train Scan Assistant State Machine (TG01–TG03, TG06)

public enum LAGuidedTrainStage: Equatable, Sendable {
    case askLiquidName
    case confirmStart(liquidName: String)
    case collectingScans(liquidName: String, completed: Int, total: Int)
    case awaitingUserChoice(liquidName: String, scanCount: Int, readiness: LARecognitionReadiness)
    case scientificValidationResult(liquidName: String, summary: LAScientificValidationSummary)
    case overwriteConfirmationNeeded(liquidName: String, existingScanCount: Int)
    case savedComplete(profile: LAPersonalRangeProfile)
    case cancelled
}

public struct LAGuidedTrainAssistantController: Equatable, Sendable {
    public private(set) var stage: LAGuidedTrainStage = .askLiquidName
    public var isVoiceGuidanceEnabled: Bool
    public private(set) var targetScanCount: Int
    public private(set) var collectedObservations: [LAAcousticFeatureObservation] = []
    public private(set) var activeLiquidName: String = ""
    public private(set) var latestScientificValidation: LAScientificValidationSummary?
    public private(set) var emittedVoicePrompts: [String] = []
    public private(set) var lastSaveOutcome: LAPersonalLibrarySaveOutcome?

    public init(isVoiceGuidanceEnabled: Bool = true, targetScanCount: Int = 20) {
        self.isVoiceGuidanceEnabled = isVoiceGuidanceEnabled
        self.targetScanCount = max(1, targetScanCount)
        emitCurrentVoiceIfEnabled()
    }

    public var screenPrompt: String {
        switch stage {
        case .askLiquidName:
            return "What would you like to call this liquid?"
        case .confirmStart(let name):
            return "You selected \(name). Shall we begin?"
        case .collectingScans(let name, let completed, let total):
            return "Training \(name): \(completed) of \(total). Please keep the phone and container stationary."
        case .awaitingUserChoice(let name, let count, _):
            return "I've recorded \(name) (\(count) scans). Would you like to save it to your personal library?"
        case .scientificValidationResult(let name, let summary):
            switch summary.outcome {
            case .pass:
                return "\(name) passed acoustic validation. Would you like to save its validated acoustic profile?"
            case .fail:
                return "\(name) did not pass scientific validation. \(summary.plainEnglishReason)"
            case .inconclusive:
                return "Scientific validation for \(name) is inconclusive. \(summary.plainEnglishReason)"
            }
        case .overwriteConfirmationNeeded(let name, let existingCount):
            return "'\(name)' already exists in your library (\(existingCount) scans). Replace it or merge new scans?"
        case .savedComplete(let profile):
            return profile.readinessMessage
        case .cancelled:
            return "Training cancelled. Your existing library was not changed."
        }
    }

    public var spokenPrompt: String? {
        guard isVoiceGuidanceEnabled else { return nil }
        switch stage {
        case .collectingScans(_, let completed, let total):
            if completed == 0 {
                return "I will take \(total) measurements. Please keep the phone and container stationary."
            }
            return nil
        default:
            return screenPrompt
        }
    }

    @discardableResult
    public mutating func selectLiquidName(_ rawName: String) -> Bool {
        let clean = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        activeLiquidName = clean
        collectedObservations = []
        latestScientificValidation = nil
        stage = .confirmStart(liquidName: clean)
        emitCurrentVoiceIfEnabled()
        return true
    }

    public mutating func confirmBeginTraining() {
        guard case .confirmStart(let name) = stage else { return }
        collectedObservations = []
        stage = .collectingScans(liquidName: name, completed: 0, total: targetScanCount)
        emitCurrentVoiceIfEnabled()
    }

    public mutating func recordScanObservation(_ observation: LAAcousticFeatureObservation) {
        guard case .collectingScans(let name, _, let total) = stage else { return }
        collectedObservations.append(observation)
        let count = collectedObservations.count
        if count >= total {
            let preview = LAPersonalRangeProfile.build(displayName: name, observations: collectedObservations)
            stage = .awaitingUserChoice(liquidName: name, scanCount: count, readiness: preview.readiness)
            emitCurrentVoiceIfEnabled()
        } else {
            stage = .collectingScans(liquidName: name, completed: count, total: total)
        }
    }

    public mutating func runOptionalScientificValidation(
        heldOutPositives: [LAAcousticFeatureObservation],
        negativeControls: [LAAcousticFeatureObservation]
    ) {
        guard !activeLiquidName.isEmpty, !collectedObservations.isEmpty else { return }
        let candidate = LAPersonalRangeProfile.build(displayName: activeLiquidName, observations: collectedObservations)
        let summary = LAOptionalScientificValidator.evaluate(
            candidateProfile: candidate,
            heldOutPositives: heldOutPositives,
            negativeControls: negativeControls
        )
        latestScientificValidation = summary
        stage = .scientificValidationResult(liquidName: activeLiquidName, summary: summary)
        emitCurrentVoiceIfEnabled()
    }

    /// Saves directly to the user's Personal Library (Amendment A: never blocked by scientific validation!).
    @discardableResult
    public mutating func saveToPersonalLibrary(
        store: LAPersonalLibraryStore,
        conflictPolicy: LAPersonalSaveConflictPolicy = .failIfExists,
        assignedNoteDisplay: String? = nil,
        noteFrequenciesHz: [Double] = []
    ) -> LAPersonalLibrarySaveOutcome {
        let provenance: LALibraryProvenanceBadge = (latestScientificValidation?.outcome == .pass)
            ? .validatedAcousticClassification
            : .personalUserLabeled
        let profile = LAPersonalRangeProfile.build(
            displayName: activeLiquidName,
            observations: collectedObservations,
            provenance: provenance,
            scientificValidation: latestScientificValidation,
            assignedNoteDisplay: assignedNoteDisplay,
            noteFrequenciesHz: noteFrequenciesHz
        )
        let outcome = store.save(profile: profile, conflictPolicy: conflictPolicy)
        lastSaveOutcome = outcome
        switch outcome {
        case .saved(let savedProfile):
            stage = .savedComplete(profile: savedProfile)
            emitCurrentVoiceIfEnabled()
        case .requiresUserConfirmationToOverwrite(let name, let existingCount),
             .blockedSingleScanOverwriteOfMultiScan(let name, let existingCount):
            stage = .overwriteConfirmationNeeded(liquidName: name, existingScanCount: existingCount)
            emitCurrentVoiceIfEnabled()
        case .invalidEmptyName:
            break
        }
        return outcome
    }

    public mutating func cancel() {
        stage = .cancelled
        emitCurrentVoiceIfEnabled()
    }

    private mutating func emitCurrentVoiceIfEnabled() {
        if let phrase = spokenPrompt, !phrase.isEmpty {
            emittedVoicePrompts.append(phrase)
        }
    }
}

// MARK: - 6. Isolated SwiftUI Guided Train Scan Assistant View (Ready for Future Authorized Wiring)

public struct LAGuidedTrainAssistantView: View {
    @State private var controller: LAGuidedTrainAssistantController
    @State private var typedName: String = ""
    private let store: LAPersonalLibraryStore
    private let onSpeak: (String) -> Void
    private let onClose: () -> Void

    public init(
        store: LAPersonalLibraryStore = LAPersonalLibraryStore(),
        voiceGuidanceEnabled: Bool = true,
        onSpeak: @escaping (String) -> Void = { _ in },
        onClose: @escaping () -> Void = {}
    ) {
        self._controller = State(initialValue: LAGuidedTrainAssistantController(isVoiceGuidanceEnabled: voiceGuidanceEnabled))
        self.store = store
        self.onSpeak = onSpeak
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Train Scan Assistant")
                    .font(.title3.weight(.heavy))
                Spacer()
                Toggle("Voice", isOn: $controller.isVoiceGuidanceEnabled)
                    .labelsHidden()
                Button("Close", action: onClose)
                    .font(.caption.weight(.bold))
            }

            Text(controller.screenPrompt)
                .font(.headline)

            if case .askLiquidName = controller.stage {
                TextField("e.g., Chocolate MOO-MOO, Tap Water...", text: $typedName)
                    .textFieldStyle(.roundedBorder)
                Button("Continue") {
                    if controller.selectLiquidName(typedName), let phrase = controller.spokenPrompt {
                        onSpeak(phrase)
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
    }
}
