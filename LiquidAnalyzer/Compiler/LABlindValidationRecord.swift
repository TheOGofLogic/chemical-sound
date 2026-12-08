import Foundation

// MARK: - Strict Blind Validation Record (schemas/blind-validation-record.schema.json)

public enum LABlindThresholdProfile: String, Codable, Equatable, CaseIterable, Sendable {
    case strictV1 = "STRICT_V1"
    case balancedV1 = "BALANCED_V1"
    case exploratoryV1 = "EXPLORATORY_V1"
}

public enum LABlindExpectedMembership: String, Codable, Equatable, CaseIterable, Sendable {
    case inLibrary = "IN_LIBRARY"
    case outOfLibrary = "OUT_OF_LIBRARY"
    case hidden = "HIDDEN"
}

public enum LABlindLibraryMembership: String, Codable, Equatable, CaseIterable, Sendable {
    case inLibrary = "IN_LIBRARY"
    case outOfLibrary = "OUT_OF_LIBRARY"
}

public enum LABlindSetupType: String, Codable, Equatable, CaseIterable, Sendable {
    case dry = "dry"
    case directContact = "direct_contact"
    case threeInch = "3_inch"
    case other = "other"
}

public enum LABlindFeatureQualityStatus: String, Codable, Equatable, CaseIterable, Sendable {
    case usable = "USABLE"
    case missing = "MISSING"
    case saturated = "SATURATED"
    case clipped = "CLIPPED"
    case outOfRange = "OUT_OF_RANGE"
    case rejected = "REJECTED"
}

public enum LABlindDecision: String, Codable, Equatable, CaseIterable, Sendable {
    case match = "MATCH"
    case possibleMatch = "POSSIBLE_MATCH"
    case ambiguous = "AMBIGUOUS"
    case noMatch = "NO_MATCH"
    case insufficientData = "INSUFFICIENT_DATA"
}

public enum LABlindValidationStatus: String, Codable, Equatable, CaseIterable, Sendable {
    case pass = "PASS"
    case failWrongIdentification = "FAIL_WRONG_IDENTIFICATION"
    case failFalseMatch = "FAIL_FALSE_MATCH"
    case failMissedIdentification = "FAIL_MISSED_IDENTIFICATION"
    case inconclusiveAmbiguous = "INCONCLUSIVE_AMBIGUOUS"
    case inconclusiveInsufficientData = "INCONCLUSIVE_INSUFFICIENT_DATA"
    case inconclusivePossibleMatch = "INCONCLUSIVE_POSSIBLE_MATCH"
}

public struct LABlindThresholds: Codable, Equatable, Sendable {
    public let thresholdProfile: LABlindThresholdProfile
    public let minimumUsableFeatures: Int
    public let minimumFeatureCoverage: Double
    public let minimumMatchRatio: Double
    public let minimumPossibleMatchScore: Double
    public let minimumMatchScore: Double
    public let minimumConfidenceMargin: Double
    public let maximumHardFeatureFailures: Int
    public let criticalFeatureFailureAllowed: Bool

    public static let strictV1 = LABlindThresholds(
        thresholdProfile: .strictV1,
        minimumUsableFeatures: 6,
        minimumFeatureCoverage: 0.75,
        minimumMatchRatio: 0.80,
        minimumPossibleMatchScore: 0.75,
        minimumMatchScore: 0.85,
        minimumConfidenceMargin: 0.08,
        maximumHardFeatureFailures: 1,
        criticalFeatureFailureAllowed: false
    )

    public init(
        thresholdProfile: LABlindThresholdProfile = .strictV1,
        minimumUsableFeatures: Int = 6,
        minimumFeatureCoverage: Double = 0.75,
        minimumMatchRatio: Double = 0.80,
        minimumPossibleMatchScore: Double = 0.75,
        minimumMatchScore: Double = 0.85,
        minimumConfidenceMargin: Double = 0.08,
        maximumHardFeatureFailures: Int = 1,
        criticalFeatureFailureAllowed: Bool = false
    ) {
        self.thresholdProfile = thresholdProfile
        self.minimumUsableFeatures = minimumUsableFeatures
        self.minimumFeatureCoverage = minimumFeatureCoverage
        self.minimumMatchRatio = minimumMatchRatio
        self.minimumPossibleMatchScore = minimumPossibleMatchScore
        self.minimumMatchScore = minimumMatchScore
        self.minimumConfidenceMargin = minimumConfidenceMargin
        self.maximumHardFeatureFailures = maximumHardFeatureFailures
        self.criticalFeatureFailureAllowed = criticalFeatureFailureAllowed
    }

    enum CodingKeys: String, CodingKey {
        case thresholdProfile = "threshold_profile"
        case minimumUsableFeatures = "minimum_usable_features"
        case minimumFeatureCoverage = "minimum_feature_coverage"
        case minimumMatchRatio = "minimum_match_ratio"
        case minimumPossibleMatchScore = "minimum_possible_match_score"
        case minimumMatchScore = "minimum_match_score"
        case minimumConfidenceMargin = "minimum_confidence_margin"
        case maximumHardFeatureFailures = "maximum_hard_feature_failures"
        case criticalFeatureFailureAllowed = "critical_feature_failure_allowed"
    }
}

public struct LABlindMeasuredFeature: Codable, Equatable, Sendable {
    public let featureID: String
    public let featureValue: Double
    public let unit: String
    public let qualityStatus: LABlindFeatureQualityStatus

    public init(
        featureID: String,
        featureValue: Double,
        unit: String,
        qualityStatus: LABlindFeatureQualityStatus = .usable
    ) {
        self.featureID = featureID
        self.featureValue = featureValue
        self.unit = unit
        self.qualityStatus = qualityStatus
    }

    enum CodingKeys: String, CodingKey {
        case featureID = "feature_id"
        case featureValue = "feature_value"
        case unit
        case qualityStatus = "quality_status"
    }
}

public struct LABlindAcquisition: Codable, Equatable, Sendable {
    public let acquisitionID: String
    public let runNumber: Int
    public let placementID: String
    public let setupType: LABlindSetupType
    public let temperatureF: Double
    public let features: [LABlindMeasuredFeature]

    public init(
        acquisitionID: String,
        runNumber: Int,
        placementID: String,
        setupType: LABlindSetupType,
        temperatureF: Double,
        features: [LABlindMeasuredFeature]
    ) {
        self.acquisitionID = acquisitionID
        self.runNumber = runNumber
        self.placementID = placementID
        self.setupType = setupType
        self.temperatureF = temperatureF
        self.features = features
    }

    enum CodingKeys: String, CodingKey {
        case acquisitionID = "acquisition_id"
        case runNumber = "run_number"
        case placementID = "placement_id"
        case setupType = "setup_type"
        case temperatureF = "temperature_f"
        case features
    }
}

public struct LABlindUnknownSample: Codable, Equatable, Sendable {
    public let testSampleCode: String
    public let expectedLibraryMembership: LABlindExpectedMembership
    public let acquisitions: [LABlindAcquisition]

    public init(
        testSampleCode: String,
        expectedLibraryMembership: LABlindExpectedMembership = .hidden,
        acquisitions: [LABlindAcquisition]
    ) {
        self.testSampleCode = testSampleCode
        self.expectedLibraryMembership = expectedLibraryMembership
        self.acquisitions = acquisitions
    }

    enum CodingKeys: String, CodingKey {
        case testSampleCode = "test_sample_code"
        case expectedLibraryMembership = "expected_library_membership"
        case acquisitions
    }
}

public struct LABlindFeatureComparison: Codable, Equatable, Sendable {
    public let featureID: String
    public let criticalFeature: Bool
    public let libraryCenter: Double
    public let libraryMin: Double
    public let libraryMax: Double
    public let queryValue: Double
    public let unit: String
    public let absoluteDifference: Double
    public let normalizedDifference: Double
    public let appliedTolerance: Double
    public let withinTolerance: Bool
    public let hardFailure: Bool
    public let featureMatchScore: Double
    public let featureWeight: Double

    public init(
        featureID: String,
        criticalFeature: Bool,
        libraryCenter: Double,
        libraryMin: Double,
        libraryMax: Double,
        queryValue: Double,
        unit: String,
        absoluteDifference: Double,
        normalizedDifference: Double,
        appliedTolerance: Double,
        withinTolerance: Bool,
        hardFailure: Bool,
        featureMatchScore: Double,
        featureWeight: Double
    ) {
        self.featureID = featureID
        self.criticalFeature = criticalFeature
        self.libraryCenter = libraryCenter
        self.libraryMin = libraryMin
        self.libraryMax = libraryMax
        self.queryValue = queryValue
        self.unit = unit
        self.absoluteDifference = absoluteDifference
        self.normalizedDifference = normalizedDifference
        self.appliedTolerance = appliedTolerance
        self.withinTolerance = withinTolerance
        self.hardFailure = hardFailure
        self.featureMatchScore = featureMatchScore
        self.featureWeight = featureWeight
    }

    enum CodingKeys: String, CodingKey {
        case featureID = "feature_id"
        case criticalFeature = "critical_feature"
        case libraryCenter = "library_center"
        case libraryMin = "library_min"
        case libraryMax = "library_max"
        case queryValue = "query_value"
        case unit
        case absoluteDifference = "absolute_difference"
        case normalizedDifference = "normalized_difference"
        case appliedTolerance = "applied_tolerance"
        case withinTolerance = "within_tolerance"
        case hardFailure = "hard_failure"
        case featureMatchScore = "feature_match_score"
        case featureWeight = "feature_weight"
    }
}

public struct LABlindCandidateResult: Codable, Equatable, Sendable {
    public let candidateSampleID: String
    public let candidateRank: Int
    public let totalExpectedFeatures: Int
    public let usableFeatureCount: Int
    public let featureCoverage: Double
    public let matchedFeatureCount: Int
    public let matchRatio: Double
    public let hardFeatureFailures: Int
    public let criticalFeatureFailure: Bool
    public let overallMatchScore: Double
    public let featureResults: [LABlindFeatureComparison]

    public init(
        candidateSampleID: String,
        candidateRank: Int,
        totalExpectedFeatures: Int,
        usableFeatureCount: Int,
        featureCoverage: Double,
        matchedFeatureCount: Int,
        matchRatio: Double,
        hardFeatureFailures: Int,
        criticalFeatureFailure: Bool,
        overallMatchScore: Double,
        featureResults: [LABlindFeatureComparison]
    ) {
        self.candidateSampleID = candidateSampleID
        self.candidateRank = candidateRank
        self.totalExpectedFeatures = totalExpectedFeatures
        self.usableFeatureCount = usableFeatureCount
        self.featureCoverage = featureCoverage
        self.matchedFeatureCount = matchedFeatureCount
        self.matchRatio = matchRatio
        self.hardFeatureFailures = hardFeatureFailures
        self.criticalFeatureFailure = criticalFeatureFailure
        self.overallMatchScore = overallMatchScore
        self.featureResults = featureResults
    }

    enum CodingKeys: String, CodingKey {
        case candidateSampleID = "candidate_sample_id"
        case candidateRank = "candidate_rank"
        case totalExpectedFeatures = "total_expected_features"
        case usableFeatureCount = "usable_feature_count"
        case featureCoverage = "feature_coverage"
        case matchedFeatureCount = "matched_feature_count"
        case matchRatio = "match_ratio"
        case hardFeatureFailures = "hard_feature_failures"
        case criticalFeatureFailure = "critical_feature_failure"
        case overallMatchScore = "overall_match_score"
        case featureResults = "feature_results"
    }
}

public struct LABlindThresholdChecks: Codable, Equatable, Sendable {
    public let usableFeaturesPass: Bool
    public let featureCoveragePass: Bool
    public let matchRatioPass: Bool
    public let matchScorePass: Bool
    public let confidenceMarginPass: Bool
    public let hardFailureLimitPass: Bool
    public let criticalFeatureCheckPass: Bool

    public init(
        usableFeaturesPass: Bool,
        featureCoveragePass: Bool,
        matchRatioPass: Bool,
        matchScorePass: Bool,
        confidenceMarginPass: Bool,
        hardFailureLimitPass: Bool,
        criticalFeatureCheckPass: Bool
    ) {
        self.usableFeaturesPass = usableFeaturesPass
        self.featureCoveragePass = featureCoveragePass
        self.matchRatioPass = matchRatioPass
        self.matchScorePass = matchScorePass
        self.confidenceMarginPass = confidenceMarginPass
        self.hardFailureLimitPass = hardFailureLimitPass
        self.criticalFeatureCheckPass = criticalFeatureCheckPass
    }

    enum CodingKeys: String, CodingKey {
        case usableFeaturesPass = "usable_features_pass"
        case featureCoveragePass = "feature_coverage_pass"
        case matchRatioPass = "match_ratio_pass"
        case matchScorePass = "match_score_pass"
        case confidenceMarginPass = "confidence_margin_pass"
        case hardFailureLimitPass = "hard_failure_limit_pass"
        case criticalFeatureCheckPass = "critical_feature_check_pass"
    }
}

public struct LABlindFrozenPrediction: Codable, Equatable, Sendable {
    public let decision: LABlindDecision
    public let bestCandidateSampleID: String?
    public let secondBestCandidateSampleID: String?
    public let bestMatchScore: Double
    public let secondBestScore: Double
    public let confidenceMargin: Double
    public let usableFeatureCount: Int
    public let featureCoverage: Double
    public let matchRatio: Double
    public let hardFeatureFailures: Int
    public let criticalFeatureFailure: Bool
    public let thresholdChecks: LABlindThresholdChecks

    public init(
        decision: LABlindDecision,
        bestCandidateSampleID: String?,
        secondBestCandidateSampleID: String?,
        bestMatchScore: Double,
        secondBestScore: Double,
        confidenceMargin: Double,
        usableFeatureCount: Int,
        featureCoverage: Double,
        matchRatio: Double,
        hardFeatureFailures: Int,
        criticalFeatureFailure: Bool,
        thresholdChecks: LABlindThresholdChecks
    ) {
        self.decision = decision
        self.bestCandidateSampleID = bestCandidateSampleID
        self.secondBestCandidateSampleID = secondBestCandidateSampleID
        self.bestMatchScore = bestMatchScore
        self.secondBestScore = secondBestScore
        self.confidenceMargin = confidenceMargin
        self.usableFeatureCount = usableFeatureCount
        self.featureCoverage = featureCoverage
        self.matchRatio = matchRatio
        self.hardFeatureFailures = hardFeatureFailures
        self.criticalFeatureFailure = criticalFeatureFailure
        self.thresholdChecks = thresholdChecks
    }

    enum CodingKeys: String, CodingKey {
        case decision
        case bestCandidateSampleID = "best_candidate_sample_id"
        case secondBestCandidateSampleID = "second_best_candidate_sample_id"
        case bestMatchScore = "best_match_score"
        case secondBestScore = "second_best_score"
        case confidenceMargin = "confidence_margin"
        case usableFeatureCount = "usable_feature_count"
        case featureCoverage = "feature_coverage"
        case matchRatio = "match_ratio"
        case hardFeatureFailures = "hard_feature_failures"
        case criticalFeatureFailure = "critical_feature_failure"
        case thresholdChecks = "threshold_checks"
    }
}

public struct LABlindGroundTruth: Codable, Equatable, Sendable {
    public let revealedAfterPredictionFreeze: Bool
    public let libraryMembership: LABlindLibraryMembership
    public let trueSampleID: String?
    public let revealedAt: String

    public init(
        revealedAfterPredictionFreeze: Bool = true,
        libraryMembership: LABlindLibraryMembership,
        trueSampleID: String?,
        revealedAt: String
    ) {
        self.revealedAfterPredictionFreeze = revealedAfterPredictionFreeze
        self.libraryMembership = libraryMembership
        self.trueSampleID = trueSampleID
        self.revealedAt = revealedAt
    }

    enum CodingKeys: String, CodingKey {
        case revealedAfterPredictionFreeze = "revealed_after_prediction_freeze"
        case libraryMembership = "library_membership"
        case trueSampleID = "true_sample_id"
        case revealedAt = "revealed_at"
    }
}

public struct LABlindValidationResult: Codable, Equatable, Sendable {
    public let predictionCorrect: Bool?
    public let validationStatus: LABlindValidationStatus
    public let countsAsSuccess: Bool
    public let countsAsFailure: Bool

    public init(
        predictionCorrect: Bool?,
        validationStatus: LABlindValidationStatus,
        countsAsSuccess: Bool,
        countsAsFailure: Bool
    ) {
        self.predictionCorrect = predictionCorrect
        self.validationStatus = validationStatus
        self.countsAsSuccess = countsAsSuccess
        self.countsAsFailure = countsAsFailure
    }

    enum CodingKeys: String, CodingKey {
        case predictionCorrect = "prediction_correct"
        case validationStatus = "validation_status"
        case countsAsSuccess = "counts_as_success"
        case countsAsFailure = "counts_as_failure"
    }
}

public struct LABlindValidationRecord: Codable, Equatable, Sendable {
    public let validationTestID: String
    public let protocolVersion: String
    public let libraryVersion: String
    public let classifierVersion: String
    public let blindTest: Bool
    public let thresholds: LABlindThresholds
    public let unknownSample: LABlindUnknownSample
    public let candidateResults: [LABlindCandidateResult]
    public let frozenPrediction: LABlindFrozenPrediction
    public let predictionFrozenAt: String
    public let groundTruth: LABlindGroundTruth
    public let validationResult: LABlindValidationResult
    public let notes: String?

    public init(
        validationTestID: String,
        protocolVersion: String,
        libraryVersion: String,
        classifierVersion: String,
        blindTest: Bool = true,
        thresholds: LABlindThresholds = .strictV1,
        unknownSample: LABlindUnknownSample,
        candidateResults: [LABlindCandidateResult],
        frozenPrediction: LABlindFrozenPrediction,
        predictionFrozenAt: String,
        groundTruth: LABlindGroundTruth,
        validationResult: LABlindValidationResult,
        notes: String? = nil
    ) {
        self.validationTestID = validationTestID
        self.protocolVersion = protocolVersion
        self.libraryVersion = libraryVersion
        self.classifierVersion = classifierVersion
        self.blindTest = blindTest
        self.thresholds = thresholds
        self.unknownSample = unknownSample
        self.candidateResults = candidateResults
        self.frozenPrediction = frozenPrediction
        self.predictionFrozenAt = predictionFrozenAt
        self.groundTruth = groundTruth
        self.validationResult = validationResult
        self.notes = notes
    }

    enum CodingKeys: String, CodingKey {
        case validationTestID = "validation_test_id"
        case protocolVersion = "protocol_version"
        case libraryVersion = "library_version"
        case classifierVersion = "classifier_version"
        case blindTest = "blind_test"
        case thresholds
        case unknownSample = "unknown_sample"
        case candidateResults = "candidate_results"
        case frozenPrediction = "frozen_prediction"
        case predictionFrozenAt = "prediction_frozen_at"
        case groundTruth = "ground_truth"
        case validationResult = "validation_result"
        case notes
    }
}

// MARK: - Section 3 Decision Logic Hierarchy

public enum LABlindDecisionEngine {
    public static let noMatchRatioFloor: Double = 0.65

    public static func evaluate(
        usableFeatureCount: Int,
        featureCoverage: Double,
        matchRatio: Double,
        bestMatchScore: Double,
        confidenceMargin: Double,
        hardFeatureFailures: Int,
        criticalFeatureFailure: Bool,
        thresholds: LABlindThresholds
    ) -> (decision: LABlindDecision, checks: LABlindThresholdChecks) {
        let eps = 1e-12
        let critOK = thresholds.criticalFeatureFailureAllowed ? true : !criticalFeatureFailure

        let checks = LABlindThresholdChecks(
            usableFeaturesPass: usableFeatureCount >= thresholds.minimumUsableFeatures,
            featureCoveragePass: featureCoverage >= thresholds.minimumFeatureCoverage - eps,
            matchRatioPass: matchRatio >= thresholds.minimumMatchRatio - eps,
            matchScorePass: bestMatchScore >= thresholds.minimumMatchScore - eps,
            confidenceMarginPass: confidenceMargin >= thresholds.minimumConfidenceMargin - eps,
            hardFailureLimitPass: hardFeatureFailures <= thresholds.maximumHardFeatureFailures,
            criticalFeatureCheckPass: critOK
        )

        let insufficientDataCondition =
            usableFeatureCount < thresholds.minimumUsableFeatures
            || featureCoverage < thresholds.minimumFeatureCoverage - eps
        let hardRejectionCondition =
            bestMatchScore < thresholds.minimumPossibleMatchScore - eps
            || matchRatio < noMatchRatioFloor - eps
        let strictMatchConditionsPass =
            bestMatchScore >= thresholds.minimumMatchScore - eps
            && matchRatio >= thresholds.minimumMatchRatio - eps
            && hardFeatureFailures <= thresholds.maximumHardFeatureFailures
            && critOK

        let decision: LABlindDecision
        if insufficientDataCondition {
            decision = .insufficientData
        } else if hardRejectionCondition {
            decision = .noMatch
        } else if strictMatchConditionsPass && confidenceMargin < thresholds.minimumConfidenceMargin - eps {
            decision = .ambiguous
        } else if strictMatchConditionsPass && confidenceMargin >= thresholds.minimumConfidenceMargin - eps {
            decision = .match
        } else {
            decision = .possibleMatch
        }

        return (decision, checks)
    }

    public static func deriveValidationResult(
        decision: LABlindDecision,
        bestCandidateSampleID: String?,
        libraryMembership: LABlindLibraryMembership,
        trueSampleID: String?
    ) -> LABlindValidationResult {
        switch decision {
        case .ambiguous:
            return LABlindValidationResult(
                predictionCorrect: nil,
                validationStatus: .inconclusiveAmbiguous,
                countsAsSuccess: false,
                countsAsFailure: false
            )
        case .insufficientData:
            return LABlindValidationResult(
                predictionCorrect: nil,
                validationStatus: .inconclusiveInsufficientData,
                countsAsSuccess: false,
                countsAsFailure: false
            )
        case .possibleMatch:
            return LABlindValidationResult(
                predictionCorrect: nil,
                validationStatus: .inconclusivePossibleMatch,
                countsAsSuccess: false,
                countsAsFailure: false
            )
        case .noMatch:
            if libraryMembership == .outOfLibrary {
                return LABlindValidationResult(
                    predictionCorrect: true,
                    validationStatus: .pass,
                    countsAsSuccess: true,
                    countsAsFailure: false
                )
            }
            return LABlindValidationResult(
                predictionCorrect: false,
                validationStatus: .failMissedIdentification,
                countsAsSuccess: false,
                countsAsFailure: true
            )
        case .match:
            if libraryMembership == .outOfLibrary {
                return LABlindValidationResult(
                    predictionCorrect: false,
                    validationStatus: .failFalseMatch,
                    countsAsSuccess: false,
                    countsAsFailure: true
                )
            }
            if bestCandidateSampleID == trueSampleID {
                return LABlindValidationResult(
                    predictionCorrect: true,
                    validationStatus: .pass,
                    countsAsSuccess: true,
                    countsAsFailure: false
                )
            }
            return LABlindValidationResult(
                predictionCorrect: false,
                validationStatus: .failWrongIdentification,
                countsAsSuccess: false,
                countsAsFailure: true
            )
        }
    }
}

// MARK: - Independent Semantic Validator (Post-Schema 1e-6 Recalculation)

public struct LABlindSemanticValidationReport: Equatable, Sendable {
    public let semanticPass: Bool
    public let scientificIdentificationPass: Bool
    public let recalculatedCandidateScores: [String: Double]
    public let recalculatedHardFailures: [String: Int]
    public let recalculatedBestScore: Double
    public let recalculatedSecondScore: Double
    public let recalculatedConfidenceMargin: Double
    public let recalculatedDecision: LABlindDecision
    public let recalculatedValidationResult: LABlindValidationResult
    public let errors: [String]
}

public enum LABlindSemanticValidator {
    public static let epsilon: Double = 0.000001
    public static let hardFailureNormalizedThreshold: Double = 2.0

    /// Reject immediately when discrepancy > EPSILON (1e-6).
    /// Rounds discrepancy to 12 decimal places before comparison so exact decimal 1e-6
    /// boundaries behave identically in Swift and Python without IEEE-754 ~2.8e-17 ULP drift.
    public static func exceedsEpsilon(_ stored: Double, _ recalculated: Double) -> Bool {
        let discrepancy = (abs(stored - recalculated) * 1e12).rounded() / 1e12
        return discrepancy > epsilon
    }

    private struct RecalculatedCandidate {
        let candidateSampleID: String
        let storedRank: Int
        let usableFeatureCount: Int
        let featureCoverage: Double
        let matchedFeatureCount: Int
        let matchRatio: Double
        let hardFeatureFailures: Int
        let criticalFeatureFailure: Bool
        let overallMatchScore: Double
    }

    public static func validate(_ record: LABlindValidationRecord) -> LABlindSemanticValidationReport {
        var errors: [String] = []

        if !record.blindTest {
            errors.append("blind_test must be true.")
        }
        if record.thresholds.criticalFeatureFailureAllowed {
            errors.append("critical_feature_failure_allowed must be false.")
        }
        if record.candidateResults.isEmpty {
            let fallbackVR = LABlindValidationResult(
                predictionCorrect: nil,
                validationStatus: .inconclusiveInsufficientData,
                countsAsSuccess: false,
                countsAsFailure: false
            )
            return LABlindSemanticValidationReport(
                semanticPass: false,
                scientificIdentificationPass: false,
                recalculatedCandidateScores: [:],
                recalculatedHardFailures: [:],
                recalculatedBestScore: 0,
                recalculatedSecondScore: 0,
                recalculatedConfidenceMargin: 0,
                recalculatedDecision: .insufficientData,
                recalculatedValidationResult: fallbackVR,
                errors: errors + ["candidate_results cannot be empty."]
            )
        }

        // Collect USABLE feature IDs from unknown_sample.acquisitions
        var usableAcqFeatureIDs = Set<String>()
        for acq in record.unknownSample.acquisitions {
            for mf in acq.features where mf.qualityStatus == .usable {
                usableAcqFeatureIDs.insert(mf.featureID)
            }
        }

        // 1. Independently recalculate every feature & candidate metric (never trust stored values)
        var seenIDs = Set<String>()
        var recalculatedCandidates: [RecalculatedCandidate] = []

        for (idx, cand) in record.candidateResults.enumerated() {
            if !seenIDs.insert(cand.candidateSampleID).inserted {
                errors.append("Duplicate candidate_sample_id '\(cand.candidateSampleID)'.")
            }

            let recalcUsable = cand.featureResults.count
            var recalcMatched = 0
            var recalcHardFail = 0
            var recalcCritFail = false
            var weightedScoreSum = 0.0
            var weightSum = 0.0
            var seenFeatureIDs = Set<String>()

            for (fIdx, fr) in cand.featureResults.enumerated() {
                if !seenFeatureIDs.insert(fr.featureID).inserted {
                    errors.append("candidate[\(idx)].feature[\(fIdx)] duplicate feature_id '\(fr.featureID)'.")
                }
                if !usableAcqFeatureIDs.isEmpty && !usableAcqFeatureIDs.contains(fr.featureID) {
                    errors.append("candidate[\(idx)].feature[\(fIdx)] (\(fr.featureID)) not USABLE in unknown_sample.acquisitions.")
                }
                guard fr.queryValue.isFinite,
                      fr.libraryMin.isFinite,
                      fr.libraryCenter.isFinite,
                      fr.libraryMax.isFinite,
                      fr.appliedTolerance.isFinite,
                      fr.featureWeight.isFinite else {
                    errors.append("candidate[\(idx)].feature[\(fIdx)] contains non-finite number.")
                    continue
                }
                if fr.libraryMin > fr.libraryCenter || fr.libraryCenter > fr.libraryMax {
                    errors.append("candidate[\(idx)].feature[\(fIdx)] violates library_min <= library_center <= library_max.")
                }
                guard fr.appliedTolerance > 0 else {
                    errors.append("candidate[\(idx)].feature[\(fIdx)] applied_tolerance <= 0.")
                    continue
                }
                guard fr.featureWeight > 0 else {
                    errors.append("candidate[\(idx)].feature[\(fIdx)] feature_weight <= 0.")
                    continue
                }

                let recalcAbs = abs(fr.queryValue - fr.libraryCenter)
                if exceedsEpsilon(fr.absoluteDifference, recalcAbs) {
                    errors.append("candidate[\(idx)].\(fr.featureID) absolute_difference mismatch (> 1e-6).")
                }

                let recalcNorm = recalcAbs / fr.appliedTolerance
                if exceedsEpsilon(fr.normalizedDifference, recalcNorm) {
                    errors.append("candidate[\(idx)].\(fr.featureID) normalized_difference mismatch (> 1e-6).")
                }

                let recalcWithin = recalcAbs <= fr.appliedTolerance + 1e-12
                if fr.withinTolerance != recalcWithin {
                    errors.append("candidate[\(idx)].\(fr.featureID) within_tolerance mismatch.")
                }

                let recalcHard = recalcNorm > hardFailureNormalizedThreshold + 1e-12
                if fr.hardFailure != recalcHard {
                    errors.append("candidate[\(idx)].\(fr.featureID) hard_failure mismatch.")
                }

                let recalcFScore = max(0.0, 1.0 - recalcNorm)
                if exceedsEpsilon(fr.featureMatchScore, recalcFScore) {
                    errors.append("candidate[\(idx)].\(fr.featureID) feature_match_score mismatch (> 1e-6).")
                }

                if recalcWithin { recalcMatched += 1 }
                if recalcHard { recalcHardFail += 1 }
                if fr.criticalFeature && !recalcWithin { recalcCritFail = true }

                weightedScoreSum += fr.featureWeight * recalcFScore
                weightSum += fr.featureWeight
            }

            if cand.usableFeatureCount != recalcUsable {
                errors.append("candidate[\(idx)] usable_feature_count mismatch.")
            }
            if recalcUsable > cand.totalExpectedFeatures {
                errors.append("candidate[\(idx)] usable_feature_count exceeds total_expected_features.")
            }

            let recalcCov = Double(recalcUsable) / Double(max(1, cand.totalExpectedFeatures))
            if exceedsEpsilon(cand.featureCoverage, recalcCov) {
                errors.append("candidate[\(idx)] feature_coverage mismatch (> 1e-6).")
            }

            if cand.matchedFeatureCount != recalcMatched {
                errors.append("candidate[\(idx)] matched_feature_count mismatch.")
            }

            let recalcRatio = recalcUsable > 0 ? Double(recalcMatched) / Double(recalcUsable) : 0.0
            if exceedsEpsilon(cand.matchRatio, recalcRatio) {
                errors.append("candidate[\(idx)] match_ratio mismatch (> 1e-6).")
            }

            if cand.hardFeatureFailures != recalcHardFail {
                errors.append("candidate[\(idx)] hard_feature_failures mismatch.")
            }
            if cand.criticalFeatureFailure != recalcCritFail {
                errors.append("candidate[\(idx)] critical_feature_failure mismatch.")
            }

            let recalcOverall = weightSum > 0.0 ? (weightedScoreSum / weightSum) : 0.0
            if exceedsEpsilon(cand.overallMatchScore, recalcOverall) {
                errors.append("candidate[\(idx)] overall_match_score mismatch (> 1e-6).")
            }

            recalculatedCandidates.append(
                RecalculatedCandidate(
                    candidateSampleID: cand.candidateSampleID,
                    storedRank: cand.candidateRank,
                    usableFeatureCount: recalcUsable,
                    featureCoverage: recalcCov,
                    matchedFeatureCount: recalcMatched,
                    matchRatio: recalcRatio,
                    hardFeatureFailures: recalcHardFail,
                    criticalFeatureFailure: recalcCritFail,
                    overallMatchScore: recalcOverall
                )
            )
        }

        // 2. Recalculate candidate ranking with deterministic tie-breakers
        let sorted = recalculatedCandidates.sorted {
            if abs($0.overallMatchScore - $1.overallMatchScore) > epsilon {
                return $0.overallMatchScore > $1.overallMatchScore
            }
            if abs($0.matchRatio - $1.matchRatio) > epsilon {
                return $0.matchRatio > $1.matchRatio
            }
            if $0.hardFeatureFailures != $1.hardFeatureFailures {
                return $0.hardFeatureFailures < $1.hardFeatureFailures
            }
            return $0.candidateSampleID < $1.candidateSampleID
        }
        for (i, rc) in sorted.enumerated() {
            let expectedRank = i + 1
            if rc.storedRank != expectedRank {
                errors.append("\(rc.candidateSampleID) candidate_rank=\(rc.storedRank) != expected \(expectedRank).")
            }
        }

        let top = sorted[0]
        let runnerUp = sorted.count > 1 ? sorted[1] : nil
        let recalcBestScore = top.overallMatchScore
        let recalcSecondScore = runnerUp?.overallMatchScore ?? 0.0
        let recalcMargin = max(0.0, recalcBestScore - recalcSecondScore)
        let fp = record.frozenPrediction

        if exceedsEpsilon(fp.bestMatchScore, recalcBestScore) {
            errors.append("frozen_prediction.best_match_score mismatch (> 1e-6).")
        }
        if exceedsEpsilon(fp.secondBestScore, recalcSecondScore) {
            errors.append("frozen_prediction.second_best_score mismatch (> 1e-6).")
        }
        if exceedsEpsilon(fp.confidenceMargin, recalcMargin) {
            errors.append("frozen_prediction.confidence_margin mismatch (> 1e-6).")
        }
        if fp.usableFeatureCount != top.usableFeatureCount {
            errors.append("frozen_prediction.usable_feature_count mismatch.")
        }
        if exceedsEpsilon(fp.featureCoverage, top.featureCoverage) {
            errors.append("frozen_prediction.feature_coverage mismatch (> 1e-6).")
        }
        if exceedsEpsilon(fp.matchRatio, top.matchRatio) {
            errors.append("frozen_prediction.match_ratio mismatch (> 1e-6).")
        }
        if fp.hardFeatureFailures != top.hardFeatureFailures {
            errors.append("frozen_prediction.hard_feature_failures mismatch.")
        }
        if fp.criticalFeatureFailure != top.criticalFeatureFailure {
            errors.append("frozen_prediction.critical_feature_failure mismatch.")
        }

        // 3. Independently recalculate decision & threshold_checks via mutually exclusive chain
        let (recalcDecision, recalcChecks) = LABlindDecisionEngine.evaluate(
            usableFeatureCount: top.usableFeatureCount,
            featureCoverage: top.featureCoverage,
            matchRatio: top.matchRatio,
            bestMatchScore: recalcBestScore,
            confidenceMargin: recalcMargin,
            hardFeatureFailures: top.hardFeatureFailures,
            criticalFeatureFailure: top.criticalFeatureFailure,
            thresholds: record.thresholds
        )
        if fp.decision != recalcDecision {
            errors.append("frozen_prediction.decision (\(fp.decision.rawValue)) != recalculated (\(recalcDecision.rawValue)).")
        }
        if fp.thresholdChecks != recalcChecks {
            errors.append("frozen_prediction.threshold_checks does not match dynamic thresholds.")
        }
        if recalcDecision == .match && fp.bestCandidateSampleID != top.candidateSampleID {
            errors.append("MATCH best_candidate_sample_id does not match rank-1 candidate.")
        }

        // 4. Chronological freeze-before-reveal enforcement
        if !record.groundTruth.revealedAfterPredictionFreeze {
            errors.append("ground_truth.revealed_after_prediction_freeze must be true.")
        }
        if let tFrozen = parseISO8601(record.predictionFrozenAt),
           let tRevealed = parseISO8601(record.groundTruth.revealedAt) {
            if tRevealed < tFrozen {
                errors.append("ground_truth.revealed_at precedes prediction_frozen_at.")
            }
        } else {
            errors.append("Invalid ISO-8601 timestamp in prediction_frozen_at or ground_truth.revealed_at.")
        }

        // 5. Independently recalculate validation_result
        let expectedVR = LABlindDecisionEngine.deriveValidationResult(
            decision: recalcDecision,
            bestCandidateSampleID: fp.bestCandidateSampleID,
            libraryMembership: record.groundTruth.libraryMembership,
            trueSampleID: record.groundTruth.trueSampleID
        )
        if record.validationResult != expectedVR {
            errors.append("validation_result does not match recalculated blind outcome.")
        }

        let scoresByID = Dictionary(
            sorted.map { ($0.candidateSampleID, $0.overallMatchScore) },
            uniquingKeysWith: { first, _ in first }
        )
        let hardByID = Dictionary(
            sorted.map { ($0.candidateSampleID, $0.hardFeatureFailures) },
            uniquingKeysWith: { first, _ in first }
        )
        let semPass = errors.isEmpty
        return LABlindSemanticValidationReport(
            semanticPass: semPass,
            scientificIdentificationPass: semPass && expectedVR.validationStatus == .pass,
            recalculatedCandidateScores: scoresByID,
            recalculatedHardFailures: hardByID,
            recalculatedBestScore: recalcBestScore,
            recalculatedSecondScore: recalcSecondScore,
            recalculatedConfidenceMargin: recalcMargin,
            recalculatedDecision: recalcDecision,
            recalculatedValidationResult: expectedVR,
            errors: errors
        )
    }

    private static func parseISO8601(_ value: String) -> Date? {
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFractional.date(from: value) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: value)
    }
}

// MARK: - Section 4 Whole-Study Acceptance Evaluator

public struct LABlindStudyAcceptanceReport: Equatable, Sendable {
    public let studyPass: Bool
    public let correctIdentificationRate: Double
    public let wrongIdentificationRate: Double
    public let outOfLibraryFalseMatchRate: Double
    public let inconclusiveRate: Double
    public let missingLibraryLiquids: [String]
    public let leakedAcquisitionIDs: [String]
    public let thresholdsUnchanged: Bool
    public let allFrozenBeforeReveal: Bool
    public let failedGates: [String]
}

public enum LABlindStudyAcceptanceEvaluator {
    public static func evaluate(
        records: [LABlindValidationRecord],
        expectedLibrarySamples: [String],
        trainingAcquisitionIDs: Set<String> = []
    ) -> LABlindStudyAcceptanceReport {
        guard !records.isEmpty else {
            return LABlindStudyAcceptanceReport(
                studyPass: false,
                correctIdentificationRate: 0,
                wrongIdentificationRate: 0,
                outOfLibraryFalseMatchRate: 0,
                inconclusiveRate: 0,
                missingLibraryLiquids: expectedLibrarySamples,
                leakedAcquisitionIDs: [],
                thresholdsUnchanged: false,
                allFrozenBeforeReveal: false,
                failedGates: ["EMPTY_STUDY_RECORDS"]
            )
        }

        let inLib = records.filter { $0.groundTruth.libraryMembership == .inLibrary }
        let ool = records.filter { $0.groundTruth.libraryMembership == .outOfLibrary }

        let correctIn = inLib.filter { $0.validationResult.validationStatus == .pass }.count
        let wrongIn = inLib.filter { $0.validationResult.validationStatus == .failWrongIdentification }.count
        let falseMatchOOL = ool.filter { $0.validationResult.validationStatus == .failFalseMatch }.count
        let inconclusive = records.filter {
            switch $0.validationResult.validationStatus {
            case .inconclusiveAmbiguous, .inconclusiveInsufficientData, .inconclusivePossibleMatch:
                return true
            default:
                return false
            }
        }.count

        let correctRate = inLib.isEmpty ? 0.0 : Double(correctIn) / Double(inLib.count)
        let wrongRate = inLib.isEmpty ? 0.0 : Double(wrongIn) / Double(inLib.count)
        let oolFalseRate = ool.isEmpty ? 0.0 : Double(falseMatchOOL) / Double(ool.count)
        let inconclusiveRate = Double(inconclusive) / Double(records.count)

        let presentInLib = Set(inLib.compactMap { $0.groundTruth.trueSampleID })
        let missingLiquids = Set(expectedLibrarySamples).subtracting(presentInLib).sorted()

        var leaked: [String] = []
        if !trainingAcquisitionIDs.isEmpty {
            for rec in records {
                for acq in rec.unknownSample.acquisitions where trainingAcquisitionIDs.contains(acq.acquisitionID) {
                    leaked.append(acq.acquisitionID)
                }
            }
        }

        let firstThresholds = records[0].thresholds
        let thresholdsUnchanged = records.allSatisfy { $0.thresholds == firstThresholds }

        let allSemanticallyValidAndFrozen = records.allSatisfy { rec in
            let rep = LABlindSemanticValidator.validate(rec)
            return rep.semanticPass
        }

        var failedGates: [String] = []
        if correctRate < 0.90 - 1e-12 { failedGates.append("correct_identification_rate_ge_0.90") }
        if wrongRate > 0.05 + 1e-12 { failedGates.append("wrong_identification_rate_le_0.05") }
        if oolFalseRate > 0.05 + 1e-12 { failedGates.append("out_of_library_false_match_rate_le_0.05") }
        if inconclusiveRate > 0.15 + 1e-12 { failedGates.append("inconclusive_rate_le_0.15") }
        if !missingLiquids.isEmpty { failedGates.append("every_library_liquid_present") }
        if !leaked.isEmpty { failedGates.append("zero_train_test_acquisition_leakage") }
        if !thresholdsUnchanged { failedGates.append("thresholds_unchanged_across_study") }
        if !allSemanticallyValidAndFrozen { failedGates.append("every_prediction_frozen_and_semantically_valid") }

        return LABlindStudyAcceptanceReport(
            studyPass: failedGates.isEmpty,
            correctIdentificationRate: correctRate,
            wrongIdentificationRate: wrongRate,
            outOfLibraryFalseMatchRate: oolFalseRate,
            inconclusiveRate: inconclusiveRate,
            missingLibraryLiquids: missingLiquids,
            leakedAcquisitionIDs: leaked,
            thresholdsUnchanged: thresholdsUnchanged,
            allFrozenBeforeReveal: allSemanticallyValidAndFrozen,
            failedGates: failedGates
        )
    }
}
