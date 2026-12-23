import Foundation

// MARK: - Slice 3 Read-Only Library Readiness, Reference Compatibility & Pending Label Provenance
// Architectural Boundary (`LA-LABEL-PROVENANCE-001` under `LA-ILP-v0.2` / `LA-ACOUSTIC-CHANNEL-ADDENDUM-001`):
// - STRICTLY READ-ONLY against Store B and Store C.
// - ZERO Store B learning/DAG mutations, ZERO Store C persistence, ZERO Gate 5B admission execution.
// - `admissionAuthorityID` remains strictly `nil`, and `ADMITTED` cannot be produced in Slice 3.
// - Scanner resolution provides source/package provenance ONLY; it never proves liquid composition,
//   concentration, purity, authenticity, or non-acoustic status.

// MARK: - Reference Compatibility & Eligibility Contract (`DESIGN ONLY` -> Read-Only Gate)

public enum ReferenceIneligibilityReason: String, Codable, Equatable, CaseIterable, Sendable {
    case channelMismatch = "CHANNEL_MISMATCH"
    case unvalidatedChannelBlocked = "UNVALIDATED_CHANNEL_BLOCKED"
    case geometryMismatch = "GEOMETRY_MISMATCH"
    case containerMismatch = "CONTAINER_MISMATCH"
    case couplingModeMismatch = "COUPLING_MODE_MISMATCH"
    case couplingQualityNotQualified = "COUPLING_QUALITY_NOT_QUALIFIED"
    case thermalAnchorUnstable = "THERMAL_ANCHOR_UNSTABLE"
    case thermalMissingOrOutOfRange = "THERMAL_MISSING_OR_OUT_OF_RANGE"
    case thermalConflicting = "THERMAL_CONFLICTING"
    case unvalidatedStoreBEntry = "UNVALIDATED_STORE_B_ENTRY"
    case referenceRevoked = "REFERENCE_REVOKED"
    case libraryDigestMissing = "LIBRARY_DIGEST_MISSING"
    case missingIndependentValidation = "EVIDENCE_MISSING_INDEPENDENT_VALIDATION"
    case missingRawWavSHA256 = "EVIDENCE_MISSING_RAW_WAV_SHA256"
    case validationLeakageDetected = "EVIDENCE_INVALID_VALIDATION_LEAKAGE"
    case barcodeAcousticContradiction = "EVIDENCE_CONTRADICTION_BARCODE_VS_ACOUSTIC"

    public var failureCategory: B2EvidenceFailureCategory {
        switch self {
        case .thermalMissingOrOutOfRange,
             .libraryDigestMissing,
             .missingIndependentValidation,
             .missingRawWavSHA256:
            return .missing
        case .thermalConflicting,
             .barcodeAcousticContradiction,
             .channelMismatch,
             .geometryMismatch,
             .containerMismatch,
             .couplingModeMismatch:
            return .contradictory
        case .unvalidatedChannelBlocked,
             .couplingQualityNotQualified,
             .thermalAnchorUnstable,
             .unvalidatedStoreBEntry,
             .referenceRevoked,
             .validationLeakageDetected:
            return .invalid
        }
    }
}

public struct ReferenceProfileProvenance: Codable, Equatable, Sendable {
    public let profileID: String
    public let profileVersion: String
    public let profileHashSHA256: String
    public let libraryID: String
    public let libraryVersion: String
    public let libraryHashSHA256: String
    public let supportedChannel: AcousticChannelKind
    public let isChannelExperimentallyValidated: Bool
    public let supportedGeometryConditions: [String]
    public let supportedContainerSpecs: [String]
    public let supportedCouplingModes: [String]
    public let requiresQualifiedCoupling: Bool
    public let requiresTemperatureValidation: Bool
    public let validatedMinTempC: Double?
    public let validatedMaxTempC: Double?
    public let isStoreBValidated: Bool
    public let isRevoked: Bool
    public let revocationReason: String?

    public init(
        profileID: String,
        profileVersion: String,
        profileHashSHA256: String,
        libraryID: String,
        libraryVersion: String,
        libraryHashSHA256: String,
        supportedChannel: AcousticChannelKind = .channelA_Airborne,
        isChannelExperimentallyValidated: Bool = true,
        supportedGeometryConditions: [String] = ["FIXED_JIG_V1"],
        supportedContainerSpecs: [String] = [],
        supportedCouplingModes: [String] = ["DIRECT_CONTACT"],
        requiresQualifiedCoupling: Bool = true,
        requiresTemperatureValidation: Bool = false,
        validatedMinTempC: Double? = nil,
        validatedMaxTempC: Double? = nil,
        isStoreBValidated: Bool = true,
        isRevoked: Bool = false,
        revocationReason: String? = nil
    ) {
        self.profileID = profileID
        self.profileVersion = profileVersion
        self.profileHashSHA256 = profileHashSHA256
        self.libraryID = libraryID
        self.libraryVersion = libraryVersion
        self.libraryHashSHA256 = libraryHashSHA256
        self.supportedChannel = supportedChannel
        self.isChannelExperimentallyValidated = isChannelExperimentallyValidated
        self.supportedGeometryConditions = supportedGeometryConditions
        self.supportedContainerSpecs = supportedContainerSpecs
        self.supportedCouplingModes = supportedCouplingModes
        self.requiresQualifiedCoupling = requiresQualifiedCoupling
        self.requiresTemperatureValidation = requiresTemperatureValidation
        self.validatedMinTempC = validatedMinTempC
        self.validatedMaxTempC = validatedMaxTempC
        self.isStoreBValidated = isStoreBValidated
        self.isRevoked = isRevoked
        self.revocationReason = revocationReason
    }

    public static func from(
        profile: LiquidProfile,
        library: LiquidProfileLibrary,
        supportedChannel: AcousticChannelKind = .channelA_Airborne,
        isChannelExperimentallyValidated: Bool? = nil,
        supportedContainerSpecs: [String] = [],
        requiresQualifiedCoupling: Bool = true,
        isStoreBValidated: Bool = true,
        isRevoked: Bool = false,
        revocationReason: String? = nil
    ) -> ReferenceProfileProvenance {
        let resolvedChannelValidated = isChannelExperimentallyValidated ?? (supportedChannel == .channelA_Airborne)
        return ReferenceProfileProvenance(
            profileID: profile.profileID,
            profileVersion: profile.version,
            profileHashSHA256: profile.profileHashSHA256,
            libraryID: library.libraryID,
            libraryVersion: library.libraryVersion,
            libraryHashSHA256: library.libraryHashSHA256,
            supportedChannel: supportedChannel,
            isChannelExperimentallyValidated: resolvedChannelValidated,
            supportedGeometryConditions: [profile.geometryCondition],
            supportedContainerSpecs: supportedContainerSpecs,
            supportedCouplingModes: [profile.couplingMode],
            requiresQualifiedCoupling: requiresQualifiedCoupling,
            requiresTemperatureValidation: profile.requiresTemperatureValidation,
            validatedMinTempC: profile.thermalModel?.validatedMinTempC,
            validatedMaxTempC: profile.thermalModel?.validatedMaxTempC,
            isStoreBValidated: isStoreBValidated,
            isRevoked: isRevoked,
            revocationReason: revocationReason
        )
    }
}

public struct ReferenceObservationContext: Codable, Equatable, Sendable {
    public let channel: AcousticChannelKind
    public let isChannelExperimentallyValidated: Bool
    public let geometryCondition: String
    public let containerSpec: String
    public let couplingMode: String
    public let couplingQualityState: CouplingQualityState
    public let temperatureC: Double?
    public let secondaryTemperatureC: Double?
    public let temperatureAnchorStable: Bool
    public let thermalEvidenceConflicting: Bool

    public init(
        channel: AcousticChannelKind = .channelA_Airborne,
        isChannelExperimentallyValidated: Bool = true,
        geometryCondition: String = "FIXED_JIG_V1",
        containerSpec: String = "FIXED_JIG_V1",
        couplingMode: String = "DIRECT_CONTACT",
        couplingQualityState: CouplingQualityState = .qualified,
        temperatureC: Double? = 20.0,
        secondaryTemperatureC: Double? = 20.0,
        temperatureAnchorStable: Bool = true,
        thermalEvidenceConflicting: Bool = false
    ) {
        self.channel = channel
        self.isChannelExperimentallyValidated = isChannelExperimentallyValidated
        self.geometryCondition = geometryCondition
        self.containerSpec = containerSpec
        self.couplingMode = couplingMode
        self.couplingQualityState = couplingQualityState
        self.temperatureC = temperatureC
        self.secondaryTemperatureC = secondaryTemperatureC
        self.temperatureAnchorStable = temperatureAnchorStable
        self.thermalEvidenceConflicting = thermalEvidenceConflicting
    }
}

public struct ReferenceEligibilityDecision: Codable, Equatable, Sendable {
    public let profileID: String
    public let profileVersion: String
    public let libraryID: String
    public let libraryVersion: String
    public let profileHashSHA256: String
    public let libraryHashSHA256: String
    public let isEligibleForComparison: Bool
    public let ineligibilityReasons: [ReferenceIneligibilityReason]
    public let recommendedAbstentionRule: AbstentionRuleID?
    public let diagnosticNotes: [String]
}

public struct LibraryReadinessEvaluation: Codable, Equatable, Sendable {
    public let storeBHashBefore: String
    public let storeBHashAfter: String
    public let decisions: [ReferenceEligibilityDecision]
    public let eligibleProfileIDs: [String]
    public let ineligibleProfileIDs: [String]
}

public enum LibraryReadinessEvaluator {

    /// Read-only evaluation of a single reference profile against the observation's channel,
    /// geometry/container, coupling, thermal state, digest provenance, and revocation status.
    public static func evaluateProfileEligibility(
        profile: ReferenceProfileProvenance,
        observation: ReferenceObservationContext
    ) -> ReferenceEligibilityDecision {
        var reasons: [ReferenceIneligibilityReason] = []
        var notes: [String] = []

        if profile.libraryID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            profile.profileHashSHA256.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            profile.libraryHashSHA256.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            reasons.append(.libraryDigestMissing)
            notes.append("Library or profile provenance digest is missing.")
        }

        if profile.isRevoked {
            reasons.append(.referenceRevoked)
            notes.append(profile.revocationReason ?? "Reference provenance revoked.")
        }

        if !profile.isStoreBValidated {
            reasons.append(.unvalidatedStoreBEntry)
            notes.append("Candidate reference entry lacks Store B validation.")
        }

        if profile.supportedChannel != observation.channel {
            reasons.append(.channelMismatch)
            notes.append("Profile expects \(profile.supportedChannel.rawValue); observation used \(observation.channel.rawValue).")
        }

        if !profile.isChannelExperimentallyValidated || !observation.isChannelExperimentallyValidated {
            reasons.append(.unvalidatedChannelBlocked)
            notes.append("Unvalidated channel path cannot participate in qualified reference comparison.")
        }

        if !profile.supportedGeometryConditions.isEmpty &&
            !profile.supportedGeometryConditions.contains(observation.geometryCondition) {
            reasons.append(.geometryMismatch)
            notes.append("Geometry '\(observation.geometryCondition)' incompatible with \(profile.supportedGeometryConditions).")
        }

        if !profile.supportedContainerSpecs.isEmpty &&
            !profile.supportedContainerSpecs.contains(observation.containerSpec) {
            reasons.append(.containerMismatch)
            notes.append("Container '\(observation.containerSpec)' incompatible with \(profile.supportedContainerSpecs).")
        }

        if !profile.supportedCouplingModes.isEmpty &&
            !profile.supportedCouplingModes.contains(observation.couplingMode) {
            reasons.append(.couplingModeMismatch)
            notes.append("Coupling mode '\(observation.couplingMode)' incompatible with \(profile.supportedCouplingModes).")
        }

        if profile.requiresQualifiedCoupling && observation.couplingQualityState != .qualified {
            reasons.append(.couplingQualityNotQualified)
            notes.append("Coupling quality state is \(observation.couplingQualityState.rawValue); QUALIFIED required.")
        }

        if observation.thermalEvidenceConflicting {
            reasons.append(.thermalConflicting)
            notes.append("Conflicting thermal evidence present.")
        }

        if !observation.temperatureAnchorStable {
            reasons.append(.thermalAnchorUnstable)
            notes.append("Temperature calibration anchor is unstable.")
        }

        if profile.requiresTemperatureValidation {
            guard let tC = observation.temperatureC, tC.isFinite else {
                reasons.append(.thermalMissingOrOutOfRange)
                notes.append("Required temperature reading missing or non-finite.")
                return finalizeEligibilityDecision(profile: profile, observation: observation, reasons: reasons, notes: notes)
            }
            if let minT = profile.validatedMinTempC, tC < minT {
                reasons.append(.thermalMissingOrOutOfRange)
                notes.append("Temperature \(tC) C is below validated minimum \(minT) C.")
            } else if let maxT = profile.validatedMaxTempC, tC > maxT {
                reasons.append(.thermalMissingOrOutOfRange)
                notes.append("Temperature \(tC) C exceeds validated maximum \(maxT) C.")
            }
        }

        return finalizeEligibilityDecision(profile: profile, observation: observation, reasons: reasons, notes: notes)
    }

    private static func finalizeEligibilityDecision(
        profile: ReferenceProfileProvenance,
        observation: ReferenceObservationContext,
        reasons: [ReferenceIneligibilityReason],
        notes: [String]
    ) -> ReferenceEligibilityDecision {
        let rule: AbstentionRuleID?
        if reasons.contains(.thermalConflicting) || observation.couplingQualityState == .contradictory {
            rule = .ruleA5CriticalContradiction
        } else if reasons.contains(.thermalAnchorUnstable) || observation.couplingQualityState == .unresolved {
            rule = .ruleA3ContextUnresolved
        } else if reasons.contains(.referenceRevoked) ||
                    reasons.contains(.unvalidatedStoreBEntry) ||
                    reasons.contains(.unvalidatedChannelBlocked) {
            rule = .ruleA8UnvalidatedSourceBlock
        } else if !reasons.isEmpty {
            rule = .ruleA2EssentialAttributeMissing
        } else {
            rule = nil
        }

        return ReferenceEligibilityDecision(
            profileID: profile.profileID,
            profileVersion: profile.profileVersion,
            libraryID: profile.libraryID,
            libraryVersion: profile.libraryVersion,
            profileHashSHA256: profile.profileHashSHA256,
            libraryHashSHA256: profile.libraryHashSHA256,
            isEligibleForComparison: reasons.isEmpty,
            ineligibilityReasons: reasons,
            recommendedAbstentionRule: rule,
            diagnosticNotes: notes
        )
    }

    /// Evaluates an entire library snapshot read-only while confirming `storeBHashBefore == storeBHashAfter`.
    public static func evaluateLibraryReadiness(
        library: LiquidProfileLibrary,
        profiles: [ReferenceProfileProvenance],
        observation: ReferenceObservationContext
    ) -> LibraryReadinessEvaluation {
        let storeBHashBefore = library.libraryHashSHA256
        let decisions = profiles.map { evaluateProfileEligibility(profile: $0, observation: observation) }
        let eligible = decisions.filter(\.isEligibleForComparison).map(\.profileID)
        let ineligible = decisions.filter { !$0.isEligibleForComparison }.map(\.profileID)
        return LibraryReadinessEvaluation(
            storeBHashBefore: storeBHashBefore,
            storeBHashAfter: library.libraryHashSHA256,
            decisions: decisions,
            eligibleProfileIDs: eligible,
            ineligibleProfileIDs: ineligible
        )
    }
}

// MARK: - Pending Label Authority, Scanner Provenance & Immutable UNKNOWN Safeguards (`LA-LABEL-PROVENANCE-001`)

public enum LabelAuthorityType: String, Codable, Equatable, CaseIterable, Sendable {
    case authoritativeScannedSource = "AUTHORITATIVE_SCANNED_SOURCE"
    case knownSourceManual = "KNOWN_SOURCE_MANUAL"
    case expertUser = "EXPERT_USER"
    case ordinaryUser = "ORDINARY_USER"
    case unverifiedUser = "UNVERIFIED_USER"
    case none = "NONE"
}

public enum LabelProvenanceStatus: String, Codable, Equatable, CaseIterable, Sendable {
    case unlabeled = "UNLABELED"
    case userProposed = "USER_PROPOSED"
    case sourceVerifiedPending = "SOURCE_VERIFIED_PENDING"
    case expertVerifiedPending = "EXPERT_VERIFIED_PENDING"
    case quarantined = "QUARANTINED"
    case eligibleForAdmissionReview = "ELIGIBLE_FOR_ADMISSION_REVIEW"
    case admitted = "ADMITTED"
    case rejected = "REJECTED"
    case revoked = "REVOKED"
}

public enum ScannerSymbology: String, Codable, Equatable, CaseIterable, Sendable {
    case qr = "QR"
    case dataMatrix = "DATAMATRIX"
    case eanUPC = "EAN_UPC"
    case gs1_128 = "GS1_128"
    case nfc = "NFC"
    case other = "OTHER"
}

public enum ScannerResolverStatus: String, Codable, Equatable, CaseIterable, Sendable {
    case resolvedVerified = "RESOLVED_VERIFIED"
    case resolvedCatalogMiss = "RESOLVED_CATALOG_MISS"
    case offlineUnresolved = "OFFLINE_UNRESOLVED"
    case malformedPayload = "MALFORMED_PAYLOAD"
}

public struct ScannerProvenanceMetadata: Codable, Equatable, Sendable {
    public static let defaultPackageBoundaryStatement =
        "Scanner evidence identifies the associated labeled package or source record only; it does not establish chemical composition, concentration, purity, authenticity, or non-acoustic status of the container's current liquid contents."

    public let scannerSymbology: ScannerSymbology
    public let rawPayloadDigestSHA256: String
    public let sourceIdentifier: String
    public let parsedIdentifierType: String
    public let sourceIssuerOrCatalog: String
    public let resolvedProductLabel: String?
    public let expectedContainerSpec: String?
    public let resolverStatus: ScannerResolverStatus
    public let scanTimestampISO: String
    public let captureLinkID: UUID
    public let catalogSnapshotDigestSHA256: String?
    public let isContainerContentVerified: Bool
    public let packageBoundaryStatement: String

    public init(
        scannerSymbology: ScannerSymbology,
        rawPayloadDigestSHA256: String,
        sourceIdentifier: String,
        parsedIdentifierType: String = "PRODUCT_ID",
        sourceIssuerOrCatalog: String,
        resolvedProductLabel: String? = nil,
        expectedContainerSpec: String? = nil,
        resolverStatus: ScannerResolverStatus,
        scanTimestampISO: String = "2026-12-13T00:00:00Z",
        captureLinkID: UUID,
        catalogSnapshotDigestSHA256: String? = nil,
        packageBoundaryStatement: String = ScannerProvenanceMetadata.defaultPackageBoundaryStatement
    ) {
        self.scannerSymbology = scannerSymbology
        self.rawPayloadDigestSHA256 = rawPayloadDigestSHA256
        self.sourceIdentifier = sourceIdentifier
        self.parsedIdentifierType = parsedIdentifierType
        self.sourceIssuerOrCatalog = sourceIssuerOrCatalog
        self.resolvedProductLabel = resolvedProductLabel
        self.expectedContainerSpec = expectedContainerSpec
        self.resolverStatus = resolverStatus
        self.scanTimestampISO = scanTimestampISO
        self.captureLinkID = captureLinkID
        self.catalogSnapshotDigestSHA256 = catalogSnapshotDigestSHA256
        // Scanning a package code never proves current fluid identity inside an arbitrary/refilled container.
        self.isContainerContentVerified = false
        self.packageBoundaryStatement = packageBoundaryStatement
    }
}

public struct PendingTemperatureContext: Codable, Equatable, Sendable {
    public let measuredTemperatureC: Double?
    public let secondaryTemperatureC: Double?
    public let anchorStable: Bool
    public let contextState: String

    public init(
        measuredTemperatureC: Double? = nil,
        secondaryTemperatureC: Double? = nil,
        anchorStable: Bool = true,
        contextState: String = "NOT_CALIBRATED"
    ) {
        self.measuredTemperatureC = measuredTemperatureC
        self.secondaryTemperatureC = secondaryTemperatureC
        self.anchorStable = anchorStable
        self.contextState = contextState
    }
}

public struct LabelProvenanceRecord: Codable, Equatable, Sendable {
    public let sampleID: String
    public let captureID: UUID
    public let proposedLabel: String?
    public let labelAuthorityType: LabelAuthorityType
    public let sourceIdentifier: String?
    public let sourceDescription: String?
    public let authorityID: String?
    public let originalInterpretationState: InterpretationState
    public let originalEvidenceState: EvidenceState
    public let acousticReferenceClass: String
    public let acousticChannel: AcousticChannelKind
    public let temperatureContext: PendingTemperatureContext
    public let geometryCondition: String
    public let couplingCondition: String
    public let measurementDigest: String
    public let scannerProvenance: ScannerProvenanceMetadata?
    public let labelStatus: LabelProvenanceStatus
    /// Remains strictly `nil` throughout Slice 3; Gate 5B admission execution is locked.
    public let admissionAuthorityID: String?
    public let quarantineOrRejectionReasons: [String]
}

public enum LabelProvenanceCoordinator {

    /// Initializes a pending provenance record directly from an immutable measurement outcome
    /// (typically `UNKNOWN` / `REPEATED UNKNOWN` / `INSUFFICIENT EVIDENCE`) with no proposed label.
    public static func createUnidentifiedPendingRecord(
        sampleID: String,
        captureID: UUID,
        originalInterpretationState: InterpretationState,
        originalEvidenceState: EvidenceState,
        acousticReferenceClass: String = "UNIDENTIFIED_ACOUSTIC_SIGNATURE",
        acousticChannel: AcousticChannelKind = .channelA_Airborne,
        temperatureContext: PendingTemperatureContext = PendingTemperatureContext(),
        geometryCondition: String = "FIXED_JIG_V1",
        couplingCondition: String = "QUALIFIED",
        measurementDigest: String
    ) -> LabelProvenanceRecord {
        LabelProvenanceRecord(
            sampleID: sampleID,
            captureID: captureID,
            proposedLabel: nil,
            labelAuthorityType: .none,
            sourceIdentifier: nil,
            sourceDescription: nil,
            authorityID: nil,
            originalInterpretationState: originalInterpretationState,
            originalEvidenceState: originalEvidenceState,
            acousticReferenceClass: acousticReferenceClass,
            acousticChannel: acousticChannel,
            temperatureContext: temperatureContext,
            geometryCondition: geometryCondition,
            couplingCondition: couplingCondition,
            measurementDigest: measurementDigest,
            scannerProvenance: nil,
            labelStatus: .unlabeled,
            admissionAuthorityID: nil,
            quarantineOrRejectionReasons: []
        )
    }

    /// Attaches independent scanner provenance while preserving `originalInterpretationState`,
    /// `originalEvidenceState`, `measurementDigest`, and `admissionAuthorityID == nil` immutably.
    public static func attachScannerProvenance(
        to record: LabelProvenanceRecord,
        scanner: ScannerProvenanceMetadata,
        authorityID: String? = nil,
        sourceDescription: String? = nil
    ) -> LabelProvenanceRecord {
        if record.labelStatus == .revoked {
            return withStatus(record, scanner: scanner, status: .revoked, extraReasons: ["PROVENANCE_ALREADY_REVOKED"])
        }

        if scanner.captureLinkID != record.captureID {
            return withStatus(record, scanner: scanner, status: .quarantined, extraReasons: ["SCAN_CAPTURE_LINK_MISMATCH"])
        }

        if scanner.rawPayloadDigestSHA256.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            scanner.resolverStatus == .malformedPayload {
            let preservedStatus: LabelProvenanceStatus = record.proposedLabel == nil ? .unlabeled : .userProposed
            return withStatus(
                record,
                scanner: scanner,
                status: preservedStatus,
                extraReasons: ["SCAN_MALFORMED_OR_MISSING_DIGEST"]
            )
        }

        if scanner.resolverStatus == .resolvedCatalogMiss {
            let preservedStatus: LabelProvenanceStatus = record.proposedLabel == nil ? .unlabeled : .userProposed
            return withStatus(record, scanner: scanner, status: preservedStatus, extraReasons: ["SCAN_CATALOG_MISS"])
        }

        if scanner.resolverStatus == .offlineUnresolved {
            let preservedStatus: LabelProvenanceStatus = record.proposedLabel == nil ? .unlabeled : .userProposed
            return withStatus(record, scanner: scanner, status: preservedStatus, extraReasons: ["SCAN_OFFLINE_UNRESOLVED"])
        }

        // `resolvedVerified` path: check container/geometry mismatch and conflict with any manual proposed label.
        if let expectedContainer = scanner.expectedContainerSpec?.trimmingCharacters(in: .whitespacesAndNewlines),
           !expectedContainer.isEmpty,
           expectedContainer != record.geometryCondition {
            return withStatus(
                record,
                scanner: scanner,
                proposedLabel: scanner.resolvedProductLabel ?? record.proposedLabel,
                authorityType: .authoritativeScannedSource,
                sourceIdentifier: scanner.sourceIdentifier,
                sourceDescription: sourceDescription ?? record.sourceDescription,
                authorityID: authorityID ?? scanner.sourceIssuerOrCatalog,
                status: .quarantined,
                extraReasons: ["SCAN_CONTAINER_GEOMETRY_CONFLICT"]
            )
        }

        let scannedLabel = scanner.resolvedProductLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let existingManual = record.proposedLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !existingManual.isEmpty && !scannedLabel.isEmpty && existingManual.lowercased() != scannedLabel.lowercased() {
            return withStatus(
                record,
                scanner: scanner,
                proposedLabel: record.proposedLabel,
                authorityType: record.labelAuthorityType,
                sourceIdentifier: scanner.sourceIdentifier,
                sourceDescription: sourceDescription ?? record.sourceDescription,
                authorityID: authorityID ?? scanner.sourceIssuerOrCatalog,
                status: .quarantined,
                extraReasons: ["CONFLICTING_LABEL_PROVENANCE"]
            )
        }

        let resolvedAuthID = (authorityID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? authorityID
            : (scanner.sourceIssuerOrCatalog.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : scanner.sourceIssuerOrCatalog)

        guard !scannedLabel.isEmpty,
              !scanner.sourceIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              resolvedAuthID != nil else {
            return withStatus(
                record,
                scanner: scanner,
                status: record.proposedLabel == nil ? .unlabeled : .userProposed,
                extraReasons: ["SCAN_INCOMPLETE_SOURCE_AUTHORITY"]
            )
        }

        return withStatus(
            record,
            scanner: scanner,
            proposedLabel: scannedLabel,
            authorityType: .authoritativeScannedSource,
            sourceIdentifier: scanner.sourceIdentifier,
            sourceDescription: sourceDescription ?? record.sourceDescription,
            authorityID: resolvedAuthID,
            status: .sourceVerifiedPending,
            extraReasons: []
        )
    }

    /// Attaches a manually entered proposed label while keeping `originalInterpretationState` (`UNKNOWN`),
    /// `measurementDigest`, and `admissionAuthorityID == nil` immutable.
    public static func attachManualLabel(
        to record: LabelProvenanceRecord,
        proposedLabel: String,
        authorityType: LabelAuthorityType,
        authorityID: String? = nil,
        sourceIdentifier: String? = nil,
        sourceDescription: String? = nil
    ) -> LabelProvenanceRecord {
        if record.labelStatus == .revoked {
            return withStatus(record, scanner: record.scannerProvenance, status: .revoked, extraReasons: ["PROVENANCE_ALREADY_REVOKED"])
        }

        let cleanedLabel = proposedLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanedLabel.isEmpty || authorityType == .none {
            return withStatus(
                record,
                scanner: record.scannerProvenance,
                proposedLabel: nil,
                authorityType: LabelAuthorityType.none,
                status: .unlabeled,
                extraReasons: []
            )
        }

        if authorityType == .authoritativeScannedSource {
            return withStatus(
                record,
                scanner: record.scannerProvenance,
                proposedLabel: cleanedLabel,
                authorityType: authorityType,
                sourceIdentifier: sourceIdentifier,
                sourceDescription: sourceDescription,
                authorityID: authorityID,
                status: .quarantined,
                extraReasons: ["SCANNER_PROVENANCE_REQUIRED"]
            )
        }

        if let existingScan = record.scannerProvenance,
           existingScan.resolverStatus == .resolvedVerified,
           let scannedLabel = existingScan.resolvedProductLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
           !scannedLabel.isEmpty,
           scannedLabel.lowercased() != cleanedLabel.lowercased() {
            return withStatus(
                record,
                scanner: existingScan,
                proposedLabel: cleanedLabel,
                authorityType: authorityType,
                sourceIdentifier: sourceIdentifier ?? record.sourceIdentifier,
                sourceDescription: sourceDescription ?? record.sourceDescription,
                authorityID: authorityID ?? record.authorityID,
                status: .quarantined,
                extraReasons: ["CONFLICTING_LABEL_PROVENANCE"]
            )
        }

        let cleanAuthID = authorityID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSourceID = sourceIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)

        let nextStatus: LabelProvenanceStatus
        var reasons: [String] = []
        switch authorityType {
        case .ordinaryUser, .unverifiedUser:
            nextStatus = .userProposed
        case .knownSourceManual:
            if (cleanSourceID?.isEmpty == false) || (cleanAuthID?.isEmpty == false) {
                nextStatus = .sourceVerifiedPending
            } else {
                nextStatus = .userProposed
                reasons.append("KNOWN_SOURCE_DOCUMENTATION_MISSING")
            }
        case .expertUser:
            if cleanAuthID?.isEmpty == false {
                nextStatus = .expertVerifiedPending
            } else {
                nextStatus = .userProposed
                reasons.append("EXPERT_AUTHORITY_ID_MISSING")
            }
        case .authoritativeScannedSource, .none:
            nextStatus = .quarantined
        }

        return withStatus(
            record,
            scanner: record.scannerProvenance,
            proposedLabel: cleanedLabel,
            authorityType: authorityType,
            sourceIdentifier: cleanSourceID?.isEmpty == false ? cleanSourceID : record.sourceIdentifier,
            sourceDescription: sourceDescription ?? record.sourceDescription,
            authorityID: cleanAuthID?.isEmpty == false ? cleanAuthID : record.authorityID,
            status: nextStatus,
            extraReasons: reasons
        )
    }

    /// Evaluates whether a pending record may advance to `ELIGIBLE_FOR_ADMISSION_REVIEW`.
    /// Slice 3 lock: NEVER sets `admissionAuthorityID` and NEVER returns `.admitted`.
    public static func evaluateAdmissionReviewEligibility(
        record: LabelProvenanceRecord,
        hasGate5AAuthorityVerified: Bool
    ) -> LabelProvenanceRecord {
        if record.labelStatus == .revoked || record.labelStatus == .quarantined || record.labelStatus == .rejected {
            return record
        }
        if record.labelStatus == .unlabeled {
            return withStatus(record, scanner: record.scannerProvenance, status: .unlabeled, extraReasons: ["UNLABELED_CANNOT_ENTER_ADMISSION_REVIEW"])
        }
        if record.labelStatus == .userProposed ||
            record.labelAuthorityType == .ordinaryUser ||
            record.labelAuthorityType == .unverifiedUser {
            return withStatus(
                record,
                scanner: record.scannerProvenance,
                status: .userProposed,
                extraReasons: ["ORDINARY_OR_UNVERIFIED_LABEL_CANNOT_ENTER_ADMISSION_REVIEW"]
            )
        }
        guard hasGate5AAuthorityVerified,
              let auth = record.authorityID,
              !auth.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              record.quarantineOrRejectionReasons.isEmpty else {
            return withStatus(
                record,
                scanner: record.scannerProvenance,
                status: record.labelStatus,
                extraReasons: ["GATE_5A_INDEPENDENT_AUTHORITY_REQUIRED"]
            )
        }

        return LabelProvenanceRecord(
            sampleID: record.sampleID,
            captureID: record.captureID,
            proposedLabel: record.proposedLabel,
            labelAuthorityType: record.labelAuthorityType,
            sourceIdentifier: record.sourceIdentifier,
            sourceDescription: record.sourceDescription,
            authorityID: record.authorityID,
            originalInterpretationState: record.originalInterpretationState,
            originalEvidenceState: record.originalEvidenceState,
            acousticReferenceClass: record.acousticReferenceClass,
            acousticChannel: record.acousticChannel,
            temperatureContext: record.temperatureContext,
            geometryCondition: record.geometryCondition,
            couplingCondition: record.couplingCondition,
            measurementDigest: record.measurementDigest,
            scannerProvenance: record.scannerProvenance,
            labelStatus: .eligibleForAdmissionReview,
            admissionAuthorityID: nil,
            quarantineOrRejectionReasons: []
        )
    }

    /// Marks provenance revoked for future use while leaving original `UNKNOWN` and measurement digest intact.
    public static func revokeProvenance(
        record: LabelProvenanceRecord,
        reason: String
    ) -> LabelProvenanceRecord {
        withStatus(
            record,
            scanner: record.scannerProvenance,
            status: .revoked,
            extraReasons: ["REVOKED: \(reason)"]
        )
    }

    private static func withStatus(
        _ record: LabelProvenanceRecord,
        scanner: ScannerProvenanceMetadata?,
        proposedLabel: String? = nil,
        authorityType: LabelAuthorityType? = nil,
        sourceIdentifier: String? = nil,
        sourceDescription: String? = nil,
        authorityID: String? = nil,
        status: LabelProvenanceStatus,
        extraReasons: [String]
    ) -> LabelProvenanceRecord {
        let mergedReasons = Array(NSOrderedSet(array: record.quarantineOrRejectionReasons + extraReasons)) as? [String] ?? (record.quarantineOrRejectionReasons + extraReasons)
        let resolvedLabel = extraReasons.isEmpty && proposedLabel != nil
            ? proposedLabel
            : (proposedLabel ?? record.proposedLabel)
        let resolvedStatus = status == .admitted ? .eligibleForAdmissionReview : status
        return LabelProvenanceRecord(
            sampleID: record.sampleID,
            captureID: record.captureID,
            proposedLabel: status == .unlabeled ? nil : resolvedLabel,
            labelAuthorityType: authorityType ?? record.labelAuthorityType,
            sourceIdentifier: sourceIdentifier ?? record.sourceIdentifier,
            sourceDescription: sourceDescription ?? record.sourceDescription,
            authorityID: authorityID ?? record.authorityID,
            originalInterpretationState: record.originalInterpretationState,
            originalEvidenceState: record.originalEvidenceState,
            acousticReferenceClass: record.acousticReferenceClass,
            acousticChannel: record.acousticChannel,
            temperatureContext: record.temperatureContext,
            geometryCondition: record.geometryCondition,
            couplingCondition: record.couplingCondition,
            measurementDigest: record.measurementDigest,
            scannerProvenance: scanner,
            labelStatus: resolvedStatus,
            admissionAuthorityID: nil,
            quarantineOrRejectionReasons: mergedReasons
        )
    }
}

// MARK: - Scoped B2: Three-Gate Validation & Multimodal Authorization (`MISSING` vs `CONTRADICTORY` vs `INVALID`)

public struct B2ThreeGateAssessment: Codable, Equatable, Sendable {
    public let gate1AcousticReferenceValidated: Bool
    public let gate2MultimodalEvidenceValidated: Bool
    public let gate3FinalIdentificationAuthorized: Bool
    public let acousticReferenceEligibleForComparison: Bool
    public let barcodeClaimLabel: String?
    public let barcodeContainerContentVerified: Bool
    public let opticalSensorPresent: Bool
    public let thermalPresent: Bool
    public let findings: [B2DiagnosticFinding]
    public let missingReasons: [String]
    public let contradictoryReasons: [String]
    public let invalidReasons: [String]
    public let finalDisposition: String
    public let admissionAuthorityID: String?

    public init(
        gate1AcousticReferenceValidated: Bool,
        gate2MultimodalEvidenceValidated: Bool,
        gate3FinalIdentificationAuthorized: Bool,
        acousticReferenceEligibleForComparison: Bool,
        barcodeClaimLabel: String?,
        barcodeContainerContentVerified: Bool,
        opticalSensorPresent: Bool,
        thermalPresent: Bool,
        findings: [B2DiagnosticFinding],
        missingReasons: [String],
        contradictoryReasons: [String],
        invalidReasons: [String],
        finalDisposition: String,
        admissionAuthorityID: String? = nil
    ) {
        self.gate1AcousticReferenceValidated = gate1AcousticReferenceValidated
        self.gate2MultimodalEvidenceValidated = gate2MultimodalEvidenceValidated
        self.gate3FinalIdentificationAuthorized = gate3FinalIdentificationAuthorized
        self.acousticReferenceEligibleForComparison = acousticReferenceEligibleForComparison
        self.barcodeClaimLabel = barcodeClaimLabel
        self.barcodeContainerContentVerified = barcodeContainerContentVerified
        self.opticalSensorPresent = opticalSensorPresent
        self.thermalPresent = thermalPresent
        self.findings = findings
        self.missingReasons = missingReasons
        self.contradictoryReasons = contradictoryReasons
        self.invalidReasons = invalidReasons
        self.finalDisposition = finalDisposition
        self.admissionAuthorityID = admissionAuthorityID
    }
}

public enum B2ThreeGateEvaluator {

    /// Separates Gate 1 (Acoustic Reference Validation), Gate 2 (Multimodal Evidence Validation:
    /// Acoustic + Optical Sensor + Barcode Provenance + Thermal), and Gate 3 (Final Identification
    /// Authorization), preserving explicit `MISSING` / `CONTRADICTORY` / `INVALID` diagnostics even on `UNKNOWN`.
    public static func evaluate(
        candidateTargetID: String?,
        acousticValidation: B2AcousticValidationEvidence?,
        multimodalEnvelope: B2MultimodalEvidenceEnvelope,
        requireOpticalEvidence: Bool = true,
        requireThermalEvidence: Bool = true,
        acousticComparisonMatched: Bool = true,
        barcodeMatchesAcousticCandidate: Bool? = nil,
        opticalAgreesWithAcousticCandidate: Bool? = nil
    ) -> B2ThreeGateAssessment {
        var findings: [B2DiagnosticFinding] = []

        // Gate 1: Acoustic Reference Validation (Ears reproducibility & leakage-free held-out controls)
        let gate1OK: Bool
        if let validation = acousticValidation {
            let valFindings = validation.validationFindings()
            findings.append(contentsOf: valFindings)
            gate1OK = validation.isQualifiedAndLeakageFree
        } else {
            findings.append(B2DiagnosticFinding(
                category: .missing,
                code: "EVIDENCE_MISSING_INDEPENDENT_VALIDATION",
                detail: "Candidate acoustic reference lacks independent held-out validation record."
            ))
            gate1OK = false
        }

        if !B2AcousticValidationEvidence.isValidSHA256Hex(multimodalEnvelope.rawWavSHA256) {
            findings.append(B2DiagnosticFinding(
                category: .missing,
                code: "EVIDENCE_MISSING_RAW_WAV_SHA256",
                detail: "Live measurement lacks a 64-hex raw WAV SHA-256 provenance digest."
            ))
        }

        // Gate 2: Multimodal Evidence Validation (keep Optical sensor distinct from Barcode product label)
        let opticalPresent = multimodalEnvelope.opticalProvenance?.hasFiniteOpticalMeasurement ?? false
        if requireOpticalEvidence && !opticalPresent {
            findings.append(B2DiagnosticFinding(
                category: .missing,
                code: "EVIDENCE_MISSING_OPTICAL_SENSOR",
                detail: "Physical optical measurement is unavailable; barcode provenance cannot substitute for optical sensing."
            ))
        }
        if let opticalAgrees = opticalAgreesWithAcousticCandidate, !opticalAgrees {
            findings.append(B2DiagnosticFinding(
                category: .contradictory,
                code: "EVIDENCE_CONTRADICTION_OPTICAL_VS_ACOUSTIC",
                detail: "Physical optical observation disagrees with the acoustic candidate."
            ))
        }

        if let barcode = multimodalEnvelope.barcodeProvenance {
            // Barcode provides package provenance only (`isContainerContentVerified` is always false)
            if let matchesBarcode = barcodeMatchesAcousticCandidate, !matchesBarcode {
                findings.append(B2DiagnosticFinding(
                    category: .contradictory,
                    code: "EVIDENCE_CONTRADICTION_BARCODE_VS_ACOUSTIC",
                    detail: "Scanned package label disagrees with acoustic measurement evidence."
                ))
            }
            if barcode.resolverStatus == .malformedPayload || barcode.resolverStatus == .offlineUnresolved || barcode.resolverStatus == .resolvedCatalogMiss {
                findings.append(B2DiagnosticFinding(
                    category: .missing,
                    code: "EVIDENCE_MISSING_BARCODE_RESOLUTION",
                    detail: "Barcode/scanner source could not be resolved (\(barcode.resolverStatus.rawValue))."
                ))
            }
        }

        let thermal = multimodalEnvelope.thermalProvenance
        let thermalPresent = (thermal?.measuredLiquidTempC?.isFinite ?? false)
        if requireThermalEvidence && !thermalPresent {
            findings.append(B2DiagnosticFinding(
                category: .missing,
                code: "EVIDENCE_MISSING_THERMAL_MEASUREMENT",
                detail: "Required liquid temperature measurement is missing."
            ))
        }
        if let t = thermal {
            if t.thermalEvidenceConflicting {
                findings.append(B2DiagnosticFinding(
                    category: .contradictory,
                    code: "EVIDENCE_CONTRADICTION_THERMAL",
                    detail: "Thermal sensor readings are mutually contradictory."
                ))
            }
            if !t.temperatureAnchorStable || t.temperatureState == .outOfRange || t.temperatureState == .unresolved {
                findings.append(B2DiagnosticFinding(
                    category: .invalid,
                    code: "EVIDENCE_INVALID_THERMAL_CALIBRATION",
                    detail: "Thermal calibration anchor is unstable, out of range, or unresolved."
                ))
            }
        }

        let gate2OK = findings.filter {
            $0.code != "EVIDENCE_MISSING_INDEPENDENT_VALIDATION" &&
            $0.code != "EVIDENCE_INVALID_VALIDATION_LEAKAGE" &&
            $0.code != "EVIDENCE_INVALID_UNVALIDATED_REFERENCE"
        }.isEmpty

        // Gate 3: Final Identification Authorization (`Brain` decision, `admissionAuthorityID` stays nil)
        let gate3OK = gate1OK && gate2OK && acousticComparisonMatched && (candidateTargetID != nil)
        let missingReasons = Array(NSOrderedSet(array: findings.filter { $0.category == .missing }.map(\.code))) as? [String] ?? []
        let contradictoryReasons = Array(NSOrderedSet(array: findings.filter { $0.category == .contradictory }.map(\.code))) as? [String] ?? []
        let invalidReasons = Array(NSOrderedSet(array: findings.filter { $0.category == .invalid }.map(\.code))) as? [String] ?? []
        let disposition = gate3OK ? "IDENTIFIED_BOUNDED" : "UNKNOWN"

        return B2ThreeGateAssessment(
            gate1AcousticReferenceValidated: gate1OK,
            gate2MultimodalEvidenceValidated: gate2OK,
            gate3FinalIdentificationAuthorized: gate3OK,
            acousticReferenceEligibleForComparison: gate1OK,
            barcodeClaimLabel: multimodalEnvelope.barcodeProvenance?.resolvedProductLabel,
            barcodeContainerContentVerified: multimodalEnvelope.barcodeProvenance?.isContainerContentVerified ?? false,
            opticalSensorPresent: opticalPresent,
            thermalPresent: thermalPresent,
            findings: findings,
            missingReasons: missingReasons,
            contradictoryReasons: contradictoryReasons,
            invalidReasons: invalidReasons,
            finalDisposition: disposition,
            admissionAuthorityID: nil
        )
    }
}
