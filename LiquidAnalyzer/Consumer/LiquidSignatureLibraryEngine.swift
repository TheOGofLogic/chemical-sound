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
    public static let defaultFeatureExtractionVersion = "FEAT-1.2.0-CONTINUOUS"
    public static let defaultMissingValuePolicy = "FAIL_CLOSED_MISSING_REQUIRED"

    public let featureNames: [String]
    public let requiredFeatureNames: [String]
    public let optionalFeatureNames: [String]
    public let featureExtractionVersion: String
    public let missingValuePolicy: String
    public let modelSchemaSHA256: String
    public let hasExplicitFrozenSchema: Bool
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
        case requiredFeatureNames = "required_feature_names"
        case optionalFeatureNames = "optional_feature_names"
        case featureExtractionVersion = "feature_extraction_version"
        case missingValuePolicy = "missing_value_policy"
        case modelSchemaSHA256 = "model_schema_sha256"
        case meanVector = "mean_vector"
        case invCovMatrix = "inv_cov_matrix"
        case withinClassDispersion = "within_class_dispersion"
        case matchThreshold = "match_threshold"
        case ambiguousThreshold = "ambiguous_threshold"
        case minMarginOverRunnerUp = "min_margin_over_runner_up"
        case trainingSampleCount = "training_sample_count"
        case trainingBatchCount = "training_batch_count"
    }

    public static func computeSchemaSHA256(
        requiredFeatureNames: [String],
        optionalFeatureNames: [String],
        featureExtractionVersion: String,
        missingValuePolicy: String
    ) -> String {
        let reqPart = requiredFeatureNames.joined(separator: ",")
        let optPart = optionalFeatureNames.sorted().joined(separator: ",")
        let canonical = "REQ=[\(reqPart)]|OPT=[\(optPart)]|EXT=\(featureExtractionVersion)|POLICY=\(missingValuePolicy)"
        return SHA256.hash(data: Data(canonical.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public init(
        featureNames: [String],
        requiredFeatureNames: [String]? = nil,
        optionalFeatureNames: [String] = [],
        featureExtractionVersion: String = LSLClassDistributionModel.defaultFeatureExtractionVersion,
        missingValuePolicy: String = LSLClassDistributionModel.defaultMissingValuePolicy,
        modelSchemaSHA256: String? = nil,
        hasExplicitFrozenSchema: Bool = true,
        meanVector: [Double],
        invCovMatrix: [[Double]],
        withinClassDispersion: Double,
        matchThreshold: Double,
        ambiguousThreshold: Double,
        minMarginOverRunnerUp: Double,
        trainingSampleCount: Int,
        trainingBatchCount: Int
    ) {
        let req = requiredFeatureNames ?? featureNames
        let expectedDigest = Self.computeSchemaSHA256(
            requiredFeatureNames: req,
            optionalFeatureNames: optionalFeatureNames,
            featureExtractionVersion: featureExtractionVersion,
            missingValuePolicy: missingValuePolicy
        )
        let resolvedDigest = modelSchemaSHA256 ?? expectedDigest
        self.featureNames = featureNames
        self.requiredFeatureNames = req
        self.optionalFeatureNames = optionalFeatureNames
        self.featureExtractionVersion = featureExtractionVersion
        self.missingValuePolicy = missingValuePolicy
        self.modelSchemaSHA256 = resolvedDigest
        self.hasExplicitFrozenSchema = hasExplicitFrozenSchema && (resolvedDigest == expectedDigest)
        self.meanVector = meanVector
        self.invCovMatrix = invCovMatrix
        self.withinClassDispersion = withinClassDispersion
        self.matchThreshold = matchThreshold
        self.ambiguousThreshold = ambiguousThreshold
        self.minMarginOverRunnerUp = minMarginOverRunnerUp
        self.trainingSampleCount = trainingSampleCount
        self.trainingBatchCount = trainingBatchCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedFeatureNames = try c.decode([String].self, forKey: .featureNames)
        let explicitReq = try c.decodeIfPresent([String].self, forKey: .requiredFeatureNames)
        let explicitOpt = try c.decodeIfPresent([String].self, forKey: .optionalFeatureNames) ?? []
        let explicitExt = try c.decodeIfPresent(String.self, forKey: .featureExtractionVersion)
        let explicitPolicy = try c.decodeIfPresent(String.self, forKey: .missingValuePolicy)
        let explicitDigest = try c.decodeIfPresent(String.self, forKey: .modelSchemaSHA256)

        self.featureNames = decodedFeatureNames
        self.requiredFeatureNames = explicitReq ?? decodedFeatureNames
        self.optionalFeatureNames = explicitOpt
        self.featureExtractionVersion = explicitExt ?? Self.defaultFeatureExtractionVersion
        self.missingValuePolicy = explicitPolicy ?? Self.defaultMissingValuePolicy

        let computed = Self.computeSchemaSHA256(
            requiredFeatureNames: self.requiredFeatureNames,
            optionalFeatureNames: self.optionalFeatureNames,
            featureExtractionVersion: self.featureExtractionVersion,
            missingValuePolicy: self.missingValuePolicy
        )
        // Legacy JSON lacking explicit frozen schema fields stays unmigrated (`hasExplicitFrozenSchema == false`)
        if let req = explicitReq,
           let ext = explicitExt,
           let pol = explicitPolicy,
           let digest = explicitDigest,
           !req.isEmpty,
           !ext.isEmpty,
           !pol.isEmpty,
           digest == computed {
            self.modelSchemaSHA256 = digest
            self.hasExplicitFrozenSchema = true
        } else {
            self.modelSchemaSHA256 = explicitDigest ?? ""
            self.hasExplicitFrozenSchema = false
        }

        self.meanVector = try c.decode([Double].self, forKey: .meanVector)
        self.invCovMatrix = try c.decode([[Double]].self, forKey: .invCovMatrix)
        self.withinClassDispersion = try c.decode(Double.self, forKey: .withinClassDispersion)
        self.matchThreshold = try c.decode(Double.self, forKey: .matchThreshold)
        self.ambiguousThreshold = try c.decode(Double.self, forKey: .ambiguousThreshold)
        self.minMarginOverRunnerUp = try c.decode(Double.self, forKey: .minMarginOverRunnerUp)
        self.trainingSampleCount = try c.decode(Int.self, forKey: .trainingSampleCount)
        self.trainingBatchCount = try c.decode(Int.self, forKey: .trainingBatchCount)
    }

    public func mahalanobisDistance(
        features: [String: Double],
        adjustedMeanVector: [Double]? = nil
    ) -> Double? {
        let d = featureNames.count
        let targetMean = adjustedMeanVector ?? meanVector
        guard d > 0, targetMean.count == d, invCovMatrix.count == d else { return nil }
        for reqName in requiredFeatureNames {
            guard let reqVal = features[reqName], reqVal.isFinite else { return nil }
        }
        var diff = [Double](repeating: 0.0, count: d)
        for i in 0..<d {
            guard let v = features[featureNames[i]], v.isFinite else { return nil }
            diff[i] = v - targetMean[i]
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
    public let thermalCompensationModel: ThermalCompensationModel?
    public let validationEvidence: B2AcousticValidationEvidence?
    public let multimodalProvenance: B2MultimodalEvidenceEnvelope?
    public let admissionAuthority: DecisionReferenceAuthority?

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
        case thermalCompensationModel = "thermal_compensation_model"
        case validationEvidence = "validation_evidence"
        case multimodalProvenance = "multimodal_provenance"
        case admissionAuthority = "admission_authority"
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
        quantitativeEstimator: LSLQuantitativeEstimator? = nil,
        thermalCompensationModel: ThermalCompensationModel? = nil,
        validationEvidence: B2AcousticValidationEvidence? = nil,
        multimodalProvenance: B2MultimodalEvidenceEnvelope? = nil,
        admissionAuthority: DecisionReferenceAuthority? = nil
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
        self.thermalCompensationModel = thermalCompensationModel
        self.validationEvidence = validationEvidence
        self.multimodalProvenance = multimodalProvenance
        self.admissionAuthority = admissionAuthority
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.entryID = try c.decode(String.self, forKey: .entryID)
        self.displayName = try c.decode(String.self, forKey: .displayName)
        self.familyID = try c.decode(String.self, forKey: .familyID)
        self.entryKind = try c.decodeIfPresent(String.self, forKey: .entryKind) ?? "PURE_SUBSTANCE"
        self.knownReferenceDescription = try c.decode(LSLKnownReferenceDescription.self, forKey: .knownReferenceDescription)
        self.concentrationRange = try c.decodeIfPresent(String.self, forKey: .concentrationRange) ?? "Reference standard"
        self.knownVariantsAndMixtures = try c.decodeIfPresent([String].self, forKey: .knownVariantsAndMixtures) ?? []
        self.knownInterferents = try c.decodeIfPresent([String].self, forKey: .knownInterferents) ?? []
        self.temperatureCRange = try c.decodeIfPresent([Double].self, forKey: .temperatureCRange) ?? [18.0, 28.0]
        self.acquisitionConfigID = try c.decodeIfPresent(String.self, forKey: .acquisitionConfigID)
        self.algorithmVersion = try c.decodeIfPresent(String.self, forKey: .algorithmVersion) ?? "LSL-EVAL-1.0.0"
        self.validationStatus = try c.decodeIfPresent(LSLValidationStatus.self, forKey: .validationStatus) ?? .unmeasuredCatalogOnly
        self.verifiedSampleRefs = try c.decodeIfPresent([LSLVerifiedSampleRef].self, forKey: .verifiedSampleRefs) ?? []
        self.distributionModel = try c.decodeIfPresent(LSLClassDistributionModel.self, forKey: .distributionModel)
        self.quantitativeEstimator = try c.decodeIfPresent(LSLQuantitativeEstimator.self, forKey: .quantitativeEstimator)
        self.thermalCompensationModel = try c.decodeIfPresent(ThermalCompensationModel.self, forKey: .thermalCompensationModel)
        self.validationEvidence = try c.decodeIfPresent(B2AcousticValidationEvidence.self, forKey: .validationEvidence)
        self.multimodalProvenance = try c.decodeIfPresent(B2MultimodalEvidenceEnvelope.self, forKey: .multimodalProvenance)
        self.admissionAuthority = try c.decodeIfPresent(DecisionReferenceAuthority.self, forKey: .admissionAuthority)
    }

    public func isDeployable(forConfigID configID: String) -> Bool {
        isDeployable(
            forConfigID: configID,
            expectedLibraryVersion: admissionAuthority?.expectedLibraryVersion,
            measurementConditionsCompatible: true
        )
    }

    public func isDeployable(
        forConfigID configID: String,
        expectedLibraryVersion: String?,
        measurementConditionsCompatible: Bool
    ) -> Bool {
        let distinctNonEmptyHashes = Set(
            verifiedSampleRefs
                .map { $0.rawWavSHA256.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
        let passesValidation = validationEvidence?.isQualifiedAndLeakageFree ?? true
        let hasFrozenSchema = distributionModel?.hasExplicitFrozenSchema ?? false
        let authorityOK: Bool = {
            guard let auth = admissionAuthority else { return true }
            return auth.verify(
                forEvaluatedEntryID: entryID,
                requiredLibraryVersion: expectedLibraryVersion
            ).isAuthorized &&
            auth.validationStatusRaw == validationStatus.rawValue &&
            measurementConditionsCompatible
        }()
        return validationStatus == .validatedDeployable
            && !CanonicalReferenceRegistry.isMilkHoldoutExcluded(rawID: entryID, familyID: familyID)
            && distributionModel != nil
            && hasFrozenSchema
            && acquisitionConfigID == configID
            && verifiedSampleRefs.count >= 2
            && distinctNonEmptyHashes.count >= 2
            && passesValidation
            && authorityOK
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
    public let thermalCalibration: ThermalCompensationModel?
    public let enforceTemperatureInsignia: Bool

    private enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case libraryID = "library_id"
        case libraryVersion = "library_version"
        case algorithmVersion = "algorithm_version"
        case acquisitionConfig = "acquisition_config"
        case entries
        case bundleSHA256 = "bundle_sha256"
        case thermalCalibration = "thermal_calibration"
        case enforceTemperatureInsignia = "enforce_temperature_insignia"
    }

    public init(
        schemaVersion: String = "LSL-1.0.0",
        libraryID: String,
        libraryVersion: String,
        algorithmVersion: String = "LSL-EVAL-1.0.0",
        acquisitionConfig: LSLAcquisitionConfig,
        entries: [LSLLibraryEntry],
        bundleSHA256: String? = nil,
        thermalCalibration: ThermalCompensationModel? = nil,
        enforceTemperatureInsignia: Bool = false
    ) {
        self.schemaVersion = schemaVersion
        self.libraryID = libraryID
        self.libraryVersion = libraryVersion
        self.algorithmVersion = algorithmVersion
        self.acquisitionConfig = acquisitionConfig
        self.entries = entries
        self.bundleSHA256 = bundleSHA256
        self.thermalCalibration = thermalCalibration
        self.enforceTemperatureInsignia = enforceTemperatureInsignia
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(String.self, forKey: .schemaVersion) ?? "LSL-1.0.0"
        self.libraryID = try c.decode(String.self, forKey: .libraryID)
        self.libraryVersion = try c.decode(String.self, forKey: .libraryVersion)
        self.algorithmVersion = try c.decodeIfPresent(String.self, forKey: .algorithmVersion) ?? "LSL-EVAL-1.0.0"
        self.acquisitionConfig = try c.decode(LSLAcquisitionConfig.self, forKey: .acquisitionConfig)
        self.entries = try c.decode([LSLLibraryEntry].self, forKey: .entries)
        self.bundleSHA256 = try c.decodeIfPresent(String.self, forKey: .bundleSHA256)
        self.thermalCalibration = try c.decodeIfPresent(ThermalCompensationModel.self, forKey: .thermalCalibration)
        self.enforceTemperatureInsignia = try c.decodeIfPresent(Bool.self, forKey: .enforceTemperatureInsignia) ?? false
    }

    public var activeDeployableEntries: [LSLLibraryEntry] {
        entries.filter {
            $0.isDeployable(
                forConfigID: acquisitionConfig.configID,
                expectedLibraryVersion: libraryVersion,
                measurementConditionsCompatible: true
            )
        }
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
/// 1) identityResult, 2) knownReferenceDescription, 3) measuredCompositionEstimate, plus 5-state `temperatureInsignia`.
public struct LSLAnalysisResult: Codable, Equatable, Sendable {
    public let scanID: String
    public let measuredFeatures: [String: Double]
    public let identityResult: LSLIdentityResult
    public let knownReferenceDescription: LSLKnownReferenceDescription?
    public let measuredCompositionEstimate: LSLMeasuredCompositionEstimate?
    public let diagnosticRankedCandidates: [LSLCandidateDistance]
    public let temperatureInsignia: TemperatureInsigniaAssessment?

    public init(
        scanID: String,
        measuredFeatures: [String: Double],
        identityResult: LSLIdentityResult,
        knownReferenceDescription: LSLKnownReferenceDescription?,
        measuredCompositionEstimate: LSLMeasuredCompositionEstimate?,
        diagnosticRankedCandidates: [LSLCandidateDistance],
        temperatureInsignia: TemperatureInsigniaAssessment? = nil
    ) {
        self.scanID = scanID
        self.measuredFeatures = measuredFeatures
        self.identityResult = identityResult
        self.knownReferenceDescription = knownReferenceDescription
        self.measuredCompositionEstimate = measuredCompositionEstimate
        self.diagnosticRankedCandidates = diagnosticRankedCandidates
        self.temperatureInsignia = temperatureInsignia
    }

    private enum CodingKeys: String, CodingKey {
        case scanID, measuredFeatures, identityResult
        case knownReferenceDescription, measuredCompositionEstimate, diagnosticRankedCandidates
        case temperatureInsignia
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.scanID = try c.decode(String.self, forKey: .scanID)
        self.measuredFeatures = try c.decode([String: Double].self, forKey: .measuredFeatures)
        self.identityResult = try c.decode(LSLIdentityResult.self, forKey: .identityResult)
        self.knownReferenceDescription = try c.decodeIfPresent(LSLKnownReferenceDescription.self, forKey: .knownReferenceDescription)
        self.measuredCompositionEstimate = try c.decodeIfPresent(LSLMeasuredCompositionEstimate.self, forKey: .measuredCompositionEstimate)
        self.diagnosticRankedCandidates = try c.decode([LSLCandidateDistance].self, forKey: .diagnosticRankedCandidates)
        self.temperatureInsignia = try c.decodeIfPresent(TemperatureInsigniaAssessment.self, forKey: .temperatureInsignia)
    }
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
        library: LSLLiquidSignatureLibrary,
        secondaryTemperatureC: Double? = nil,
        temperatureAnchorStable: Bool = true,
        thermalEvidenceConflicting: Bool = false
    ) -> LSLAnalysisResult {
        let thermalEvidence = ThermalEvidenceInput(
            primaryTemperatureC: temperatureC,
            secondaryTemperatureC: secondaryTemperatureC,
            anchorStable: temperatureAnchorStable,
            hasConflictingEvidence: thermalEvidenceConflicting
        )
        let deployable = library.activeDeployableEntries
        let thermalGatingActive = library.enforceTemperatureInsignia
            || library.thermalCalibration != nil
            || deployable.contains(where: { $0.thermalCompensationModel != nil })
            || !temperatureAnchorStable
            || thermalEvidenceConflicting

        let passiveInsignia = TemperatureInsigniaEvaluator.assessPassiveBounds(
            temperatureC: temperatureC,
            secondaryTemperatureC: secondaryTemperatureC,
            anchorStable: temperatureAnchorStable,
            hasConflictingEvidence: thermalEvidenceConflicting,
            minTempC: library.acquisitionConfig.temperatureCMin,
            maxTempC: library.acquisitionConfig.temperatureCMax
        )

        var invalidReasons: [String] = []
        if !qcPassed {
            invalidReasons.append(contentsOf: qcFailureReasons.isEmpty ? ["SIGNAL_QC_FAILED"] : qcFailureReasons)
        }
        let hasCalibratedThermalModels = library.thermalCalibration != nil
            || deployable.contains(where: { $0.thermalCompensationModel != nil })
        let compatReasons = library.acquisitionConfig.checkCompatibility(
            against: scanConfig,
            scanTemperatureC: hasCalibratedThermalModels ? nil : temperatureC
        )
        invalidReasons.append(contentsOf: compatReasons)

        if !temperatureAnchorStable || thermalEvidenceConflicting {
            let reason = !temperatureAnchorStable ? "TEMPERATURE_ANCHOR_UNSTABLE" : "TEMPERATURE_EVIDENCE_CONFLICT"
            if !invalidReasons.contains(reason) {
                invalidReasons.append(reason)
            }
        }

        if !invalidReasons.isEmpty {
            let errInsignia: TemperatureInsigniaAssessment = {
                if let libCal = library.thermalCalibration
                    ?? deployable.first(where: { $0.thermalCompensationModel != nil })?.thermalCompensationModel {
                    return TemperatureInsigniaEvaluator.assess(evidence: thermalEvidence, model: libCal)
                }
                return passiveInsignia
            }()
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
                diagnosticRankedCandidates: [],
                temperatureInsignia: errInsignia
            )
        }

        guard !deployable.isEmpty else {
            let emptyInsignia = library.thermalCalibration.map {
                TemperatureInsigniaEvaluator.assess(evidence: thermalEvidence, model: $0)
            } ?? passiveInsignia
            if library.enforceTemperatureInsignia && emptyInsignia.failsClosed {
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
                        reasonCodes: emptyInsignia.reasonCodes,
                        libraryID: library.libraryID,
                        libraryVersion: library.libraryVersion,
                        acquisitionConfigID: library.acquisitionConfig.configID
                    ),
                    knownReferenceDescription: nil,
                    measuredCompositionEstimate: nil,
                    diagnosticRankedCandidates: [],
                    temperatureInsignia: emptyInsignia
                )
            }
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
                diagnosticRankedCandidates: [],
                temperatureInsignia: emptyInsignia
            )
        }

        var scored: [(entry: LSLLibraryEntry, cand: LSLCandidateDistance, insignia: TemperatureInsigniaAssessment)] = []
        var failClosedAssessments: [TemperatureInsigniaAssessment] = []

        for entry in deployable {
            guard let model = entry.distributionModel else { continue }

            let activeThermalModel = entry.thermalCompensationModel ?? library.thermalCalibration
            let entryRequiresTempGate = library.enforceTemperatureInsignia || activeThermalModel != nil

            let assessment: TemperatureInsigniaAssessment
            let adjustedMeans: [Double]?
            if entryRequiresTempGate {
                assessment = TemperatureInsigniaEvaluator.assess(evidence: thermalEvidence, model: activeThermalModel)
                if assessment.failsClosed {
                    failClosedAssessments.append(assessment)
                    continue
                }
                adjustedMeans = assessment.compensatedMeanVector(
                    featureNames: model.featureNames,
                    baseMeanVector: model.meanVector
                )
            } else {
                assessment = passiveInsignia
                adjustedMeans = model.meanVector
            }

            guard let dist = model.mahalanobisDistance(features: features, adjustedMeanVector: adjustedMeans) else {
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
                ),
                assessment
            ))
        }

        if scored.isEmpty && thermalGatingActive && !failClosedAssessments.isEmpty {
            let blocking = failClosedAssessments[0]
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
                    reasonCodes: blocking.reasonCodes,
                    libraryID: library.libraryID,
                    libraryVersion: library.libraryVersion,
                    acquisitionConfigID: library.acquisitionConfig.configID
                ),
                knownReferenceDescription: nil,
                measuredCompositionEstimate: nil,
                diagnosticRankedCandidates: [],
                temperatureInsignia: blocking
            )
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
                diagnosticRankedCandidates: [],
                temperatureInsignia: failClosedAssessments.first ?? passiveInsignia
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
                diagnosticRankedCandidates: rankedDiag,
                temperatureInsignia: best.insignia
            )
        }

        let matchedWithinBound = scored.map(\.cand).filter { $0.distance <= $0.matchThreshold }
        let minMargin = best.entry.distributionModel?.minMarginOverRunnerUp ?? 0.22
        let passesMatchBound = best.cand.distance <= best.cand.matchThreshold
        let passesMargin = margin.map { $0 >= minMargin } ?? true
        let passesSeparationRatio = runnerUp.map { $0.distance >= best.cand.distance * 1.45 } ?? true
        let isDecisiveWinner = (matchedWithinBound.count == 1) || (passesMargin && passesSeparationRatio)

        if passesMatchBound && isDecisiveWinner && passesMargin {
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
                    reasonCodes: ["WITHIN_VALIDATED_CLASS_BOUNDARY_AND_MARGIN"] + best.insignia.reasonCodes,
                    libraryID: library.libraryID,
                    libraryVersion: library.libraryVersion,
                    acquisitionConfigID: library.acquisitionConfig.configID
                ),
                knownReferenceDescription: best.entry.knownReferenceDescription,
                measuredCompositionEstimate: measuredEst,
                diagnosticRankedCandidates: rankedDiag,
                temperatureInsignia: best.insignia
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
            diagnosticRankedCandidates: rankedDiag,
            temperatureInsignia: best.insignia
        )
    }

    /// Deterministic 4-pillar continuous acoustic feature set for local vessel matching (`v0.6.3`):
    /// 1. Frequency Response (continuous spectral envelope): `spectral_centroid_hz`, `subband_0/1/2/4_db`
    /// 2. Attenuation & Viscosity: `attenuation_slope_db_khz`, `intra_scan_persistence`, `peak_dbfs`, `hf_scatter_db`, `log_decay_db_per_s`
    /// 3. Empty-Container Baseline Delta (`ΔH = H_loaded - H_empty`) applied whenever `EMPTY_CONTAINER` is enrolled
    /// 4. Spectral Cepstrum (DCT-II MFCC-equivalent timbre): `cepstral_1`, `cepstral_2`, `cepstral_3`
    /// Strictly excludes discontinuous threshold-picked peak lists and outer-wall/air-dominated overlapping features.
    public static let localVesselFeatureNames: [String] = [
        "spectral_centroid_hz",
        "log_decay_db_per_s",
        "attenuation_slope_db_khz",
        "intra_scan_persistence",
        "peak_dbfs",
        "hf_scatter_db",
        "subband_0_db",
        "subband_1_db",
        "subband_2_db",
        "subband_4_db",
        "cepstral_1",
        "cepstral_2",
        "cepstral_3"
    ]

    /// Empirically calibrated per-feature dispersion floors anchored to real counter-flat 20x iPhone repeatability.
    public static let localVesselDefaultScales: [Double] = [
        110.0, // spectral_centroid_hz
        0.35,  // log_decay_db_per_s
        0.45,  // attenuation_slope_db_khz
        0.18,  // intra_scan_persistence
        0.45,  // peak_dbfs
        0.65,  // hf_scatter_db
        0.75,  // subband_0_db
        0.90,  // subband_1_db
        0.75,  // subband_2_db
        0.75,  // subband_4_db
        1.00,  // cepstral_1
        1.00,  // cepstral_2
        1.00   // cepstral_3
    ]

    private static func dct2Coefficients(_ bands: [Double]) -> [Double] {
        let n = bands.count
        guard n > 0 else { return [] }
        let nD = Double(n)
        var out = [Double](repeating: 0.0, count: n)
        for k in 0..<n {
            var sum = 0.0
            for i in 0..<n {
                sum += bands[i] * cos(Double.pi * (Double(i) + 0.5) * Double(k) / nD)
            }
            let norm = (k == 0) ? sqrt(1.0 / nD) : sqrt(2.0 / nD)
            out[k] = sum * norm
        }
        return out
    }

    public struct B3CanonicalFeatureExtraction: Equatable, Sendable {
        public let values: [String: Double]
        public let missingRequiredFeatures: [String]
        public let missingOptionalFeatures: [String]
        public let invalidFeatures: [String]
    }

    public static let coreRequiredAcousticFeatureNames: [String] = [
        "spectral_centroid_hz",
        "log_decay_db_per_s",
        "intra_scan_persistence",
        "peak_dbfs",
        "hf_scatter_db",
        "subband_0_db",
        "subband_1_db",
        "subband_2_db",
        "subband_4_db",
        "cepstral_1",
        "cepstral_2",
        "cepstral_3"
    ]

    public static let conditionalSlopeFeatureName = "attenuation_slope_db_khz"

    /// Extracts canonical numeric acoustic features WITHOUT substituting synthetic defaults (`0.0`, `-40.0`, `log(20)`)
    /// when a field is missing, non-finite, or extracted from an empty recording (`hasValidAcousticMeasurement == false`).
    public static func extractRawCanonicalFeatureMap(from f: ExtractedConsumerFeatures) -> B3CanonicalFeatureExtraction {
        guard f.hasValidAcousticMeasurement else {
            return B3CanonicalFeatureExtraction(
                values: [:],
                missingRequiredFeatures: coreRequiredAcousticFeatureNames,
                missingOptionalFeatures: [conditionalSlopeFeatureName],
                invalidFeatures: ["EMPTY_OR_INVALID_ACOUSTIC_MEASUREMENT"]
            )
        }

        var map: [String: Double] = [:]
        var missingReq: [String] = []
        var missingOpt: [String] = []
        var invalid: [String] = []

        if f.dominantPeakHz.isFinite && f.dominantPeakHz > 0.0 {
            map["dominant_peak_hz"] = f.dominantPeakHz
            let candidateModes = ([f.dominantPeakHz] + f.secondaryPeaksHz).filter { $0.isFinite && $0 > 200.0 }
            if let lowest = candidateModes.min(), lowest.isFinite {
                map["lowest_coupled_mode_hz"] = lowest
            }
        }
        if f.spectralCentroidHz.isFinite && f.spectralCentroidHz > 0.0 {
            map["spectral_centroid_hz"] = f.spectralCentroidHz
        } else {
            missingReq.append("spectral_centroid_hz")
        }
        if f.midToHighBandDB.isFinite {
            map["mid_to_high_band_db"] = f.midToHighBandDB
        }
        if f.decaySlopeDBPerSec.isFinite && f.decaySlopeDBPerSec > 0.0 {
            map["decay_db_per_s"] = f.decaySlopeDBPerSec
            map["log_decay_db_per_s"] = log(f.decaySlopeDBPerSec)
        } else {
            if !f.decaySlopeDBPerSec.isFinite {
                invalid.append("decay_db_per_s")
            }
            missingReq.append("log_decay_db_per_s")
        }
        if let attSlope = f.modalVector?.spectralAttenuationSlopeDBPerKHz, attSlope.isFinite {
            map[conditionalSlopeFeatureName] = attSlope
        } else {
            missingOpt.append(conditionalSlopeFeatureName)
        }
        if f.intraScanPersistenceRatio.isFinite {
            map["intra_scan_persistence"] = f.intraScanPersistenceRatio
        } else {
            missingReq.append("intra_scan_persistence")
        }
        if f.peakDBFS.isFinite {
            map["peak_dbfs"] = f.peakDBFS
        } else {
            missingReq.append("peak_dbfs")
        }
        if f.highFreqBubbleScatterDB.isFinite {
            map["hf_scatter_db"] = f.highFreqBubbleScatterDB
        } else {
            missingReq.append("hf_scatter_db")
        }
        if f.cavityMultipathDB.isFinite {
            map["cavity_multipath_db"] = f.cavityMultipathDB
        }
        if f.echoReturnDB.isFinite {
            map["echo_return_db"] = f.echoReturnDB
        }
        if f.echoArrivalDelayMs.isFinite {
            map["echo_arrival_delay_ms"] = f.echoArrivalDelayMs
        }

        let hasCompleteBands = f.subBandShapeDB.count >= 6 && (0..<6).allSatisfy { f.subBandShapeDB[$0].isFinite }
        for idx in 0..<6 {
            if idx < f.subBandShapeDB.count, f.subBandShapeDB[idx].isFinite {
                map["subband_\(idx)_db"] = f.subBandShapeDB[idx]
            } else if idx == 0 || idx == 1 || idx == 2 || idx == 4 {
                missingReq.append("subband_\(idx)_db")
            }
        }
        if hasCompleteBands {
            let cep = dct2Coefficients(Array(f.subBandShapeDB.prefix(6)))
            for idx in 1...3 {
                if cep.count > idx && cep[idx].isFinite {
                    map["cepstral_\(idx)"] = cep[idx]
                } else {
                    missingReq.append("cepstral_\(idx)")
                }
            }
        } else {
            missingReq.append(contentsOf: ["cepstral_1", "cepstral_2", "cepstral_3"])
        }

        return B3CanonicalFeatureExtraction(
            values: map,
            missingRequiredFeatures: missingReq,
            missingOptionalFeatures: missingOpt,
            invalidFeatures: invalid
        )
    }

    /// Extracts canonical 4-pillar numeric acoustic features from `ExtractedConsumerFeatures` for `LSL-1.0` scoring.
    /// When an `emptyBaseline` (`EMPTY_CONTAINER`) is supplied for the active geometry, subtracts the empty-vessel
    /// transfer vector (`ΔH = H_loaded - H_empty`) strictly for dimensions present and finite in both maps.
    public static func canonicalFeatureMap(
        from f: ExtractedConsumerFeatures,
        emptyBaseline: ExtractedConsumerFeatures? = nil
    ) -> [String: Double] {
        var map = extractRawCanonicalFeatureMap(from: f).values
        if let emptyBaseline {
            let emptyExtract = extractRawCanonicalFeatureMap(from: emptyBaseline)
            let emptyMap = emptyExtract.values
            for key in localVesselFeatureNames {
                if let val = map[key], let base = emptyMap[key], val.isFinite, base.isFinite {
                    map[key] = val - base
                } else {
                    map.removeValue(forKey: key)
                }
            }
        }
        return map
    }

    /// Returns the most recent matching-geometry `EMPTY_CONTAINER` prototype, if enrolled.
    public static func matchingEmptyBaseline(
        geometryCondition: String,
        prototypes: [CalibratedAcousticPrototype]
    ) -> CalibratedAcousticPrototype? {
        prototypes
            .filter { p in
                guard p.targetID == CalibratedAcousticPrototype.emptyContainerTargetID else { return false }
                guard p.features.hasValidAcousticMeasurement else { return false }
                if let pg = p.geometryCondition, !pg.isEmpty, pg != geometryCondition {
                    return false
                }
                return true
            }
            .sorted { $0.createdAt > $1.createdAt }
            .first
    }

    /// Computes normalized RMS acoustic distance between an incoming scan and an enrolled `EMPTY_CONTAINER` baseline.
    /// Fails closed (`nil`) if either record is empty/invalid or lacks any required feature dimension.
    public static func emptyBaselineDistance(
        features: ExtractedConsumerFeatures,
        emptyBaseline: CalibratedAcousticPrototype
    ) -> Double? {
        guard features.hasValidAcousticMeasurement,
              emptyBaseline.features.hasValidAcousticMeasurement else {
            return nil
        }
        let delta = canonicalFeatureMap(from: features, emptyBaseline: emptyBaseline.features)
        let sds = emptyBaseline.featureStdDevs ?? [:]
        var activeIndices: [Int] = []
        for (idx, name) in localVesselFeatureNames.enumerated() {
            if let v = delta[name], v.isFinite {
                activeIndices.append(idx)
            } else if name != conditionalSlopeFeatureName {
                // Missing required dimension -> fail closed instead of substituting 0.0
                return nil
            }
        }
        guard !activeIndices.isEmpty else { return nil }
        var sumSq = 0.0
        for idx in activeIndices {
            let name = localVesselFeatureNames[idx]
            guard let d = delta[name], d.isFinite else { return nil }
            let floorScale = localVesselDefaultScales[idx]
            let measuredScale = (sds[name] ?? 0.0) * 1.5
            let scale = max(floorScale, measuredScale)
            let z = d / scale
            sumSq += z * z
        }
        return sqrt(sumSq / Double(activeIndices.count))
    }

    /// Stage 1 Local Enrollment Builder: constructs a bounded `LSLLiquidSignatureLibrary`
    /// from verified local vessel prototypes collected under a locked geometry condition.
    /// Applies automatic Empty-Container transfer subtraction (`ΔH = H_loaded - H_empty`) when an empty baseline exists
    /// and incorporates measured steady-state within-batch standard deviations alongside empirically grounded floors.
    public static func buildLocalVesselLibrary(
        geometryCondition: String,
        prototypes: [CalibratedAcousticPrototype],
        minSamplesPerClass: Int = 2
    ) -> LSLLiquidSignatureLibrary {
        let emptyBaseline = matchingEmptyBaseline(geometryCondition: geometryCondition, prototypes: prototypes)
        let cfg = LSLAcquisitionConfig(
            configID: "PHONE_LOCAL_VESSEL_\(geometryCondition)",
            hardwareDomain: "IPHONE_NATIVE",
            couplingMode: emptyBaseline != nil ? "AIRBORNE_MODE_A_DELTA_EMPTY" : "AIRBORNE_MODE_A",
            containerSpec: "USER_LOCKED_VESSEL",
            geometryBounds: geometryCondition,
            preprocessingVersion: emptyBaseline != nil ? "PREP-1.1.0-EMPTY-SUB" : "PREP-1.0.0",
            featureExtractorVersion: "FEAT-1.2.0-CONTINUOUS"
        )
        let featureNames = localVesselFeatureNames
        let defaultScales = localVesselDefaultScales

        var grouped: [String: [CalibratedAcousticPrototype]] = [:]
        for p in prototypes {
            if let pg = p.geometryCondition, !pg.isEmpty, pg != geometryCondition {
                continue
            }
            if p.targetID == CalibratedAcousticPrototype.emptyContainerTargetID ||
                p.targetID == CalibratedAcousticPrototype.solidSurfaceTargetID ||
                CanonicalReferenceRegistry.isMilkHoldoutExcluded(rawID: p.targetID) {
                continue
            }
            grouped[p.targetID, default: []].append(p)
        }

        var entries: [LSLLibraryEntry] = []
        for (targetID, list) in grouped {
            let catalogEntry = LSLCatalogBundleLoader.entry(forID: targetID)
            let refProf = ReferenceLiquidProfile.fusionLibrary.first { $0.id == targetID }
            let dispName = catalogEntry?.displayName
                ?? refProf?.displayName
                ?? (targetID == "ETOH_PURE" ? "Ethanol (C₂H₅OH)" : targetID)
            let formula = catalogEntry?.knownReferenceDescription?.typicalFormula
                ?? refProf?.formulaDisplay
                ?? (targetID == "ETOH_PURE" ? "C₂H₅OH" : "Local Reference")
            let constituents = catalogEntry?.knownReferenceDescription?.typicalConstituents
                ?? (refProf?.constituents ?? []).map { ["symbol": $0.symbol, "name": $0.name, "role": $0.roleDescription] }
            let refDesc = LSLKnownReferenceDescription(
                typicalFormula: formula,
                typicalConstituents: constituents,
                nominalConcentrationNote: catalogEntry?.knownReferenceDescription?.nominalConcentrationNote
                    ?? "User-paired local vessel standard under geometry '\(geometryCondition)'."
            )

            // Build traceable sample refs using genuine raw WAV SHA-256 digests and validation provenance (B2).
            var refs: [LSLVerifiedSampleRef] = []
            for proto in list {
                let rawDigest = (proto.rawWavSHA256 ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let session = proto.measurementSessionID ?? proto.sourceBatchRunID ?? "UNVERIFIED_SESSION"
                let container = proto.containerID ?? geometryCondition
                if let ev = proto.acousticValidationReport, ev.isQualifiedAndLeakageFree {
                    for (idx, sha) in ev.trainingRawWavSHA256s.enumerated() {
                        let capStr = idx < ev.trainingCaptureIDs.count ? ev.trainingCaptureIDs[idx].uuidString : "\(proto.id.uuidString)_\(idx + 1)"
                        let sesStr = idx < ev.trainingSessionIDs.count ? ev.trainingSessionIDs[idx] : session
                        refs.append(
                            LSLVerifiedSampleRef(
                                sampleID: capStr,
                                batchID: proto.sourceBatchRunID ?? proto.id.uuidString,
                                sessionID: sesStr,
                                containerID: container,
                                rawWavSHA256: sha,
                                temperatureC: proto.thermalProvenance?.measuredLiquidTempC,
                                labVerificationNote: "Independently validated B2 training reference"
                            )
                        )
                    }
                    for (idx, sha) in ev.heldOutValidationRawWavSHA256s.enumerated() {
                        let capStr = idx < ev.heldOutValidationCaptureIDs.count ? ev.heldOutValidationCaptureIDs[idx].uuidString : "\(proto.id.uuidString)_VAL_\(idx + 1)"
                        let sesStr = idx < ev.heldOutValidationSessionIDs.count ? ev.heldOutValidationSessionIDs[idx] : "HELD_OUT_VALIDATION"
                        refs.append(
                            LSLVerifiedSampleRef(
                                sampleID: capStr,
                                batchID: "VAL_\(proto.sourceBatchRunID ?? proto.id.uuidString)",
                                sessionID: sesStr,
                                containerID: container,
                                rawWavSHA256: sha,
                                temperatureC: proto.thermalProvenance?.measuredLiquidTempC,
                                labVerificationNote: "Independently validated B2 held-out control"
                            )
                        )
                    }
                } else {
                    refs.append(
                        LSLVerifiedSampleRef(
                            sampleID: proto.captureID?.uuidString ?? proto.id.uuidString,
                            batchID: proto.sourceBatchRunID ?? proto.id.uuidString,
                            sessionID: session,
                            containerID: container,
                            rawWavSHA256: rawDigest,
                            temperatureC: proto.thermalProvenance?.measuredLiquidTempC,
                            labVerificationNote: "Provisional unvalidated local bench prototype"
                        )
                    )
                }
            }

            let effectiveMinSamples = max(2, minSamplesPerClass)
            let totalSweeps = list.reduce(0) { $0 + max(1, $1.steadyStateSweepCount ?? 1) }
            let validEvidence = list.compactMap(\.acousticValidationReport).first { $0.isQualifiedAndLeakageFree }
            let hasValidRawSHA = validEvidence != nil || list.contains { B2AcousticValidationEvidence.isValidSHA256Hex($0.rawWavSHA256) }
            let distinctHashes = Set(refs.map { $0.rawWavSHA256.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
            let allValidMeasurement = list.allSatisfy { $0.features.hasValidAcousticMeasurement }
            let featureMaps = list.map { canonicalFeatureMap(from: $0.features, emptyBaseline: emptyBaseline?.features) }
            let slopeCount = featureMaps.filter { ($0[conditionalSlopeFeatureName]?.isFinite ?? false) }.count
            // Include `attenuation_slope_db_khz` iff uniformly present across every prototype;
            // mixed presence or incomplete required features fail closed instead of substituting 0.0.
            let includeSlopeInSchema = !list.isEmpty && (slopeCount == list.count)
            let schemaConsistent = includeSlopeInSchema || (slopeCount == 0)
            let activeSchema = includeSlopeInSchema
                ? featureNames
                : featureNames.filter { $0 != conditionalSlopeFeatureName }
            let optionalSchema = includeSlopeInSchema ? [] : [conditionalSlopeFeatureName]
            let allRequiredFeaturesPresent = allValidMeasurement && schemaConsistent && featureMaps.allSatisfy { fm in
                activeSchema.allSatisfy { key in
                    if let val = fm[key] { return val.isFinite }
                    return false
                }
            }
            let isReady = (totalSweeps >= effectiveMinSamples)
                && (validEvidence != nil)
                && hasValidRawSHA
                && (distinctHashes.count >= 2)
                && allRequiredFeaturesPresent
            var model: LSLClassDistributionModel?
            if isReady {
                let rows = featureMaps.map { fm -> [Double] in
                    activeSchema.map { fm[$0]! }
                }
                let d = activeSchema.count
                let n = Double(rows.count)
                var mu = [Double](repeating: 0.0, count: d)
                for r in rows {
                    for j in 0..<d { mu[j] += r[j] / n }
                }
                var invCov = Array(repeating: Array(repeating: 0.0, count: d), count: d)
                for j in 0..<d {
                    let key = activeSchema[j]
                    let scaleIdx = featureNames.firstIndex(of: key) ?? j
                    let varEmp = rows.count > 1
                        ? rows.reduce(0.0) { $0 + ($1[j] - mu[j]) * ($1[j] - mu[j]) } / Double(rows.count - 1)
                        : 0.0
                    let batchSDs = list.compactMap { $0.featureStdDevs?[key] }.filter { $0.isFinite && $0 > 0.0 }
                    let maxBatchSD = batchSDs.max() ?? 0.0
                    let batchVar = (1.5 * maxBatchSD) * (1.5 * maxBatchSD)
                    let floorVar = defaultScales[scaleIdx] * defaultScales[scaleIdx]
                    let effVar = max(floorVar, max(varEmp, batchVar))
                    invCov[j][j] = 1.0 / effVar
                }
                model = LSLClassDistributionModel(
                    featureNames: activeSchema,
                    requiredFeatureNames: activeSchema,
                    optionalFeatureNames: optionalSchema,
                    featureExtractionVersion: cfg.featureExtractorVersion,
                    missingValuePolicy: LSLClassDistributionModel.defaultMissingValuePolicy,
                    meanVector: mu,
                    invCovMatrix: invCov,
                    withinClassDispersion: 0.55,
                    matchThreshold: 1.35,
                    ambiguousThreshold: 1.95,
                    minMarginOverRunnerUp: 0.22,
                    trainingSampleCount: totalSweeps,
                    trainingBatchCount: Set(refs.map(\.batchID)).count
                )
            }

            let multimodalEnvelope = list.first.map {
                B2MultimodalEvidenceEnvelope(
                    captureID: $0.captureID,
                    rawWavSHA256: $0.rawWavSHA256,
                    measurementSessionID: $0.measurementSessionID,
                    physicalSampleID: $0.physicalSampleID,
                    containerID: $0.containerID,
                    recordingConditions: $0.recordingConditions,
                    opticalProvenance: $0.opticalProvenance,
                    barcodeProvenance: $0.barcodeProvenance,
                    thermalProvenance: $0.thermalProvenance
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
                    quantitativeEstimator: nil,
                    validationEvidence: validEvidence,
                    multimodalProvenance: multimodalEnvelope,
                    admissionAuthority: list.compactMap(\.decisionAuthority).first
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

    /// Evaluates a coherent steady-state burst (`Sweeps 3..20` median) against the Active Library,
    /// eliminating single-sweep acoustic micro-jitter for deterministic burst-level association.
    public static func evaluateCohortBurst(
        items: [ConsumerScanItem],
        geometryCondition: String,
        prototypes: [CalibratedAcousticPrototype],
        minSamplesPerClass: Int = 2
    ) -> (result: LSLAnalysisResult, isEmptyContainer: Bool, emptyDistance: Double?, usesEmptySubtraction: Bool)? {
        guard let agg = BatchSteadyStateFeatureAggregator.aggregate(items: items, targetID: "COHORT_QUERY") else {
            return nil
        }
        let emptyBaseline = matchingEmptyBaseline(geometryCondition: geometryCondition, prototypes: prototypes)
        let library = buildLocalVesselLibrary(
            geometryCondition: geometryCondition,
            prototypes: prototypes,
            minSamplesPerClass: minSamplesPerClass
        )
        let featureMap = canonicalFeatureMap(from: agg.features, emptyBaseline: emptyBaseline?.features)
        let result = evaluate(
            scanID: agg.batchRunID ?? "COHORT_MEDIAN",
            scanConfig: library.acquisitionConfig,
            features: featureMap,
            qcPassed: true,
            library: library
        )
        var dEmpty: Double?
        var isEmpty = false
        if let emptyBaseline,
           let de = emptyBaselineDistance(features: agg.features, emptyBaseline: emptyBaseline) {
            dEmpty = de
            let nearestLiquid = result.diagnosticRankedCandidates.first?.distance ?? Double.infinity
            if de <= 1.35 && de + 0.25 < nearestLiquid {
                isEmpty = true
            }
        }
        return (result, isEmpty, dEmpty, emptyBaseline != nil)
    }
}

/// Lightweight bundled catalog record parsed directly from `Assets/catalog_v1_100plus.json`.
public struct LSLCatalogSummaryEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String { entryID }
    public let entryID: String
    public let displayName: String
    public let familyID: String
    public let entryKind: String
    public let concentrationRange: String?
    public let validationStatus: String
    public let knownReferenceDescription: LSLKnownReferenceDescription?

    private enum CodingKeys: String, CodingKey {
        case entryID = "entry_id"
        case displayName = "display_name"
        case familyID = "family_id"
        case entryKind = "entry_kind"
        case concentrationRange = "concentration_range"
        case validationStatus = "validation_status"
        case knownReferenceDescription = "known_reference_description"
    }
}

public struct LSLCatalogManifest: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let catalogID: String
    public let catalogVersion: String
    public let entryCount: Int
    public let governingNotice: String?
    public let entries: [LSLCatalogSummaryEntry]

    private enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case catalogID = "catalog_id"
        case catalogVersion = "catalog_version"
        case entryCount = "entry_count"
        case governingNotice = "governing_notice"
        case entries
    }
}

public enum LSLCatalogBundleLoader {
    private static let cachedManifest: LSLCatalogManifest? = {
        let candidateURLs: [URL?] = [
            Bundle.main.url(forResource: "catalog_v1_100plus", withExtension: "json", subdirectory: "Assets"),
            Bundle.main.url(forResource: "catalog_v1_100plus", withExtension: "json"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Assets/catalog_v1_100plus.json")
        ]
        for case let url? in candidateURLs {
            if let data = try? Data(contentsOf: url),
               let parsed = try? JSONDecoder().decode(LSLCatalogManifest.self, from: data) {
                return parsed
            }
        }
        return nil
    }()

    private static let cachedByID: [String: LSLCatalogSummaryEntry] = {
        var map: [String: LSLCatalogSummaryEntry] = [:]
        for entry in cachedManifest?.entries ?? [] {
            map[entry.entryID] = entry
        }
        return map
    }()

    public static func loadBundledCatalog() -> LSLCatalogManifest? {
        cachedManifest
    }

    public static func entry(forID entryID: String) -> LSLCatalogSummaryEntry? {
        cachedByID[entryID]
    }
}

// MARK: - Two-Stage Bounded Shift-Invariant NCC Matcher & Constituent Data Model (v0.7.0)

public struct LSLBoundedNCCCandidateScore: Codable, Equatable, Identifiable, Sendable {
    public var id: String { entryID }
    public let entryID: String
    public let displayName: String
    public let preAlignmentScore: Double
    public let postAlignmentScore: Double
    public let selectedOffset: Int
    public let outOfRangeOptimumDetected: Bool

    public init(
        entryID: String,
        displayName: String,
        preAlignmentScore: Double,
        postAlignmentScore: Double,
        selectedOffset: Int,
        outOfRangeOptimumDetected: Bool
    ) {
        self.entryID = entryID
        self.displayName = displayName
        self.preAlignmentScore = preAlignmentScore
        self.postAlignmentScore = postAlignmentScore
        self.selectedOffset = selectedOffset
        self.outOfRangeOptimumDetected = outOfRangeOptimumDetected
    }
}

public struct LSLBoundedNCCAuditResult: Codable, Equatable, Sendable {
    public let scanID: String
    public let algorithmVersion: String
    public let allowedShiftMin: Int
    public let allowedShiftMax: Int
    public let matchThreshold: Double
    public let ambiguityThreshold: Double
    public let minSeparation: Double
    public let emptyNormalized: Bool
    public let status: LSLClassificationStatus
    public let matchedEntryID: String?
    public let matchedDisplayName: String?
    public let selectedAlignmentOffset: Int
    public let bestScore: Double?
    public let secondBestScore: Double?
    public let separation: Double?
    public let rejectionReason: String?
    public let rankedCandidates: [LSLBoundedNCCCandidateScore]
}

public enum LSLConstituentDetectionStatus: String, Codable, Equatable, Sendable {
    case detected = "DETECTED"
    case possible = "POSSIBLE"
    case notDetectedWithinCapability = "NOT DETECTED WITHIN VALIDATED CAPABILITY"
    case unresolved = "UNRESOLVED"
}

/// Part III.B: Constituent-associated reference record (experimental until controlled mixture validation).
public struct LSLConstituentReferenceRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String { constituentID }
    public let constituentID: String
    public let displayName: String
    public let preciseChemicalIdentity: String
    public let molecularFormula: String?
    public let targetFeatureDefinition: String
    public let rawMixtureMeasurementIDs: [String]
    public let negativeControlMeasurementIDs: [String]
    public let testedConcentrationRange: String
    public let containerAndGeometry: String
    public let detectionThreshold: Double
    public let ambiguityRangeMin: Double
    public let ambiguityRangeMax: Double
    public let validationStatus: LSLValidationStatus
    public let bandStartIdx: Int
    public let bandEndIdx: Int
    public let subsignatureTemplate: [Double]

    public var isValidatedForStage2: Bool {
        validationStatus == .validatedDeployable
            && !rawMixtureMeasurementIDs.isEmpty
            && !negativeControlMeasurementIDs.isEmpty
            && subsignatureTemplate.count >= 6
    }
}

public enum LSLBoundedNCCMatcher {
    public static let algorithmVersion = "LSL-SI-2.0.0"

    /// Normalize a 64-bin spectral envelope against its paired Empty Glass reference and zero-mean center.
    public static func normalizeEnvelope(
        raw: [Double],
        emptyReference: [Double]?
    ) -> [Double] {
        let delta: [Double]
        if let emptyReference, emptyReference.count == raw.count {
            delta = zip(raw, emptyReference).map { $0 - $1 }
        } else {
            delta = raw
        }
        guard !delta.isEmpty else { return [] }
        let mean = delta.reduce(0.0, +) / Double(delta.count)
        return delta.map { $0 - mean }
    }

    /// Exact Pearson normalized cross-correlation on overlapping bins at integer bin shift (zero stretching/warping).
    public static func nccAtShift(
        signal: [Double],
        template: [Double],
        shift: Int
    ) -> Double {
        let n = min(signal.count, template.count)
        guard n >= 6 else { return -1.0 }
        let startX = shift >= 0 ? shift : 0
        let startT = shift >= 0 ? 0 : -shift
        let len = n - abs(shift)
        guard len >= 6 else { return -1.0 }

        var sumX = 0.0
        var sumT = 0.0
        for i in 0..<len {
            sumX += signal[startX + i]
            sumT += template[startT + i]
        }
        let mx = sumX / Double(len)
        let mt = sumT / Double(len)

        var num = 0.0
        var denX = 0.0
        var denT = 0.0
        for i in 0..<len {
            let dx = signal[startX + i] - mx
            let dt = template[startT + i] - mt
            num += dx * dt
            denX += dx * dx
            denT += dt * dt
        }
        let denom = sqrt(denX * denT)
        guard denom > 1e-12 else { return 0.0 }
        return max(-1.0, min(1.0, num / denom))
    }

    /// Searches strictly within `[shiftMin, shiftMax]` and audits whether a stronger optimum lies outside bounds.
    public static func boundedShiftNCC(
        signal: [Double],
        template: [Double],
        shiftMin: Int = -3,
        shiftMax: Int = 3,
        unconstrainedCheckRadius: Int = 12
    ) -> (pre: Double, post: Double, offset: Int, outOfRangeOptimum: Bool) {
        let pre = nccAtShift(signal: signal, template: template, shift: 0)
        var best = -2.0
        var bestOffset = 0
        for d in shiftMin...shiftMax {
            let r = nccAtShift(signal: signal, template: template, shift: d)
            if r > best + 1e-12 || (abs(r - best) <= 1e-12 && abs(d) < abs(bestOffset)) {
                best = r
                bestOffset = d
            }
        }
        let maxProbe = min(unconstrainedCheckRadius, max(0, min(signal.count, template.count) - 8))
        var bestOutside = -2.0
        if maxProbe > 0 {
            for d in (-maxProbe)...maxProbe where d < shiftMin || d > shiftMax {
                let r = nccAtShift(signal: signal, template: template, shift: d)
                if r > bestOutside { bestOutside = r }
            }
        }
        let outOfRange = (bestOutside > best + 0.12) && (bestOutside >= 0.85)
        return (pre, best, bestOffset, outOfRange)
    }

    /// Stage 1: Evaluates an incoming scan's 64-bin full spectral envelope against all enrolled 64-bin prototypes.
    /// Returns `nil` only if either the incoming scan or all enrolled prototypes lack 64-bin full envelopes (legacy fallback).
    public static func evaluate(
        scanID: String,
        features: ExtractedConsumerFeatures,
        geometryCondition: String,
        prototypes: [CalibratedAcousticPrototype],
        shiftMin: Int = -3,
        shiftMax: Int = 3,
        matchThreshold: Double = 0.86,
        ambiguityThreshold: Double = 0.78,
        minSeparation: Double = 0.05
    ) -> LSLBoundedNCCAuditResult? {
        guard let rawEnv = features.spectralEnvelopeDB, rawEnv.count >= 16 else {
            return nil
        }

        let emptyProto = LSLSignatureLibraryEvaluator.matchingEmptyBaseline(
            geometryCondition: geometryCondition,
            prototypes: prototypes
        )
        let emptyEnv = (emptyProto?.features.spectralEnvelopeDB?.count == rawEnv.count)
            ? emptyProto?.features.spectralEnvelopeDB
            : nil

        // Collect all paired liquid classes (and optionally Empty Container) that have full 64-bin envelopes
        var grouped: [String: [[Double]]] = [:]
        for p in prototypes {
            if let pg = p.geometryCondition, !pg.isEmpty, pg != geometryCondition {
                continue
            }
            if p.targetID == CalibratedAcousticPrototype.solidSurfaceTargetID { continue }
            if p.targetID == CalibratedAcousticPrototype.emptyContainerTargetID { continue }
            guard let pEnv = p.features.spectralEnvelopeDB, pEnv.count == rawEnv.count else { continue }
            grouped[p.targetID, default: []].append(normalizeEnvelope(raw: pEnv, emptyReference: emptyEnv))
        }
        guard !grouped.isEmpty else { return nil }

        let normQuery = normalizeEnvelope(raw: rawEnv, emptyReference: emptyEnv)
        var scores: [LSLBoundedNCCCandidateScore] = []

        for cid in grouped.keys.sorted() {
            guard let envList = grouped[cid], !envList.isEmpty else { continue }
            let nBins = rawEnv.count
            var template = [Double](repeating: 0.0, count: nBins)
            for k in 0..<nBins {
                let col = envList.map { $0[k] }.sorted()
                let m = col.count / 2
                template[k] = (col.count % 2 != 0) ? col[m] : 0.5 * (col[m - 1] + col[m])
            }
            let res = boundedShiftNCC(
                signal: normQuery,
                template: template,
                shiftMin: shiftMin,
                shiftMax: shiftMax
            )
            let dispName = LSLCatalogBundleLoader.entry(forID: cid)?.displayName
                ?? ReferenceLiquidProfile.fusionLibrary.first(where: { $0.id == cid })?.displayName
                ?? (cid == "ETOH_PURE" ? "Ethanol (C₂H₅OH)" : cid)
            scores.append(
                LSLBoundedNCCCandidateScore(
                    entryID: cid,
                    displayName: dispName,
                    preAlignmentScore: res.pre,
                    postAlignmentScore: res.post,
                    selectedOffset: res.offset,
                    outOfRangeOptimumDetected: res.outOfRangeOptimum
                )
            )
        }

        // Order-independent deterministic sort: highest postAlignmentScore, tie-break by entryID
        scores.sort { a, b in
            let ra = (a.postAlignmentScore * 1e9).rounded()
            let rb = (b.postAlignmentScore * 1e9).rounded()
            if ra != rb { return ra > rb }
            return a.entryID < b.entryID
        }

        guard let best = scores.first else { return nil }
        let second = scores.count > 1 ? scores[1] : nil
        let separation = second.map { best.postAlignmentScore - $0.postAlignmentScore }
        let anyOutOfRange = scores.contains(where: \.outOfRangeOptimumDetected)

        if anyOutOfRange && best.postAlignmentScore < matchThreshold {
            return LSLBoundedNCCAuditResult(
                scanID: scanID,
                algorithmVersion: algorithmVersion,
                allowedShiftMin: shiftMin,
                allowedShiftMax: shiftMax,
                matchThreshold: matchThreshold,
                ambiguityThreshold: ambiguityThreshold,
                minSeparation: minSeparation,
                emptyNormalized: emptyEnv != nil,
                status: .unknown,
                matchedEntryID: nil,
                matchedDisplayName: nil,
                selectedAlignmentOffset: best.selectedOffset,
                bestScore: best.postAlignmentScore,
                secondBestScore: second?.postAlignmentScore,
                separation: separation,
                rejectionReason: String(
                    format: "ALIGNMENT_OUT_OF_PERMITTED_RANGE: bounded_r=%.3f < %.2f (allowed [%d, %d])",
                    best.postAlignmentScore, matchThreshold, shiftMin, shiftMax
                ),
                rankedCandidates: scores
            )
        }

        if best.postAlignmentScore < ambiguityThreshold {
            return LSLBoundedNCCAuditResult(
                scanID: scanID,
                algorithmVersion: algorithmVersion,
                allowedShiftMin: shiftMin,
                allowedShiftMax: shiftMax,
                matchThreshold: matchThreshold,
                ambiguityThreshold: ambiguityThreshold,
                minSeparation: minSeparation,
                emptyNormalized: emptyEnv != nil,
                status: .unknown,
                matchedEntryID: nil,
                matchedDisplayName: nil,
                selectedAlignmentOffset: best.selectedOffset,
                bestScore: best.postAlignmentScore,
                secondBestScore: second?.postAlignmentScore,
                separation: separation,
                rejectionReason: String(
                    format: "BELOW_UNKNOWN_REJECTION_BOUNDARY: nearest=%@ (r=%.3f < %.2f)",
                    best.entryID, best.postAlignmentScore, ambiguityThreshold
                ),
                rankedCandidates: scores
            )
        }

        let passesMatch = best.postAlignmentScore >= matchThreshold
        let passesSep = separation.map { $0 >= minSeparation } ?? true
        if passesMatch && passesSep {
            return LSLBoundedNCCAuditResult(
                scanID: scanID,
                algorithmVersion: algorithmVersion,
                allowedShiftMin: shiftMin,
                allowedShiftMax: shiftMax,
                matchThreshold: matchThreshold,
                ambiguityThreshold: ambiguityThreshold,
                minSeparation: minSeparation,
                emptyNormalized: emptyEnv != nil,
                status: .match,
                matchedEntryID: best.entryID,
                matchedDisplayName: best.displayName,
                selectedAlignmentOffset: best.selectedOffset,
                bestScore: best.postAlignmentScore,
                secondBestScore: second?.postAlignmentScore,
                separation: separation,
                rejectionReason: nil,
                rankedCandidates: scores
            )
        }

        let reason = !passesMatch
            ? String(format: "BORDERLINE_NCC_SCORE: r=%.3f < %.2f", best.postAlignmentScore, matchThreshold)
            : String(format: "INSUFFICIENT_SEPARATION: sep=%.3f < %.2f", separation ?? 0.0, minSeparation)

        return LSLBoundedNCCAuditResult(
            scanID: scanID,
            algorithmVersion: algorithmVersion,
            allowedShiftMin: shiftMin,
            allowedShiftMax: shiftMax,
            matchThreshold: matchThreshold,
            ambiguityThreshold: ambiguityThreshold,
            minSeparation: minSeparation,
            emptyNormalized: emptyEnv != nil,
            status: .ambiguous,
            matchedEntryID: nil,
            matchedDisplayName: nil,
            selectedAlignmentOffset: best.selectedOffset,
            bestScore: best.postAlignmentScore,
            secondBestScore: second?.postAlignmentScore,
            separation: separation,
            rejectionReason: reason,
            rankedCandidates: scores
        )
    }
}

// MARK: - Option 2: Six-Level Parameter-by-Parameter Tolerance Matcher (v0.7.1 Build 31)
// Runs completely independently in parallel with Option 1 (`LSLBoundedNCCMatcher`) on the identical scan.

public enum LSLToleranceLevel: Int, Codable, CaseIterable, Equatable, Sendable {
    case exact = 1
    case strong = 2
    case acceptable = 3
    case borderline = 4
    case outside = 5
    case incompatible = 6

    public var label: String {
        switch self {
        case .exact: return "EXACT"
        case .strong: return "STRONG"
        case .acceptable: return "ACCEPTABLE"
        case .borderline: return "BORDERLINE"
        case .outside: return "OUTSIDE"
        case .incompatible: return "INCOMPATIBLE"
        }
    }

    public var isInTolerance: Bool {
        rawValue <= 3
    }

    public static func classify(normalizedMiss nm: Double) -> LSLToleranceLevel {
        guard nm.isFinite, nm >= 0.0 else { return .incompatible }
        if nm <= 0.25 { return .exact }
        if nm <= 0.50 { return .strong }
        if nm <= 1.00 { return .acceptable }
        if nm <= 1.50 { return .borderline }
        if nm <= 2.50 { return .outside }
        return .incompatible
    }
}

public struct LSLParameterComparison: Codable, Equatable, Identifiable, Sendable {
    public var id: String { parameterName }
    public let parameterName: String
    public let inputValue: Double
    public let referenceCenter: Double
    public let tolerance: Double
    public let weight: Double
    public let isCritical: Bool
    public let absoluteDifference: Double
    public let normalizedMiss: Double
    public let distanceOutsideTolerance: Double
    public let level: LSLToleranceLevel
    public let inTolerance: Bool
    public let weightedPenalty: Double
}

public struct LSLToleranceCandidateEvaluation: Codable, Equatable, Identifiable, Sendable {
    public var id: String { entryID }
    public let entryID: String
    public let displayName: String
    public let matchedCount: Int
    public let totalCount: Int
    public let exactCount: Int
    public let strongCount: Int
    public let acceptableCount: Int
    public let borderlineCount: Int
    public let outsideCount: Int
    public let incompatibleCount: Int
    public let criticalLevel6Failures: [String]
    public let failedParameters: [LSLParameterComparison]
    public let allParameters: [LSLParameterComparison]
    public let totalWeightedPenalty: Double
    public let meanNormalizedMiss: Double
    public let accepted: Bool
    public let plausible: Bool
    public let rejectionReasons: [String]
}

public struct LSLToleranceMatchAuditResult: Codable, Equatable, Sendable {
    public let scanID: String
    public let rawChecksum: String
    public let algorithmVersion: String
    public let status: LSLClassificationStatus
    public let matchedEntryID: String?
    public let matchedDisplayName: String?
    public let bestEntryID: String?
    public let bestPenalty: Double?
    public let secondBestEntryID: String?
    public let secondBestPenalty: Double?
    public let penaltySeparation: Double?
    public let reason: String
    public let rankedCandidates: [LSLToleranceCandidateEvaluation]
}

public enum LSLParameterToleranceMatcher {
    public static let algorithmVersion = "LSL-TOL-6LVL-1.0.0"

    /// Prospective discriminatory weights & critical flags frozen prior to blind testing.
    public static let criticalParameterNames: Set<String> = [
        "subband_0_db",
        "subband_2_db",
        "attenuation_slope_db_khz",
        "hf_scatter_db",
        "cepstral_2"
    ]

    public static func weight(for parameterName: String) -> Double {
        criticalParameterNames.contains(parameterName) ? 1.5 : 1.0
    }

    public static func evaluate(
        scanID: String,
        features: ExtractedConsumerFeatures,
        geometryCondition: String,
        prototypes: [CalibratedAcousticPrototype],
        qcPassed: Bool = true,
        minMatchedFraction: Double = 0.69,
        maxWeightedPenalty: Double = 2.25,
        ambiguousMinMatchedFraction: Double = 0.50,
        ambiguousMaxWeightedPenalty: Double = 4.50,
        minPenaltySeparation: Double = 0.45
    ) -> LSLToleranceMatchAuditResult {
        if !qcPassed {
            return LSLToleranceMatchAuditResult(
                scanID: scanID,
                rawChecksum: features.featureVectorChecksum,
                algorithmVersion: algorithmVersion,
                status: .invalid,
                matchedEntryID: nil,
                matchedDisplayName: nil,
                bestEntryID: nil,
                bestPenalty: nil,
                secondBestEntryID: nil,
                secondBestPenalty: nil,
                penaltySeparation: nil,
                reason: "QC_FAILED_INVALID_ACQUISITION",
                rankedCandidates: []
            )
        }

        let emptyProto = LSLSignatureLibraryEvaluator.matchingEmptyBaseline(
            geometryCondition: geometryCondition,
            prototypes: prototypes
        )
        let queryMap = LSLSignatureLibraryEvaluator.canonicalFeatureMap(
            from: features,
            emptyBaseline: emptyProto?.features
        )

        var grouped: [String: [CalibratedAcousticPrototype]] = [:]
        for p in prototypes {
            if let pg = p.geometryCondition, !pg.isEmpty, pg != geometryCondition { continue }
            if p.targetID == CalibratedAcousticPrototype.solidSurfaceTargetID { continue }
            if p.targetID == CalibratedAcousticPrototype.emptyContainerTargetID { continue }
            grouped[p.targetID, default: []].append(p)
        }
        guard !grouped.isEmpty else {
            return LSLToleranceMatchAuditResult(
                scanID: scanID,
                rawChecksum: features.featureVectorChecksum,
                algorithmVersion: algorithmVersion,
                status: .unknown,
                matchedEntryID: nil,
                matchedDisplayName: nil,
                bestEntryID: nil,
                bestPenalty: nil,
                secondBestEntryID: nil,
                secondBestPenalty: nil,
                penaltySeparation: nil,
                reason: "NO_PAIRED_TOLERANCE_MODELS",
                rankedCandidates: []
            )
        }

        let paramNames = LSLSignatureLibraryEvaluator.localVesselFeatureNames
        let defaultFloors = LSLSignatureLibraryEvaluator.localVesselDefaultScales
        var evaluations: [LSLToleranceCandidateEvaluation] = []

        for cid in grouped.keys.sorted() {
            guard let list = grouped[cid], !list.isEmpty else { continue }
            let placementReport = list.first(where: { $0.placementTrainingReport?.ready == true })?.placementTrainingReport
            let protoMaps = list.map {
                LSLSignatureLibraryEvaluator.canonicalFeatureMap(from: $0.features, emptyBaseline: emptyProto?.features)
            }
            let dispName = LSLCatalogBundleLoader.entry(forID: cid)?.displayName
                ?? ReferenceLiquidProfile.fusionLibrary.first(where: { $0.id == cid })?.displayName
                ?? (cid == "ETOH_PURE" ? "Ethanol (C₂H₅OH)" : cid)

            var allComps: [LSLParameterComparison] = []
            var failedComps: [LSLParameterComparison] = []
            var critL6: [String] = []
            var counts = [Int](repeating: 0, count: 6)
            var matchedCnt = 0
            var totalPenalty = 0.0
            var sumNM = 0.0

            for (idx, pname) in paramNames.enumerated() {
                let center: Double
                let tol: Double
                let w: Double
                let isCrit: Bool
                if let pStat = placementReport?.parameterStats[pname] {
                    center = pStat.classCenter
                    tol = pStat.finalTolerance
                    w = pStat.weight
                    isCrit = pStat.isCritical
                } else {
                    let vals = protoMaps.compactMap { $0[pname] }.filter(\.isFinite).sorted()
                    guard !vals.isEmpty else { continue }
                    let m = vals.count / 2
                    center = (vals.count % 2 != 0) ? vals[m] : 0.5 * (vals[m - 1] + vals[m])
                    let empVar = vals.count > 1
                        ? vals.reduce(0.0) { $0 + ($1 - center) * ($1 - center) } / Double(vals.count - 1)
                        : 0.0
                    let batchSD = list.compactMap { $0.featureStdDevs?[pname] }.filter { $0.isFinite && $0 > 0.0 }.max() ?? 0.0
                    tol = max(defaultFloors[idx], max(2.0 * sqrt(max(0.0, empVar)), 2.0 * batchSD))
                    w = weight(for: pname)
                    isCrit = criticalParameterNames.contains(pname)
                }

                let inputVal = queryMap[pname] ?? Double.nan
                let absDiff: Double
                let nm: Double
                let distOut: Double
                let lvl: LSLToleranceLevel
                let pen: Double
                if inputVal.isFinite {
                    absDiff = abs(inputVal - center)
                    nm = absDiff / tol
                    distOut = max(0.0, absDiff - tol)
                    lvl = LSLToleranceLevel.classify(normalizedMiss: nm)
                    pen = w * max(0.0, nm - 1.0)
                } else {
                    absDiff = Double.infinity
                    nm = Double.infinity
                    distOut = Double.infinity
                    lvl = .incompatible
                    pen = w * 5.0
                }

                if lvl.isInTolerance { matchedCnt += 1 }
                counts[lvl.rawValue - 1] += 1
                totalPenalty += pen
                sumNM += nm.isFinite ? nm : 10.0

                let comp = LSLParameterComparison(
                    parameterName: pname,
                    inputValue: inputVal,
                    referenceCenter: center,
                    tolerance: tol,
                    weight: w,
                    isCritical: isCrit,
                    absoluteDifference: absDiff,
                    normalizedMiss: nm,
                    distanceOutsideTolerance: distOut,
                    level: lvl,
                    inTolerance: lvl.isInTolerance,
                    weightedPenalty: pen
                )
                allComps.append(comp)
                if !lvl.isInTolerance { failedComps.append(comp) }
                if isCrit && lvl == .incompatible { critL6.append(pname) }
            }

            let totalN = allComps.count
            let minReq = max(1, Int(ceil(minMatchedFraction * Double(totalN))))
            let ambReq = max(1, Int(ceil(ambiguousMinMatchedFraction * Double(totalN))))
            var rejReasons: [String] = []
            if !critL6.isEmpty {
                rejReasons.append("CRITICAL_L6:\(critL6.joined(separator: ","))")
            }
            if matchedCnt < minReq {
                rejReasons.append("MATCHED:\(matchedCnt)/\(totalN)<\(minReq)")
            }
            if totalPenalty > maxWeightedPenalty {
                rejReasons.append(String(format: "PENALTY:%.2f>%.2f", totalPenalty, maxWeightedPenalty))
            }
            let accepted = rejReasons.isEmpty
            let plausible = accepted || (critL6.isEmpty && matchedCnt >= ambReq && totalPenalty <= ambiguousMaxWeightedPenalty)

            evaluations.append(
                LSLToleranceCandidateEvaluation(
                    entryID: cid,
                    displayName: dispName,
                    matchedCount: matchedCnt,
                    totalCount: totalN,
                    exactCount: counts[0],
                    strongCount: counts[1],
                    acceptableCount: counts[2],
                    borderlineCount: counts[3],
                    outsideCount: counts[4],
                    incompatibleCount: counts[5],
                    criticalLevel6Failures: critL6,
                    failedParameters: failedComps.sorted { $0.normalizedMiss > $1.normalizedMiss },
                    allParameters: allComps,
                    totalWeightedPenalty: totalPenalty,
                    meanNormalizedMiss: sumNM / Double(max(1, totalN)),
                    accepted: accepted,
                    plausible: plausible,
                    rejectionReasons: rejReasons
                )
            )
        }

        evaluations.sort { a, b in
            if a.criticalLevel6Failures.count != b.criticalLevel6Failures.count {
                return a.criticalLevel6Failures.count < b.criticalLevel6Failures.count
            }
            let pa = (a.totalWeightedPenalty * 1e6).rounded()
            let pb = (b.totalWeightedPenalty * 1e6).rounded()
            if pa != pb { return pa < pb }
            if a.matchedCount != b.matchedCount { return a.matchedCount > b.matchedCount }
            let ma = (a.meanNormalizedMiss * 1e6).rounded()
            let mb = (b.meanNormalizedMiss * 1e6).rounded()
            if ma != mb { return ma < mb }
            return a.entryID < b.entryID
        }

        guard let best = evaluations.first else {
            return LSLToleranceMatchAuditResult(
                scanID: scanID,
                rawChecksum: features.featureVectorChecksum,
                algorithmVersion: algorithmVersion,
                status: .unknown,
                matchedEntryID: nil,
                matchedDisplayName: nil,
                bestEntryID: nil,
                bestPenalty: nil,
                secondBestEntryID: nil,
                secondBestPenalty: nil,
                penaltySeparation: nil,
                reason: "NO_EVALUATED_CANDIDATES",
                rankedCandidates: []
            )
        }
        let second = evaluations.count > 1 ? evaluations[1] : nil
        let sep = second.map { $0.totalWeightedPenalty - best.totalWeightedPenalty }

        if !evaluations.contains(where: \.plausible) {
            return LSLToleranceMatchAuditResult(
                scanID: scanID,
                rawChecksum: features.featureVectorChecksum,
                algorithmVersion: algorithmVersion,
                status: .unknown,
                matchedEntryID: nil,
                matchedDisplayName: nil,
                bestEntryID: best.entryID,
                bestPenalty: best.totalWeightedPenalty,
                secondBestEntryID: second?.entryID,
                secondBestPenalty: second?.totalWeightedPenalty,
                penaltySeparation: sep,
                reason: String(
                    format: "NO_CLASS_SATISFIED_TOLERANCE: nearest=%@ (%d/%d, pen=%.2f)",
                    best.entryID, best.matchedCount, best.totalCount, best.totalWeightedPenalty
                ),
                rankedCandidates: evaluations
            )
        }

        let passesSep = sep.map { $0 >= minPenaltySeparation } ?? true
        if best.accepted && passesSep {
            return LSLToleranceMatchAuditResult(
                scanID: scanID,
                rawChecksum: features.featureVectorChecksum,
                algorithmVersion: algorithmVersion,
                status: .match,
                matchedEntryID: best.entryID,
                matchedDisplayName: best.displayName,
                bestEntryID: best.entryID,
                bestPenalty: best.totalWeightedPenalty,
                secondBestEntryID: second?.entryID,
                secondBestPenalty: second?.totalWeightedPenalty,
                penaltySeparation: sep,
                reason: String(
                    format: "ACCEPTED: %d/%d in tolerance, penalty=%.2f",
                    best.matchedCount, best.totalCount, best.totalWeightedPenalty
                ),
                rankedCandidates: evaluations
            )
        }

        return LSLToleranceMatchAuditResult(
            scanID: scanID,
            rawChecksum: features.featureVectorChecksum,
            algorithmVersion: algorithmVersion,
            status: .ambiguous,
            matchedEntryID: nil,
            matchedDisplayName: nil,
            bestEntryID: best.entryID,
            bestPenalty: best.totalWeightedPenalty,
            secondBestEntryID: second?.entryID,
            secondBestPenalty: second?.totalWeightedPenalty,
            penaltySeparation: sep,
            reason: String(
                format: "AMBIGUOUS: best=%@ (pen=%.2f) vs second=%@ (sep=%.2f)",
                best.entryID, best.totalWeightedPenalty, second?.entryID ?? "none", sep ?? 0.0
            ),
            rankedCandidates: evaluations
        )
    }
}

// MARK: - 5-Placement x 4-Scan Robust MAD Statistical Pairing Engine (v0.7.2 Build 32)

public struct LSLPlacementScanSnapshot: Codable, Equatable, Sendable {
    public let scanIndex: Int
    public let placementID: String
    public let placementCondition: String
    public let replicateInPlacement: Int
    public let timestampISO: String
    public let geometryCondition: String
    public let emptyReferenceID: String?
    public let checksum: String
    public let parameters: [String: Double]
    public let envelope64DB: [Double]
    public let qualityStatus: String

    public init(
        scanIndex: Int,
        placementID: String,
        placementCondition: String,
        replicateInPlacement: Int,
        timestampISO: String,
        geometryCondition: String,
        emptyReferenceID: String?,
        checksum: String,
        parameters: [String: Double],
        envelope64DB: [Double],
        qualityStatus: String
    ) {
        self.scanIndex = scanIndex
        self.placementID = placementID
        self.placementCondition = placementCondition
        self.replicateInPlacement = replicateInPlacement
        self.timestampISO = timestampISO
        self.geometryCondition = geometryCondition
        self.emptyReferenceID = emptyReferenceID
        self.checksum = checksum
        self.parameters = parameters
        self.envelope64DB = envelope64DB
        self.qualityStatus = qualityStatus
    }
}

public struct LSLParameterPlacementStats: Codable, Equatable, Sendable {
    public let parameterName: String
    public let rawValues: [Double]
    public let placementCenters: [String: Double]
    public let classCenter: Double
    public let withinPlacementScale: Double
    public let betweenPlacementScale: Double
    public let operatingScale: Double
    public let toleranceMultiplier: Double
    public let resolutionFloor: Double
    public let finalTolerance: Double
    public let weight: Double
    public let isCritical: Bool
}

public struct LSLPlacementPairReport: Codable, Equatable, Sendable {
    public let sampleID: String
    public let knownIdentity: String
    public let pairSessionID: String
    public let validScanCount: Int
    public let totalScanCount: Int
    public let validPlacementCount: Int
    public let ready: Bool
    public let statusLabel: String
    public let failureReasons: [String]
    public let emptyReferenceID: String?
    public let geometryCondition: String
    public let parameterStats: [String: LSLParameterPlacementStats]
    public let placementEnvelopes64: [String: [Double]]
    public let finalReferenceEnvelope64: [Double]
    public let allScans: [LSLPlacementScanSnapshot]
    public let centerMethod: String
    public let toleranceMethod: String
}

public enum LSLPlacementPairingEngine {
    public static let nistMADScale: Double = 1.4826
    public static let requiredPlacements: [String] = ["P1", "P2", "P3", "P4", "P5"]
    public static let placementConditions: [String: String] = [
        "P1": "INITIAL_NOMINAL",
        "P2": "REMOVE_AND_REPLACE_1",
        "P3": "REMOVE_AND_REPLACE_2",
        "P4": "PRESCRIBED_SHIFT_ROTATION_1",
        "P5": "PRESCRIBED_SHIFT_ROTATION_2"
    ]
    public static let resolutionFloors: [String: Double] = [
        "spectral_centroid_hz": 25.0,
        "log_decay_db_per_s": 0.10,
        "attenuation_slope_db_khz": 0.15,
        "intra_scan_persistence": 0.05,
        "peak_dbfs": 0.15,
        "hf_scatter_db": 0.20,
        "subband_0_db": 0.25,
        "subband_1_db": 0.25,
        "subband_2_db": 0.25,
        "subband_4_db": 0.25,
        "cepstral_1": 0.30,
        "cepstral_2": 0.30,
        "cepstral_3": 0.30
    ]

    private static func median(_ values: [Double]) -> Double {
        let s = values.sorted()
        guard !s.isEmpty else { return 0.0 }
        let m = s.count / 2
        return (s.count % 2 != 0) ? s[m] : 0.5 * (s[m - 1] + s[m])
    }

    private static func mad(_ values: [Double], center: Double) -> Double {
        median(values.map { abs($0 - center) })
    }

    /// Computes Steps 1–8 of the 5x4 placement-aware robust MAD Pair protocol.
    public static func evaluate(
        sampleID: String,
        knownIdentity: String,
        pairSessionID: String,
        scans: [LSLPlacementScanSnapshot],
        emptyEnvelope64DB: [Double]? = nil,
        requireEmptyReference: Bool = true,
        toleranceMultiplier: Double = 2.0
    ) -> LSLPlacementPairReport {
        var failures: [String] = []
        let validScans = scans.filter { $0.qualityStatus == "VALID" }
        if validScans.count < 20 {
            failures.append("INSUFFICIENT_VALID_SCANS:\(validScans.count)<20")
        }

        var byPlacement: [String: [LSLPlacementScanSnapshot]] = [:]
        for s in validScans {
            byPlacement[s.placementID, default: []].append(s)
        }
        let validPlacements = byPlacement.keys.sorted().filter { (byPlacement[$0]?.count ?? 0) >= 4 }
        if validPlacements.count < 5 {
            failures.append("INSUFFICIENT_VALID_PLACEMENTS:\(validPlacements.count)<5")
        }
        for pid in byPlacement.keys.sorted() {
            let cnt = byPlacement[pid]?.count ?? 0
            if cnt < 4 {
                failures.append("PLACEMENT_\(pid)_TOO_FEW_SCANS:\(cnt)<4")
            }
        }

        let geoms = Set(validScans.map(\.geometryCondition).filter { !$0.isEmpty })
        if geoms.count > 1 {
            failures.append("GEOMETRY_CHANGED_DURING_PAIR:\(geoms.sorted().joined(separator: ","))")
        }
        let geom = geoms.first ?? GeometryTestCondition.stationary15InBaseline.rawValue

        let emptyID = validScans.compactMap(\.emptyReferenceID).first(where: { !$0.isEmpty })
        if requireEmptyReference && emptyID == nil {
            failures.append("MISSING_EMPTY_CUP_REFERENCE")
        }

        let paramNames = LSLSignatureLibraryEvaluator.localVesselFeatureNames
        var missingParam = false
        for pname in paramNames {
            for s in validScans {
                guard let v = s.parameters[pname], v.isFinite else {
                    failures.append("MISSING_OR_NONFINITE_PARAM:\(pname)_scan\(s.scanIndex)")
                    missingParam = true
                    break
                }
            }
        }

        var statsMap: [String: LSLParameterPlacementStats] = [:]
        if !validPlacements.isEmpty && !missingParam {
            for pname in paramNames {
                let rawVals = validScans.compactMap { $0.parameters[pname] }
                var pCenters: [String: Double] = [:]
                var withinMADs: [Double] = []
                for pid in byPlacement.keys.sorted() {
                    let pVals = (byPlacement[pid] ?? []).compactMap { $0.parameters[pname] }
                    guard !pVals.isEmpty else { continue }
                    let pc = median(pVals)
                    pCenters[pid] = pc
                    withinMADs.append(mad(pVals, center: pc))
                }
                let centerVals = Array(pCenters.values)
                let classCenter = median(centerVals)
                let withinScale = nistMADScale * median(withinMADs)
                let betweenScale = nistMADScale * mad(centerVals, center: classCenter)
                let operatingScale = max(withinScale, betweenScale)
                let floorVal = resolutionFloors[pname] ?? 0.25
                let finalTol = max(toleranceMultiplier * operatingScale, floorVal)
                let isCrit = LSLParameterToleranceMatcher.criticalParameterNames.contains(pname)
                let w = LSLParameterToleranceMatcher.weight(for: pname)

                statsMap[pname] = LSLParameterPlacementStats(
                    parameterName: pname,
                    rawValues: rawVals,
                    placementCenters: pCenters,
                    classCenter: classCenter,
                    withinPlacementScale: withinScale,
                    betweenPlacementScale: betweenScale,
                    operatingScale: operatingScale,
                    toleranceMultiplier: toleranceMultiplier,
                    resolutionFloor: floorVal,
                    finalTolerance: finalTol,
                    weight: w,
                    isCritical: isCrit
                )
            }
        }

        var placementEnvs: [String: [Double]] = [:]
        var finalEnv: [Double] = []
        let envLen = validScans.first?.envelope64DB.count ?? 0
        if envLen >= 8 && validScans.allSatisfy({ $0.envelope64DB.count == envLen }) {
            for pid in byPlacement.keys.sorted() {
                let normList = (byPlacement[pid] ?? []).map {
                    LSLBoundedNCCMatcher.normalizeEnvelope(raw: $0.envelope64DB, emptyReference: emptyEnvelope64DB)
                }
                placementEnvs[pid] = (0..<envLen).map { k in median(normList.map { $0[k] }) }
            }
            let pEnvList = Array(placementEnvs.values)
            if !pEnvList.isEmpty {
                finalEnv = (0..<envLen).map { k in median(pEnvList.map { $0[k] }) }
            }
        }

        let ready = failures.isEmpty
        return LSLPlacementPairReport(
            sampleID: sampleID,
            knownIdentity: knownIdentity,
            pairSessionID: pairSessionID,
            validScanCount: validScans.count,
            totalScanCount: scans.count,
            validPlacementCount: validPlacements.count,
            ready: ready,
            statusLabel: ready ? "READY" : "NOT READY",
            failureReasons: failures,
            emptyReferenceID: emptyID,
            geometryCondition: geom,
            parameterStats: statsMap,
            placementEnvelopes64: placementEnvs,
            finalReferenceEnvelope64: finalEnv,
            allScans: scans,
            centerMethod: "MEDIAN_OF_5_PLACEMENT_MEDIANS",
            toleranceMethod: "MAX_WITHIN_BETWEEN_SCALED_MAD_X_MULT_WITH_FLOOR"
        )
    }

    /// Exports all 20 preserved scans + derived metadata in the canonical 20-scan CSV schema.
    public static func exportCSVText(
        report: LSLPlacementPairReport,
        appVersion: String = "0.8.5",
        buildNumber: String = "32"
    ) -> String {
        let params = LSLSignatureLibraryEvaluator.localVesselFeatureNames
        let header = [
            "schema_version", "app_version", "build_number", "library_version", "pair_session_id",
            "sample_id", "known_identity", "scan_index", "placement_id", "placement_condition",
            "replicate_in_placement", "timestamp_utc", "geometry_id", "empty_reference_scan_id",
            "raw_signal_checksum", "quality_status"
        ] + params + ["center_method", "tolerance_method", "paired_flag", "notes"]
        var lines: [String] = [header.joined(separator: ",")]
        let notes = report.ready ? "" : report.failureReasons.joined(separator: "; ")
        for s in report.allScans {
            var cols: [String] = [
                "1.0.0", appVersion, buildNumber, "2.1.0", report.pairSessionID,
                report.sampleID, "\"\(report.knownIdentity)\"", "\(s.scanIndex)", s.placementID, s.placementCondition,
                "\(s.replicateInPlacement)", s.timestampISO, s.geometryCondition, s.emptyReferenceID ?? "",
                s.checksum, s.qualityStatus
            ]
            for p in params {
                if let v = s.parameters[p], v.isFinite {
                    cols.append(String(format: "%.6f", v))
                } else {
                    cols.append("")
                }
            }
            cols.append(contentsOf: [report.centerMethod, report.toleranceMethod, report.ready ? "TRUE" : "FALSE", "\"\(notes)\""])
            lines.append(cols.joined(separator: ","))
        }
        return lines.joined(separator: "\n")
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
            let isSingleBorderline = result.identityResult.plausibleCandidates.count <= 1
            return ChemicalTuneProfile(
                formulaDisplay: isSingleBorderline
                    ? "BORDERLINE • Outside Match Bound"
                    : "AMBIGUOUS • Multiple Plausible Classes",
                mappingSummary: isSingleBorderline
                    ? "Unresolved suspended voicing derived from measured acoustic features outside the strict match bound."
                    : "Unresolved suspended voicing derived from measured acoustic features and multi-class overlap.",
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
