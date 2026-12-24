import Foundation

// MARK: - Slice 1 Bounded Reasoning, Evidence, Channel A/B Provenance & Explanation Layer
// Scope & Governance Contract:
// - Implements strictly NON-LEARNING software scaffolding for `LA-INTERPRETATION-AND-LEARNING-PROTOCOL-v0.2`
//   (Parent SHA-256: `e88e2259b278b98a53a17265e44d97e4e0781a5fd4efb6c264274eb381e693ef`)
//   and `LA-ACOUSTIC-CHANNEL-ADDENDUM-001` (`DESIGN ONLY`).
// - Zero Store B mutation/DAG persistence, zero Store C persistence, zero Gate 1-9 admission execution,
//   zero Core ML updates, zero threshold/weight edits, and zero ultrasonic hardware control.
// - Channel B (`CHANNEL_B_STRUCTURAL_CONTACT`) is provenance-represented ONLY and remains
//   experimentally unvalidated unless explicitly supplied in a synthetic test harness.

// MARK: - 5-State Pre-Classification Evidence Taxonomy (`ILP-04`, `ILP-05`)

public enum EvidenceState: String, Codable, Equatable, CaseIterable, Sendable {
    case valid = "VALID"
    case degraded = "DEGRADED"
    case missing = "MISSING"
    case contextUnresolved = "CONTEXT_UNRESOLVED"
    case contradictory = "CONTRADICTORY"
}

// MARK: - 9-State Bounded Interpretation Taxonomy (`ILP-06`, `ILP-07`)

public enum InterpretationState: String, Codable, Equatable, CaseIterable, Sendable {
    case identified = "IDENTIFIED"
    case resembles = "RESEMBLES"
    case ambiguous = "AMBIGUOUS"
    case unknown = "UNKNOWN"
    case repeatedUnknown = "REPEATED UNKNOWN"
    case contextChange = "CONTEXT CHANGE"
    case measurementDegraded = "MEASUREMENT DEGRADED"
    case insufficientEvidence = "INSUFFICIENT EVIDENCE"
    case conflictingEvidence = "CONFLICTING EVIDENCE"
}

// MARK: - Ordered Abstention Rules (`A1`–`A8`, `ILP-09`)

public enum AbstentionRuleID: String, Codable, Equatable, CaseIterable, Sendable {
    case ruleA1IntegrityFailure = "A1_INTEGRITY_FAILURE"
    case ruleA2EssentialAttributeMissing = "A2_ESSENTIAL_ATTRIBUTE_OR_COMPATIBILITY_MISSING"
    case ruleA3ContextUnresolved = "A3_CONTEXT_UNRESOLVED"
    case ruleA4ContextShiftDominance = "A4_VALIDATED_CONTEXT_SHIFT_DOMINANCE"
    case ruleA5CriticalContradiction = "A5_CRITICAL_MODALITY_OR_PHYSICS_CONTRADICTION"
    case ruleA6CompetitorOverlap = "A6_COMPETITOR_OVERLAP"
    case ruleA7OutsideKnownPopulation = "A7_OUTSIDE_KNOWN_POPULATION"
    case ruleA8UnvalidatedSourceBlock = "A8_UNVALIDATED_SOURCE_BLOCK"
}

// MARK: - Visible 5-Axis Confidence Vector (`ILP-08`, No Hidden Scalar Percentage)

public enum ConfidenceIntegrityAxis: String, Codable, Equatable, Sendable {
    case pass = "PASS"
    case degraded = "DEGRADED"
}

public enum ConfidenceCompletenessAxis: String, Codable, Equatable, Sendable {
    case complete = "COMPLETE"
    case partialNoncritical = "PARTIAL_NONCRITICAL"
    case insufficientRequired = "INSUFFICIENT_REQUIRED"
}

public enum ConfidenceClassFitAxis: String, Codable, Equatable, Sendable {
    case coreInDistribution = "CORE_IN_DISTRIBUTION"
    case boundary = "BOUNDARY"
    case outOfDistribution = "OUT_OF_DISTRIBUTION"
    case notEvaluated = "NOT_EVALUATED"
}

public enum ConfidenceSeparationAxis: String, Codable, Equatable, Sendable {
    case clear = "CLEAR"
    case narrow = "NARROW"
    case overlapping = "OVERLAPPING"
    case notEvaluated = "NOT_EVALUATED"
}

public enum ConfidenceContradictionAxis: String, Codable, Equatable, Sendable {
    case none = "NONE"
    case noncriticalDivergence = "NONCRITICAL_DIVERGENCE"
    case criticalConflict = "CRITICAL_CONFLICT"
}

public enum EvidenceSupportTier: String, Codable, Equatable, Sendable {
    case highEvidenceSupport = "HIGH EVIDENCE SUPPORT"
    case moderateEvidenceSupport = "MODERATE EVIDENCE SUPPORT"
    case lowEvidenceSupport = "LOW EVIDENCE SUPPORT"
    case insufficientEvidence = "INSUFFICIENT EVIDENCE"
}

/// Visible 5-dimensional evidence vector (`Integrity | Completeness | ClassFit | Separation | Contradiction`).
/// Intentionally carries NO sixth scalar confidence percentage or composite probability.
public struct ConfidenceVector: Codable, Equatable, Sendable {
    public let integrity: ConfidenceIntegrityAxis
    public let completeness: ConfidenceCompletenessAxis
    public let classFit: ConfidenceClassFitAxis
    public let separation: ConfidenceSeparationAxis
    public let contradiction: ConfidenceContradictionAxis

    private enum CodingKeys: String, CodingKey {
        case integrity
        case completeness
        case classFit = "class_fit"
        case separation
        case contradiction
    }

    public init(
        integrity: ConfidenceIntegrityAxis,
        completeness: ConfidenceCompletenessAxis,
        classFit: ConfidenceClassFitAxis,
        separation: ConfidenceSeparationAxis,
        contradiction: ConfidenceContradictionAxis
    ) {
        self.integrity = integrity
        self.completeness = completeness
        self.classFit = classFit
        self.separation = separation
        self.contradiction = contradiction
    }

    public var derivedSupportTier: EvidenceSupportTier {
        if integrity == .degraded || completeness == .insufficientRequired {
            return .insufficientEvidence
        }
        if contradiction == .criticalConflict ||
            separation == .overlapping ||
            classFit == .outOfDistribution {
            return .lowEvidenceSupport
        }
        if classFit == .notEvaluated {
            return .insufficientEvidence
        }
        if integrity == .pass &&
            completeness == .complete &&
            classFit == .coreInDistribution &&
            separation == .clear &&
            contradiction == .none {
            return .highEvidenceSupport
        }
        return .moderateEvidenceSupport
    }
}

// MARK: - Dual-Channel Provenance & Coupling Quality (`LA-ACOUSTIC-CHANNEL-ADDENDUM-001`)

public enum AcousticChannelKind: String, Codable, Equatable, CaseIterable, Sendable {
    case channelA_Airborne = "CHANNEL_A_AIRBORNE"
    case channelB_StructuralContact = "CHANNEL_B_STRUCTURAL_CONTACT"
}

public enum CouplingQualityState: String, Codable, Equatable, CaseIterable, Sendable {
    case qualified = "QUALIFIED"
    case degraded = "DEGRADED"
    case unresolved = "UNRESOLVED"
    case contradictory = "CONTRADICTORY"
    case notEvaluated = "NOT_EVALUATED"
}

public enum CrossChannelAgreementState: String, Codable, Equatable, CaseIterable, Sendable {
    case singleChannelAOnly = "SINGLE_CHANNEL_A_ONLY"
    case agreeing = "AGREEING"
    case disagreeing = "DISAGREEING"
    case unresolved = "UNRESOLVED"
    case missingChannelA = "MISSING_CHANNEL_A"
}

public struct ChannelEvidenceDescriptor: Codable, Equatable, Sendable {
    public let channel: AcousticChannelKind
    public let isPresent: Bool
    public let couplingQualityState: CouplingQualityState
    public let containerSpec: String
    public let couplingNote: String
    public let isExperimentallyValidated: Bool
    public let featureProvenanceTags: [String]
    /// Informational amplitude descriptor ONLY; higher amplitude never boosts confidence or identity.
    public let rawAmplitudeMagnitude: Double?

    private enum CodingKeys: String, CodingKey {
        case channel
        case isPresent = "is_present"
        case couplingQualityState = "coupling_quality_state"
        case containerSpec = "container_spec"
        case couplingNote = "coupling_note"
        case isExperimentallyValidated = "is_experimentally_validated"
        case featureProvenanceTags = "feature_provenance_tags"
        case rawAmplitudeMagnitude = "raw_amplitude_magnitude"
    }

    public init(
        channel: AcousticChannelKind,
        isPresent: Bool,
        couplingQualityState: CouplingQualityState,
        containerSpec: String = "UNSPECIFIED_CONTAINER",
        couplingNote: String = "",
        isExperimentallyValidated: Bool = false,
        featureProvenanceTags: [String] = [],
        rawAmplitudeMagnitude: Double? = nil
    ) {
        self.channel = channel
        self.isPresent = isPresent
        self.couplingQualityState = couplingQualityState
        self.containerSpec = containerSpec
        self.couplingNote = couplingNote
        self.isExperimentallyValidated = isExperimentallyValidated
        self.featureProvenanceTags = featureProvenanceTags
        self.rawAmplitudeMagnitude = rawAmplitudeMagnitude
    }

    public static func defaultAirbornePresent(containerSpec: String = "FIXED_JIG_V1") -> ChannelEvidenceDescriptor {
        ChannelEvidenceDescriptor(
            channel: .channelA_Airborne,
            isPresent: true,
            couplingQualityState: .qualified,
            containerSpec: containerSpec,
            couplingNote: "Airborne acoustic excitation/reception path.",
            isExperimentallyValidated: true,
            featureProvenanceTags: ["airborne_path"]
        )
    }
}

/// Classifies the physical vs synthetic provenance of a candidate reference entry.
public enum AuthorityLibraryOrigin: String, Codable, Equatable, Sendable {
    case validatedPhysicalLibrary = "VALIDATED_PHYSICAL_LIBRARY"
    case provisionalBench = "PROVISIONAL_BENCH"
    case simulatedSynthetic = "SIMULATED_SYNTHETIC"
    case unmeasuredCatalog = "UNMEASURED_CATALOG"
    case legacyHeuristic = "LEGACY_HEURISTIC"
}

/// Result of verifying a decision-specific admission authority (`B4-8`).
public struct AuthorityVerificationOutcome: Equatable, Sendable {
    public let isAuthorized: Bool
    public let failureReasons: [String]
}

/// Decision-specific admission authority linking an exact Library entry, its validation status,
/// revocation state, frozen Library version, and measurement-condition compatibility (`B4-8`).
public struct DecisionReferenceAuthority: Codable, Equatable, Sendable {
    public let entryID: String
    public let authorizedEntryID: String
    public let admissionAuthorityID: String?
    public let validationStatusRaw: String
    public let isAuthorityRevoked: Bool
    public let libraryID: String
    public let libraryVersion: String
    public let expectedLibraryVersion: String
    public let measurementConditionsCompatible: Bool
    public let origin: AuthorityLibraryOrigin

    private enum CodingKeys: String, CodingKey {
        case entryID = "entry_id"
        case authorizedEntryID = "authorized_entry_id"
        case admissionAuthorityID = "admission_authority_id"
        case validationStatusRaw = "validation_status_raw"
        case isAuthorityRevoked = "is_authority_revoked"
        case libraryID = "library_id"
        case libraryVersion = "library_version"
        case expectedLibraryVersion = "expected_library_version"
        case measurementConditionsCompatible = "measurement_conditions_compatible"
        case origin
    }

    public init(
        entryID: String,
        authorizedEntryID: String,
        admissionAuthorityID: String?,
        validationStatusRaw: String = "VALIDATED_DEPLOYABLE",
        isAuthorityRevoked: Bool = false,
        libraryID: String,
        libraryVersion: String,
        expectedLibraryVersion: String,
        measurementConditionsCompatible: Bool = true,
        origin: AuthorityLibraryOrigin = .validatedPhysicalLibrary
    ) {
        self.entryID = entryID
        self.authorizedEntryID = authorizedEntryID
        self.admissionAuthorityID = admissionAuthorityID
        self.validationStatusRaw = validationStatusRaw
        self.isAuthorityRevoked = isAuthorityRevoked
        self.libraryID = libraryID
        self.libraryVersion = libraryVersion
        self.expectedLibraryVersion = expectedLibraryVersion
        self.measurementConditionsCompatible = measurementConditionsCompatible
        self.origin = origin
    }

    /// Verifies all five B4-8 authority safeguards for the exact evaluated entry.
    public func verify(
        forEvaluatedEntryID evaluatedEntryID: String?,
        requiredLibraryVersion: String? = nil
    ) -> AuthorityVerificationOutcome {
        var reasons: [String] = []
        let cleanEntry = entryID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAuthEntry = authorizedEntryID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAuthID = admissionAuthorityID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanLibVer = libraryVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanExpVer = (requiredLibraryVersion ?? expectedLibraryVersion).trimmingCharacters(in: .whitespacesAndNewlines)

        if cleanAuthID.isEmpty {
            reasons.append("DECISION_AUTHORITY_ID_MISSING")
        }
        if cleanEntry.isEmpty || cleanEntry != cleanAuthEntry {
            reasons.append("DECISION_AUTHORITY_ENTRY_MISMATCH")
        }
        if let evaluated = evaluatedEntryID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !evaluated.isEmpty,
           evaluated != cleanEntry {
            reasons.append("DECISION_AUTHORITY_EVALUATED_TARGET_MISMATCH")
        }
        if validationStatusRaw != "VALIDATED_DEPLOYABLE" {
            reasons.append("DECISION_AUTHORITY_NOT_VALIDATED_DEPLOYABLE")
        }
        if isAuthorityRevoked {
            reasons.append("DECISION_AUTHORITY_REVOKED")
        }
        if cleanLibVer.isEmpty || cleanExpVer.isEmpty || cleanLibVer != cleanExpVer {
            reasons.append("DECISION_AUTHORITY_LIBRARY_VERSION_MISMATCH")
        }
        if !measurementConditionsCompatible {
            reasons.append("DECISION_AUTHORITY_CONDITIONS_INCOMPATIBLE")
        }
        if origin != .validatedPhysicalLibrary {
            reasons.append("DECISION_AUTHORITY_NON_PHYSICAL_ORIGIN_\(origin.rawValue)")
        }
        return AuthorityVerificationOutcome(isAuthorized: reasons.isEmpty, failureReasons: reasons)
    }
}

public struct DualChannelEvidenceContext: Codable, Equatable, Sendable {
    public let channelA: ChannelEvidenceDescriptor
    public let channelB: ChannelEvidenceDescriptor?
    public let crossChannelAgreement: CrossChannelAgreementState
    public let hasValidatedContextShiftEvidence: Bool
    public let contextShiftDescription: String?
    /// Read-only descriptive match ID (no Store C persistence in Slice 1).
    public let storeCClusterMatchID: String?
    public let storeCClusterObservationCount: Int?
    public let isCandidateStoreBEntryValidated: Bool
    public let requiresMultiScanConfirmationForIdentification: Bool
    public let decisionReferenceAuthority: DecisionReferenceAuthority?

    private enum CodingKeys: String, CodingKey {
        case channelA = "channel_a"
        case channelB = "channel_b"
        case crossChannelAgreement = "cross_channel_agreement"
        case hasValidatedContextShiftEvidence = "has_validated_context_shift_evidence"
        case contextShiftDescription = "context_shift_description"
        case storeCClusterMatchID = "store_c_cluster_match_id"
        case storeCClusterObservationCount = "store_c_cluster_observation_count"
        case isCandidateStoreBEntryValidated = "is_candidate_store_b_entry_validated"
        case requiresMultiScanConfirmationForIdentification = "requires_multi_scan_confirmation_for_identification"
        case decisionReferenceAuthority = "decision_reference_authority"
    }

    public init(
        channelA: ChannelEvidenceDescriptor = .defaultAirbornePresent(),
        channelB: ChannelEvidenceDescriptor? = nil,
        crossChannelAgreement: CrossChannelAgreementState = .singleChannelAOnly,
        hasValidatedContextShiftEvidence: Bool = false,
        contextShiftDescription: String? = nil,
        storeCClusterMatchID: String? = nil,
        storeCClusterObservationCount: Int? = nil,
        isCandidateStoreBEntryValidated: Bool = true,
        requiresMultiScanConfirmationForIdentification: Bool = false,
        decisionReferenceAuthority: DecisionReferenceAuthority? = nil
    ) {
        self.channelA = channelA
        self.channelB = channelB
        self.crossChannelAgreement = crossChannelAgreement
        self.hasValidatedContextShiftEvidence = hasValidatedContextShiftEvidence
        self.contextShiftDescription = contextShiftDescription
        self.storeCClusterMatchID = storeCClusterMatchID
        self.storeCClusterObservationCount = storeCClusterObservationCount
        self.isCandidateStoreBEntryValidated = isCandidateStoreBEntryValidated
        self.requiresMultiScanConfirmationForIdentification = requiresMultiScanConfirmationForIdentification
        self.decisionReferenceAuthority = decisionReferenceAuthority
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.channelA = try c.decode(ChannelEvidenceDescriptor.self, forKey: .channelA)
        self.channelB = try c.decodeIfPresent(ChannelEvidenceDescriptor.self, forKey: .channelB)
        self.crossChannelAgreement = try c.decode(CrossChannelAgreementState.self, forKey: .crossChannelAgreement)
        self.hasValidatedContextShiftEvidence = try c.decode(Bool.self, forKey: .hasValidatedContextShiftEvidence)
        self.contextShiftDescription = try c.decodeIfPresent(String.self, forKey: .contextShiftDescription)
        self.storeCClusterMatchID = try c.decodeIfPresent(String.self, forKey: .storeCClusterMatchID)
        self.storeCClusterObservationCount = try c.decodeIfPresent(Int.self, forKey: .storeCClusterObservationCount)
        self.isCandidateStoreBEntryValidated = try c.decode(Bool.self, forKey: .isCandidateStoreBEntryValidated)
        self.requiresMultiScanConfirmationForIdentification = try c.decode(Bool.self, forKey: .requiresMultiScanConfirmationForIdentification)
        self.decisionReferenceAuthority = try c.decodeIfPresent(DecisionReferenceAuthority.self, forKey: .decisionReferenceAuthority)
    }
}

// MARK: - 5-Question Explanation Receipt (`ILP-17`)

public struct BoundedExplanationReceipt: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let protocolParentVersion: String
    public let protocolParentSHA256: String
    public let channelAddendumID: String
    public let learningStatus: String
    public let q1WhatWasObserved: String
    public let q2WhatDidItResemble: String
    public let q3WhatContradictedMatch: String
    public let q4AlternativesConsidered: String
    public let q5WhyOutcome: String
    public let activeLibraryDigestSHA256: String
    public let permittedStatement: String

    private enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case protocolParentVersion = "protocol_parent_version"
        case protocolParentSHA256 = "protocol_parent_sha256"
        case channelAddendumID = "channel_addendum_id"
        case learningStatus = "learning_status"
        case q1WhatWasObserved = "q1_what_was_observed"
        case q2WhatDidItResemble = "q2_what_did_it_resemble"
        case q3WhatContradictedMatch = "q3_what_contradicted_match"
        case q4AlternativesConsidered = "q4_alternatives_considered"
        case q5WhyOutcome = "q5_why_outcome"
        case activeLibraryDigestSHA256 = "active_library_digest_sha256"
        case permittedStatement = "permitted_statement"
    }
}

// MARK: - Complete Non-Learning Slice 1 Reasoning Assessment

public struct BoundedReasoningAssessment: Codable, Equatable, Sendable {
    public let evidenceState: EvidenceState
    public let interpretationState: InterpretationState
    public let confidenceVector: ConfidenceVector
    public let supportTier: EvidenceSupportTier
    public let triggeredAbstentionRule: AbstentionRuleID?
    public let channelProvenance: DualChannelEvidenceContext
    public let compatibleProfilesEvaluatedCount: Int
    public let topCandidateProfileID: String?
    public let topCandidateLabel: String?
    public let reasonCodes: [String]
    public let explanationReceipt: BoundedExplanationReceipt

    private enum CodingKeys: String, CodingKey {
        case evidenceState = "evidence_state"
        case interpretationState = "interpretation_state"
        case confidenceVector = "confidence_vector"
        case supportTier = "support_tier"
        case triggeredAbstentionRule = "triggered_abstention_rule"
        case channelProvenance = "channel_provenance"
        case compatibleProfilesEvaluatedCount = "compatible_profiles_evaluated_count"
        case topCandidateProfileID = "top_candidate_profile_id"
        case topCandidateLabel = "top_candidate_label"
        case reasonCodes = "reason_codes"
        case explanationReceipt = "explanation_receipt"
    }
}

// MARK: - Deterministic Non-Learning Slice 1 Evaluator

public enum BoundedReasoningEvaluator {
    public static let slice1SchemaVersion = "LA-SLICE1-REASONING-1.0"
    public static let protocolParentVersion = "LA-INTERPRETATION-AND-LEARNING-PROTOCOL-v0.2"
    public static let protocolParentSHA256 = "e88e2259b278b98a53a17265e44d97e4e0781a5fd4efb6c264274eb381e693ef"
    public static let channelAddendumID = "LA-ACOUSTIC-CHANNEL-ADDENDUM-001"
    public static let disabledLearningBanner = "DISABLED_SLICE1_NON_LEARNING"

    /// Evaluates a single reading decision strictly READ-ONLY without modifying thresholds, weights, Store B, or Store C.
    public static func evaluate(
        decision: SingleReadingDecision,
        library: LiquidProfileLibrary,
        searchReceipt: LibrarySearchReceipt? = nil,
        dualChannel: DualChannelEvidenceContext = DualChannelEvidenceContext(),
        txHandshakeVerified: Bool = true,
        rxHandshakeVerified: Bool = true
    ) -> BoundedReasoningAssessment {
        var reasonCodes = decision.reasonCodes
        let topScoreEntry = decision.candidateScores.first
        let topCriticalFails = topScoreEntry?.criticalFailures ?? []
        let hasCriticalMissing = topCriticalFails.contains { $0.contains("MISSING") }
        let hasRequiredNonCriticalMissing = !(topScoreEntry?.missingFeatures.isEmpty ?? true)
        let incompatibleRig = decision.reasonCodes.contains("INCOMPATIBLE_GEOMETRY_OR_COUPLING")
        let emptyStoreB = library.profiles.isEmpty

        let channelBActive = dualChannel.channelB?.isPresent == true
        let channelBCoupling = dualChannel.channelB?.couplingQualityState ?? .notEvaluated
        let tempState = decision.temperatureInsignia.state

        let hasTemperatureRequiredProfile = library.profiles.contains {
            $0.requiresTemperatureValidation || $0.thermalModel != nil
        }
        let thermalNotCalibratedFailure =
            tempState == .notCalibrated &&
            decision.cutoffEvaluation.temperatureOutcome == .fail &&
            (hasTemperatureRequiredProfile || (!emptyStoreB && !incompatibleRig))

        let qcSignalFailure =
            decision.cutoffEvaluation.qualityOutcome == .fail &&
            !incompatibleRig

        // 1. Pre-scoring EvidenceState classification (Integrity -> Missing -> ContextUnresolved -> Contradictory -> Valid)
        let integrityFailed =
            !txHandshakeVerified ||
            !rxHandshakeVerified ||
            qcSignalFailure ||
            thermalNotCalibratedFailure ||
            dualChannel.channelA.couplingQualityState == .degraded ||
            (channelBActive && channelBCoupling == .degraded)

        let channelMissing = !dualChannel.channelA.isPresent || dualChannel.crossChannelAgreement == .missingChannelA
        let essentialMissing = emptyStoreB || incompatibleRig || hasCriticalMissing || channelMissing

        let contextUnresolved =
            tempState == .unresolved ||
            tempState == .outOfRange ||
            dualChannel.channelA.couplingQualityState == .unresolved ||
            (channelBActive && channelBCoupling == .unresolved) ||
            dualChannel.crossChannelAgreement == .unresolved

        let crossChannelDisagreement = dualChannel.crossChannelAgreement == .disagreeing
        let couplingContradictory =
            dualChannel.channelA.couplingQualityState == .contradictory ||
            (channelBActive && channelBCoupling == .contradictory)
        let nonMissingCriticalFails = topCriticalFails.filter { !$0.contains("MISSING") }
        let strongSubsetMatchExists: Bool = {
            guard let top = topScoreEntry else { return false }
            if top.totalScore + 1e-12 >= decision.appliedThresholds.minimumCandidateScore {
                return true
            }
            let matchingModalities = top.featureScores.values.filter { $0 >= 0.85 }.count
            return matchingModalities >= 2
        }()
        let criticalModalityContradiction =
            !nonMissingCriticalFails.isEmpty && strongSubsetMatchExists

        let contradictoryDetected = crossChannelDisagreement || couplingContradictory || criticalModalityContradiction

        let evidenceState: EvidenceState
        if integrityFailed {
            evidenceState = .degraded
            if !txHandshakeVerified { reasonCodes.append("SLICE1_TX_HANDSHAKE_FAILED") }
            if !rxHandshakeVerified { reasonCodes.append("SLICE1_RX_HANDSHAKE_FAILED") }
            if thermalNotCalibratedFailure { reasonCodes.append("SLICE1_THERMAL_NOT_CALIBRATED") }
            if dualChannel.channelA.couplingQualityState == .degraded || (channelBActive && channelBCoupling == .degraded) {
                reasonCodes.append("SLICE1_COUPLING_DEGRADED")
            }
        } else if essentialMissing {
            evidenceState = .missing
            if emptyStoreB { reasonCodes.append("SLICE1_EMPTY_STORE_B_NO_CLASSES") }
            if channelMissing { reasonCodes.append("SLICE1_CHANNEL_A_MISSING") }
        } else if contextUnresolved {
            evidenceState = .contextUnresolved
            reasonCodes.append("CONTEXT_UNRESOLVED_\(tempState.rawValue.replacingOccurrences(of: " ", with: "_"))")
            if dualChannel.channelA.couplingQualityState == .unresolved || (channelBActive && channelBCoupling == .unresolved) {
                reasonCodes.append("CONTEXT_UNRESOLVED_COUPLING")
            }
        } else if contradictoryDetected {
            evidenceState = .contradictory
            if crossChannelDisagreement { reasonCodes.append("CROSS_CHANNEL_DISAGREEMENT") }
            if couplingContradictionCodeNeeded(dualChannel.channelA, dualChannel.channelB) {
                reasonCodes.append("COUPLING_CONTRADICTION")
            }
        } else {
            evidenceState = .valid
        }

        // 2. Visible 5-Axis ConfidenceVector (Integrity | Completeness | ClassFit | Separation | Contradiction)
        let axisIntegrity: ConfidenceIntegrityAxis = (evidenceState == .degraded) ? .degraded : .pass

        let axisCompleteness: ConfidenceCompletenessAxis
        if evidenceState == .missing {
            axisCompleteness = .insufficientRequired
        } else if hasRequiredNonCriticalMissing {
            axisCompleteness = .partialNoncritical
        } else {
            axisCompleteness = .complete
        }

        let axisContradiction: ConfidenceContradictionAxis
        if evidenceState == .contradictory || contradictoryDetected {
            axisContradiction = .criticalConflict
        } else {
            axisContradiction = .none
        }

        let canInspectCandidateVector = !integrityFailed && !essentialMissing && !contextUnresolved
        let thresholds = decision.appliedThresholds

        let axisClassFit: ConfidenceClassFitAxis
        if !canInspectCandidateVector || decision.candidateScores.isEmpty {
            axisClassFit = .notEvaluated
        } else if let top = topScoreEntry {
            if top.totalScore + 1e-12 < thresholds.minimumCandidateScore {
                axisClassFit = .outOfDistribution
            } else if top.totalScore + 1e-12 >= thresholds.minimumIdentificationScore {
                axisClassFit = .coreInDistribution
            } else {
                axisClassFit = .boundary
            }
        } else {
            axisClassFit = .notEvaluated
        }

        let axisSeparation: ConfidenceSeparationAxis
        if !canInspectCandidateVector || decision.candidateScores.isEmpty {
            axisSeparation = .notEvaluated
        } else if let sep = decision.scoreSeparation {
            if sep + 1e-12 < thresholds.borderlineWinnerSeparation || decision.disposition == .ambiguous {
                axisSeparation = .overlapping
            } else if sep + 1e-12 < thresholds.minimumWinnerSeparation {
                axisSeparation = .narrow
            } else {
                axisSeparation = .clear
            }
        } else {
            // Only one compatible profile present: cannot confuse two stored classes, though multi-scan check may hold
            axisSeparation = .clear
        }

        let confidenceVector = ConfidenceVector(
            integrity: axisIntegrity,
            completeness: axisCompleteness,
            classFit: axisClassFit,
            separation: axisSeparation,
            contradiction: axisContradiction
        )

        var supportTier = confidenceVector.derivedSupportTier
        if evidenceState == .contextUnresolved {
            supportTier = .insufficientEvidence
        } else if supportTier == .highEvidenceSupport &&
                    dualChannel.requiresMultiScanConfirmationForIdentification &&
                    decision.confirmationTier != .multiScanConfirmed {
            supportTier = .moderateEvidenceSupport
        }

        // 3. Ordered Abstention Rules A1 -> A8 & 9-State Interpretation Mapping
        let interpretationState: InterpretationState
        let triggeredRule: AbstentionRuleID?
        let channelBOnlyUnvalidated =
            !dualChannel.channelA.isPresent &&
            (dualChannel.channelB?.isPresent == true) &&
            !(dualChannel.channelB?.isExperimentallyValidated ?? false)

        let authorityOutcome = dualChannel.decisionReferenceAuthority?.verify(
            forEvaluatedEntryID: decision.identifiedProfileID,
            requiredLibraryVersion: library.libraryVersion
        )
        let authorityBlocked = (authorityOutcome?.isAuthorized == false)

        if evidenceState == .degraded {
            interpretationState = .measurementDegraded
            triggeredRule = .ruleA1IntegrityFailure
        } else if evidenceState == .missing {
            interpretationState = .insufficientEvidence
            triggeredRule = .ruleA2EssentialAttributeMissing
        } else if evidenceState == .contextUnresolved {
            interpretationState = .insufficientEvidence
            triggeredRule = .ruleA3ContextUnresolved
        } else if dualChannel.hasValidatedContextShiftEvidence {
            interpretationState = .contextChange
            triggeredRule = .ruleA4ContextShiftDominance
            reasonCodes.append("SLICE1_VALIDATED_CONTEXT_SHIFT")
        } else if evidenceState == .contradictory || axisContradiction == .criticalConflict {
            interpretationState = .conflictingEvidence
            triggeredRule = .ruleA5CriticalContradiction
        } else if !dualChannel.isCandidateStoreBEntryValidated || channelBOnlyUnvalidated || authorityBlocked {
            interpretationState = .insufficientEvidence
            triggeredRule = .ruleA8UnvalidatedSourceBlock
            reasonCodes.append("SLICE1_UNVALIDATED_SOURCE_BLOCKED")
            if let authReasons = authorityOutcome?.failureReasons {
                reasonCodes.append(contentsOf: authReasons)
            }
        } else if decision.disposition == .ambiguous || axisSeparation == .overlapping {
            interpretationState = .ambiguous
            triggeredRule = .ruleA6CompetitorOverlap
        } else if decision.disposition == .unknown || axisClassFit == .outOfDistribution {
            triggeredRule = .ruleA7OutsideKnownPopulation
            if dualChannel.storeCClusterMatchID != nil {
                interpretationState = .repeatedUnknown
                reasonCodes.append("SLICE1_REPEATED_UNKNOWN_PATTERN_MATCH")
            } else {
                interpretationState = .unknown
            }
        } else if decision.disposition == .identified && supportTier == .highEvidenceSupport {
            interpretationState = .identified
            triggeredRule = nil
        } else {
            // Passed A1-A8 without degradation/conflict/ambiguity/rejection, but moderate support only
            interpretationState = .resembles
            triggeredRule = nil
            reasonCodes.append("SLICE1_MODERATE_SUPPORT_DOWNGRADED_TO_RESEMBLES")
        }

        // 4. Permitted Acoustic Reference-Class Statement & 5-Question Explanation Receipt
        let label = topScoreEntry?.liquidLabel ?? decision.identifiedLabel ?? "Reference Class"
        let permittedStatement: String
        switch interpretationState {
        case .identified:
            permittedStatement = "Measurement satisfies the validated acoustic reference criteria for class '\(label)' under locked conditions."
        case .resembles:
            permittedStatement = "Measured acoustic attributes resemble stored reference population '\(label)'; evidence does not justify full class identification."
        case .ambiguous:
            permittedStatement = "Measured acoustic evidence aligns plausibly with multiple stored reference classes; separation is insufficient."
        case .unknown:
            permittedStatement = "Valid acoustic measurement falls outside all currently validated stored reference populations."
        case .repeatedUnknown:
            let cluster = dualChannel.storeCClusterMatchID ?? "UNLABELED_CLUSTER"
            permittedStatement = "Valid measurement matches previously recorded unlabeled pattern '\(cluster)'; class identity remains unassigned."
        case .contextChange:
            let ctxNote = dualChannel.contextShiftDescription ?? "validated environmental/context conditions"
            permittedStatement = "Observed acoustic variation is consistent with \(ctxNote) rather than a class change."
        case .measurementDegraded:
            permittedStatement = "Abstaining: acquisition integrity or calibration state is degraded and cannot support reference comparison."
        case .insufficientEvidence:
            permittedStatement = "Abstaining: required acoustic attributes, source validation, or environmental context resolution are insufficient."
        case .conflictingEvidence:
            permittedStatement = "Abstaining: independent acoustic modalities or channels contradict one another; subset similarity is not a match."
        }

        let compatibleCount = searchReceipt?.totalCompatibleProfilesCount ?? decision.candidateScores.count
        let skippedCount = searchReceipt?.profilesSkippedCount ?? max(0, library.profiles.count - compatibleCount)
        let q1 = "TX=\(txHandshakeVerified ? "VERIFIED" : "FAILED"), RX=\(rxHandshakeVerified ? "VERIFIED" : "FAILED"), Thermal=\(tempState.rawValue), ChannelA=\(dualChannel.channelA.couplingQualityState.rawValue), ChannelB=\(channelBActive ? channelBCoupling.rawValue : "ABSENT"), Evidence=\(evidenceState.rawValue)."
        let q2 = topScoreEntry.map { "\($0.liquidLabel) (\($0.profileID)), classFit=\(axisClassFit.rawValue)" }
            ?? (dualChannel.storeCClusterMatchID.map { "Unlabeled pattern \($0)" } ?? "None")
        let q3: String = {
            var issues = topCriticalFails
            if crossChannelDisagreement { issues.append("CROSS_CHANNEL_DISAGREEMENT") }
            if contextUnresolved { issues.append("CONTEXT_UNRESOLVED") }
            return issues.isEmpty ? "None detected." : issues.joined(separator: ", ")
        }()
        let q4 = "Compatible profiles evaluated: \(compatibleCount); skipped: \(skippedCount); non-class hypotheses checked: Integrity=\(axisIntegrity.rawValue), ContextShift=\(dualChannel.hasValidatedContextShiftEvidence ? "YES" : "NO")."
        let q5 = "SupportTier=\(supportTier.rawValue), Vector=[I:\(confidenceVector.integrity.rawValue)|C:\(confidenceVector.completeness.rawValue)|F:\(confidenceVector.classFit.rawValue)|S:\(confidenceVector.separation.rawValue)|X:\(confidenceVector.contradiction.rawValue)], Rule=\(triggeredRule?.rawValue ?? "NONE_IDENTIFY_OR_RESEMBLES"), Learning=\(disabledLearningBanner)."

        let explanation = BoundedExplanationReceipt(
            schemaVersion: slice1SchemaVersion,
            protocolParentVersion: protocolParentVersion,
            protocolParentSHA256: protocolParentSHA256,
            channelAddendumID: channelAddendumID,
            learningStatus: disabledLearningBanner,
            q1WhatWasObserved: q1,
            q2WhatDidItResemble: q2,
            q3WhatContradictedMatch: q3,
            q4AlternativesConsidered: q4,
            q5WhyOutcome: q5,
            activeLibraryDigestSHA256: decision.libraryHashSHA256,
            permittedStatement: permittedStatement
        )

        return BoundedReasoningAssessment(
            evidenceState: evidenceState,
            interpretationState: interpretationState,
            confidenceVector: confidenceVector,
            supportTier: supportTier,
            triggeredAbstentionRule: triggeredRule,
            channelProvenance: dualChannel,
            compatibleProfilesEvaluatedCount: compatibleCount,
            topCandidateProfileID: topScoreEntry?.profileID,
            topCandidateLabel: topScoreEntry?.liquidLabel,
            reasonCodes: Array(NSOrderedSet(array: reasonCodes).compactMap { $0 as? String }),
            explanationReceipt: explanation
        )
    }

    private static func couplingContradictionCodeNeeded(
        _ a: ChannelEvidenceDescriptor,
        _ b: ChannelEvidenceDescriptor?
    ) -> Bool {
        a.couplingQualityState == .contradictory || (b?.isPresent == true && b?.couplingQualityState == .contradictory)
    }
}

// MARK: - Slice 2 Consumer Pipeline Wiring Bundle & Adapter

/// Non-learning Slice 2 bundle pairing legacy comparator/receipt outputs with the new bounded assessment
/// and immutable Store B / thresholds digest snapshots.
public struct ConsumerBoundedReasoningBundle: Codable, Equatable, Sendable {
    public let legacyDecision: SingleReadingDecision
    public let searchReceipt: LibrarySearchReceipt
    public let boundedAssessment: BoundedReasoningAssessment
    public let storeBHashBefore: String
    public let storeBHashAfter: String
    public let thresholdsHashBefore: String
    public let thresholdsHashAfter: String

    private enum CodingKeys: String, CodingKey {
        case legacyDecision = "legacy_decision"
        case searchReceipt = "search_receipt"
        case boundedAssessment = "bounded_assessment"
        case storeBHashBefore = "store_b_hash_before"
        case storeBHashAfter = "store_b_hash_after"
        case thresholdsHashBefore = "thresholds_hash_before"
        case thresholdsHashAfter = "thresholds_hash_after"
    }
}

extension BoundedReasoningEvaluator {

    /// Slice 2 wiring for direct `LiquidReading` + `LiquidProfileLibrary` evaluation.
    /// Defaults acquisition provenance strictly to Channel A airborne; never mutates Store B or thresholds.
    public static func evaluateConsumerPipeline(
        captureID: UUID = UUID(),
        runID: String = "CONSUMER_RUN",
        sampleID: String = "CONSUMER_SCAN",
        reading: LiquidReading,
        library: LiquidProfileLibrary,
        txHandshake: TXHandshakeVerification,
        rxHandshake: RXLibraryHandshakeVerification,
        dualChannel: DualChannelEvidenceContext? = nil,
        thresholds: AppliedThresholds = .provisionalDefault,
        mode: AnalyzerMode = .quickScan1
    ) -> ConsumerBoundedReasoningBundle {
        let storeBHashBefore = library.libraryHashSHA256
        let thresholdsHashBefore = thresholds.configurationHashSHA256
        let resolvedChannel = dualChannel ?? DualChannelEvidenceContext(
            channelA: .defaultAirbornePresent(containerSpec: reading.geometryCondition),
            channelB: nil,
            crossChannelAgreement: .singleChannelAOnly
        )

        let (rawDecision, receipt) = SignalHandshakeEvaluator.evaluateWithReceipt(
            captureID: captureID,
            runID: runID,
            sampleID: sampleID,
            txHandshake: txHandshake,
            rxHandshake: rxHandshake,
            reading: reading,
            library: library,
            thresholds: thresholds,
            mode: mode
        )

        let preservedDecision: SingleReadingDecision
        if let rawDecision {
            preservedDecision = rawDecision
        } else {
            let blockedReading = LiquidReading(
                readingID: reading.readingID,
                timestampISO: reading.timestampISO,
                datasetPartition: reading.datasetPartition,
                temperatureC: reading.temperatureC,
                secondaryTemperatureC: reading.secondaryTemperatureC,
                temperatureAnchorStable: reading.temperatureAnchorStable,
                thermalEvidenceConflicting: reading.thermalEvidenceConflicting,
                resonanceFrequencyHz: reading.resonanceFrequencyHz,
                peakFrequencyHz: reading.peakFrequencyHz,
                transmittedAmplitude: reading.transmittedAmplitude,
                receivedAmplitude: reading.receivedAmplitude,
                normalizedAmplitude: reading.normalizedAmplitude,
                referenceFrequencyHz: reading.referenceFrequencyHz,
                insertionLossDB: reading.insertionLossDB,
                attenuationSpectrum: reading.attenuationSpectrum,
                timeOfFlightSeconds: reading.timeOfFlightSeconds,
                waveformShapeScore: reading.waveformShapeScore,
                spectralShape: reading.spectralShape,
                thermalResponse: reading.thermalResponse,
                acousticPathLengthMeters: reading.acousticPathLengthMeters,
                geometryCondition: reading.geometryCondition,
                couplingMode: reading.couplingMode,
                geometryDeviationMM: reading.geometryDeviationMM,
                snrDB: reading.snrDB,
                clippingFraction: reading.clippingFraction,
                qualityStatus: .invalid,
                qualityFlags: reading.qualityFlags + receipt.qualityFailures,
                outlierFlag: reading.outlierFlag,
                outlierReason: reading.outlierReason,
                rawWaveformSHA256: reading.rawWaveformSHA256
            )
            preservedDecision = LiquidLibraryComparator.evaluateSingleReading(
                reading: blockedReading,
                library: library,
                thresholds: thresholds,
                mode: mode
            )
        }

        let bounded = evaluate(
            decision: preservedDecision,
            library: library,
            searchReceipt: receipt,
            dualChannel: resolvedChannel,
            txHandshakeVerified: txHandshake.isVerified,
            rxHandshakeVerified: rxHandshake.isVerified
        )

        return ConsumerBoundedReasoningBundle(
            legacyDecision: preservedDecision,
            searchReceipt: receipt,
            boundedAssessment: bounded,
            storeBHashBefore: storeBHashBefore,
            storeBHashAfter: library.libraryHashSHA256,
            thresholdsHashBefore: thresholdsHashBefore,
            thresholdsHashAfter: thresholds.configurationHashSHA256
        )
    }

    /// Slice 2 live-consumer bridge wrapping `ConsumerScanItem` + `LibrarySearchReceipt`.
    /// Defaults acquisition provenance strictly to Channel A airborne; leaves Channel B absent/unvalidated.
    /// Enforces B4-8 decision-specific validation authority: aggregate prototype counts or candidate list presence never satisfy A8.
    public static func evaluateConsumerScan(
        scanItem: ConsumerScanItem,
        searchReceipt: LibrarySearchReceipt,
        calibratedPrototypeCount: Int,
        dualChannel: DualChannelEvidenceContext? = nil,
        thresholds: AppliedThresholds = .provisionalDefault,
        expectedLibraryVersion: String? = nil
    ) -> ConsumerBoundedReasoningBundle {
        let geom = scanItem.geometryCondition ?? "STATIONARY_15IN_BASELINE"
        let resolvedAuthority = dualChannel?.decisionReferenceAuthority ?? searchReceipt.decisionAuthority
        let targetEntryID = searchReceipt.topCandidateProfileID ?? resolvedAuthority?.entryID
        let authorityVerified = resolvedAuthority?.verify(
            forEvaluatedEntryID: targetEntryID,
            requiredLibraryVersion: expectedLibraryVersion ?? resolvedAuthority?.expectedLibraryVersion
        ).isAuthorized ?? false
        let baseValidatedFlag = dualChannel?.isCandidateStoreBEntryValidated ?? true
        let resolvedChannel = DualChannelEvidenceContext(
            channelA: dualChannel?.channelA ?? .defaultAirbornePresent(containerSpec: geom),
            channelB: dualChannel?.channelB,
            crossChannelAgreement: dualChannel?.crossChannelAgreement ?? .singleChannelAOnly,
            hasValidatedContextShiftEvidence: dualChannel?.hasValidatedContextShiftEvidence ?? false,
            contextShiftDescription: dualChannel?.contextShiftDescription,
            storeCClusterMatchID: dualChannel?.storeCClusterMatchID,
            storeCClusterObservationCount: dualChannel?.storeCClusterObservationCount,
            isCandidateStoreBEntryValidated: baseValidatedFlag && authorityVerified,
            requiresMultiScanConfirmationForIdentification: dualChannel?.requiresMultiScanConfirmationForIdentification ?? false,
            decisionReferenceAuthority: resolvedAuthority
        )
        let tempInsignia = scanItem.temperatureInsignia ?? TemperatureInsigniaEvaluator.assessPassiveBounds(
            temperatureC: nil,
            secondaryTemperatureC: nil,
            anchorStable: true,
            hasConflictingEvidence: false,
            minTempC: nil,
            maxTempC: nil
        )
        let activeSNR = scanItem.measuredFeatures?.activeSNRDB ?? (scanItem.status == .unclearScan ? 0.0 : 20.0)
        let clippedFrac: Double = (scanItem.measuredFeatures?.clippedSamples ?? 0) > 0 ? 0.05 : 0.0
        let readingSnapshot = LiquidReading(
            readingID: scanItem.id.uuidString,
            temperatureC: tempInsignia.measuredTemperatureC,
            resonanceFrequencyHz: scanItem.measuredCentroidHz,
            peakFrequencyHz: scanItem.measuredPeakHz,
            normalizedAmplitude: scanItem.measuredFeatures.map { pow(10.0, $0.echoRMSDBFS / 20.0) },
            geometryCondition: geom,
            couplingMode: "AIRBORNE",
            snrDB: activeSNR,
            clippingFraction: clippedFrac,
            qualityStatus: (scanItem.status == .unclearScan || !searchReceipt.qualityFailures.isEmpty) ? .invalid : .valid,
            qualityFlags: searchReceipt.qualityFailures
        )

        let bridgeProfiles: [LiquidProfile] = searchReceipt.compatibleProfilesSearched.map { entry in
            LiquidProfile(
                profileID: entry.profileID,
                liquidLabel: entry.liquidLabel,
                geometryCondition: geom,
                couplingMode: "AIRBORNE",
                featureDistributions: [:]
            )
        }
        let bridgeLibrary = LiquidProfileLibrary(
            libraryID: "CONSUMER_STORE_B_BRIDGE",
            profiles: bridgeProfiles
        )
        let storeBHash = searchReceipt.libraryHashSHA256 ?? bridgeLibrary.libraryHashSHA256
        let thresholdsHash = thresholds.configurationHashSHA256

        let scores = searchReceipt.compatibleProfilesSearched.map { entry in
            CandidateScore(
                profileID: entry.profileID,
                liquidLabel: entry.liquidLabel,
                totalScore: entry.totalScore,
                featureScores: Dictionary(
                    uniqueKeysWithValues: entry.featureExplanations.compactMap { exp in
                        exp.similarityScore.map { (exp.featureKey, $0) }
                    }
                ),
                attenuationSpectrumScore: entry.attenuationSpectrumScore,
                temperatureInsigniaState: entry.temperatureInsigniaState,
                criticalFailures: entry.criticalFailures,
                missingFeatures: entry.missingFeatures
            )
        }

        let qcFail = !searchReceipt.txHandshake.isVerified ||
            !searchReceipt.rxHandshake.isVerified ||
            !searchReceipt.qualityFailures.isEmpty ||
            scanItem.status == .unclearScan
        let tempFail = tempInsignia.failsClosed && !scores.isEmpty
        let idOutcome: ThresholdOutcome = searchReceipt.finalDisposition == .identified ? .pass : .fail
        let sepOutcome: ThresholdOutcome = searchReceipt.scoreSeparation.map {
            $0 + 1e-12 >= thresholds.minimumWinnerSeparation ? .pass : .fail
        } ?? .notEvaluated
        let critOutcome: ThresholdOutcome = searchReceipt.rejectedFields.isEmpty ? .pass : .fail

        let legacyDecision = SingleReadingDecision(
            readingSnapshot: readingSnapshot,
            modeUsed: .quickScan1,
            confirmationTier: .singleScanScreened,
            disposition: searchReceipt.finalDisposition,
            identifiedProfileID: searchReceipt.finalDisposition == .identified ? searchReceipt.topCandidateProfileID : nil,
            identifiedLabel: searchReceipt.finalDisposition == .identified ? searchReceipt.topCandidateLabel : nil,
            topCandidateScore: searchReceipt.topCandidateScore,
            secondCandidateScore: searchReceipt.runnerUpScore,
            scoreSeparation: searchReceipt.scoreSeparation,
            candidateScores: scores,
            appliedThresholds: thresholds,
            cutoffEvaluation: CutoffEvaluation(
                qualityOutcome: qcFail ? .fail : .pass,
                temperatureOutcome: tempFail ? .fail : .pass,
                identificationScoreOutcome: idOutcome,
                winnerSeparationOutcome: sepOutcome,
                criticalFeaturesOutcome: critOutcome,
                reasonCodes: searchReceipt.reasonCodes
            ),
            temperatureInsignia: tempInsignia,
            reasonCodes: searchReceipt.reasonCodes,
            libraryHashSHA256: storeBHash
        )

        let bounded = evaluate(
            decision: legacyDecision,
            library: bridgeLibrary,
            searchReceipt: searchReceipt,
            dualChannel: resolvedChannel,
            txHandshakeVerified: searchReceipt.txHandshake.isVerified,
            rxHandshakeVerified: searchReceipt.rxHandshake.isVerified
        )

        return ConsumerBoundedReasoningBundle(
            legacyDecision: legacyDecision,
            searchReceipt: searchReceipt,
            boundedAssessment: bounded,
            storeBHashBefore: storeBHash,
            storeBHashAfter: storeBHash,
            thresholdsHashBefore: thresholdsHash,
            thresholdsHashAfter: thresholds.configurationHashSHA256
        )
    }
}
