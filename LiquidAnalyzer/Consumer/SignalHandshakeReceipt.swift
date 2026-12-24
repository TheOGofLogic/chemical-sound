import CryptoKit
import Foundation

// MARK: - End-to-End Two-Stage Digital Integrity Handshakes & Read-Only Library Search Receipt
// Architectural Contract:
// 1. Handshake 1 (TX Integrity): H(TX_generated) == H(TX_scheduled) + matching sample count,
//    sample rate, channel count, waveform ID/version, capture ID, and run ID.
// 2. Physical Transformation: RX != TX is expected physical change (never rejected by hash check).
// 3. Handshake 2 (RX-to-Library Integrity): H(RX_captured) == H(RX_analyzed) == H(RX_library_input)
//    + matching count, rate, schema version, capture ID, and run ID.
// 4. LibrarySearchReceipt: Explains every received/missing/rejected feature, compatible profiles
//    searched, skipped profiles + reasons, per-feature scores, critical vetoes, and disposition.
// 5. Strictly read-only: Never modifies LiquidProfileLibrary, AppliedThresholds, weights, or P2 state.

public enum TXHandshakeStatus: String, Codable, Equatable, Sendable {
    case verifiedIdentical = "VERIFIED IDENTICAL"
    case txHandshakeFailed = "TX_HANDSHAKE_FAILED"
    case notEvaluatedNoTX = "NOT EVALUATED (RX-ONLY / PREVIEW)"
}

public enum RXLibraryHandshakeStatus: String, Codable, Equatable, Sendable {
    case verifiedIdenticalToCapture = "VERIFIED IDENTICAL TO CAPTURE"
    case libraryInputHandshakeFailed = "LIBRARY_INPUT_HANDSHAKE_FAILED"
    case unavailableNoCapture = "UNAVAILABLE (NO CAPTURE)"
}

public struct SignalHandoffStageDescriptor: Codable, Equatable, Sendable {
    public let waveformID: String
    public let waveformVersion: String
    public let sha256: String
    public let sampleCount: Int
    public let sampleRateHz: Double
    public let channelCount: Int

    public init(
        waveformID: String,
        waveformVersion: String = "1.0",
        samples: [Float],
        sampleRateHz: Double,
        channelCount: Int = 1
    ) {
        self.waveformID = waveformID
        self.waveformVersion = waveformVersion
        self.sha256 = WaveformMonitorCaptureRecord.floatArraySHA256(samples)
        self.sampleCount = samples.count
        self.sampleRateHz = sampleRateHz
        self.channelCount = channelCount
    }

    public init(
        waveformID: String,
        waveformVersion: String = "1.0",
        sha256: String,
        sampleCount: Int,
        sampleRateHz: Double,
        channelCount: Int = 1
    ) {
        self.waveformID = waveformID
        self.waveformVersion = waveformVersion
        self.sha256 = sha256
        self.sampleCount = sampleCount
        self.sampleRateHz = sampleRateHz
        self.channelCount = channelCount
    }
}

public struct TXHandshakeVerification: Codable, Equatable, Sendable {
    public let captureID: UUID
    public let runID: String
    public let txGenerated: SignalHandoffStageDescriptor
    public let txScheduled: SignalHandoffStageDescriptor
    public let status: TXHandshakeStatus
    public let failureReasons: [String]

    public var isVerified: Bool { status == .verifiedIdentical }
}

public struct RXLibraryHandshakeVerification: Codable, Equatable, Sendable {
    public let captureID: UUID
    public let runID: String
    public let rxCapturedSHA256: String
    public let rxCapturedSampleCount: Int
    public let rxCapturedSampleRateHz: Double
    public let rxAnalyzedSHA256: String
    public let rxAnalyzedSampleCount: Int
    public let rxAnalyzedSampleRateHz: Double
    public let rxLibraryInputSHA256: String
    public let rxLibraryInputSampleCount: Int
    public let rxLibraryInputSampleRateHz: Double
    public let libraryReadingID: String?
    public let libraryReadingRawSHA256: String?
    public let librarySchemaVersion: String
    public let status: RXLibraryHandshakeStatus
    public let failureReasons: [String]

    public var isVerified: Bool { status == .verifiedIdenticalToCapture }
}

public struct PresentedFeatureStatus: Codable, Equatable, Identifiable, Sendable {
    public var id: String { featureKey }
    public let featureKey: String
    public let displayName: String
    public let present: Bool
    public let numericSummary: String
    public let qualityGateStatus: String

    public init(
        featureKey: String,
        displayName: String,
        present: Bool,
        numericSummary: String,
        qualityGateStatus: String
    ) {
        self.featureKey = featureKey
        self.displayName = displayName
        self.present = present
        self.numericSummary = numericSummary
        self.qualityGateStatus = qualityGateStatus
    }
}

public struct ProfileFeatureExplanation: Codable, Equatable, Identifiable, Sendable {
    public var id: String { featureKey }
    public let featureKey: String
    public let similarityScore: Double?
    public let thresholdRequired: Double?
    public let passed: Bool
    public let statusLabel: String
}

public struct LibraryProfileSearchEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String { profileID }
    public let rank: Int
    public let profileID: String
    public let liquidLabel: String
    public let totalScore: Double
    public let attenuationSpectrumScore: Double?
    public let temperatureInsigniaState: TemperatureInsigniaState
    public let featureExplanations: [ProfileFeatureExplanation]
    public let criticalFailures: [String]
    public let missingFeatures: [String]
}

public struct SkippedProfileEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String { profileID }
    public let profileID: String
    public let liquidLabel: String
    public let geometryCondition: String
    public let couplingMode: String
    public let skipReason: String
}

public struct LibrarySearchReceipt: Codable, Equatable, Sendable {
    public let receiptSchemaVersion: String
    public let generatedAt: Date
    public let captureID: UUID
    public let runID: String
    public let sampleID: String
    public let txHandshake: TXHandshakeVerification
    public let rxHandshake: RXLibraryHandshakeVerification
    public let inputSchemaVersion: String
    public let requiredFieldsReceived: [String]
    public let fieldsAccepted: [String]
    public let missingFields: [String]
    public let rejectedFields: [String]
    public let fieldsContributedToScoring: [String]
    public let criticalFeaturesDesignated: [String]
    public let qualityFailures: [String]
    public let extractedFeatureFamilies: [PresentedFeatureStatus]
    public let totalCompatibleProfilesCount: Int
    public let profilesSearchedCount: Int
    public let profilesSkippedCount: Int
    public let compatibleProfilesSearched: [LibraryProfileSearchEntry]
    public let profilesSkipped: [SkippedProfileEntry]
    public let topCandidateProfileID: String?
    public let topCandidateLabel: String?
    public let topCandidateScore: Double?
    public let runnerUpProfileID: String?
    public let runnerUpLabel: String?
    public let runnerUpScore: Double?
    public let scoreSeparation: Double?
    public let finalDisposition: ReadingDisposition
    public let reasonCodes: [String]
    public let appliedThresholdsSHA256: String?
    public let libraryHashSHA256: String?
    public let receiptOutcomeBanner: String
    public let decisionAuthority: DecisionReferenceAuthority?

    public init(
        receiptSchemaVersion: String,
        generatedAt: Date,
        captureID: UUID,
        runID: String,
        sampleID: String,
        txHandshake: TXHandshakeVerification,
        rxHandshake: RXLibraryHandshakeVerification,
        inputSchemaVersion: String,
        requiredFieldsReceived: [String],
        fieldsAccepted: [String],
        missingFields: [String],
        rejectedFields: [String],
        fieldsContributedToScoring: [String],
        criticalFeaturesDesignated: [String],
        qualityFailures: [String],
        extractedFeatureFamilies: [PresentedFeatureStatus],
        totalCompatibleProfilesCount: Int,
        profilesSearchedCount: Int,
        profilesSkippedCount: Int,
        compatibleProfilesSearched: [LibraryProfileSearchEntry],
        profilesSkipped: [SkippedProfileEntry],
        topCandidateProfileID: String?,
        topCandidateLabel: String?,
        topCandidateScore: Double?,
        runnerUpProfileID: String?,
        runnerUpLabel: String?,
        runnerUpScore: Double?,
        scoreSeparation: Double?,
        finalDisposition: ReadingDisposition,
        reasonCodes: [String],
        appliedThresholdsSHA256: String?,
        libraryHashSHA256: String?,
        receiptOutcomeBanner: String,
        decisionAuthority: DecisionReferenceAuthority? = nil
    ) {
        self.receiptSchemaVersion = receiptSchemaVersion
        self.generatedAt = generatedAt
        self.captureID = captureID
        self.runID = runID
        self.sampleID = sampleID
        self.txHandshake = txHandshake
        self.rxHandshake = rxHandshake
        self.inputSchemaVersion = inputSchemaVersion
        self.requiredFieldsReceived = requiredFieldsReceived
        self.fieldsAccepted = fieldsAccepted
        self.missingFields = missingFields
        self.rejectedFields = rejectedFields
        self.fieldsContributedToScoring = fieldsContributedToScoring
        self.criticalFeaturesDesignated = criticalFeaturesDesignated
        self.qualityFailures = qualityFailures
        self.extractedFeatureFamilies = extractedFeatureFamilies
        self.totalCompatibleProfilesCount = totalCompatibleProfilesCount
        self.profilesSearchedCount = profilesSearchedCount
        self.profilesSkippedCount = profilesSkippedCount
        self.compatibleProfilesSearched = compatibleProfilesSearched
        self.profilesSkipped = profilesSkipped
        self.topCandidateProfileID = topCandidateProfileID
        self.topCandidateLabel = topCandidateLabel
        self.topCandidateScore = topCandidateScore
        self.runnerUpProfileID = runnerUpProfileID
        self.runnerUpLabel = runnerUpLabel
        self.runnerUpScore = runnerUpScore
        self.scoreSeparation = scoreSeparation
        self.finalDisposition = finalDisposition
        self.reasonCodes = reasonCodes
        self.appliedThresholdsSHA256 = appliedThresholdsSHA256
        self.libraryHashSHA256 = libraryHashSHA256
        self.receiptOutcomeBanner = receiptOutcomeBanner
        self.decisionAuthority = decisionAuthority
    }

    private enum CodingKeys: String, CodingKey {
        case receiptSchemaVersion, generatedAt, captureID, runID, sampleID, txHandshake, rxHandshake
        case inputSchemaVersion, requiredFieldsReceived, fieldsAccepted, missingFields, rejectedFields
        case fieldsContributedToScoring, criticalFeaturesDesignated, qualityFailures, extractedFeatureFamilies
        case totalCompatibleProfilesCount, profilesSearchedCount, profilesSkippedCount
        case compatibleProfilesSearched, profilesSkipped, topCandidateProfileID, topCandidateLabel
        case topCandidateScore, runnerUpProfileID, runnerUpLabel, runnerUpScore, scoreSeparation
        case finalDisposition, reasonCodes, appliedThresholdsSHA256, libraryHashSHA256
        case receiptOutcomeBanner, decisionAuthority
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.receiptSchemaVersion = try c.decode(String.self, forKey: .receiptSchemaVersion)
        self.generatedAt = try c.decode(Date.self, forKey: .generatedAt)
        self.captureID = try c.decode(UUID.self, forKey: .captureID)
        self.runID = try c.decode(String.self, forKey: .runID)
        self.sampleID = try c.decode(String.self, forKey: .sampleID)
        self.txHandshake = try c.decode(TXHandshakeVerification.self, forKey: .txHandshake)
        self.rxHandshake = try c.decode(RXLibraryHandshakeVerification.self, forKey: .rxHandshake)
        self.inputSchemaVersion = try c.decode(String.self, forKey: .inputSchemaVersion)
        self.requiredFieldsReceived = try c.decode([String].self, forKey: .requiredFieldsReceived)
        self.fieldsAccepted = try c.decode([String].self, forKey: .fieldsAccepted)
        self.missingFields = try c.decode([String].self, forKey: .missingFields)
        self.rejectedFields = try c.decode([String].self, forKey: .rejectedFields)
        self.fieldsContributedToScoring = try c.decode([String].self, forKey: .fieldsContributedToScoring)
        self.criticalFeaturesDesignated = try c.decode([String].self, forKey: .criticalFeaturesDesignated)
        self.qualityFailures = try c.decode([String].self, forKey: .qualityFailures)
        self.extractedFeatureFamilies = try c.decode([PresentedFeatureStatus].self, forKey: .extractedFeatureFamilies)
        self.totalCompatibleProfilesCount = try c.decode(Int.self, forKey: .totalCompatibleProfilesCount)
        self.profilesSearchedCount = try c.decode(Int.self, forKey: .profilesSearchedCount)
        self.profilesSkippedCount = try c.decode(Int.self, forKey: .profilesSkippedCount)
        self.compatibleProfilesSearched = try c.decode([LibraryProfileSearchEntry].self, forKey: .compatibleProfilesSearched)
        self.profilesSkipped = try c.decode([SkippedProfileEntry].self, forKey: .profilesSkipped)
        self.topCandidateProfileID = try c.decodeIfPresent(String.self, forKey: .topCandidateProfileID)
        self.topCandidateLabel = try c.decodeIfPresent(String.self, forKey: .topCandidateLabel)
        self.topCandidateScore = try c.decodeIfPresent(Double.self, forKey: .topCandidateScore)
        self.runnerUpProfileID = try c.decodeIfPresent(String.self, forKey: .runnerUpProfileID)
        self.runnerUpLabel = try c.decodeIfPresent(String.self, forKey: .runnerUpLabel)
        self.runnerUpScore = try c.decodeIfPresent(Double.self, forKey: .runnerUpScore)
        self.scoreSeparation = try c.decodeIfPresent(Double.self, forKey: .scoreSeparation)
        self.finalDisposition = try c.decode(ReadingDisposition.self, forKey: .finalDisposition)
        self.reasonCodes = try c.decode([String].self, forKey: .reasonCodes)
        self.appliedThresholdsSHA256 = try c.decodeIfPresent(String.self, forKey: .appliedThresholdsSHA256)
        self.libraryHashSHA256 = try c.decodeIfPresent(String.self, forKey: .libraryHashSHA256)
        self.receiptOutcomeBanner = try c.decode(String.self, forKey: .receiptOutcomeBanner)
        self.decisionAuthority = try c.decodeIfPresent(DecisionReferenceAuthority.self, forKey: .decisionAuthority)
    }
}

public enum SignalHandshakeEvaluator {
    public static let expectedLibrarySchemaVersion = "LA-READING-1.0"
    public static let receiptSchemaVersion = "LA-LIBRARY-SEARCH-RECEIPT-1.0"

    /// Verifies Handshake 1: H(TX_generated) == H(TX_scheduled) plus count, rate, channel, and IDs.
    public static func verifyTXHandshake(
        captureID: UUID,
        runID: String,
        generated: SignalHandoffStageDescriptor,
        scheduled: SignalHandoffStageDescriptor
    ) -> TXHandshakeVerification {
        var failures: [String] = []
        if runID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            failures.append("TX_RUN_ID_MISSING")
        }
        if generated.waveformID.isEmpty || scheduled.waveformID.isEmpty || generated.waveformID != scheduled.waveformID {
            failures.append("TX_WAVEFORM_IDENTITY_MISMATCH")
        }
        if generated.waveformVersion != scheduled.waveformVersion || generated.waveformVersion.isEmpty {
            failures.append("TX_WAVEFORM_VERSION_MISMATCH")
        }
        if generated.sampleCount <= 0 || scheduled.sampleCount <= 0 {
            failures.append("TX_EMPTY_BUFFER")
        }
        if generated.sampleCount != scheduled.sampleCount {
            failures.append("TX_SAMPLE_COUNT_MISMATCH")
        }
        if !generated.sampleRateHz.isFinite || !scheduled.sampleRateHz.isFinite || generated.sampleRateHz <= 0 || abs(generated.sampleRateHz - scheduled.sampleRateHz) > 1e-6 {
            failures.append("TX_SAMPLE_RATE_MISMATCH")
        }
        if generated.channelCount <= 0 || generated.channelCount != scheduled.channelCount {
            failures.append("TX_CHANNEL_COUNT_MISMATCH")
        }
        if generated.sha256 != scheduled.sha256 {
            failures.append("TX_SHA256_MISMATCH")
        }

        let status: TXHandshakeStatus = failures.isEmpty ? .verifiedIdentical : .txHandshakeFailed
        return TXHandshakeVerification(
            captureID: captureID,
            runID: runID,
            txGenerated: generated,
            txScheduled: scheduled,
            status: status,
            failureReasons: failures
        )
    }

    /// Verifies Handshake 2: H(RX_captured) == H(RX_analyzed) == H(RX_library_input) and metadata consistency.
    public static func verifyRXLibraryHandshake(
        captureID: UUID,
        runID: String,
        expectedCaptureID: UUID? = nil,
        expectedRunID: String? = nil,
        rxCaptured: SignalHandoffStageDescriptor,
        rxAnalyzed: SignalHandoffStageDescriptor,
        rxLibraryInput: SignalHandoffStageDescriptor,
        reading: LiquidReading?,
        inputSchemaVersion: String = expectedLibrarySchemaVersion
    ) -> RXLibraryHandshakeVerification {
        var failures: [String] = []

        if let expectedCaptureID, expectedCaptureID != captureID {
            failures.append("CAPTURE_ID_MISMATCH")
        }
        if runID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            failures.append("RUN_ID_MISSING")
        } else if let expectedRunID, expectedRunID != runID {
            failures.append("RUN_ID_MISMATCH")
        }
        if rxCaptured.sampleCount <= 0 || rxAnalyzed.sampleCount <= 0 || rxLibraryInput.sampleCount <= 0 {
            failures.append("RX_EMPTY_BUFFER")
        }
        if rxCaptured.sampleCount != rxAnalyzed.sampleCount || rxAnalyzed.sampleCount != rxLibraryInput.sampleCount {
            failures.append("RX_SAMPLE_COUNT_MISMATCH")
        }
        if !rxCaptured.sampleRateHz.isFinite ||
            abs(rxCaptured.sampleRateHz - rxAnalyzed.sampleRateHz) > 1e-6 ||
            abs(rxAnalyzed.sampleRateHz - rxLibraryInput.sampleRateHz) > 1e-6 {
            failures.append("RX_SAMPLE_RATE_MISMATCH")
        }
        if rxCaptured.sha256 != rxAnalyzed.sha256 {
            failures.append("RX_CAPTURE_VS_ANALYZED_SHA256_MISMATCH")
        }
        if rxAnalyzed.sha256 != rxLibraryInput.sha256 {
            failures.append("RX_ANALYZED_VS_LIBRARY_SHA256_MISMATCH")
        }
        if inputSchemaVersion != expectedLibrarySchemaVersion {
            failures.append("LIBRARY_INPUT_SCHEMA_VERSION_MISMATCH")
        }
        if let reading {
            if let boundSHA = reading.rawWaveformSHA256 {
                if boundSHA != rxCaptured.sha256 {
                    failures.append("LIBRARY_READING_RAW_SHA_MISMATCH")
                }
            } else {
                failures.append("LIBRARY_READING_RAW_SHA_MISSING")
            }
        }

        let status: RXLibraryHandshakeStatus = failures.isEmpty ? .verifiedIdenticalToCapture : .libraryInputHandshakeFailed
        return RXLibraryHandshakeVerification(
            captureID: captureID,
            runID: runID,
            rxCapturedSHA256: rxCaptured.sha256,
            rxCapturedSampleCount: rxCaptured.sampleCount,
            rxCapturedSampleRateHz: rxCaptured.sampleRateHz,
            rxAnalyzedSHA256: rxAnalyzed.sha256,
            rxAnalyzedSampleCount: rxAnalyzed.sampleCount,
            rxAnalyzedSampleRateHz: rxAnalyzed.sampleRateHz,
            rxLibraryInputSHA256: rxLibraryInput.sha256,
            rxLibraryInputSampleCount: rxLibraryInput.sampleCount,
            rxLibraryInputSampleRateHz: rxLibraryInput.sampleRateHz,
            libraryReadingID: reading?.readingID,
            libraryReadingRawSHA256: reading?.rawWaveformSHA256,
            librarySchemaVersion: inputSchemaVersion,
            status: status,
            failureReasons: failures
        )
    }

    /// Evaluates TX + RX handshakes fail-closed FIRST; only if both verify identical does it call
    /// the frozen `LiquidLibraryComparator.evaluateSingleReading` and build `LibrarySearchReceipt`.
    public static func evaluateWithReceipt(
        captureID: UUID,
        runID: String,
        sampleID: String,
        txHandshake: TXHandshakeVerification,
        rxHandshake: RXLibraryHandshakeVerification,
        reading: LiquidReading,
        library: LiquidProfileLibrary,
        thresholds: AppliedThresholds = .provisionalDefault,
        mode: AnalyzerMode = .quickScan1
    ) -> (decision: SingleReadingDecision?, receipt: LibrarySearchReceipt) {
        let presentedFeatures = inspectReadingFeatures(reading)
        let receivedFields = presentedFeatures.filter(\.present).map(\.featureKey)
        let missingFields = presentedFeatures.filter { !$0.present }.map(\.featureKey)

        // Fail closed BEFORE classification if either digital integrity handshake fails
        if !txHandshake.isVerified || !rxHandshake.isVerified {
            var blockReasons: [String] = []
            if !txHandshake.isVerified {
                blockReasons.append("TX_HANDSHAKE_FAILED")
                blockReasons.append(contentsOf: txHandshake.failureReasons)
            }
            if !rxHandshake.isVerified {
                blockReasons.append("LIBRARY_INPUT_HANDSHAKE_FAILED")
                blockReasons.append(contentsOf: rxHandshake.failureReasons)
            }

            let rejectedReceipt = LibrarySearchReceipt(
                receiptSchemaVersion: receiptSchemaVersion,
                generatedAt: Date(),
                captureID: captureID,
                runID: runID,
                sampleID: sampleID,
                txHandshake: txHandshake,
                rxHandshake: rxHandshake,
                inputSchemaVersion: rxHandshake.librarySchemaVersion,
                requiredFieldsReceived: receivedFields,
                fieldsAccepted: [],
                missingFields: missingFields,
                rejectedFields: ["all_library_classification_blocked"],
                fieldsContributedToScoring: [],
                criticalFeaturesDesignated: [],
                qualityFailures: blockReasons,
                extractedFeatureFamilies: presentedFeatures,
                totalCompatibleProfilesCount: 0,
                profilesSearchedCount: 0,
                profilesSkippedCount: library.profiles.count,
                compatibleProfilesSearched: [],
                profilesSkipped: library.profiles.map {
                    SkippedProfileEntry(
                        profileID: $0.profileID,
                        liquidLabel: $0.liquidLabel,
                        geometryCondition: $0.geometryCondition,
                        couplingMode: $0.couplingMode,
                        skipReason: "NOT_SEARCHED_HANDSHAKE_FAILED"
                    )
                },
                topCandidateProfileID: nil,
                topCandidateLabel: nil,
                topCandidateScore: nil,
                runnerUpProfileID: nil,
                runnerUpLabel: nil,
                runnerUpScore: nil,
                scoreSeparation: nil,
                finalDisposition: .invalidMeasurement,
                reasonCodes: blockReasons,
                appliedThresholdsSHA256: thresholds.configurationHashSHA256,
                libraryHashSHA256: library.libraryHashSHA256,
                receiptOutcomeBanner: !txHandshake.isVerified
                    ? "REJECTED BEFORE CLASSIFICATION: TX_HANDSHAKE_FAILED"
                    : "REJECTED BEFORE CLASSIFICATION: LIBRARY_INPUT_HANDSHAKE_FAILED"
            )
            return (nil, rejectedReceipt)
        }

        // Invoke frozen comparator cleanly without changing comparator weights, thresholds, or library
        let decision = LiquidLibraryComparator.evaluateSingleReading(
            reading: reading,
            library: library,
            thresholds: thresholds,
            mode: mode
        )

        var searchedEntries: [LibraryProfileSearchEntry] = []
        var skippedEntries: [SkippedProfileEntry] = []

        for profile in library.profiles {
            let geomMatch = profile.geometryCondition == reading.geometryCondition
            let couplingMatch = profile.couplingMode == reading.couplingMode
            if !geomMatch || !couplingMatch {
                var reasons: [String] = []
                if !geomMatch { reasons.append("GEOMETRY_MISMATCH (\(profile.geometryCondition) != \(reading.geometryCondition))") }
                if !couplingMatch { reasons.append("COUPLING_MISMATCH (\(profile.couplingMode) != \(reading.couplingMode))") }
                skippedEntries.append(SkippedProfileEntry(
                    profileID: profile.profileID,
                    liquidLabel: profile.liquidLabel,
                    geometryCondition: profile.geometryCondition,
                    couplingMode: profile.couplingMode,
                    skipReason: reasons.joined(separator: "; ")
                ))
            }
        }

        for (idx, candidate) in decision.candidateScores.enumerated() {
            let matchedProfile = library.profiles.first(where: { $0.profileID == candidate.profileID })
            var featureRows: [ProfileFeatureExplanation] = candidate.featureScores.keys.sorted().map { fKey in
                let sim = candidate.featureScores[fKey]
                let minReq = matchedProfile?.featureDistributions[fKey]?.minimumSimilarity
                let failedCrit = candidate.criticalFailures.contains(where: { $0.localizedCaseInsensitiveContains(fKey) })
                let passed = !failedCrit && (minReq == nil || (sim ?? 0.0) >= minReq!)
                return ProfileFeatureExplanation(
                    featureKey: fKey,
                    similarityScore: sim,
                    thresholdRequired: minReq,
                    passed: passed,
                    statusLabel: passed ? "PASS" : "FAIL"
                )
            }
            if let specScore = candidate.attenuationSpectrumScore {
                let minSpec = matchedProfile?.attenuationSpectrum?.minimumSimilarity
                let specFailed = candidate.criticalFailures.contains(where: { $0.localizedCaseInsensitiveContains("ATTENUATION") })
                let passed = !specFailed && (minSpec == nil || specScore >= minSpec!)
                featureRows.append(ProfileFeatureExplanation(
                    featureKey: "attenuation_spectrum",
                    similarityScore: specScore,
                    thresholdRequired: minSpec,
                    passed: passed,
                    statusLabel: passed ? "PASS" : "FAIL"
                ))
            } else if candidate.missingFeatures.contains("attenuation_spectrum") || candidate.criticalFailures.contains(where: { $0.contains("ATTENUATION_SPECTRUM") }) {
                featureRows.append(ProfileFeatureExplanation(
                    featureKey: "attenuation_spectrum",
                    similarityScore: nil,
                    thresholdRequired: matchedProfile?.attenuationSpectrum?.minimumSimilarity,
                    passed: false,
                    statusLabel: "FAIL / MISSING"
                ))
            }

            searchedEntries.append(LibraryProfileSearchEntry(
                rank: idx + 1,
                profileID: candidate.profileID,
                liquidLabel: candidate.liquidLabel,
                totalScore: candidate.totalScore,
                attenuationSpectrumScore: candidate.attenuationSpectrumScore,
                temperatureInsigniaState: candidate.temperatureInsigniaState,
                featureExplanations: featureRows,
                criticalFailures: candidate.criticalFailures,
                missingFeatures: candidate.missingFeatures
            ))
        }

        let topCandidate = searchedEntries.first
        let runnerUp = searchedEntries.count > 1 ? searchedEntries[1] : nil
        let qualityFailures = (decision.cutoffEvaluation.qualityOutcome == .fail ? decision.reasonCodes : [])
        let rejectedFields = searchedEntries.flatMap(\.criticalFailures)

        let banner: String
        switch decision.disposition {
        case .identified:
            banner = "LIBRARY RECEIPT: ACCEPTED & IDENTIFIED (\(decision.identifiedLabel ?? "UNKNOWN"))"
        case .ambiguous:
            banner = "LIBRARY RECEIPT: ACCEPTED INPUT -> AMBIGUOUS"
        case .unknown:
            banner = "LIBRARY RECEIPT: ACCEPTED INPUT -> UNKNOWN (REJECTED CANDIDATES)"
        case .invalidMeasurement:
            banner = "LIBRARY RECEIPT: INVALID MEASUREMENT"
        }

        let fieldsAccepted = presentedFeatures
            .filter { $0.present && ($0.qualityGateStatus == "ACCEPTED" || $0.qualityGateStatus == "VALID") }
            .map(\.featureKey)
        let contributedKeys = Array(Set(searchedEntries.flatMap { $0.featureExplanations.map(\.featureKey) })).sorted()
        var criticalSet: Set<String> = []
        for profile in library.profiles where profile.geometryCondition == reading.geometryCondition && profile.couplingMode == reading.couplingMode {
            for (k, dist) in profile.featureDistributions where dist.critical { criticalSet.insert(k) }
            if let spec = profile.attenuationSpectrum, spec.critical { criticalSet.insert("attenuation_spectrum") }
        }

        let receipt = LibrarySearchReceipt(
            receiptSchemaVersion: receiptSchemaVersion,
            generatedAt: Date(),
            captureID: captureID,
            runID: runID,
            sampleID: sampleID,
            txHandshake: txHandshake,
            rxHandshake: rxHandshake,
            inputSchemaVersion: rxHandshake.librarySchemaVersion,
            requiredFieldsReceived: receivedFields,
            fieldsAccepted: fieldsAccepted,
            missingFields: missingFields,
            rejectedFields: Array(Set(rejectedFields)).sorted(),
            fieldsContributedToScoring: contributedKeys,
            criticalFeaturesDesignated: criticalSet.sorted(),
            qualityFailures: qualityFailures,
            extractedFeatureFamilies: presentedFeatures,
            totalCompatibleProfilesCount: searchedEntries.count,
            profilesSearchedCount: searchedEntries.count,
            profilesSkippedCount: skippedEntries.count,
            compatibleProfilesSearched: searchedEntries,
            profilesSkipped: skippedEntries,
            topCandidateProfileID: topCandidate?.profileID,
            topCandidateLabel: topCandidate?.liquidLabel,
            topCandidateScore: decision.topCandidateScore,
            runnerUpProfileID: runnerUp?.profileID,
            runnerUpLabel: runnerUp?.liquidLabel,
            runnerUpScore: decision.secondCandidateScore,
            scoreSeparation: decision.scoreSeparation,
            finalDisposition: decision.disposition,
            reasonCodes: decision.reasonCodes,
            appliedThresholdsSHA256: decision.appliedThresholds.configurationHashSHA256,
            libraryHashSHA256: decision.libraryHashSHA256,
            receiptOutcomeBanner: banner
        )
        return (decision, receipt)
    }

    public static func inspectReadingFeatures(_ reading: LiquidReading) -> [PresentedFeatureStatus] {
        let validSignalQC = reading.qualityStatus != .invalid && reading.snrDB.isFinite
        return [
            PresentedFeatureStatus(
                featureKey: "resonance_frequency_hz",
                displayName: "Resonance Frequency",
                present: reading.resonanceFrequencyHz != nil,
                numericSummary: reading.resonanceFrequencyHz.map { String(format: "%.1f Hz", $0) } ?? "MISSING",
                qualityGateStatus: reading.resonanceFrequencyHz == nil ? "MISSING" : (validSignalQC ? "ACCEPTED" : "REJECTED_QUALITY")
            ),
            PresentedFeatureStatus(
                featureKey: "peak_frequency_hz",
                displayName: "Peak Frequency",
                present: reading.peakFrequencyHz != nil,
                numericSummary: reading.peakFrequencyHz.map { String(format: "%.1f Hz", $0) } ?? "MISSING",
                qualityGateStatus: reading.peakFrequencyHz == nil ? "MISSING" : (validSignalQC ? "ACCEPTED" : "REJECTED_QUALITY")
            ),
            PresentedFeatureStatus(
                featureKey: "normalized_amplitude",
                displayName: "Normalized Amplitude",
                present: reading.normalizedAmplitude != nil,
                numericSummary: reading.normalizedAmplitude.map { String(format: "%.4f", $0) } ?? "MISSING",
                qualityGateStatus: reading.normalizedAmplitude == nil ? "MISSING" : (validSignalQC ? "ACCEPTED" : "REJECTED_QUALITY")
            ),
            PresentedFeatureStatus(
                featureKey: "insertion_loss_db",
                displayName: "Complete-Path Insertion Loss",
                present: reading.insertionLossDB != nil,
                numericSummary: reading.insertionLossDB.map { String(format: "%.2f dB", $0) } ?? "MISSING",
                qualityGateStatus: reading.insertionLossDB == nil ? "MISSING" : (validSignalQC ? "ACCEPTED" : "REJECTED_QUALITY")
            ),
            PresentedFeatureStatus(
                featureKey: "attenuation_spectrum",
                displayName: "Attenuation Spectrum",
                present: !reading.attenuationSpectrum.isEmpty,
                numericSummary: reading.attenuationSpectrum.isEmpty ? "MISSING (0 bins)" : "\(reading.attenuationSpectrum.count) bins",
                qualityGateStatus: reading.attenuationSpectrum.isEmpty ? "MISSING" : (validSignalQC ? "ACCEPTED" : "REJECTED_QUALITY")
            ),
            PresentedFeatureStatus(
                featureKey: "time_of_flight_seconds",
                displayName: "Time of Flight",
                present: reading.timeOfFlightSeconds != nil,
                numericSummary: reading.timeOfFlightSeconds.map { String(format: "%.2f us", $0 * 1_000_000.0) } ?? "MISSING / GATED",
                qualityGateStatus: reading.timeOfFlightSeconds == nil ? "MISSING" : (validSignalQC ? "ACCEPTED" : "REJECTED_QUALITY")
            ),
            PresentedFeatureStatus(
                featureKey: "waveform_shape_score",
                displayName: "Spectral / Waveform Shape",
                present: reading.waveformShapeScore != nil || !reading.spectralShape.isEmpty,
                numericSummary: reading.waveformShapeScore.map { String(format: "%.3f", $0) } ?? (!reading.spectralShape.isEmpty ? "\(reading.spectralShape.count) shape bins" : "MISSING"),
                qualityGateStatus: (reading.waveformShapeScore != nil || !reading.spectralShape.isEmpty) ? (validSignalQC ? "ACCEPTED" : "REJECTED_QUALITY") : "MISSING"
            ),
            PresentedFeatureStatus(
                featureKey: "temperature_state",
                displayName: "Temperature State",
                present: reading.temperatureC != nil,
                numericSummary: reading.temperatureC.map { String(format: "%.2f C (anchorStable=%@)", $0, reading.temperatureAnchorStable ? "true" : "false") } ?? "UNRESOLVED / MISSING",
                qualityGateStatus: reading.temperatureAnchorStable && !reading.thermalEvidenceConflicting && reading.temperatureC != nil ? "VALID" : "GATED_UNRESOLVED"
            ),
            PresentedFeatureStatus(
                featureKey: "thermal_response",
                displayName: "Thermal Response",
                present: reading.thermalResponse != nil,
                numericSummary: reading.thermalResponse?.thermalTimeConstantSeconds.map { String(format: "tau=%.2f s", $0) } ?? (reading.thermalResponse != nil ? "Recorded" : "MISSING"),
                qualityGateStatus: reading.thermalResponse != nil ? "ACCEPTED" : "MISSING"
            ),
        ]
    }

    public static func buildHandshakeFailureReceipt(
        captureID: UUID,
        runID: String,
        sampleID: String,
        txHandshake: TXHandshakeVerification,
        rxHandshake: RXLibraryHandshakeVerification,
        skippedLabels: [String] = []
    ) -> LibrarySearchReceipt {
        var blockReasons: [String] = []
        if !txHandshake.isVerified {
            blockReasons.append("TX_HANDSHAKE_FAILED")
            blockReasons.append(contentsOf: txHandshake.failureReasons)
        }
        if !rxHandshake.isVerified {
            blockReasons.append("LIBRARY_INPUT_HANDSHAKE_FAILED")
            blockReasons.append(contentsOf: rxHandshake.failureReasons)
        }
        return LibrarySearchReceipt(
            receiptSchemaVersion: receiptSchemaVersion,
            generatedAt: Date(),
            captureID: captureID,
            runID: runID,
            sampleID: sampleID,
            txHandshake: txHandshake,
            rxHandshake: rxHandshake,
            inputSchemaVersion: rxHandshake.librarySchemaVersion,
            requiredFieldsReceived: [],
            fieldsAccepted: [],
            missingFields: [],
            rejectedFields: ["classification_blocked_by_failed_digital_handshake"],
            fieldsContributedToScoring: [],
            criticalFeaturesDesignated: [],
            qualityFailures: blockReasons,
            extractedFeatureFamilies: [],
            totalCompatibleProfilesCount: 0,
            profilesSearchedCount: 0,
            profilesSkippedCount: skippedLabels.count,
            compatibleProfilesSearched: [],
            profilesSkipped: skippedLabels.enumerated().map { idx, label in
                SkippedProfileEntry(
                    profileID: "SKIP_\(idx)",
                    liquidLabel: label,
                    geometryCondition: "N/A",
                    couplingMode: "N/A",
                    skipReason: "NOT_SEARCHED_HANDSHAKE_FAILED"
                )
            },
            topCandidateProfileID: nil,
            topCandidateLabel: nil,
            topCandidateScore: nil,
            runnerUpProfileID: nil,
            runnerUpLabel: nil,
            runnerUpScore: nil,
            scoreSeparation: nil,
            finalDisposition: .invalidMeasurement,
            reasonCodes: blockReasons,
            appliedThresholdsSHA256: nil,
            libraryHashSHA256: nil,
            receiptOutcomeBanner: !txHandshake.isVerified
                ? "REJECTED BEFORE CLASSIFICATION: TX_HANDSHAKE_FAILED"
                : "REJECTED BEFORE CLASSIFICATION: LIBRARY_INPUT_HANDSHAKE_FAILED"
        )
    }

    /// Builds a complete `LibrarySearchReceipt` directly from an evaluated consumer scan item
    /// alongside its verified Stage 1 (`txHandshake`) and Stage 2 (`rxHandshake`) digests.
    public static func buildConsumerScanReceipt(
        scanItem: ConsumerScanItem,
        sampleID: String,
        txHandshake: TXHandshakeVerification,
        rxHandshake: RXLibraryHandshakeVerification,
        insertionLossMeanDB: Double? = nil,
        attenuationBinCount: Int = 0,
        decisionAuthority: DecisionReferenceAuthority? = nil
    ) -> LibrarySearchReceipt {
        let runID = scanItem.batchRunID ?? txHandshake.runID
        guard txHandshake.isVerified && rxHandshake.isVerified else {
            return buildHandshakeFailureReceipt(
                captureID: scanItem.id,
                runID: runID,
                sampleID: sampleID,
                txHandshake: txHandshake,
                rxHandshake: rxHandshake,
                skippedLabels: scanItem.allCandidateDistances?.map(\.displayName) ?? []
            )
        }

        let feats = scanItem.measuredFeatures
        let validQC = (feats?.clippedSamples ?? 0) == 0 && (feats?.activeSNRDB ?? 0.0) > 1.8
        let tempState = scanItem.temperatureInsignia?.state ?? .notCalibrated

        let featureRows: [PresentedFeatureStatus] = [
            PresentedFeatureStatus(
                featureKey: "resonance_frequency_hz",
                displayName: "Resonance Frequency",
                present: feats?.modalVector?.frequenciesHz.first.flatMap({ $0 }) != nil,
                numericSummary: feats?.modalVector?.frequenciesHz.first.flatMap({ $0 }).map { String(format: "%.1f Hz", $0) } ?? String(format: "%.1f Hz (centroid)", scanItem.measuredCentroidHz),
                qualityGateStatus: validQC ? "ACCEPTED" : "REJECTED_QUALITY"
            ),
            PresentedFeatureStatus(
                featureKey: "peak_frequency_hz",
                displayName: "Peak Frequency",
                present: scanItem.measuredPeakHz.isFinite && scanItem.measuredPeakHz > 0,
                numericSummary: String(format: "%.1f Hz", scanItem.measuredPeakHz),
                qualityGateStatus: validQC ? "ACCEPTED" : "REJECTED_QUALITY"
            ),
            PresentedFeatureStatus(
                featureKey: "normalized_amplitude",
                displayName: "Normalized Amplitude",
                present: feats != nil,
                numericSummary: feats.map { String(format: "%.1f dBFS echo", $0.echoRMSDBFS) } ?? "MISSING",
                qualityGateStatus: feats != nil && validQC ? "ACCEPTED" : "MISSING"
            ),
            PresentedFeatureStatus(
                featureKey: "insertion_loss_db",
                displayName: "Complete-Path Insertion Loss",
                present: insertionLossMeanDB != nil,
                numericSummary: insertionLossMeanDB.map { String(format: "%.2f dB", $0) } ?? "UNAVAILABLE",
                qualityGateStatus: insertionLossMeanDB != nil ? "ACCEPTED" : "MISSING"
            ),
            PresentedFeatureStatus(
                featureKey: "attenuation_spectrum",
                displayName: "Attenuation Spectrum",
                present: attenuationBinCount > 0 || (feats?.modalVector?.spectralAttenuationSlopeDBPerKHz != nil),
                numericSummary: attenuationBinCount > 0 ? "\(attenuationBinCount) aligned bins" : (feats?.modalVector?.spectralAttenuationSlopeDBPerKHz.map { String(format: "%.2f dB/kHz", $0) } ?? "MISSING"),
                qualityGateStatus: (attenuationBinCount > 0 || feats?.modalVector?.spectralAttenuationSlopeDBPerKHz != nil) ? "ACCEPTED" : "MISSING"
            ),
            PresentedFeatureStatus(
                featureKey: "time_of_flight_seconds",
                displayName: "Time of Flight",
                present: false,
                numericSummary: "GATED (P2-G0 NOT_RUN)",
                qualityGateStatus: "GATED_UNRESOLVED"
            ),
            PresentedFeatureStatus(
                featureKey: "spectral_envelope",
                displayName: "Spectral / Waveform Shape",
                present: (feats?.spectralEnvelopeDB?.isEmpty == false),
                numericSummary: (feats?.spectralEnvelopeDB?.count).map { "\($0) envelope bins" } ?? "MISSING",
                qualityGateStatus: (feats?.spectralEnvelopeDB?.isEmpty == false) ? "ACCEPTED" : "MISSING"
            ),
            PresentedFeatureStatus(
                featureKey: "temperature_state",
                displayName: "Temperature State",
                present: scanItem.temperatureInsignia != nil,
                numericSummary: tempState.badgeText,
                qualityGateStatus: tempState.failsClosed ? "GATED_UNRESOLVED" : "VALID"
            ),
        ]

        let disposition: ReadingDisposition
        switch scanItem.status {
        case .referenceMatch:
            disposition = .identified
        case .unclearScan:
            disposition = .invalidMeasurement
        case .unmatchedSignature:
            disposition = (scanItem.winningMargin ?? 1.0) < 0.11 ? .ambiguous : .unknown
        case .emptyContainer, .nonLiquidMaterial:
            disposition = .unknown
        }

        let sortedCandidates = (scanItem.allCandidateDistances ?? []).sorted { $0.distance < $1.distance }
        let searchEntries = sortedCandidates.enumerated().map { idx, cand in
            let normScore = max(0.0, min(1.0, 1.0 / (1.0 + cand.distance)))
            var crits: [String] = []
            if tempState.failsClosed { crits.append("TEMPERATURE_\(tempState.rawValue)") }
            if disposition != .identified && idx == 0 {
                crits.append(scanItem.rejectionReason ?? scanItem.status.rawValue)
            }
            return LibraryProfileSearchEntry(
                rank: idx + 1,
                profileID: cand.profileID,
                liquidLabel: cand.displayName,
                totalScore: normScore,
                attenuationSpectrumScore: feats?.modalVector?.spectralAttenuationSlopeDBPerKHz != nil ? normScore : nil,
                temperatureInsigniaState: tempState,
                featureExplanations: [
                    ProfileFeatureExplanation(
                        featureKey: "multimodal_distance_metric",
                        similarityScore: normScore,
                        thresholdRequired: nil,
                        passed: disposition == .identified && idx == 0,
                        statusLabel: (disposition == .identified && idx == 0) ? "PASS" : "REJECTED_OR_SUBOPTIMAL"
                    )
                ],
                criticalFailures: crits,
                missingFeatures: featureRows.filter { !$0.present }.map(\.featureKey)
            )
        }

        var reasons: [String] = []
        if let rej = scanItem.rejectionReason, !rej.isEmpty { reasons.append(rej) }
        if let gate = scanItem.gateDecision, !gate.isEmpty { reasons.append(gate) }
        if reasons.isEmpty { reasons.append(scanItem.status.rawValue) }

        let resolvedAuthority: DecisionReferenceAuthority? = decisionAuthority ?? {
            let modeTag = scanItem.fusionAttribution?.inferenceMode ?? ""
            guard let topID = searchEntries.first?.profileID else { return nil }
            if modeTag.contains("MODE_B") || (scanItem.gateDecision?.contains("SIMULATED") == true) {
                return DecisionReferenceAuthority(
                    entryID: topID,
                    authorizedEntryID: "",
                    admissionAuthorityID: nil,
                    validationStatusRaw: "SIMULATED_SYNTHETIC",
                    isAuthorityRevoked: false,
                    libraryID: "SIMULATED_MODE_B",
                    libraryVersion: "",
                    expectedLibraryVersion: "LSL-1.0",
                    measurementConditionsCompatible: false,
                    origin: .simulatedSynthetic
                )
            }
            if modeTag.contains("MULTI_MODAL_FUSION") || modeTag.contains("COMPARATIVE_BASELINE_FUSION") || scanItem.gateDecision == "PASS_REFERENCE_MATCH" || scanItem.gateDecision == "CALIBRATED_KNOWN_STANDARD" {
                return DecisionReferenceAuthority(
                    entryID: topID,
                    authorizedEntryID: "",
                    admissionAuthorityID: nil,
                    validationStatusRaw: "PROVISIONAL_BENCH",
                    isAuthorityRevoked: false,
                    libraryID: "LEGACY_HEURISTIC",
                    libraryVersion: "",
                    expectedLibraryVersion: "LSL-1.0",
                    measurementConditionsCompatible: false,
                    origin: .legacyHeuristic
                )
            }
            return nil
        }()

        return LibrarySearchReceipt(
            receiptSchemaVersion: receiptSchemaVersion,
            generatedAt: Date(),
            captureID: scanItem.id,
            runID: runID,
            sampleID: sampleID,
            txHandshake: txHandshake,
            rxHandshake: rxHandshake,
            inputSchemaVersion: rxHandshake.librarySchemaVersion,
            requiredFieldsReceived: featureRows.filter(\.present).map(\.featureKey),
            fieldsAccepted: featureRows.filter { $0.present && ($0.qualityGateStatus == "ACCEPTED" || $0.qualityGateStatus == "VALID") }.map(\.featureKey),
            missingFields: featureRows.filter { !$0.present }.map(\.featureKey),
            rejectedFields: Array(Set(searchEntries.flatMap(\.criticalFailures))).sorted(),
            fieldsContributedToScoring: ["multimodal_distance_metric"],
            criticalFeaturesDesignated: ["temperature_state"],
            qualityFailures: validQC ? [] : ["QUALITY_GATE_WARNING_OR_FAILURE"],
            extractedFeatureFamilies: featureRows,
            totalCompatibleProfilesCount: searchEntries.count,
            profilesSearchedCount: searchEntries.count,
            profilesSkippedCount: 0,
            compatibleProfilesSearched: searchEntries,
            profilesSkipped: [],
            topCandidateProfileID: searchEntries.first?.profileID,
            topCandidateLabel: scanItem.topCandidateName ?? searchEntries.first?.liquidLabel,
            topCandidateScore: searchEntries.first?.totalScore,
            runnerUpProfileID: searchEntries.count > 1 ? searchEntries[1].profileID : nil,
            runnerUpLabel: scanItem.runnerUpTitle ?? (searchEntries.count > 1 ? searchEntries[1].liquidLabel : nil),
            runnerUpScore: searchEntries.count > 1 ? searchEntries[1].totalScore : nil,
            scoreSeparation: scanItem.winningMargin,
            finalDisposition: disposition,
            reasonCodes: reasons,
            appliedThresholdsSHA256: AppliedThresholds.provisionalDefault.configurationHashSHA256,
            libraryHashSHA256: feats?.featureVectorChecksum,
            receiptOutcomeBanner: "LIBRARY RECEIPT: \(disposition.rawValue)",
            decisionAuthority: resolvedAuthority
        )
    }
}
