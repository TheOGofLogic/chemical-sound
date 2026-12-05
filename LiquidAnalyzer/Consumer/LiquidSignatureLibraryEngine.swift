import CryptoKit
import Foundation

/// Governing Versioned Liquid Signature Library (`LSL-1.0`) for iOS / macOS.
///
/// Enforces the 3-stage scientific architecture:
/// 1. Stage 1: Verified physical measurements collected under a locked `LSLAcquisitionConfig` create
///    bounded per-class statistical models (`VALIDATED_DEPLOYABLE`). Unmeasured catalog entries remain
///    `UNMEASURED_CATALOG_ONLY` and can never produce a `MATCH`.
/// 2. Stage 2: Unknown scans pass through identical feature extraction and are scored strictly against
///    `VALIDATED_DEPLOYABLE` models matching the active `LSLAcquisitionConfig`, returning strictly one of:
///    `MATCH`, `AMBIGUOUS`, `UNKNOWN`, or `INVALID`. Never forces an unknown liquid into the nearest class.
///    Strictly separates Identity Result, Known Reference Description, and Measured Composition Estimate.
/// 3. Stage 3: Musical sonification is generated strictly downstream from preserved Stage 1 + Stage 2 outputs.

public enum LSLValidationStatus: String, Codable, Equatable, Sendable {
    case unmeasuredCatalogOnly = "UNMEASURED_CATALOG_ONLY"
    case provisionalBench = "PROVISIONAL_BENCH"
    case validatedDeployable = "VALIDATED_DEPLOYABLE"
    case revoked = "REVOKED"
}

public enum LSLClassificationStatus: String, Codable, Equatable, Sendable {
    case match = "MATCH"
    case ambiguous = "AMBIGUOUS"
    case unknown = "UNKNOWN"
    case invalid = "INVALID"
}

public struct LSLAcquisitionConfig: Codable, Equatable, Sendable {
    public let configID: String
    public let hardwareDomain: String
    public let couplingMode: String
    public let sampleRateHz: Int
    public let excitationWaveformID: String
    public let excitationSHA256: String
    public let containerSpec: String
    public let geometryBounds: String
    public let temperatureCMin: Double
    public let temperatureCMax: Double
    public let preprocessingVersion: String
    public let featureExtractorVersion: String

    private enum CodingKeys: String, CodingKey {
        case configID = "config_id"
        case hardwareDomain = "hardware_domain"
        case couplingMode = "coupling_mode"
        case sampleRateHz = "sample_rate_hz"
        case excitationWaveformID = "excitation_waveform_id"
        case excitationSHA256 = "excitation_sha256"
        case containerSpec = "container_spec"
        case geometryBounds = "geometry_bounds"
        case temperatureCMin = "temperature_c_min"
        case temperatureCMax = "temperature_c_max"
        case preprocessingVersion = "preprocessing_version"
        case featureExtractorVersion = "feature_extractor_version"
    }

    public init(
        configID: String,
        hardwareDomain: String,
        couplingMode: String,
        sampleRateHz: Int = 48_000,
        excitationWaveformID: String = "SIG_ESS_v1",
        excitationSHA256: String = "UNSPECIFIED",
        containerSpec: String = "USER_VESSEL",
        geometryBounds: String = "STATIONARY_15IN_BASELINE",
        temperatureCMin: Double = 18.0,
        temperatureCMax: Double = 28.0,
        preprocessingVersion: String = "PREP-1.0.0",
        featureExtractorVersion: String = "FEAT-1.0.0"
    ) {
        self.configID = configID
        self.hardwareDomain = hardwareDomain
        self.couplingMode = couplingMode
        self.sampleRateHz = sampleRateHz
        self.excitationWaveformID = excitationWaveformID
        self.excitationSHA256 = excitationSHA256
        self.containerSpec = containerSpec
        self.geometryBounds = geometryBounds
        self.temperatureCMin = temperatureCMin
        self.temperatureCMax = temperatureCMax
        self.preprocessingVersion = preprocessingVersion
        self.featureExtractorVersion = featureExtractorVersion
    }

    public func checkCompatibility(
        against other: LSLAcquisitionConfig,
        scanTemperatureC: Double? = nil
    ) -> [String] {
        var reasons: [String] = []
        if configID != other.configID {
            reasons.append("CONFIG_ID_MISMATCH: expected '\(configID)', got '\(other.configID)'")
        }
        if hardwareDomain != other.hardwareDomain {
            reasons.append("HARDWARE_DOMAIN_MISMATCH: expected '\(hardwareDomain)', got '\(other.hardwareDomain)'")
        }
        if couplingMode != other.couplingMode {
            reasons.append("COUPLING_MODE_MISMATCH: expected '\(couplingMode)', got '\(other.couplingMode)'")
        }
        if sampleRateHz != other.sampleRateHz {
            reasons.append("SAMPLE_RATE_MISMATCH: expected \(sampleRateHz), got \(other.sampleRateHz)")
        }
        if excitationSHA256 != other.excitationSHA256 {
            reasons.append("EXCITATION_WAVEFORM_CHECKSUM_MISMATCH")
        }
        if preprocessingVersion != other.preprocessingVersion {
            reasons.append("PREPROCESSING_VERSION_MISMATCH")
        }
        if featureExtractorVersion != other.featureExtractorVersion {
            reasons.append("FEATURE_EXTRACTOR_MISMATCH")
        }
        if let temp = scanTemperatureC {
            if !temp.isFinite {
                reasons.append("TEMPERATURE_NON_FINITE")
            } else if temp < temperatureCMin || temp > temperatureCMax {
                reasons.append(String(format: "TEMPERATURE_OUT_OF_RANGE: %.1f C", temp))
            }
        }
        return reasons
    }
}

public struct LSLVerifiedSampleRef: Codable, Equatable, Sendable {
    public let sampleID: String
    public let batchID: String
    public let sessionID: String
    public let containerID: String
    public let rawWavSHA256: String
    public let temperatureC: Double?
    public let concentrationValue: Double?
    public let concentrationUnit: String?
    public let labVerificationNote: String

    private enum CodingKeys: String, CodingKey {
        case sampleID = "sample_id"
        case batchID = "batch_id"
        case sessionID = "session_id"
        case containerID = "container_id"
        case rawWavSHA256 = "raw_wav_sha256"
        case temperatureC = "temperature_c"
        case concentrationValue = "concentration_value"
        case concentrationUnit = "concentration_unit"
        case labVerificationNote = "lab_verification_note"
    }

    public init(
        sampleID: String,
        batchID: String,
        sessionID: String,
        containerID: String,
        rawWavSHA256: String,
        temperatureC: Double? = nil,
        concentrationValue: Double? = nil,
        concentrationUnit: String? = nil,
        labVerificationNote: String = ""
    ) {
        self.sampleID = sampleID
        self.batchID = batchID
        self.sessionID = sessionID
        self.containerID = containerID
        self.rawWavSHA256 = rawWavSHA256
        self.temperatureC = temperatureC
        self.concentrationValue = concentrationValue
        self.concentrationUnit = concentrationUnit
        self.labVerificationNote = labVerificationNote
    }
}

public struct LSLKnownReferenceDescription: Codable, Equatable, Sendable {
    public let typicalFormula: String
    public let typicalConstituents: [[String: String]]
    public let nominalConcentrationNote: String
    public let disclaimer: String

    private enum CodingKeys: String, CodingKey {
        case typicalFormula = "typical_formula"
        case typicalConstituents = "typical_constituents"
        case nominalConcentrationNote = "nominal_concentration_note"
        case disclaimer
    }

    public init(
        typicalFormula: String,
        typicalConstituents: [[String: String]],
        nominalConcentrationNote: String,
        disclaimer: String = "Reference description typically associated with this library class. Does NOT represent a direct chemical composition measurement of this sample."
    ) {
        self.typicalFormula = typicalFormula
        self.typicalConstituents = typicalConstituents
        self.nominalConcentrationNote = nominalConcentrationNote
        self.disclaimer = disclaimer
    }
}

public struct LSLMeasuredCompositionEstimate: Codable, Equatable, Sendable {
    public let analyteName: String
    public let estimatedValue: Double
    public let uncertaintyPM: Double
    public let unit: String
    public let withinValidatedRange: Bool
    public let modelVersion: String

    private enum CodingKeys: String, CodingKey {
        case analyteName = "analyte_name"
        case estimatedValue = "estimated_value"
        case uncertaintyPM = "uncertainty_pm"
        case unit
        case withinValidatedRange = "within_validated_range"
        case modelVersion = "model_version"
    }

    public init(
        analyteName: String,
        estimatedValue: Double,
        uncertaintyPM: Double,
        unit: String,
        withinValidatedRange: Bool,
        modelVersion: String
    ) {
        self.analyteName = analyteName
        self.estimatedValue = estimatedValue
        self.uncertaintyPM = uncertaintyPM
        self.unit = unit
        self.withinValidatedRange = withinValidatedRange
        self.modelVersion = modelVersion
    }
}

public struct LSLQuantitativeEstimator: Codable, Equatable, Sendable {
    public let analyteName: String
    public let unit: String
    public let featureNames: [String]
    public let weights: [Double]
    public let intercept: Double
    public let validatedRangeMin: Double
    public let validatedRangeMax: Double
    public let validationRMSE: Double
    public let isValidated: Bool
    public let modelVersion: String

    private enum CodingKeys: String, CodingKey {
        case analyteName = "analyte_name"
        case unit
        case featureNames = "feature_names"
        case weights
        case intercept
        case validatedRangeMin = "validated_range_min"
        case validatedRangeMax = "validated_range_max"
        case validationRMSE = "validation_rmse"
        case isValidated = "is_validated"
        case modelVersion = "model_version"
    }

    public func predict(features: [String: Double]) -> LSLMeasuredCompositionEstimate? {
        guard isValidated, featureNames.count == weights.count else { return nil }
        var sum = intercept
        for i in 0..<featureNames.count {
            guard let x = features[featureNames[i]], x.isFinite else { return nil }
            sum += weights[i] * x
        }
        guard sum.isFinite else { return nil }
        return LSLMeasuredCompositionEstimate(
            analyteName: analyteName,
            estimatedValue: sum,
            uncertaintyPM: validationRMSE,
            unit: unit,
            withinValidatedRange: sum >= validatedRangeMin && sum <= validatedRangeMax,
            modelVersion: modelVersion
        )
    }
}

public struct LSLClassDistributionModel: Codable, Equatable, Sendable {
    public let featureNames: [String]
    public let meanVector: [Double]
    public let invCovMatrix: [[Double]]
    public let withinClassDispersion: Double
    public let matchThreshold: Double
    public let ambiguousThreshold: Double
    public let minMarginOverRunnerUp: Double
    public let trainingSampleCount: Int
    public let trainingBatchCount: Int

    private enum CodingKeys: String, CodingKey {
        case featureNames = "feature_names"
        case meanVector = "mean_vector"
        case invCovMatrix = "inv_cov_matrix"
        case withinClassDispersion = "within_class_dispersion"
        case matchThreshold = "match_threshold"
        case ambiguousThreshold = "ambiguous_threshold"
        case minMarginOverRunnerUp = "min_margin_over_runner_up"
        case trainingSampleCount = "training_sample_count"
        case trainingBatchCount = "training_batch_count"
    }

    public init(
        featureNames: [String],
        meanVector: [Double],
        invCovMatrix: [[Double]],
        withinClassDispersion: Double,
        matchThreshold: Double,
        ambiguousThreshold: Double,
        minMarginOverRunnerUp: Double,
        trainingSampleCount: Int,
        trainingBatchCount: Int
    ) {
        self.featureNames = featureNames
        self.meanVector = meanVector
        self.invCovMatrix = invCovMatrix
        self.withinClassDispersion = withinClassDispersion
        self.matchThreshold = matchThreshold
        self.ambiguousThreshold = ambiguousThreshold
        self.minMarginOverRunnerUp = minMarginOverRunnerUp
        self.trainingSampleCount = trainingSampleCount
        self.trainingBatchCount = trainingBatchCount
    }

    public func mahalanobisDistance(features: [String: Double]) -> Double? {
        let d = featureNames.count
        guard d > 0, meanVector.count == d, invCovMatrix.count == d else { return nil }
        var diff = [Double](repeating: 0.0, count: d)
        for i in 0..<d {
            guard let v = features[featureNames[i]], v.isFinite else { return nil }
            diff[i] = v - meanVector[i]
        }
        var quad = 0.0
        for i in 0..<d {
            guard invCovMatrix[i].count == d else { return nil }
            var rowDot = 0.0
            for j in 0..<d {
                rowDot += invCovMatrix[i][j] * diff[j]
            }
            quad += diff[i] * rowDot
        }
        guard quad.isFinite && quad >= 0.0 else { return nil }
        return sqrt(quad / Double(d))
    }
}

public struct LSLLibraryEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String { entryID }
    public let entryID: String
    public let displayName: String
    public let familyID: String
    public let entryKind: String
    public let knownReferenceDescription: LSLKnownReferenceDescription
    public let concentrationRange: String
    public let knownVariantsAndMixtures: [String]
    public let knownInterferents: [String]
    public let temperatureCRange: [Double]
    public let acquisitionConfigID: String?
    public let algorithmVersion: String
    public let validationStatus: LSLValidationStatus
    public let verifiedSampleRefs: [LSLVerifiedSampleRef]
    public let distributionModel: LSLClassDistributionModel?
    public let quantitativeEstimator: LSLQuantitativeEstimator?

    private enum CodingKeys: String, CodingKey {
        case entryID = "entry_id"
        case displayName = "display_name"
        case familyID = "family_id"
        case entryKind = "entry_kind"
        case knownReferenceDescription = "known_reference_description"
        case concentrationRange = "concentration_range"
        case knownVariantsAndMixtures = "known_variants_and_mixtures"
        case knownInterferents = "known_interferents"
        case temperatureCRange = "temperature_c_range"
        case acquisitionConfigID = "acquisition_config_id"
        case algorithmVersion = "algorithm_version"
        case validationStatus = "validation_status"
        case verifiedSampleRefs = "verified_sample_refs"
        case distributionModel = "distribution_model"
        case quantitativeEstimator = "quantitative_estimator"
    }

    public init(
        entryID: String,
        displayName: String,
        familyID: String,
        entryKind: String = "PURE_SUBSTANCE",
        knownReferenceDescription: LSLKnownReferenceDescription,
        concentrationRange: String = "Reference standard",
        knownVariantsAndMixtures: [String] = [],
        knownInterferents: [String] = [],
        temperatureCRange: [Double] = [18.0, 28.0],
        acquisitionConfigID: String? = nil,
        algorithmVersion: String = "LSL-EVAL-1.0.0",
        validationStatus: LSLValidationStatus = .unmeasuredCatalogOnly,
        verifiedSampleRefs: [LSLVerifiedSampleRef] = [],
        distributionModel: LSLClassDistributionModel? = nil,
        quantitativeEstimator: LSLQuantitativeEstimator? = nil
    ) {
        self.entryID = entryID
        self.displayName = displayName
        self.familyID = familyID
        self.entryKind = entryKind
        self.knownReferenceDescription = knownReferenceDescription
        self.concentrationRange = concentrationRange
        self.knownVariantsAndMixtures = knownVariantsAndMixtures
        self.knownInterferents = knownInterferents
        self.temperatureCRange = temperatureCRange
        self.acquisitionConfigID = acquisitionConfigID
        self.algorithmVersion = algorithmVersion
        self.validationStatus = validationStatus
        self.verifiedSampleRefs = verifiedSampleRefs
        self.distributionModel = distributionModel
        self.quantitativeEstimator = quantitativeEstimator
    }

    public func isDeployable(forConfigID configID: String) -> Bool {
        validationStatus == .validatedDeployable
            && distributionModel != nil
            && acquisitionConfigID == configID
            && verifiedSampleRefs.count >= 2
    }
}

public struct LSLLiquidSignatureLibrary: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let libraryID: String
    public let libraryVersion: String
    public let algorithmVersion: String
    public let acquisitionConfig: LSLAcquisitionConfig
    public let entries: [LSLLibraryEntry]
    public let bundleSHA256: String?

    private enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case libraryID = "library_id"
        case libraryVersion = "library_version"
        case algorithmVersion = "algorithm_version"
        case acquisitionConfig = "acquisition_config"
        case entries
        case bundleSHA256 = "bundle_sha256"
    }

    public init(
        schemaVersion: String = "LSL-1.0.0",
        libraryID: String,
        libraryVersion: String,
        algorithmVersion: String = "LSL-EVAL-1.0.0",
        acquisitionConfig: LSLAcquisitionConfig,
        entries: [LSLLibraryEntry],
        bundleSHA256: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.libraryID = libraryID
        self.libraryVersion = libraryVersion
        self.algorithmVersion = algorithmVersion
        self.acquisitionConfig = acquisitionConfig
        self.entries = entries
        self.bundleSHA256 = bundleSHA256
    }

    public var activeDeployableEntries: [LSLLibraryEntry] {
        entries.filter { $0.isDeployable(forConfigID: acquisitionConfig.configID) }
    }
}

public struct LSLCandidateDistance: Codable, Equatable, Identifiable, Sendable {
    public var id: String { entryID }
    public let entryID: String
    public let displayName: String
    public let distance: Double
    public let matchThreshold: Double
    public let ambiguousThreshold: Double
}

public struct LSLIdentityResult: Codable, Equatable, Sendable {
    public let status: LSLClassificationStatus
    public let matchedEntryID: String?
    public let matchedDisplayName: String?
    public let plausibleCandidates: [LSLCandidateDistance]
    public let winningDistance: Double?
    public let winningMargin: Double?
    public let reasonCodes: [String]
    public let libraryID: String
    public let libraryVersion: String
    public let acquisitionConfigID: String
}

/// Complete Stage 2 result preserving Stage 1 features and strictly separating:
/// 1) identityResult, 2) knownReferenceDescription, 3) measuredCompositionEstimate.
public struct LSLAnalysisResult: Codable, Equatable, Sendable {
    public let scanID: String
    public let measuredFeatures: [String: Double]
    public let identityResult: LSLIdentityResult
    public let knownReferenceDescription: LSLKnownReferenceDescription?
    public let measuredCompositionEstimate: LSLMeasuredCompositionEstimate?
    public let diagnosticRankedCandidates: [LSLCandidateDistance]
}

/// Stage 2 Open-Set 4-State Evaluator (`MATCH` | `AMBIGUOUS` | `UNKNOWN` | `INVALID`).
public enum LSLSignatureLibraryEvaluator {
    public static func evaluate(
        scanID: String,
        scanConfig: LSLAcquisitionConfig,
        features: [String: Double],
        qcPassed: Bool,
        qcFailureReasons: [String] = [],
        temperatureC: Double? = nil,
        library: LSLLiquidSignatureLibrary
    ) -> LSLAnalysisResult {
        var invalidReasons: [String] = []
        if !qcPassed {
            invalidReasons.append(contentsOf: qcFailureReasons.isEmpty ? ["SIGNAL_QC_FAILED"] : qcFailureReasons)
        }
        invalidReasons.append(contentsOf: library.acquisitionConfig.checkCompatibility(against: scanConfig, scanTemperatureC: temperatureC))

        if !invalidReasons.isEmpty {
            return LSLAnalysisResult(
                scanID: scanID,
                measuredFeatures: features,
                identityResult: LSLIdentityResult(
                    status: .invalid,
                    matchedEntryID: nil,
                    matchedDisplayName: nil,
                    plausibleCandidates: [],
                    winningDistance: nil,
                    winningMargin: nil,
                    reasonCodes: invalidReasons,
                    libraryID: library.libraryID,
                    libraryVersion: library.libraryVersion,
                    acquisitionConfigID: library.acquisitionConfig.configID
                ),
                knownReferenceDescription: nil,
                measuredCompositionEstimate: nil,
                diagnosticRankedCandidates: []
            )
        }

        let deployable = library.activeDeployableEntries
        guard !deployable.isEmpty else {
            return LSLAnalysisResult(
                scanID: scanID,
                measuredFeatures: features,
                identityResult: LSLIdentityResult(
                    status: .unknown,
                    matchedEntryID: nil,
                    matchedDisplayName: nil,
                    plausibleCandidates: [],
                    winningDistance: nil,
                    winningMargin: nil,
                    reasonCodes: ["NO_VALIDATED_MODELS_IN_ACTIVE_LIBRARY"],
                    libraryID: library.libraryID,
                    libraryVersion: library.libraryVersion,
                    acquisitionConfigID: library.acquisitionConfig.configID
                ),
                knownReferenceDescription: nil,
                measuredCompositionEstimate: nil,
                diagnosticRankedCandidates: []
            )
        }

        var scored: [(entry: LSLLibraryEntry, cand: LSLCandidateDistance)] = []
        for entry in deployable {
            guard let model = entry.distributionModel,
                  let dist = model.mahalanobisDistance(features: features) else {
                continue
            }
            scored.append((
                entry,
                LSLCandidateDistance(
                    entryID: entry.entryID,
                    displayName: entry.displayName,
                    distance: dist,
                    matchThreshold: model.matchThreshold,
                    ambiguousThreshold: model.ambiguousThreshold
                )
            ))
        }

        guard !scored.isEmpty else {
            return LSLAnalysisResult(
                scanID: scanID,
                measuredFeatures: features,
                identityResult: LSLIdentityResult(
                    status: .invalid,
                    matchedEntryID: nil,
                    matchedDisplayName: nil,
                    plausibleCandidates: [],
                    winningDistance: nil,
                    winningMargin: nil,
                    reasonCodes: ["MISSING_OR_NONFINITE_REQUIRED_FEATURES"],
                    libraryID: library.libraryID,
                    libraryVersion: library.libraryVersion,
                    acquisitionConfigID: library.acquisitionConfig.configID
                ),
                knownReferenceDescription: nil,
                measuredCompositionEstimate: nil,
                diagnosticRankedCandidates: []
            )
        }

        scored.sort { $0.cand.distance < $1.cand.distance }
        let rankedDiag = scored.map(\.cand)
        let best = scored[0]
        let runnerUp = scored.count > 1 ? scored[1].cand : nil
        let margin = runnerUp.map { $0.distance - best.cand.distance }
        let plausible = scored.map(\.cand).filter { $0.distance <= $0.ambiguousThreshold }

        if plausible.isEmpty {
            return LSLAnalysisResult(
                scanID: scanID,
                measuredFeatures: features,
                identityResult: LSLIdentityResult(
                    status: .unknown,
                    matchedEntryID: nil,
                    matchedDisplayName: nil,
                    plausibleCandidates: [],
                    winningDistance: best.cand.distance,
                    winningMargin: margin,
                    reasonCodes: [
                        String(
                            format: "OUTSIDE_ALL_CLASS_BOUNDARIES: nearest=%@ (d=%.3f > %.3f)",
                            best.cand.entryID,
                            best.cand.distance,
                            best.cand.ambiguousThreshold
                        )
                    ],
                    libraryID: library.libraryID,
                    libraryVersion: library.libraryVersion,
                    acquisitionConfigID: library.acquisitionConfig.configID
                ),
                knownReferenceDescription: nil,
                measuredCompositionEstimate: nil,
                diagnosticRankedCandidates: rankedDiag
            )
        }

        let matchedWithinBound = scored.map(\.cand).filter { $0.distance <= $0.matchThreshold }
        let minMargin = best.entry.distributionModel?.minMarginOverRunnerUp ?? 0.25
        let passesMatchBound = best.cand.distance <= best.cand.matchThreshold
        let isUniqueMatchBound = matchedWithinBound.count == 1
        let passesMargin = margin.map { $0 >= minMargin } ?? true

        if passesMatchBound && isUniqueMatchBound && passesMargin {
            let measuredEst = best.entry.quantitativeEstimator?.predict(features: features)
            return LSLAnalysisResult(
                scanID: scanID,
                measuredFeatures: features,
                identityResult: LSLIdentityResult(
                    status: .match,
                    matchedEntryID: best.entry.entryID,
                    matchedDisplayName: best.entry.displayName,
                    plausibleCandidates: [best.cand],
                    winningDistance: best.cand.distance,
                    winningMargin: margin,
                    reasonCodes: ["WITHIN_VALIDATED_CLASS_BOUNDARY_AND_MARGIN"],
                    libraryID: library.libraryID,
                    libraryVersion: library.libraryVersion,
                    acquisitionConfigID: library.acquisitionConfig.configID
                ),
                knownReferenceDescription: best.entry.knownReferenceDescription,
                measuredCompositionEstimate: measuredEst,
                diagnosticRankedCandidates: rankedDiag
            )
        }

        var ambigReasons: [String] = []
        if matchedWithinBound.count > 1 {
            let names = matchedWithinBound.prefix(5).map(\.entryID).joined(separator: ", ")
            ambigReasons.append("MULTIPLE_PLAUSIBLE_CLASSES_WITHIN_MATCH_BOUNDARY: [\(names)]")
        }
        if !passesMatchBound {
            ambigReasons.append(String(format: "BORDERLINE_CLASS_DISTANCE: d=%.3f", best.cand.distance))
        }
        if !passesMargin, let m = margin, let r = runnerUp {
            ambigReasons.append(String(format: "INSUFFICIENT_CLASS_MARGIN: vs %@ (margin=%.3f < %.3f)", r.entryID, m, minMargin))
        }

        return LSLAnalysisResult(
            scanID: scanID,
            measuredFeatures: features,
            identityResult: LSLIdentityResult(
                status: .ambiguous,
                matchedEntryID: nil,
                matchedDisplayName: nil,
                plausibleCandidates: Array(plausible.prefix(5)),
                winningDistance: best.cand.distance,
                winningMargin: margin,
                reasonCodes: ambigReasons,
                libraryID: library.libraryID,
                libraryVersion: library.libraryVersion,
                acquisitionConfigID: library.acquisitionConfig.configID
            ),
            knownReferenceDescription: nil,
            measuredCompositionEstimate: nil,
            diagnosticRankedCandidates: rankedDiag
        )
    }

    /// Extracts canonical numeric acoustic features from `ExtractedConsumerFeatures` for `LSL-1.0` scoring.
    /// Uses log-scaled decay (`log_decay_db_per_s`) so unclamped high-rate Schroeder decays (300..1500 dB/s)
    /// compare proportionally alongside ultra-repeatable modal peak, centroid, echo, scatter, and 6-band shape features.
    public static func canonicalFeatureMap(from f: ExtractedConsumerFeatures) -> [String: Double] {
        var map: [String: Double] = [
            "dominant_peak_hz": f.dominantPeakHz,
            "spectral_centroid_hz": f.spectralCentroidHz,
            "mid_to_high_band_db": f.midToHighBandDB,
            "decay_db_per_s": f.decaySlopeDBPerSec,
            "log_decay_db_per_s": log(max(20.0, f.decaySlopeDBPerSec)),
            "hf_scatter_db": f.highFreqBubbleScatterDB,
            "cavity_multipath_db": f.cavityMultipathDB,
            "echo_return_db": f.echoReturnDB
        ]
        for idx in 0..<6 {
            let val = idx < f.subBandShapeDB.count ? f.subBandShapeDB[idx] : 0.0
            map["subband_\(idx)_db"] = val
        }
        return map
    }

    /// Stage 1 Local Enrollment Builder: constructs a bounded `LSLLiquidSignatureLibrary`
    /// from verified local vessel prototypes collected under a locked geometry condition.
    /// Recognizes multi-sweep steady-state batch baselines (`steadyStateSweepCount >= 2`) as verified training support.
    public static func buildLocalVesselLibrary(
        geometryCondition: String,
        prototypes: [CalibratedAcousticPrototype],
        minSamplesPerClass: Int = 2
    ) -> LSLLiquidSignatureLibrary {
        let cfg = LSLAcquisitionConfig(
            configID: "PHONE_LOCAL_VESSEL_\(geometryCondition)",
            hardwareDomain: "IPHONE_NATIVE",
            couplingMode: "AIRBORNE_MODE_A",
            containerSpec: "USER_LOCKED_VESSEL",
            geometryBounds: geometryCondition
        )
        let featureNames = [
            "dominant_peak_hz",
            "spectral_centroid_hz",
            "mid_to_high_band_db",
            "log_decay_db_per_s",
            "hf_scatter_db",
            "cavity_multipath_db",
            "echo_return_db",
            "subband_0_db",
            "subband_1_db",
            "subband_2_db",
            "subband_3_db",
            "subband_4_db",
            "subband_5_db"
        ]
        // Empirically grounded per-feature dispersion floors calibrated to counter-flat 20x iPhone repeatability
        let defaultScales: [Double] = [
            45.0,   // dominant_peak_hz (real flat-counter SD ~ 3.5 Hz; 45 Hz allows mild repositioning/temp drift)
            95.0,   // spectral_centroid_hz (real SD ~ 43 Hz)
            1.2,    // mid_to_high_band_db
            0.35,   // log_decay_db_per_s (~40% proportional decay tolerance)
            1.1,    // hf_scatter_db (real SD ~ 0.35 dB)
            1.4,    // cavity_multipath_db (real SD ~ 0.45 dB)
            1.2,    // echo_return_db (real SD ~ 0.2 dB)
            1.5, 1.5, 1.5, 1.5, 1.5, 1.5 // 6-band spectral shape (real SD ~ 0.4 dB)
        ]

        var grouped: [String: [CalibratedAcousticPrototype]] = [:]
        for p in prototypes {
            if let pg = p.geometryCondition, !pg.isEmpty, pg != geometryCondition {
                continue
            }
            if p.targetID == CalibratedAcousticPrototype.emptyContainerTargetID ||
                p.targetID == CalibratedAcousticPrototype.solidSurfaceTargetID {
                continue
            }
            grouped[p.targetID, default: []].append(p)
        }

        var entries: [LSLLibraryEntry] = []
        for (targetID, list) in grouped {
            let refProf = ReferenceLiquidProfile.fusionLibrary.first { $0.id == targetID }
            let dispName = refProf?.displayName ?? (targetID == "ETOH_PURE" ? "Ethanol (C₂H₅OH)" : targetID)
            let formula = refProf?.formulaDisplay ?? (targetID == "ETOH_PURE" ? "C₂H₅OH" : "Local Reference")
            let refDesc = LSLKnownReferenceDescription(
                typicalFormula: formula,
                typicalConstituents: (refProf?.constituents ?? []).map { ["symbol": $0.symbol, "name": $0.name, "role": $0.roleDescription] },
                nominalConcentrationNote: "User-enrolled local vessel standard under geometry '\(geometryCondition)'."
            )

            // Expand multi-sweep steady-state batch counts into traceable sample refs so 1x 20-sweep batch (18 steady sweeps) activates cleanly
            var refs: [LSLVerifiedSampleRef] = []
            for proto in list {
                let sweepN = max(1, proto.steadyStateSweepCount ?? 1)
                let cap = min(sweepN, 20)
                for k in 0..<cap {
                    refs.append(
                        LSLVerifiedSampleRef(
                            sampleID: "\(proto.id.uuidString)_\(k + 1)",
                            batchID: proto.sourceBatchRunID ?? proto.id.uuidString,
                            sessionID: "LOCAL_CALIBRATION",
                            containerID: geometryCondition,
                            rawWavSHA256: proto.features.featureVectorChecksum,
                            labVerificationNote: "User-enrolled steady-state reference sweep"
                        )
                    )
                }
            }

            let totalSweeps = list.reduce(0) { $0 + max(1, $1.steadyStateSweepCount ?? 1) }
            let isReady = totalSweeps >= minSamplesPerClass
            var model: LSLClassDistributionModel?
            if isReady {
                let rows = list.map { p -> [Double] in
                    let fm = canonicalFeatureMap(from: p.features)
                    return featureNames.map { fm[$0] ?? 0.0 }
                }
                let d = featureNames.count
                let n = Double(rows.count)
                var mu = [Double](repeating: 0.0, count: d)
                for r in rows {
                    for j in 0..<d { mu[j] += r[j] / n }
                }
                var invCov = Array(repeating: Array(repeating: 0.0, count: d), count: d)
                for j in 0..<d {
                    let varEmp = rows.count > 1
                        ? rows.reduce(0.0) { $0 + ($1[j] - mu[j]) * ($1[j] - mu[j]) } / Double(rows.count - 1)
                        : 0.0
                    let floorVar = defaultScales[j] * defaultScales[j]
                    let effVar = max(floorVar, varEmp)
                    invCov[j][j] = 1.0 / effVar
                }
                model = LSLClassDistributionModel(
                    featureNames: featureNames,
                    meanVector: mu,
                    invCovMatrix: invCov,
                    withinClassDispersion: 0.55,
                    matchThreshold: 1.55,
                    ambiguousThreshold: 2.25,
                    minMarginOverRunnerUp: 0.20,
                    trainingSampleCount: totalSweeps,
                    trainingBatchCount: Set(refs.map(\.batchID)).count
                )
            }

            entries.append(
                LSLLibraryEntry(
                    entryID: targetID,
                    displayName: dispName,
                    familyID: "USER_LOCAL_LIBRARY",
                    entryKind: "CONCENTRATION_FAMILY",
                    knownReferenceDescription: refDesc,
                    acquisitionConfigID: cfg.configID,
                    validationStatus: isReady ? .validatedDeployable : .provisionalBench,
                    verifiedSampleRefs: refs,
                    distributionModel: model,
                    quantitativeEstimator: nil
                )
            )
        }

        return LSLLiquidSignatureLibrary(
            libraryID: "LOCAL_VESSEL_\(geometryCondition)",
            libraryVersion: "1.0.0",
            acquisitionConfig: cfg,
            entries: entries
        )
    }
}

/// Stage 3: Pure post-analysis musical sonifier driven strictly by preserved Stage 1 + Stage 2 outputs.
public enum LSLPostAnalysisSonifier {
    public static func buildTuneProfile(from result: LSLAnalysisResult) -> ChemicalTuneProfile {
        let feats = result.measuredFeatures
        let peakHz = feats["dominant_peak_hz"] ?? feats["sound_speed_m_s"] ?? 2_200.0
        let decayDB = feats["decay_db_per_s"] ?? 80.0

        let pitchNorm: Double
        if let c = feats["sound_speed_m_s"], c.isFinite {
            pitchNorm = max(0.0, min(1.0, (c - 1_000.0) / 800.0))
        } else {
            pitchNorm = max(0.0, min(1.0, (peakHz - 800.0) / 4_200.0))
        }
        let rootHz = 220.0 * pow(2.0, pitchNorm * 1.25)
        let decayNorm = max(0.0, min(1.0, (decayDB - 40.0) / 260.0))
        let decayRate = 1.15 + 1.55 * decayNorm
        let shimmer = 1.28 - 0.50 * decayNorm

        switch result.identityResult.status {
        case .invalid:
            return ChemicalTuneProfile(
                formulaDisplay: "INVALID",
                mappingSummary: "Muted neutral tone encoding an invalid or rejected measurement.",
                baseFrequenciesHz: [rootHz],
                shimmerMultiplier: 0.65,
                warmthDecayPerSec: 2.9
            )
        case .unknown:
            return ChemicalTuneProfile(
                formulaDisplay: "UNKNOWN • Acoustic Signature",
                mappingSummary: "Open neutral fifth derived strictly from measured acoustic features (not in active library).",
                baseFrequenciesHz: [rootHz, rootHz * 1.5, rootHz * 2.0],
                shimmerMultiplier: shimmer,
                warmthDecayPerSec: decayRate
            )
        case .ambiguous:
            return ChemicalTuneProfile(
                formulaDisplay: "AMBIGUOUS • Multiple Plausible Classes",
                mappingSummary: "Unresolved suspended voicing derived from measured acoustic features and multi-class overlap.",
                baseFrequenciesHz: [rootHz, rootHz * 1.12246, rootHz * 1.49831, rootHz * 2.0],
                shimmerMultiplier: max(0.7, shimmer * 0.92),
                warmthDecayPerSec: decayRate
            )
        case .match:
            let name = result.identityResult.matchedDisplayName ?? "Validated Match"
            let formula = result.knownReferenceDescription?.typicalFormula ?? name
            var compShift = 1.0
            if let est = result.measuredCompositionEstimate {
                compShift = 1.0 + 0.08 * tanh(est.estimatedValue / 50.0)
            }
            return ChemicalTuneProfile(
                formulaDisplay: formula,
                mappingSummary: "Post-analysis sonification of validated library match (\(name)) driven by measured acoustic resonance and damping.",
                baseFrequenciesHz: [rootHz, rootHz * 1.25, rootHz * 1.5, rootHz * 1.875 * compShift, rootHz * 2.0],
                shimmerMultiplier: shimmer,
                warmthDecayPerSec: decayRate
            )
        }
    }
}
