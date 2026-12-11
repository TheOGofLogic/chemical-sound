import CryptoKit
import Foundation

// MARK: - Complete Multimodal Liquid Analyzer Library & Comparator (`Library.docx` P0 + P1)
// Scope Boundary:
// - Strictly implements `Library.docx` RTM-001 through RTM-040 inside `chemical-sound`.
// - Reuses the 5-state `TemperatureInsignia` subsystem cleanly (RTM-010..012).
// - Zero Build 12 echo-bench dependencies or unvalidated acoustic-ToF temperature logic.

public enum AnalyzerMode: String, Codable, Equatable, CaseIterable, Sendable {
    case train20 = "train20"
    case measure20 = "measure20"
    case quickScan1 = "quickScan1"
}

public enum DatasetPartition: String, Codable, Equatable, CaseIterable, Sendable {
    case development = "DEVELOPMENT"
    case thresholdCalibration = "THRESHOLD_CALIBRATION"
    case blindValidation = "BLIND_VALIDATION"
}

public enum ReadingValidationStatus: String, Codable, Equatable, CaseIterable, Sendable {
    case valid = "VALID"
    case validWithWarning = "VALID_WITH_WARNING"
    case outlier = "OUTLIER"
    case invalid = "INVALID"
}

public enum ReadingDisposition: String, Codable, Equatable, CaseIterable, Sendable {
    case identified = "IDENTIFIED"
    case ambiguous = "AMBIGUOUS"
    case unknown = "UNKNOWN"
    case invalidMeasurement = "INVALID_MEASUREMENT"
}

public enum ThresholdOutcome: String, Codable, Equatable, CaseIterable, Sendable {
    case pass = "PASS"
    case borderline = "BORDERLINE"
    case fail = "FAIL"
    case notEvaluated = "NOT_EVALUATED"
}

public enum ConfirmationTier: String, Codable, Equatable, Sendable {
    case singleScanScreened = "SINGLE_SCAN_SCREENED"
    case multiScanConfirmed = "MULTI_SCAN_CONFIRMED"
    case none = "NONE"
}

public enum GuardOutcomeStatus: String, Codable, Equatable, CaseIterable, Sendable {
    case consistentWithReference = "CONSISTENT WITH REFERENCE"
    case significantChangeDetected = "SIGNIFICANT CHANGE DETECTED"
    case inconclusive = "INCONCLUSIVE"
    case invalidMeasurement = "INVALID MEASUREMENT"
}

public enum SixBlockSummaryStatus: String, Codable, Equatable, CaseIterable, Sendable {
    case noRepeatedChangeDetected = "NO REPEATED CHANGE DETECTED"
    case isolatedChangeResult = "ISOLATED CHANGE RESULT"
    case mixedResult = "MIXED RESULT"
    case repeatedChangeDetected = "REPEATED CHANGE DETECTED"
    case highlyRepeatableChangeDetected = "HIGHLY REPEATABLE CHANGE DETECTED"
    case invalid = "INVALID MEASUREMENT"
}

public enum LibraryComparatorError: Error, Equatable, LocalizedError, Sendable {
    case readOnlyModeViolation(mode: AnalyzerMode)
    case partitionLeakageViolation(expected: DatasetPartition, actual: DatasetPartition)
    case insufficientTrainingReadings(have: Int, required: Int)
    case validationAccuracyNotPermittedInTraining
    case invalidSixBlockCount(have: Int)
    case uncalibratedPathAttenuationForbidden(frequencyHz: Double)

    public var errorDescription: String? {
        switch self {
        case .readOnlyModeViolation(let mode):
            return "Library mutation forbidden in read-only mode '\(mode.rawValue)'."
        case .partitionLeakageViolation(let expected, let actual):
            return "Partition isolation error: expected '\(expected.rawValue)', got '\(actual.rawValue)'."
        case .insufficientTrainingReadings(let have, let req):
            return "Training requires at least \(req) usable readings (got \(have))."
        case .validationAccuracyNotPermittedInTraining:
            return "Training mode cannot output validation accuracy claims."
        case .invalidSixBlockCount(let have):
            return "Six-block verification requires exactly 6 discrete blocks (got \(have))."
        case .uncalibratedPathAttenuationForbidden(let f):
            return "AttenuationPoint at \(f) Hz cannot populate attenuation_db_per_meter without path calibration."
        }
    }
}

// MARK: - Complete Physical Observation (`LiquidReading`) & Attenuation Spectrum (`AttenuationPoint`)

public struct AttenuationPoint: Codable, Equatable, Sendable {
    public let frequencyHz: Double
    public let transmittedAmplitude: Double
    public let receivedAmplitude: Double
    public let insertionLossDB: Double
    public let attenuationDBPerMeter: Double?
    public let snrDB: Double
    public let qualityOutcome: ThresholdOutcome

    private enum CodingKeys: String, CodingKey {
        case frequencyHz = "frequency_hz"
        case transmittedAmplitude = "transmitted_amplitude"
        case receivedAmplitude = "received_amplitude"
        case insertionLossDB = "insertion_loss_db"
        case attenuationDBPerMeter = "attenuation_db_per_meter"
        case snrDB = "snr_db"
        case qualityOutcome = "quality_outcome"
    }

    public init(
        frequencyHz: Double,
        transmittedAmplitude: Double,
        receivedAmplitude: Double,
        insertionLossDB: Double,
        attenuationDBPerMeter: Double? = nil,
        pathCalibrated: Bool = false,
        snrDB: Double = 20.0,
        qualityOutcome: ThresholdOutcome = .pass
    ) throws {
        if attenuationDBPerMeter != nil && !pathCalibrated {
            throw LibraryComparatorError.uncalibratedPathAttenuationForbidden(frequencyHz: frequencyHz)
        }
        self.frequencyHz = frequencyHz
        self.transmittedAmplitude = transmittedAmplitude
        self.receivedAmplitude = receivedAmplitude
        self.insertionLossDB = insertionLossDB
        self.attenuationDBPerMeter = attenuationDBPerMeter
        self.snrDB = snrDB
        self.qualityOutcome = qualityOutcome
    }
}

public struct ThermalResponseFingerprint: Codable, Equatable, Sendable {
    public let thermalRiseC: Double?
    public let heatingSlopeCPerSecond: Double?
    public let coolingSlopeCPerSecond: Double?
    public let thermalTimeConstantSeconds: Double?

    private enum CodingKeys: String, CodingKey {
        case thermalRiseC = "thermal_rise_c"
        case heatingSlopeCPerSecond = "heating_slope_c_per_second"
        case coolingSlopeCPerSecond = "cooling_slope_c_per_second"
        case thermalTimeConstantSeconds = "thermal_time_constant_seconds"
    }

    public init(
        thermalRiseC: Double? = nil,
        heatingSlopeCPerSecond: Double? = nil,
        coolingSlopeCPerSecond: Double? = nil,
        thermalTimeConstantSeconds: Double? = nil
    ) {
        self.thermalRiseC = thermalRiseC
        self.heatingSlopeCPerSecond = heatingSlopeCPerSecond
        self.coolingSlopeCPerSecond = coolingSlopeCPerSecond
        self.thermalTimeConstantSeconds = thermalTimeConstantSeconds
    }
}

/// Complete physical scan record (`Library.docx` RTM-001..009, RTM-013..015).
/// Preserves raw evidence without destructive mutation or deletion.
public struct LiquidReading: Codable, Equatable, Identifiable, Sendable {
    public var id: String { readingID }
    public let readingID: String
    public let timestampISO: String
    public let datasetPartition: DatasetPartition
    public let temperatureC: Double?
    public let secondaryTemperatureC: Double?
    public let temperatureAnchorStable: Bool
    public let thermalEvidenceConflicting: Bool
    public let resonanceFrequencyHz: Double?
    public let peakFrequencyHz: Double?
    public let transmittedAmplitude: Double?
    public let receivedAmplitude: Double?
    public let normalizedAmplitude: Double?
    public let referenceFrequencyHz: Double?
    public let insertionLossDB: Double?
    public let attenuationSpectrum: [AttenuationPoint]
    public let timeOfFlightSeconds: Double?
    public let waveformShapeScore: Double?
    public let spectralShape: [Double]
    public let thermalResponse: ThermalResponseFingerprint?
    public let acousticPathLengthMeters: Double?
    public let geometryCondition: String
    public let couplingMode: String
    public let geometryDeviationMM: Double?
    public let snrDB: Double
    public let clippingFraction: Double
    public let qualityStatus: ReadingValidationStatus
    public let qualityFlags: [String]
    public let outlierFlag: Bool
    public let outlierReason: String?
    public let rawWaveformSHA256: String?

    private enum CodingKeys: String, CodingKey {
        case readingID = "reading_id"
        case timestampISO = "timestamp_iso"
        case datasetPartition = "dataset_partition"
        case temperatureC = "temperature_c"
        case secondaryTemperatureC = "secondary_temperature_c"
        case temperatureAnchorStable = "temperature_anchor_stable"
        case thermalEvidenceConflicting = "thermal_evidence_conflicting"
        case resonanceFrequencyHz = "resonance_frequency_hz"
        case peakFrequencyHz = "peak_frequency_hz"
        case transmittedAmplitude = "transmitted_amplitude"
        case receivedAmplitude = "received_amplitude"
        case normalizedAmplitude = "normalized_amplitude"
        case referenceFrequencyHz = "reference_frequency_hz"
        case insertionLossDB = "insertion_loss_db"
        case attenuationSpectrum = "attenuation_spectrum"
        case timeOfFlightSeconds = "time_of_flight_seconds"
        case waveformShapeScore = "waveform_shape_score"
        case spectralShape = "spectral_shape"
        case thermalResponse = "thermal_response"
        case acousticPathLengthMeters = "acoustic_path_length_meters"
        case geometryCondition = "geometry_condition"
        case couplingMode = "coupling_mode"
        case geometryDeviationMM = "geometry_deviation_mm"
        case snrDB = "snr_db"
        case clippingFraction = "clipping_fraction"
        case qualityStatus = "quality_status"
        case qualityFlags = "quality_flags"
        case outlierFlag = "outlier_flag"
        case outlierReason = "outlier_reason"
        case rawWaveformSHA256 = "raw_waveform_sha256"
    }

    public init(
        readingID: String,
        timestampISO: String = "2026-12-11T00:00:00Z",
        datasetPartition: DatasetPartition = .blindValidation,
        temperatureC: Double? = nil,
        secondaryTemperatureC: Double? = nil,
        temperatureAnchorStable: Bool = true,
        thermalEvidenceConflicting: Bool = false,
        resonanceFrequencyHz: Double? = nil,
        peakFrequencyHz: Double? = nil,
        transmittedAmplitude: Double? = nil,
        receivedAmplitude: Double? = nil,
        normalizedAmplitude: Double? = nil,
        referenceFrequencyHz: Double? = nil,
        insertionLossDB: Double? = nil,
        attenuationSpectrum: [AttenuationPoint] = [],
        timeOfFlightSeconds: Double? = nil,
        waveformShapeScore: Double? = nil,
        spectralShape: [Double] = [],
        thermalResponse: ThermalResponseFingerprint? = nil,
        acousticPathLengthMeters: Double? = nil,
        geometryCondition: String = "FIXED_JIG_V1",
        couplingMode: String = "DIRECT_CONTACT",
        geometryDeviationMM: Double? = nil,
        snrDB: Double = 22.0,
        clippingFraction: Double = 0.0,
        qualityStatus: ReadingValidationStatus = .valid,
        qualityFlags: [String] = [],
        outlierFlag: Bool = false,
        outlierReason: String? = nil,
        rawWaveformSHA256: String? = nil
    ) {
        self.readingID = readingID
        self.timestampISO = timestampISO
        self.datasetPartition = datasetPartition
        self.temperatureC = temperatureC
        self.secondaryTemperatureC = secondaryTemperatureC
        self.temperatureAnchorStable = temperatureAnchorStable
        self.thermalEvidenceConflicting = thermalEvidenceConflicting
        self.resonanceFrequencyHz = resonanceFrequencyHz
        self.peakFrequencyHz = peakFrequencyHz
        self.transmittedAmplitude = transmittedAmplitude
        self.receivedAmplitude = receivedAmplitude
        if let norm = normalizedAmplitude {
            self.normalizedAmplitude = norm
        } else if let tx = transmittedAmplitude, let rx = receivedAmplitude, tx.isFinite, rx.isFinite, tx > 0 {
            self.normalizedAmplitude = rx / tx
        } else {
            self.normalizedAmplitude = nil
        }
        self.referenceFrequencyHz = referenceFrequencyHz
        self.insertionLossDB = insertionLossDB
        self.attenuationSpectrum = attenuationSpectrum
        self.timeOfFlightSeconds = timeOfFlightSeconds
        self.waveformShapeScore = waveformShapeScore
        self.spectralShape = spectralShape
        self.thermalResponse = thermalResponse
        self.acousticPathLengthMeters = acousticPathLengthMeters
        self.geometryCondition = geometryCondition
        self.couplingMode = couplingMode
        self.geometryDeviationMM = geometryDeviationMM
        self.snrDB = snrDB
        self.clippingFraction = clippingFraction
        self.qualityStatus = qualityStatus
        self.qualityFlags = qualityFlags
        self.outlierFlag = outlierFlag
        self.outlierReason = outlierReason
        self.rawWaveformSHA256 = rawWaveformSHA256
    }

    public func flaggedAsOutlier(reason: String) -> LiquidReading {
        LiquidReading(
            readingID: readingID,
            timestampISO: timestampISO,
            datasetPartition: datasetPartition,
            temperatureC: temperatureC,
            secondaryTemperatureC: secondaryTemperatureC,
            temperatureAnchorStable: temperatureAnchorStable,
            thermalEvidenceConflicting: thermalEvidenceConflicting,
            resonanceFrequencyHz: resonanceFrequencyHz,
            peakFrequencyHz: peakFrequencyHz,
            transmittedAmplitude: transmittedAmplitude,
            receivedAmplitude: receivedAmplitude,
            normalizedAmplitude: normalizedAmplitude,
            referenceFrequencyHz: referenceFrequencyHz,
            insertionLossDB: insertionLossDB,
            attenuationSpectrum: attenuationSpectrum,
            timeOfFlightSeconds: timeOfFlightSeconds,
            waveformShapeScore: waveformShapeScore,
            spectralShape: spectralShape,
            thermalResponse: thermalResponse,
            acousticPathLengthMeters: acousticPathLengthMeters,
            geometryCondition: geometryCondition,
            couplingMode: couplingMode,
            geometryDeviationMM: geometryDeviationMM,
            snrDB: snrDB,
            clippingFraction: clippingFraction,
            qualityStatus: .outlier,
            qualityFlags: qualityFlags.contains("OUTLIER_FLAGGED") ? qualityFlags : qualityFlags + ["OUTLIER_FLAGGED"],
            outlierFlag: true,
            outlierReason: reason,
            rawWaveformSHA256: rawWaveformSHA256
        )
    }

    /// Scalar feature map mapped to canonical field keys (`RTM-001`, `RTM-003`).
    public var scalarFeatureMap: [String: Double] {
        var out: [String: Double] = [:]
        if let v = resonanceFrequencyHz, v.isFinite { out["resonance_frequency_hz"] = v }
        if let v = peakFrequencyHz, v.isFinite { out["peak_frequency_hz"] = v }
        if let v = normalizedAmplitude, v.isFinite { out["normalized_amplitude"] = v }
        if let v = insertionLossDB, v.isFinite { out["insertion_loss_db"] = v }
        if let v = timeOfFlightSeconds, v.isFinite { out["time_of_flight_seconds"] = v }
        if let v = waveformShapeScore, v.isFinite { out["waveform_shape_score"] = v }
        if let v = thermalResponse?.thermalTimeConstantSeconds, v.isFinite {
            out["thermal_time_constant_seconds"] = v
        }
        return out
    }
}

// MARK: - Frozen Thresholds & Replayable Audit Snapshots (`RTM-028`..`RTM-030`)

public struct AppliedThresholds: Codable, Equatable, Sendable {
    public let thresholdSetID: String
    public let thresholdVersion: String
    public let frozenAtISO: String
    public let isProvisional: Bool
    public let minimumSNRDB: Double
    public let maximumClippingFraction: Double
    public let minimumAttemptedReadings: Int
    public let minimumQualityValidReadings: Int
    public let minimumPostOutlierReadings: Int
    public let maximumOutlierFraction: Double
    public let maximumGeometryDeviationMM: Double
    public let minimumIdentificationScore: Double
    public let minimumCandidateScore: Double
    public let minimumWinnerSeparation: Double
    public let borderlineWinnerSeparation: Double
    public let minimumAttenuationSpectrumSimilarity: Double
    public let minimumWaveformSimilarity: Double
    public let maximumNormalizedToFErrorSD: Double
    public let minimumThermalSimilarity: Double
    public let minimumIndependentModalitiesRequired: Int
    public let guardConsistentMinSimilarity: Double
    public let guardInconclusiveMinSimilarity: Double
    public let configurationHashSHA256: String

    private enum CodingKeys: String, CodingKey {
        case thresholdSetID = "threshold_set_id"
        case thresholdVersion = "threshold_version"
        case frozenAtISO = "frozen_at_iso"
        case isProvisional = "is_provisional"
        case minimumSNRDB = "minimum_snr_db"
        case maximumClippingFraction = "maximum_clipping_fraction"
        case minimumAttemptedReadings = "minimum_attempted_readings"
        case minimumQualityValidReadings = "minimum_quality_valid_readings"
        case minimumPostOutlierReadings = "minimum_post_outlier_readings"
        case maximumOutlierFraction = "maximum_outlier_fraction"
        case maximumGeometryDeviationMM = "maximum_geometry_deviation_mm"
        case minimumIdentificationScore = "minimum_identification_score"
        case minimumCandidateScore = "minimum_candidate_score"
        case minimumWinnerSeparation = "minimum_winner_separation"
        case borderlineWinnerSeparation = "borderline_winner_separation"
        case minimumAttenuationSpectrumSimilarity = "minimum_attenuation_spectrum_similarity"
        case minimumWaveformSimilarity = "minimum_waveform_similarity"
        case maximumNormalizedToFErrorSD = "maximum_normalized_tof_error_sd"
        case minimumThermalSimilarity = "minimum_thermal_similarity"
        case minimumIndependentModalitiesRequired = "minimum_independent_modalities_required"
        case guardConsistentMinSimilarity = "guard_consistent_min_similarity"
        case guardInconclusiveMinSimilarity = "guard_inconclusive_min_similarity"
        case configurationHashSHA256 = "configuration_hash_sha256"
    }

    public init(
        thresholdSetID: String = "LA_PROVISIONAL_TH_V1",
        thresholdVersion: String = "1.0.0-provisional",
        frozenAtISO: String = "2026-12-11T00:00:00Z",
        isProvisional: Bool = true,
        minimumSNRDB: Double = 15.0,
        maximumClippingFraction: Double = 0.001,
        minimumAttemptedReadings: Int = 10,
        minimumQualityValidReadings: Int = 8,
        minimumPostOutlierReadings: Int = 5,
        maximumOutlierFraction: Double = 0.20,
        maximumGeometryDeviationMM: Double = 5.0,
        minimumIdentificationScore: Double = 0.85,
        minimumCandidateScore: Double = 0.65,
        minimumWinnerSeparation: Double = 0.15,
        borderlineWinnerSeparation: Double = 0.08,
        minimumAttenuationSpectrumSimilarity: Double = 0.80,
        minimumWaveformSimilarity: Double = 0.85,
        maximumNormalizedToFErrorSD: Double = 2.0,
        minimumThermalSimilarity: Double = 0.75,
        minimumIndependentModalitiesRequired: Int = 3,
        guardConsistentMinSimilarity: Double = 0.90,
        guardInconclusiveMinSimilarity: Double = 0.75,
        configurationHashSHA256: String? = nil
    ) {
        self.thresholdSetID = thresholdSetID
        self.thresholdVersion = thresholdVersion
        self.frozenAtISO = frozenAtISO
        self.isProvisional = isProvisional
        self.minimumSNRDB = minimumSNRDB
        self.maximumClippingFraction = maximumClippingFraction
        self.minimumAttemptedReadings = minimumAttemptedReadings
        self.minimumQualityValidReadings = minimumQualityValidReadings
        self.minimumPostOutlierReadings = minimumPostOutlierReadings
        self.maximumOutlierFraction = maximumOutlierFraction
        self.maximumGeometryDeviationMM = maximumGeometryDeviationMM
        self.minimumIdentificationScore = minimumIdentificationScore
        self.minimumCandidateScore = minimumCandidateScore
        self.minimumWinnerSeparation = minimumWinnerSeparation
        self.borderlineWinnerSeparation = borderlineWinnerSeparation
        self.minimumAttenuationSpectrumSimilarity = minimumAttenuationSpectrumSimilarity
        self.minimumWaveformSimilarity = minimumWaveformSimilarity
        self.maximumNormalizedToFErrorSD = maximumNormalizedToFErrorSD
        self.minimumThermalSimilarity = minimumThermalSimilarity
        self.minimumIndependentModalitiesRequired = minimumIndependentModalitiesRequired
        self.guardConsistentMinSimilarity = guardConsistentMinSimilarity
        self.guardInconclusiveMinSimilarity = guardInconclusiveMinSimilarity
        self.configurationHashSHA256 = configurationHashSHA256 ?? Self.computeHash(
            thresholdSetID: thresholdSetID,
            thresholdVersion: thresholdVersion,
            frozenAtISO: frozenAtISO,
            isProvisional: isProvisional,
            minimumSNRDB: minimumSNRDB,
            maximumClippingFraction: maximumClippingFraction,
            minimumAttemptedReadings: minimumAttemptedReadings,
            minimumQualityValidReadings: minimumQualityValidReadings,
            minimumPostOutlierReadings: minimumPostOutlierReadings,
            maximumOutlierFraction: maximumOutlierFraction,
            maximumGeometryDeviationMM: maximumGeometryDeviationMM,
            minimumIdentificationScore: minimumIdentificationScore,
            minimumCandidateScore: minimumCandidateScore,
            minimumWinnerSeparation: minimumWinnerSeparation,
            borderlineWinnerSeparation: borderlineWinnerSeparation,
            minimumAttenuationSpectrumSimilarity: minimumAttenuationSpectrumSimilarity,
            minimumWaveformSimilarity: minimumWaveformSimilarity,
            maximumNormalizedToFErrorSD: maximumNormalizedToFErrorSD,
            minimumThermalSimilarity: minimumThermalSimilarity,
            minimumIndependentModalitiesRequired: minimumIndependentModalitiesRequired,
            guardConsistentMinSimilarity: guardConsistentMinSimilarity,
            guardInconclusiveMinSimilarity: guardInconclusiveMinSimilarity
        )
    }

    public static let provisionalDefault = AppliedThresholds()

    private static func computeHash(
        thresholdSetID: String,
        thresholdVersion: String,
        frozenAtISO: String,
        isProvisional: Bool,
        minimumSNRDB: Double,
        maximumClippingFraction: Double,
        minimumAttemptedReadings: Int,
        minimumQualityValidReadings: Int,
        minimumPostOutlierReadings: Int,
        maximumOutlierFraction: Double,
        maximumGeometryDeviationMM: Double,
        minimumIdentificationScore: Double,
        minimumCandidateScore: Double,
        minimumWinnerSeparation: Double,
        borderlineWinnerSeparation: Double,
        minimumAttenuationSpectrumSimilarity: Double,
        minimumWaveformSimilarity: Double,
        maximumNormalizedToFErrorSD: Double,
        minimumThermalSimilarity: Double,
        minimumIndependentModalitiesRequired: Int,
        guardConsistentMinSimilarity: Double,
        guardInconclusiveMinSimilarity: Double
    ) -> String {
        let canonical = [
            thresholdSetID,
            thresholdVersion,
            frozenAtISO,
            isProvisional ? "1" : "0",
            String(format: "%.6f", minimumSNRDB),
            String(format: "%.6f", maximumClippingFraction),
            "\(minimumAttemptedReadings)",
            "\(minimumQualityValidReadings)",
            "\(minimumPostOutlierReadings)",
            String(format: "%.6f", maximumOutlierFraction),
            String(format: "%.6f", maximumGeometryDeviationMM),
            String(format: "%.6f", minimumIdentificationScore),
            String(format: "%.6f", minimumCandidateScore),
            String(format: "%.6f", minimumWinnerSeparation),
            String(format: "%.6f", borderlineWinnerSeparation),
            String(format: "%.6f", minimumAttenuationSpectrumSimilarity),
            String(format: "%.6f", minimumWaveformSimilarity),
            String(format: "%.6f", maximumNormalizedToFErrorSD),
            String(format: "%.6f", minimumThermalSimilarity),
            "\(minimumIndependentModalitiesRequired)",
            String(format: "%.6f", guardConsistentMinSimilarity),
            String(format: "%.6f", guardInconclusiveMinSimilarity)
        ].joined(separator: "|")
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

public struct CandidateScore: Codable, Equatable, Identifiable, Sendable {
    public var id: String { profileID }
    public let profileID: String
    public let liquidLabel: String
    public let totalScore: Double
    public let featureScores: [String: Double]
    public let attenuationSpectrumScore: Double?
    public let temperatureInsigniaState: TemperatureInsigniaState
    public let criticalFailures: [String]
    public let missingFeatures: [String]

    private enum CodingKeys: String, CodingKey {
        case profileID = "profile_id"
        case liquidLabel = "liquid_label"
        case totalScore = "total_score"
        case featureScores = "feature_scores"
        case attenuationSpectrumScore = "attenuation_spectrum_score"
        case temperatureInsigniaState = "temperature_insignia_state"
        case criticalFailures = "critical_failures"
        case missingFeatures = "missing_features"
    }
}

public struct CutoffEvaluation: Codable, Equatable, Sendable {
    public let qualityOutcome: ThresholdOutcome
    public let temperatureOutcome: ThresholdOutcome
    public let identificationScoreOutcome: ThresholdOutcome
    public let winnerSeparationOutcome: ThresholdOutcome
    public let criticalFeaturesOutcome: ThresholdOutcome
    public let reasonCodes: [String]

    private enum CodingKeys: String, CodingKey {
        case qualityOutcome = "quality_outcome"
        case temperatureOutcome = "temperature_outcome"
        case identificationScoreOutcome = "identification_score_outcome"
        case winnerSeparationOutcome = "winner_separation_outcome"
        case criticalFeaturesOutcome = "critical_features_outcome"
        case reasonCodes = "reason_codes"
    }
}

// MARK: - Profile Distributions (`Gaussian` + Aligned `AttenuationSpectrum` Family)

public struct GaussianFeatureDistribution: Codable, Equatable, Sendable {
    public let mean: Double
    public let standardDeviation: Double
    public let weight: Double
    public let critical: Bool
    public let minimumSimilarity: Double
    public let required: Bool

    private enum CodingKeys: String, CodingKey {
        case mean
        case standardDeviation = "standard_deviation"
        case weight
        case critical
        case minimumSimilarity = "minimum_similarity"
        case required
    }

    public init(
        mean: Double,
        standardDeviation: Double,
        weight: Double,
        critical: Bool = false,
        minimumSimilarity: Double = 0.50,
        required: Bool = false
    ) {
        self.mean = mean
        self.standardDeviation = max(1e-9, standardDeviation)
        self.weight = max(0.0, weight)
        self.critical = critical
        self.minimumSimilarity = minimumSimilarity
        self.required = required
    }

    public func similarity(for measuredValue: Double, meanOverride: Double? = nil) -> Double {
        let mu = meanOverride ?? mean
        let z = (measuredValue - mu) / max(1e-9, standardDeviation)
        let s = exp(-0.5 * z * z)
        return s.isFinite ? s : 0.0
    }
}

public struct SpectrumDistribution: Codable, Equatable, Sendable {
    public let frequenciesHz: [Double]
    public let means: [Double]
    public let standardDeviations: [Double]
    public let weight: Double
    public let critical: Bool
    public let minimumSimilarity: Double
    public let frequencyToleranceHz: Double
    public let allowPartialMissingBins: Bool
    public let minAlignedBinFraction: Double

    private enum CodingKeys: String, CodingKey {
        case frequenciesHz = "frequencies_hz"
        case means
        case standardDeviations = "standard_deviations"
        case weight
        case critical
        case minimumSimilarity = "minimum_similarity"
        case frequencyToleranceHz = "frequency_tolerance_hz"
        case allowPartialMissingBins = "allow_partial_missing_bins"
        case minAlignedBinFraction = "min_aligned_bin_fraction"
    }

    public init(
        frequenciesHz: [Double],
        means: [Double],
        standardDeviations: [Double],
        weight: Double = 0.15,
        critical: Bool = true,
        minimumSimilarity: Double = 0.80,
        frequencyToleranceHz: Double = 25.0,
        allowPartialMissingBins: Bool = false,
        minAlignedBinFraction: Double = 0.80
    ) {
        self.frequenciesHz = frequenciesHz
        self.means = means
        self.standardDeviations = standardDeviations.map { max(1e-6, $0) }
        self.weight = max(0.0, weight)
        self.critical = critical
        self.minimumSimilarity = minimumSimilarity
        self.frequencyToleranceHz = max(0.0, frequencyToleranceHz)
        self.allowPartialMissingBins = allowPartialMissingBins
        self.minAlignedBinFraction = minAlignedBinFraction
    }

    /// Frequency-grid alignment returning exactly ONE family-level similarity score regardless of bin count (RTM-006..007, AT-007..008).
    public func evaluateAlignment(against spectrum: [AttenuationPoint]) -> (similarity: Double?, alignedCount: Int, failureReason: String?) {
        guard !frequenciesHz.isEmpty, frequenciesHz.count == means.count, means.count == standardDeviations.count else {
            return (nil, 0, "PROFILE_SPECTRUM_SCHEMA_INVALID")
        }
        guard !spectrum.isEmpty else {
            return (nil, 0, "ATTENUATION_SPECTRUM_MISSING")
        }

        // Guard against duplicate frequencies in the reading
        var usableByFreq: [(freq: Double, loss: Double)] = []
        for pt in spectrum {
            if !pt.frequencyHz.isFinite || !pt.insertionLossDB.isFinite { continue }
            if usableByFreq.contains(where: { abs($0.freq - pt.frequencyHz) <= 1e-6 }) {
                return (nil, 0, "ATTENUATION_SPECTRUM_DUPLICATE_FREQUENCY")
            }
            if pt.qualityOutcome == .fail { continue }
            usableByFreq.append((pt.frequencyHz, pt.insertionLossDB))
        }

        var zSqSum = 0.0
        var matched = 0
        for idx in 0..<frequenciesHz.count {
            let targetF = frequenciesHz[idx]
            let candidates = usableByFreq.filter { abs($0.freq - targetF) <= frequencyToleranceHz }
            guard let best = candidates.min(by: { abs($0.freq - targetF) < abs($1.freq - targetF) }) else {
                continue
            }
            let z = (best.loss - means[idx]) / max(1e-6, standardDeviations[idx])
            zSqSum += z * z
            matched += 1
        }

        let fraction = Double(matched) / Double(frequenciesHz.count)
        if !allowPartialMissingBins && matched < frequenciesHz.count {
            return (nil, matched, "ATTENUATION_SPECTRUM_MISALIGNED_OR_MISSING_BINS")
        }
        if fraction < minAlignedBinFraction || matched == 0 {
            return (nil, matched, "ATTENUATION_SPECTRUM_INSUFFICIENT_BIN_COVERAGE")
        }

        let meanZSq = zSqSum / Double(matched)
        let sim = exp(-0.5 * meanZSq)
        return (sim.isFinite ? sim : 0.0, matched, nil)
    }
}

public struct LiquidProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: String { profileID }
    public let profileID: String
    public let version: String
    public let liquidLabel: String
    public let geometryCondition: String
    public let couplingMode: String
    public let featureDistributions: [String: GaussianFeatureDistribution]
    public let attenuationSpectrum: SpectrumDistribution?
    public let thermalModel: ThermalCompensationModel?
    public let requiresTemperatureValidation: Bool
    public let trainedFromPartition: DatasetPartition
    public let trainingReadingCount: Int
    public let outlierReadingIDs: [String]
    public let profileHashSHA256: String

    private enum CodingKeys: String, CodingKey {
        case profileID = "profile_id"
        case version
        case liquidLabel = "liquid_label"
        case geometryCondition = "geometry_condition"
        case couplingMode = "coupling_mode"
        case featureDistributions = "feature_distributions"
        case attenuationSpectrum = "attenuation_spectrum"
        case thermalModel = "thermal_model"
        case requiresTemperatureValidation = "requires_temperature_validation"
        case trainedFromPartition = "trained_from_partition"
        case trainingReadingCount = "training_reading_count"
        case outlierReadingIDs = "outlier_reading_ids"
        case profileHashSHA256 = "profile_hash_sha256"
    }

    public init(
        profileID: String,
        version: String = "1.0.0",
        liquidLabel: String,
        geometryCondition: String = "FIXED_JIG_V1",
        couplingMode: String = "DIRECT_CONTACT",
        featureDistributions: [String: GaussianFeatureDistribution],
        attenuationSpectrum: SpectrumDistribution? = nil,
        thermalModel: ThermalCompensationModel? = nil,
        requiresTemperatureValidation: Bool = false,
        trainedFromPartition: DatasetPartition = .development,
        trainingReadingCount: Int = 20,
        outlierReadingIDs: [String] = [],
        profileHashSHA256: String? = nil
    ) {
        self.profileID = profileID
        self.version = version
        self.liquidLabel = liquidLabel
        self.geometryCondition = geometryCondition
        self.couplingMode = couplingMode
        self.featureDistributions = featureDistributions
        self.attenuationSpectrum = attenuationSpectrum
        self.thermalModel = thermalModel
        self.requiresTemperatureValidation = requiresTemperatureValidation
        self.trainedFromPartition = trainedFromPartition
        self.trainingReadingCount = trainingReadingCount
        self.outlierReadingIDs = outlierReadingIDs
        self.profileHashSHA256 = profileHashSHA256 ?? Self.computeProfileHash(
            profileID: profileID,
            version: version,
            liquidLabel: liquidLabel,
            distributionKeys: featureDistributions.keys.sorted(),
            trainingReadingCount: trainingReadingCount
        )
    }

    private static func computeProfileHash(
        profileID: String,
        version: String,
        liquidLabel: String,
        distributionKeys: [String],
        trainingReadingCount: Int
    ) -> String {
        let s = "\(profileID)|\(version)|\(liquidLabel)|\(distributionKeys.joined(separator: ","))|\(trainingReadingCount)"
        let digest = SHA256.hash(data: Data(s.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

public struct LiquidProfileLibrary: Codable, Equatable, Sendable {
    public let libraryID: String
    public let libraryVersion: String
    public let profiles: [LiquidProfile]
    public let libraryHashSHA256: String

    private enum CodingKeys: String, CodingKey {
        case libraryID = "library_id"
        case libraryVersion = "library_version"
        case profiles
        case libraryHashSHA256 = "library_hash_sha256"
    }

    public init(
        libraryID: String,
        libraryVersion: String = "1.0.0",
        profiles: [LiquidProfile]
    ) {
        self.libraryID = libraryID
        self.libraryVersion = libraryVersion
        self.profiles = profiles
        self.libraryHashSHA256 = Self.computeLibraryHash(libraryID: libraryID, libraryVersion: libraryVersion, profiles: profiles)
    }

    public static func computeLibraryHash(libraryID: String, libraryVersion: String, profiles: [LiquidProfile]) -> String {
        let joined = profiles.map(\.profileHashSHA256).sorted().joined(separator: "|")
        let digest = SHA256.hash(data: Data("\(libraryID)|\(libraryVersion)|\(joined)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Single-Reading & Multi-Scan Run Decisions (`RTM-016..027`, `RTM-031`)

public struct SingleReadingDecision: Codable, Equatable, Sendable {
    public let readingSnapshot: LiquidReading
    public let modeUsed: AnalyzerMode
    public let confirmationTier: ConfirmationTier
    public let disposition: ReadingDisposition
    public let identifiedProfileID: String?
    public let identifiedLabel: String?
    public let topCandidateScore: Double?
    public let secondCandidateScore: Double?
    public let scoreSeparation: Double?
    public let candidateScores: [CandidateScore]
    public let appliedThresholds: AppliedThresholds
    public let cutoffEvaluation: CutoffEvaluation
    public let temperatureInsignia: TemperatureInsigniaAssessment
    public let reasonCodes: [String]
    public let libraryHashSHA256: String

    private enum CodingKeys: String, CodingKey {
        case readingSnapshot = "reading_snapshot"
        case modeUsed = "mode_used"
        case confirmationTier = "confirmation_tier"
        case disposition
        case identifiedProfileID = "identified_profile_id"
        case identifiedLabel = "identified_label"
        case topCandidateScore = "top_candidate_score"
        case secondCandidateScore = "second_candidate_score"
        case scoreSeparation = "score_separation"
        case candidateScores = "candidate_scores"
        case appliedThresholds = "applied_thresholds"
        case cutoffEvaluation = "cutoff_evaluation"
        case temperatureInsignia = "temperature_insignia"
        case reasonCodes = "reason_codes"
        case libraryHashSHA256 = "library_hash_sha256"
    }
}

public struct RunDecision: Codable, Equatable, Sendable {
    public let runID: String
    public let modeUsed: AnalyzerMode
    public let confirmationTier: ConfirmationTier
    public let disposition: ReadingDisposition
    public let identifiedProfileID: String?
    public let identifiedLabel: String?
    public let attemptedCount: Int
    public let qualityValidCount: Int
    public let retainedPostOutlierCount: Int
    public let outlierFraction: Double
    public let retainedRawReadings: [LiquidReading]
    public let excludedOutlierReadingIDs: [String]
    public let perReadingDispositions: [ReadingDisposition]
    public let aggregateScore: Double?
    public let runnerUpAggregateScore: Double?
    public let aggregateSeparation: Double?
    public let medianToFSeconds: Double?
    public let tofSpreadSDSeconds: Double?
    public let appliedThresholds: AppliedThresholds
    public let reasonCodes: [String]
    public let libraryHashSHA256: String

    private enum CodingKeys: String, CodingKey {
        case runID = "run_id"
        case modeUsed = "mode_used"
        case confirmationTier = "confirmation_tier"
        case disposition
        case identifiedProfileID = "identified_profile_id"
        case identifiedLabel = "identified_label"
        case attemptedCount = "attempted_count"
        case qualityValidCount = "quality_valid_count"
        case retainedPostOutlierCount = "retained_post_outlier_count"
        case outlierFraction = "outlier_fraction"
        case retainedRawReadings = "retained_raw_readings"
        case excludedOutlierReadingIDs = "excluded_outlier_reading_ids"
        case perReadingDispositions = "per_reading_dispositions"
        case aggregateScore = "aggregate_score"
        case runnerUpAggregateScore = "runner_up_aggregate_score"
        case aggregateSeparation = "aggregate_separation"
        case medianToFSeconds = "median_tof_seconds"
        case tofSpreadSDSeconds = "tof_spread_sd_seconds"
        case appliedThresholds = "applied_thresholds"
        case reasonCodes = "reason_codes"
        case libraryHashSHA256 = "library_hash_sha256"
    }
}

public struct TrainingOutcome: Codable, Equatable, Sendable {
    public let profile: LiquidProfile
    public let retainedRawReadings: [LiquidReading]
    public let usableReadingIDs: [String]
    public let outlierReadingIDs: [String]
    public let validationAccuracyClaimPermitted: Bool
    public let reasonCodes: [String]
}

// MARK: - Unified Multimodal Compiler / Comparator (`RTM-003`, `RTM-017`..`RTM-027`)

public enum LiquidLibraryComparator {

    /// Read-only write protection (RTM-020, RTM-022, AT-017): any mutation attempt outside `train20` throws cleanly.
    public static func attemptLibraryMutation(
        library: LiquidProfileLibrary,
        newProfile: LiquidProfile,
        mode: AnalyzerMode
    ) throws -> LiquidProfileLibrary {
        guard mode == .train20 else {
            throw LibraryComparatorError.readOnlyModeViolation(mode: mode)
        }
        var updated = library.profiles.filter { $0.profileID != newProfile.profileID }
        updated.append(newProfile)
        return LiquidProfileLibrary(libraryID: library.libraryID, libraryVersion: library.libraryVersion, profiles: updated)
    }

    /// Blocking validation accuracy claims inside `train20` (RTM-019, AT-014).
    public static func assertTrainingCannotReportAccuracy(mode: AnalyzerMode) throws {
        if mode == .train20 {
            throw LibraryComparatorError.validationAccuracyNotPermittedInTraining
        }
    }

    /// TRAIN x20: Builds a validated multidimensional `LiquidProfile` from known `DEVELOPMENT` readings,
    /// flagging extreme outliers without deleting ANY raw evidence (AT-006, AT-014, AT-031).
    public static func trainProfile(
        profileID: String,
        liquidLabel: String,
        knownReadings: [LiquidReading],
        baseWeights: [String: Double],
        criticalFeatures: Set<String> = ["attenuation_spectrum", "time_of_flight_seconds", "waveform_shape_score"],
        spectrumWeight: Double = 0.15,
        spectrumCritical: Bool = true,
        minimumSpectrumSimilarity: Double = 0.80,
        thermalModel: ThermalCompensationModel? = nil,
        requiresTemperatureValidation: Bool = false,
        minimumUsableReadings: Int = 10,
        outlierZCutoff: Double = 3.5
    ) throws -> TrainingOutcome {
        for r in knownReadings where r.datasetPartition != .development {
            throw LibraryComparatorError.partitionLeakageViolation(expected: .development, actual: r.datasetPartition)
        }

        let qcValid = knownReadings.filter {
            $0.qualityStatus != .invalid && $0.snrDB >= 15.0 && $0.clippingFraction <= 0.001
        }
        guard qcValid.count >= minimumUsableReadings else {
            throw LibraryComparatorError.insufficientTrainingReadings(have: qcValid.count, required: minimumUsableReadings)
        }

        // Identify robust outliers using median / scaled-MAD over peak + ToF + insertion loss without deleting raw readings
        let metricKeys = ["peak_frequency_hz", "time_of_flight_seconds", "insertion_loss_db", "normalized_amplitude"]
        var medians: [String: Double] = [:]
        var scales: [String: Double] = [:]
        for k in metricKeys {
            let vals = qcValid.compactMap { $0.scalarFeatureMap[k] }.sorted()
            if !vals.isEmpty {
                let med = median(vals)
                let devs = vals.map { abs($0 - med) }.sorted()
                let mad = 1.4826 * median(devs)
                medians[k] = med
                scales[k] = max(mad, max(1e-9, abs(med) * 0.02))
            }
        }

        var preservedAll: [LiquidReading] = []
        var usable: [LiquidReading] = []
        var outlierIDs: [String] = []
        for r in knownReadings {
            if r.qualityStatus == .invalid || r.snrDB < 15.0 || r.clippingFraction > 0.001 {
                preservedAll.append(r)
                continue
            }
            var flaggedReason: String?
            let fm = r.scalarFeatureMap
            for k in metricKeys {
                if let v = fm[k], let med = medians[k], let sc = scales[k] {
                    let z = abs(v - med) / sc
                    if z > outlierZCutoff {
                        flaggedReason = String(format: "TRAINING_OUTLIER_%@ (z=%.2f)", k.uppercased(), z)
                        break
                    }
                }
            }
            if let reason = flaggedReason {
                preservedAll.append(r.flaggedAsOutlier(reason: reason))
                outlierIDs.append(r.readingID)
            } else {
                preservedAll.append(r)
                usable.append(r)
            }
        }

        guard usable.count >= max(3, minimumUsableReadings / 2) else {
            throw LibraryComparatorError.insufficientTrainingReadings(have: usable.count, required: minimumUsableReadings)
        }

        var distributions: [String: GaussianFeatureDistribution] = [:]
        for (fname, weight) in baseWeights where fname != "attenuation_spectrum" {
            let vals = usable.compactMap { $0.scalarFeatureMap[fname] }.filter(\.isFinite)
            guard !vals.isEmpty else { continue }
            let meanVal = vals.reduce(0.0, +) / Double(vals.count)
            let varVal = vals.count > 1
                ? vals.reduce(0.0) { $0 + ($1 - meanVal) * ($1 - meanVal) } / Double(vals.count - 1)
                : 0.0
            let sdFloor = max(1e-7, abs(meanVal) * 0.015)
            distributions[fname] = GaussianFeatureDistribution(
                mean: meanVal,
                standardDeviation: max(sqrt(max(0.0, varVal)), sdFloor),
                weight: weight,
                critical: criticalFeatures.contains(fname),
                minimumSimilarity: 0.50
            )
        }

        var spectrumDist: SpectrumDistribution?
        if let firstSpec = usable.first(where: { !$0.attenuationSpectrum.isEmpty })?.attenuationSpectrum {
            let freqs = firstSpec.map(\.frequencyHz).sorted()
            var binMeans: [Double] = []
            var binSDs: [Double] = []
            for f in freqs {
                let losses = usable.compactMap { r in
                    r.attenuationSpectrum.first(where: { abs($0.frequencyHz - f) <= 1e-6 })?.insertionLossDB
                }
                if losses.count == usable.count, !losses.isEmpty {
                    let m = losses.reduce(0.0, +) / Double(losses.count)
                    let v = losses.count > 1
                        ? losses.reduce(0.0) { $0 + ($1 - m) * ($1 - m) } / Double(losses.count - 1)
                        : 0.0
                    binMeans.append(m)
                    binSDs.append(max(sqrt(max(0.0, v)), 0.05))
                }
            }
            if binMeans.count == freqs.count {
                spectrumDist = SpectrumDistribution(
                    frequenciesHz: freqs,
                    means: binMeans,
                    standardDeviations: binSDs,
                    weight: spectrumWeight,
                    critical: spectrumCritical,
                    minimumSimilarity: minimumSpectrumSimilarity
                )
            }
        }

        let profile = LiquidProfile(
            profileID: profileID,
            liquidLabel: liquidLabel,
            geometryCondition: usable[0].geometryCondition,
            couplingMode: usable[0].couplingMode,
            featureDistributions: distributions,
            attenuationSpectrum: spectrumDist,
            thermalModel: thermalModel,
            requiresTemperatureValidation: requiresTemperatureValidation,
            trainedFromPartition: .development,
            trainingReadingCount: usable.count,
            outlierReadingIDs: outlierIDs
        )
        return TrainingOutcome(
            profile: profile,
            retainedRawReadings: preservedAll,
            usableReadingIDs: usable.map(\.readingID),
            outlierReadingIDs: outlierIDs,
            validationAccuracyClaimPermitted: false,
            reasonCodes: ["PROFILE_TRAINED_DEVELOPMENT_ONLY"]
        )
    }

    /// Evaluates one preserved `LiquidReading` (`quickScan1` or single-scan step inside `measure20`).
    /// Strictly non-mutating and enforces multidimensional scoring + critical-feature vetoes (AT-001..003, AT-018..022).
    public static func evaluateSingleReading(
        reading: LiquidReading,
        library: LiquidProfileLibrary,
        thresholds: AppliedThresholds = .provisionalDefault,
        mode: AnalyzerMode = .quickScan1
    ) -> SingleReadingDecision {
        // 1. Quality Gate -> INVALID_MEASUREMENT
        var qualityFailures: [String] = []
        if reading.qualityStatus == .invalid { qualityFailures.append("READING_STATUS_INVALID") }
        if !reading.snrDB.isFinite || reading.snrDB < thresholds.minimumSNRDB { qualityFailures.append("LOW_SNR") }
        if !reading.clippingFraction.isFinite || reading.clippingFraction > thresholds.maximumClippingFraction {
            qualityFailures.append("CLIPPING_EXCEEDED")
        }
        if let devMM = reading.geometryDeviationMM, (!devMM.isFinite || abs(devMM) > thresholds.maximumGeometryDeviationMM) {
            qualityFailures.append("GEOMETRY_TOLERANCE_EXCEEDED")
        }

        let thermalInput = ThermalEvidenceInput(
            primaryTemperatureC: reading.temperatureC,
            secondaryTemperatureC: reading.secondaryTemperatureC,
            anchorStable: reading.temperatureAnchorStable,
            hasConflictingEvidence: reading.thermalEvidenceConflicting
        )

        let defaultTempInsignia: TemperatureInsigniaAssessment = {
            if let firstModel = library.profiles.first(where: { $0.thermalModel != nil })?.thermalModel {
                return TemperatureInsigniaEvaluator.assess(evidence: thermalInput, model: firstModel)
            }
            return TemperatureInsigniaEvaluator.assessPassiveBounds(
                temperatureC: reading.temperatureC,
                secondaryTemperatureC: reading.secondaryTemperatureC,
                anchorStable: reading.temperatureAnchorStable,
                hasConflictingEvidence: reading.thermalEvidenceConflicting,
                minTempC: 18.0,
                maxTempC: 28.0
            )
        }()

        if !qualityFailures.isEmpty {
            return SingleReadingDecision(
                readingSnapshot: reading,
                modeUsed: mode,
                confirmationTier: .none,
                disposition: .invalidMeasurement,
                identifiedProfileID: nil,
                identifiedLabel: nil,
                topCandidateScore: nil,
                secondCandidateScore: nil,
                scoreSeparation: nil,
                candidateScores: [],
                appliedThresholds: thresholds,
                cutoffEvaluation: CutoffEvaluation(
                    qualityOutcome: .fail,
                    temperatureOutcome: defaultTempInsignia.failsClosed ? .fail : .pass,
                    identificationScoreOutcome: .notEvaluated,
                    winnerSeparationOutcome: .notEvaluated,
                    criticalFeaturesOutcome: .notEvaluated,
                    reasonCodes: qualityFailures
                ),
                temperatureInsignia: defaultTempInsignia,
                reasonCodes: qualityFailures,
                libraryHashSHA256: library.libraryHashSHA256
            )
        }

        // Filter geometry / coupling compatible profiles
        let compatible = library.profiles.filter {
            $0.geometryCondition == reading.geometryCondition && $0.couplingMode == reading.couplingMode
        }
        guard !compatible.isEmpty else {
            return SingleReadingDecision(
                readingSnapshot: reading,
                modeUsed: mode,
                confirmationTier: .none,
                disposition: .invalidMeasurement,
                identifiedProfileID: nil,
                identifiedLabel: nil,
                topCandidateScore: nil,
                secondCandidateScore: nil,
                scoreSeparation: nil,
                candidateScores: [],
                appliedThresholds: thresholds,
                cutoffEvaluation: CutoffEvaluation(
                    qualityOutcome: .fail,
                    temperatureOutcome: defaultTempInsignia.failsClosed ? .fail : .pass,
                    identificationScoreOutcome: .notEvaluated,
                    winnerSeparationOutcome: .notEvaluated,
                    criticalFeaturesOutcome: .notEvaluated,
                    reasonCodes: ["INCOMPATIBLE_GEOMETRY_OR_COUPLING"]
                ),
                temperatureInsignia: defaultTempInsignia,
                reasonCodes: ["INCOMPATIBLE_GEOMETRY_OR_COUPLING"],
                libraryHashSHA256: library.libraryHashSHA256
            )
        }

        let scalars = reading.scalarFeatureMap
        var candidateScores: [CandidateScore] = []
        var failClosedTemps: [TemperatureInsigniaAssessment] = []

        for profile in compatible {
            let tempAssessment: TemperatureInsigniaAssessment = {
                if let tm = profile.thermalModel {
                    return TemperatureInsigniaEvaluator.assess(evidence: thermalInput, model: tm)
                }
                if profile.requiresTemperatureValidation {
                    return TemperatureInsigniaEvaluator.assess(evidence: thermalInput, model: nil)
                }
                return TemperatureInsigniaEvaluator.assessPassiveBounds(
                    temperatureC: reading.temperatureC,
                    secondaryTemperatureC: reading.secondaryTemperatureC,
                    anchorStable: reading.temperatureAnchorStable,
                    hasConflictingEvidence: reading.thermalEvidenceConflicting,
                    minTempC: 18.0,
                    maxTempC: 28.0
                )
            }()

            if (profile.requiresTemperatureValidation || profile.thermalModel != nil) && tempAssessment.failsClosed {
                failClosedTemps.append(tempAssessment)
                continue
            }
            if tempAssessment.state == .outOfRange || tempAssessment.state == .unresolved {
                failClosedTemps.append(tempAssessment)
                continue
            }

            var weightedSum = 0.0
            var weightTotal = 0.0
            var featScores: [String: Double] = [:]
            var criticalFails: [String] = []
            var missingFeats: [String] = []
            var passingIndependentModalities = 0

            let deltas = (tempAssessment.state == .compensated) ? tempAssessment.appliedCorrectionsByFeature : [:]

            for fname in profile.featureDistributions.keys.sorted() {
                guard let dist = profile.featureDistributions[fname] else { continue }
                guard let val = scalars[fname] else {
                    missingFeats.append(fname)
                    if dist.required {
                        criticalFails.append("REQUIRED_FEATURE_MISSING_\(fname.uppercased())")
                    }
                    continue
                }
                let muOverride = deltas[fname].map { dist.mean + $0 }
                let sim = dist.similarity(for: val, meanOverride: muOverride)
                featScores[fname] = sim
                weightedSum += dist.weight * sim
                weightTotal += dist.weight

                if fname == "time_of_flight_seconds" {
                    let effMu = muOverride ?? dist.mean
                    let zErr = abs(val - effMu) / max(1e-9, dist.standardDeviation)
                    if dist.critical && (zErr > thresholds.maximumNormalizedToFErrorSD || sim < dist.minimumSimilarity) {
                        criticalFails.append("CRITICAL_TOF_MISMATCH")
                    } else if sim >= dist.minimumSimilarity {
                        passingIndependentModalities += 1
                    }
                } else if fname == "waveform_shape_score" {
                    let minReq = max(dist.minimumSimilarity, thresholds.minimumWaveformSimilarity)
                    if dist.critical && sim < minReq {
                        criticalFails.append("CRITICAL_WAVEFORM_MISMATCH")
                    } else if sim >= dist.minimumSimilarity {
                        passingIndependentModalities += 1
                    }
                } else {
                    if dist.critical && sim < dist.minimumSimilarity {
                        criticalFails.append("CRITICAL_\(fname.uppercased())_MISMATCH")
                    } else if sim >= dist.minimumSimilarity {
                        passingIndependentModalities += 1
                    }
                }
            }

            var specScore: Double?
            if let specDist = profile.attenuationSpectrum {
                let (alignedSim, _, specErr) = specDist.evaluateAlignment(against: reading.attenuationSpectrum)
                if let s = alignedSim {
                    specScore = s
                    featScores["attenuation_spectrum"] = s
                    weightedSum += specDist.weight * s
                    weightTotal += specDist.weight
                    let minSpec = max(specDist.minimumSimilarity, thresholds.minimumAttenuationSpectrumSimilarity)
                    if specDist.critical && s < minSpec {
                        criticalFails.append("CRITICAL_ATTENUATION_SPECTRUM_MISMATCH")
                    } else if s >= minSpec {
                        passingIndependentModalities += 1
                    }
                } else {
                    missingFeats.append("attenuation_spectrum")
                    if specDist.critical {
                        criticalFails.append(specErr ?? "CRITICAL_ATTENUATION_SPECTRUM_MISSING")
                    }
                }
            }

            if weightTotal > 0 && passingIndependentModalities < thresholds.minimumIndependentModalitiesRequired {
                // Prevents single-frequency or 2-peak dominance when other modalities contradict or are missing
                if criticalFails.isEmpty && compatible.count > 0 {
                    // Only enforce if profile actually configured >= minimumIndependentModalitiesRequired features
                    let configuredCount = profile.featureDistributions.count + (profile.attenuationSpectrum != nil ? 1 : 0)
                    if configuredCount >= thresholds.minimumIndependentModalitiesRequired {
                        criticalFails.append("INSUFFICIENT_INDEPENDENT_MODALITY_AGREEMENT")
                    }
                }
            }

            let totalScore = weightTotal > 0.0 ? (weightedSum / weightTotal) : 0.0
            candidateScores.append(
                CandidateScore(
                    profileID: profile.profileID,
                    liquidLabel: profile.liquidLabel,
                    totalScore: totalScore,
                    featureScores: featScores,
                    attenuationSpectrumScore: specScore,
                    temperatureInsigniaState: tempAssessment.state,
                    criticalFailures: criticalFails,
                    missingFeatures: missingFeats
                )
            )
        }

        // If temperature gate failed closed for every compatible profile -> INVALID_MEASUREMENT (fail closed!)
        if candidateScores.isEmpty, let failTemp = failClosedTemps.first {
            return SingleReadingDecision(
                readingSnapshot: reading,
                modeUsed: mode,
                confirmationTier: .none,
                disposition: .invalidMeasurement,
                identifiedProfileID: nil,
                identifiedLabel: nil,
                topCandidateScore: nil,
                secondCandidateScore: nil,
                scoreSeparation: nil,
                candidateScores: [],
                appliedThresholds: thresholds,
                cutoffEvaluation: CutoffEvaluation(
                    qualityOutcome: .pass,
                    temperatureOutcome: .fail,
                    identificationScoreOutcome: .notEvaluated,
                    winnerSeparationOutcome: .notEvaluated,
                    criticalFeaturesOutcome: .notEvaluated,
                    reasonCodes: failTemp.reasonCodes
                ),
                temperatureInsignia: failTemp,
                reasonCodes: failTemp.reasonCodes,
                libraryHashSHA256: library.libraryHashSHA256
            )
        }

        candidateScores.sort { $0.totalScore > $1.totalScore }
        guard let top = candidateScores.first else {
            return SingleReadingDecision(
                readingSnapshot: reading,
                modeUsed: mode,
                confirmationTier: .none,
                disposition: .unknown,
                identifiedProfileID: nil,
                identifiedLabel: nil,
                topCandidateScore: nil,
                secondCandidateScore: nil,
                scoreSeparation: nil,
                candidateScores: [],
                appliedThresholds: thresholds,
                cutoffEvaluation: CutoffEvaluation(
                    qualityOutcome: .pass,
                    temperatureOutcome: .pass,
                    identificationScoreOutcome: .fail,
                    winnerSeparationOutcome: .notEvaluated,
                    criticalFeaturesOutcome: .notEvaluated,
                    reasonCodes: ["NO_SCORABLE_PROFILES"]
                ),
                temperatureInsignia: defaultTempInsignia,
                reasonCodes: ["NO_SCORABLE_PROFILES"],
                libraryHashSHA256: library.libraryHashSHA256
            )
        }

        let runnerUp = candidateScores.count > 1 ? candidateScores[1] : nil
        let separation = runnerUp.map { top.totalScore - $0.totalScore }

        let topTemp: TemperatureInsigniaAssessment = {
            if let p = compatible.first(where: { $0.profileID == top.profileID }), let tm = p.thermalModel {
                return TemperatureInsigniaEvaluator.assess(evidence: thermalInput, model: tm)
            }
            return defaultTempInsignia
        }()

        let tier: ConfirmationTier = (mode == .quickScan1) ? .singleScanScreened : .none

        // 2. UNKNOWN when top score < minimumCandidateScore (0.65)
        if top.totalScore + 1e-12 < thresholds.minimumCandidateScore {
            let reasons = ["TOP_SCORE_BELOW_CANDIDATE_CUTOFF"] + top.criticalFailures
            return SingleReadingDecision(
                readingSnapshot: reading,
                modeUsed: mode,
                confirmationTier: tier,
                disposition: .unknown,
                identifiedProfileID: nil,
                identifiedLabel: nil,
                topCandidateScore: top.totalScore,
                secondCandidateScore: runnerUp?.totalScore,
                scoreSeparation: separation,
                candidateScores: candidateScores,
                appliedThresholds: thresholds,
                cutoffEvaluation: CutoffEvaluation(
                    qualityOutcome: .pass,
                    temperatureOutcome: .pass,
                    identificationScoreOutcome: .fail,
                    winnerSeparationOutcome: .notEvaluated,
                    criticalFeaturesOutcome: top.criticalFailures.isEmpty ? .pass : .fail,
                    reasonCodes: reasons
                ),
                temperatureInsignia: topTemp,
                reasonCodes: reasons,
                libraryHashSHA256: library.libraryHashSHA256
            )
        }

        // 3. Critical-feature veto (AT-001, AT-002, AT-009):
        // High peak match CANNOT override contradictory attenuation, ToF, waveform, or thermal response!
        if !top.criticalFailures.isEmpty {
            let reasons = ["CRITICAL_FEATURE_VETO_BLOCKED_IDENTIFICATION"] + top.criticalFailures
            let anyPlausibleValid = candidateScores.contains {
                ($0.totalScore + 1e-12 >= thresholds.minimumCandidateScore) && $0.criticalFailures.isEmpty
            }
            let disp: ReadingDisposition = anyPlausibleValid ? .ambiguous : .unknown
            return SingleReadingDecision(
                readingSnapshot: reading,
                modeUsed: mode,
                confirmationTier: tier,
                disposition: disp,
                identifiedProfileID: nil,
                identifiedLabel: nil,
                topCandidateScore: top.totalScore,
                secondCandidateScore: runnerUp?.totalScore,
                scoreSeparation: separation,
                candidateScores: candidateScores,
                appliedThresholds: thresholds,
                cutoffEvaluation: CutoffEvaluation(
                    qualityOutcome: .pass,
                    temperatureOutcome: .pass,
                    identificationScoreOutcome: top.totalScore >= thresholds.minimumIdentificationScore ? .pass : .borderline,
                    winnerSeparationOutcome: separation.map { $0 >= thresholds.minimumWinnerSeparation ? .pass : .fail } ?? .pass,
                    criticalFeaturesOutcome: .fail,
                    reasonCodes: reasons
                ),
                temperatureInsignia: topTemp,
                reasonCodes: reasons,
                libraryHashSHA256: library.libraryHashSHA256
            )
        }

        // 4. IDENTIFIED iff top >= 0.85 AND separation >= 0.15 AND all critical gates pass
        let idScorePass = (top.totalScore + 1e-12) >= thresholds.minimumIdentificationScore
        let sepPass = separation.map { ($0 + 1e-12) >= thresholds.minimumWinnerSeparation } ?? true
        if idScorePass && sepPass {
            return SingleReadingDecision(
                readingSnapshot: reading,
                modeUsed: mode,
                confirmationTier: tier,
                disposition: .identified,
                identifiedProfileID: top.profileID,
                identifiedLabel: top.liquidLabel,
                topCandidateScore: top.totalScore,
                secondCandidateScore: runnerUp?.totalScore,
                scoreSeparation: separation,
                candidateScores: candidateScores,
                appliedThresholds: thresholds,
                cutoffEvaluation: CutoffEvaluation(
                    qualityOutcome: .pass,
                    temperatureOutcome: .pass,
                    identificationScoreOutcome: .pass,
                    winnerSeparationOutcome: .pass,
                    criticalFeaturesOutcome: .pass,
                    reasonCodes: ["IDENTIFIED_ALL_GATES_PASSED"]
                ),
                temperatureInsignia: topTemp,
                reasonCodes: ["IDENTIFIED_ALL_GATES_PASSED"],
                libraryHashSHA256: library.libraryHashSHA256
            )
        }

        var ambigReasons: [String] = []
        if !idScorePass { ambigReasons.append("SCORE_IN_BORDERLINE_AMBIGUOUS_BAND") }
        if !sepPass { ambigReasons.append("INSUFFICIENT_WINNER_SEPARATION") }
        return SingleReadingDecision(
            readingSnapshot: reading,
            modeUsed: mode,
            confirmationTier: tier,
            disposition: .ambiguous,
            identifiedProfileID: nil,
            identifiedLabel: nil,
            topCandidateScore: top.totalScore,
            secondCandidateScore: runnerUp?.totalScore,
            scoreSeparation: separation,
            candidateScores: candidateScores,
            appliedThresholds: thresholds,
            cutoffEvaluation: CutoffEvaluation(
                qualityOutcome: .pass,
                temperatureOutcome: .pass,
                identificationScoreOutcome: idScorePass ? .pass : .borderline,
                winnerSeparationOutcome: sepPass ? .pass : .fail,
                criticalFeaturesOutcome: .pass,
                reasonCodes: ambigReasons
            ),
            temperatureInsignia: topTemp,
            reasonCodes: ambigReasons,
            libraryHashSHA256: library.libraryHashSHA256
        )
    }

    /// MEASURE x20: Preserves ALL raw readings, flags statistical outliers, rejects hidden instability,
    /// and never mutates the frozen `library` (RTM-015..016, RTM-020, RTM-031, AT-006, AT-015, AT-017).
    public static func evaluateRun(
        runID: String,
        readings: [LiquidReading],
        library: LiquidProfileLibrary,
        thresholds: AppliedThresholds = .provisionalDefault,
        outlierZCutoff: Double = 3.5,
        maxAllowedToFRelativeSD: Double = 0.08
    ) -> RunDecision {
        let attempted = readings.count
        guard attempted >= thresholds.minimumAttemptedReadings else {
            return RunDecision(
                runID: runID,
                modeUsed: .measure20,
                confirmationTier: .none,
                disposition: .invalidMeasurement,
                identifiedProfileID: nil,
                identifiedLabel: nil,
                attemptedCount: attempted,
                qualityValidCount: 0,
                retainedPostOutlierCount: 0,
                outlierFraction: 0.0,
                retainedRawReadings: readings,
                excludedOutlierReadingIDs: [],
                perReadingDispositions: [],
                aggregateScore: nil,
                runnerUpAggregateScore: nil,
                aggregateSeparation: nil,
                medianToFSeconds: nil,
                tofSpreadSDSeconds: nil,
                appliedThresholds: thresholds,
                reasonCodes: ["INSUFFICIENT_ATTEMPTED_READINGS"],
                libraryHashSHA256: library.libraryHashSHA256
            )
        }

        let perScan = readings.map {
            evaluateSingleReading(reading: $0, library: library, thresholds: thresholds, mode: .measure20)
        }
        let validPairs = zip(readings, perScan).filter { $0.1.disposition != .invalidMeasurement }
        let qualityValidCount = validPairs.count
        let perDisps = perScan.map(\.disposition)

        guard qualityValidCount >= thresholds.minimumQualityValidReadings else {
            return RunDecision(
                runID: runID,
                modeUsed: .measure20,
                confirmationTier: .none,
                disposition: .invalidMeasurement,
                identifiedProfileID: nil,
                identifiedLabel: nil,
                attemptedCount: attempted,
                qualityValidCount: qualityValidCount,
                retainedPostOutlierCount: 0,
                outlierFraction: 0.0,
                retainedRawReadings: readings,
                excludedOutlierReadingIDs: [],
                perReadingDispositions: perDisps,
                aggregateScore: nil,
                runnerUpAggregateScore: nil,
                aggregateSeparation: nil,
                medianToFSeconds: nil,
                tofSpreadSDSeconds: nil,
                appliedThresholds: thresholds,
                reasonCodes: ["INSUFFICIENT_QUALITY_VALID_READINGS"],
                libraryHashSHA256: library.libraryHashSHA256
            )
        }

        // Statistical outlier detection across quality-valid readings WITHOUT deleting any raw reading
        let validReadings = validPairs.map(\.0)
        let tofs = validReadings.compactMap(\.timeOfFlightSeconds).sorted()
        let peaks = validReadings.compactMap(\.peakFrequencyHz).sorted()
        let tofMed = tofs.isEmpty ? nil : median(tofs)
        let tofMAD = tofMed.map { m in max(1e-7, 1.4826 * median(tofs.map { abs($0 - m) }.sorted()), abs(m) * 0.02) }
        let peakMed = peaks.isEmpty ? nil : median(peaks)
        let peakMAD = peakMed.map { m in max(1.0, 1.4826 * median(peaks.map { abs($0 - m) }.sorted()), abs(m) * 0.02) }

        var preservedReadings: [LiquidReading] = []
        var excludedIDs: [String] = []
        var retainedDecisions: [SingleReadingDecision] = []
        var retainedReadings: [LiquidReading] = []

        for (r, dec) in zip(readings, perScan) {
            if dec.disposition == .invalidMeasurement {
                preservedReadings.append(r)
                continue
            }
            var outlierReason: String?
            if let t = r.timeOfFlightSeconds, let tm = tofMed, let ts = tofMAD, abs(t - tm) / ts > outlierZCutoff {
                outlierReason = "RUN_OUTLIER_TIME_OF_FLIGHT"
            } else if let p = r.peakFrequencyHz, let pm = peakMed, let ps = peakMAD, abs(p - pm) / ps > outlierZCutoff {
                outlierReason = "RUN_OUTLIER_PEAK_FREQUENCY"
            }
            if let reason = outlierReason {
                preservedReadings.append(r.flaggedAsOutlier(reason: reason))
                excludedIDs.append(r.readingID)
            } else {
                preservedReadings.append(r)
                retainedReadings.append(r)
                retainedDecisions.append(dec)
            }
        }

        let outlierFrac = Double(excludedIDs.count) / Double(max(1, attempted))
        let retainedCount = retainedReadings.count
        let medToFOut = retainedReadings.compactMap(\.timeOfFlightSeconds).sorted()
        let medToFVal = medToFOut.isEmpty ? nil : median(medToFOut)
        let tofSDVal: Double? = {
            guard medToFOut.count > 1 else { return nil }
            let meanT = medToFOut.reduce(0.0, +) / Double(medToFOut.count)
            let v = medToFOut.reduce(0.0) { $0 + ($1 - meanT) * ($1 - meanT) } / Double(medToFOut.count - 1)
            return sqrt(max(0.0, v))
        }()

        if retainedCount < thresholds.minimumPostOutlierReadings || outlierFrac > thresholds.maximumOutlierFraction {
            return RunDecision(
                runID: runID,
                modeUsed: .measure20,
                confirmationTier: .none,
                disposition: .invalidMeasurement,
                identifiedProfileID: nil,
                identifiedLabel: nil,
                attemptedCount: attempted,
                qualityValidCount: qualityValidCount,
                retainedPostOutlierCount: retainedCount,
                outlierFraction: outlierFrac,
                retainedRawReadings: preservedReadings,
                excludedOutlierReadingIDs: excludedIDs,
                perReadingDispositions: perDisps,
                aggregateScore: nil,
                runnerUpAggregateScore: nil,
                aggregateSeparation: nil,
                medianToFSeconds: medToFVal,
                tofSpreadSDSeconds: tofSDVal,
                appliedThresholds: thresholds,
                reasonCodes: [outlierFrac > thresholds.maximumOutlierFraction ? "OUTLIER_FRACTION_EXCEEDED" : "INSUFFICIENT_POST_OUTLIER_READINGS"],
                libraryHashSHA256: library.libraryHashSHA256
            )
        }

        if let medT = medToFVal, let sdT = tofSDVal, medT > 0, (sdT / medT) > maxAllowedToFRelativeSD {
            return RunDecision(
                runID: runID,
                modeUsed: .measure20,
                confirmationTier: .none,
                disposition: .ambiguous,
                identifiedProfileID: nil,
                identifiedLabel: nil,
                attemptedCount: attempted,
                qualityValidCount: qualityValidCount,
                retainedPostOutlierCount: retainedCount,
                outlierFraction: outlierFrac,
                retainedRawReadings: preservedReadings,
                excludedOutlierReadingIDs: excludedIDs,
                perReadingDispositions: perDisps,
                aggregateScore: nil,
                runnerUpAggregateScore: nil,
                aggregateSeparation: nil,
                medianToFSeconds: medT,
                tofSpreadSDSeconds: sdT,
                appliedThresholds: thresholds,
                reasonCodes: ["UNSTABLE_REPEATABILITY_TOF_SPREAD"],
                libraryHashSHA256: library.libraryHashSHA256
            )
        }

        // Aggregate robust per-profile median scores & verify per-scan stability (AT-015: conflicting scans cannot hide behind average!)
        var scoresByProfile: [String: [Double]] = [:]
        var labelsByProfile: [String: String] = [:]
        var criticalFailCountByProfile: [String: Int] = [:]
        for dec in retainedDecisions {
            for cand in dec.candidateScores {
                scoresByProfile[cand.profileID, default: []].append(cand.totalScore)
                labelsByProfile[cand.profileID] = cand.liquidLabel
                if !cand.criticalFailures.isEmpty {
                    criticalFailCountByProfile[cand.profileID, default: 0] += 1
                }
            }
        }

        let ranked = scoresByProfile.map { (pid, arr) -> (profileID: String, label: String, medScore: Double, critFails: Int) in
            (pid, labelsByProfile[pid] ?? pid, median(arr.sorted()), criticalFailCountByProfile[pid] ?? 0)
        }.sorted { $0.medScore > $1.medScore }

        guard let top = ranked.first else {
            return RunDecision(
                runID: runID,
                modeUsed: .measure20,
                confirmationTier: .none,
                disposition: .unknown,
                identifiedProfileID: nil,
                identifiedLabel: nil,
                attemptedCount: attempted,
                qualityValidCount: qualityValidCount,
                retainedPostOutlierCount: retainedCount,
                outlierFraction: outlierFrac,
                retainedRawReadings: preservedReadings,
                excludedOutlierReadingIDs: excludedIDs,
                perReadingDispositions: perDisps,
                aggregateScore: nil,
                runnerUpAggregateScore: nil,
                aggregateSeparation: nil,
                medianToFSeconds: medToFVal,
                tofSpreadSDSeconds: tofSDVal,
                appliedThresholds: thresholds,
                reasonCodes: ["NO_CANDIDATE_SCORES_IN_RUN"],
                libraryHashSHA256: library.libraryHashSHA256
            )
        }

        let runnerUp = ranked.count > 1 ? ranked[1] : nil
        let sep = runnerUp.map { top.medScore - $0.medScore }

        // Ensure candidate identity did not jump uncontrollably across retained scans
        let agreeingScans = retainedDecisions.filter { $0.identifiedProfileID == top.profileID }.count
        let agreementFrac = Double(agreeingScans) / Double(max(1, retainedCount))

        if top.medScore < thresholds.minimumCandidateScore {
            return RunDecision(
                runID: runID,
                modeUsed: .measure20,
                confirmationTier: .none,
                disposition: .unknown,
                identifiedProfileID: nil,
                identifiedLabel: nil,
                attemptedCount: attempted,
                qualityValidCount: qualityValidCount,
                retainedPostOutlierCount: retainedCount,
                outlierFraction: outlierFrac,
                retainedRawReadings: preservedReadings,
                excludedOutlierReadingIDs: excludedIDs,
                perReadingDispositions: perDisps,
                aggregateScore: top.medScore,
                runnerUpAggregateScore: runnerUp?.medScore,
                aggregateSeparation: sep,
                medianToFSeconds: medToFVal,
                tofSpreadSDSeconds: tofSDVal,
                appliedThresholds: thresholds,
                reasonCodes: ["RUN_AGGREGATE_BELOW_CANDIDATE_CUTOFF"],
                libraryHashSHA256: library.libraryHashSHA256
            )
        }

        let isMultiScanConfirmed = top.medScore >= thresholds.minimumIdentificationScore
            && (sep.map { $0 >= thresholds.minimumWinnerSeparation } ?? true)
            && top.critFails == 0
            && agreementFrac >= 0.70

        if isMultiScanConfirmed {
            return RunDecision(
                runID: runID,
                modeUsed: .measure20,
                confirmationTier: .multiScanConfirmed,
                disposition: .identified,
                identifiedProfileID: top.profileID,
                identifiedLabel: top.label,
                attemptedCount: attempted,
                qualityValidCount: qualityValidCount,
                retainedPostOutlierCount: retainedCount,
                outlierFraction: outlierFrac,
                retainedRawReadings: preservedReadings,
                excludedOutlierReadingIDs: excludedIDs,
                perReadingDispositions: perDisps,
                aggregateScore: top.medScore,
                runnerUpAggregateScore: runnerUp?.medScore,
                aggregateSeparation: sep,
                medianToFSeconds: medToFVal,
                tofSpreadSDSeconds: tofSDVal,
                appliedThresholds: thresholds,
                reasonCodes: ["MULTI_SCAN_CONFIRMED"],
                libraryHashSHA256: library.libraryHashSHA256
            )
        }

        var ambigReasons: [String] = []
        if agreementFrac < 0.70 { ambigReasons.append("CONFLICTING_PER_SCAN_CLASSIFICATIONS") }
        if top.critFails > 0 { ambigReasons.append("CRITICAL_FEATURE_FAILURES_IN_RUN") }
        if sep.map({ $0 < thresholds.minimumWinnerSeparation }) ?? false { ambigReasons.append("RUN_INSUFFICIENT_SEPARATION") }
        if ambigReasons.isEmpty { ambigReasons.append("RUN_BELOW_IDENTIFICATION_CUTOFF") }

        return RunDecision(
            runID: runID,
            modeUsed: .measure20,
            confirmationTier: .none,
            disposition: .ambiguous,
            identifiedProfileID: nil,
            identifiedLabel: nil,
            attemptedCount: attempted,
            qualityValidCount: qualityValidCount,
            retainedPostOutlierCount: retainedCount,
            outlierFraction: outlierFrac,
            retainedRawReadings: preservedReadings,
            excludedOutlierReadingIDs: excludedIDs,
            perReadingDispositions: perDisps,
            aggregateScore: top.medScore,
            runnerUpAggregateScore: runnerUp?.medScore,
            aggregateSeparation: sep,
            medianToFSeconds: medToFVal,
            tofSpreadSDSeconds: tofSDVal,
            appliedThresholds: thresholds,
            reasonCodes: ambigReasons,
            libraryHashSHA256: library.libraryHashSHA256
        )
    }

    private static func median(_ sortedValues: [Double]) -> Double {
        guard !sortedValues.isEmpty else { return 0.0 }
        let mid = sortedValues.count / 2
        if sortedValues.count % 2 == 0 {
            return 0.5 * (sortedValues[mid - 1] + sortedValues[mid])
        }
        return sortedValues[mid]
    }
}

// MARK: - Guard Mode: Personal-Drink Reference Comparator & 6-Block Confirmation (`RTM-035`..`RTM-040`)

public struct PersonalDrinkReferenceProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: String { profileID }
    public let profileID: String
    public let version: String
    public let displayName: String
    public let preparationNotes: String
    public let longTermBaseline: LiquidProfile
    public let immediateReference: LiquidProfile?
    public let immediateReferenceCapturedAtISO: String?

    private enum CodingKeys: String, CodingKey {
        case profileID = "profile_id"
        case version
        case displayName = "display_name"
        case preparationNotes = "preparation_notes"
        case longTermBaseline = "long_term_baseline"
        case immediateReference = "immediate_reference"
        case immediateReferenceCapturedAtISO = "immediate_reference_captured_at_iso"
    }

    public init(
        profileID: String,
        version: String = "1.0.0",
        displayName: String,
        preparationNotes: String = "",
        longTermBaseline: LiquidProfile,
        immediateReference: LiquidProfile? = nil,
        immediateReferenceCapturedAtISO: String? = nil
    ) {
        self.profileID = profileID
        self.version = version
        self.displayName = displayName
        self.preparationNotes = preparationNotes
        self.longTermBaseline = longTermBaseline
        self.immediateReference = immediateReference
        self.immediateReferenceCapturedAtISO = immediateReferenceCapturedAtISO
    }
}

public struct GuardComparisonResult: Codable, Equatable, Sendable {
    public let status: GuardOutcomeStatus
    public let similarityScore: Double?
    public let referenceSourceUsed: String
    public let referenceProfileID: String
    public let temperatureInsignia: TemperatureInsigniaAssessment
    public let headlineText: String
    public let explanationText: String
    public let disclaimerText: String
    public let isProvisionalThresholds: Bool
    public let reasonCodes: [String]
}

public struct ConfirmationBlockInput: Codable, Equatable, Identifiable, Sendable {
    public var id: Int { blockIndex }
    public let blockIndex: Int
    public let readings: [LiquidReading]

    public init(blockIndex: Int, readings: [LiquidReading]) {
        self.blockIndex = blockIndex
        self.readings = readings
    }
}

public struct ConfirmationBlockOutcome: Codable, Equatable, Identifiable, Sendable {
    public var id: Int { blockIndex }
    public let blockIndex: Int
    public let scanCount: Int
    public let status: GuardOutcomeStatus
    public let medianSimilarity: Double?
    public let isChanged: Bool

    public var displayLine: String {
        let simStr = medianSimilarity.map { String(format: "%.2f similarity", $0) } ?? "N/A"
        return "Block \(blockIndex): \(status.rawValue) (\(simStr))"
    }
}

public struct SixBlockVerificationResult: Codable, Equatable, Sendable {
    public let summaryStatus: SixBlockSummaryStatus
    public let changedBlockCount: Int
    public let consistentBlockCount: Int
    public let inconclusiveOrInvalidBlockCount: Int
    public let blocks: [ConfirmationBlockOutcome]
    public let headlineText: String
    public let explanationText: String
    public let disclaimerText: String
}

public enum GuardReferenceComparator {

    public static let observationalDisclaimer =
        "The Liquid Analyzer measures acoustic and thermal consistency only and does not determine the cause of any change or claim safety, purity, or contamination."

    public static let prohibitedResultPhrases: [String] = [
        "safe to drink",
        "unsafe to drink",
        "tampering detected",
        "tampering proven",
        "drug detected",
        "drug-free",
        "spiked",
        "contaminated"
    ]

    /// Immediate-reference priority (`RTM-036`): prefers `immediateReference` over `longTermBaseline`.
    public static func compare(
        reading: LiquidReading,
        drinkProfile: PersonalDrinkReferenceProfile,
        thresholds: AppliedThresholds = .provisionalDefault
    ) -> GuardComparisonResult {
        let activeRef = drinkProfile.immediateReference ?? drinkProfile.longTermBaseline
        let sourceTag = (drinkProfile.immediateReference != nil) ? "IMMEDIATE_REFERENCE" : "LONG_TERM_PROFILE"

        let lib = LiquidProfileLibrary(libraryID: "GUARD_\(drinkProfile.profileID)", profiles: [activeRef])
        let decision = LiquidLibraryComparator.evaluateSingleReading(
            reading: reading,
            library: lib,
            thresholds: thresholds,
            mode: .quickScan1
        )

        if decision.disposition == .invalidMeasurement {
            if decision.temperatureInsignia.failsClosed && reading.snrDB >= thresholds.minimumSNRDB {
                return GuardComparisonResult(
                    status: .inconclusive,
                    similarityScore: nil,
                    referenceSourceUsed: sourceTag,
                    referenceProfileID: activeRef.profileID,
                    temperatureInsignia: decision.temperatureInsignia,
                    headlineText: GuardOutcomeStatus.inconclusive.rawValue,
                    explanationText: "The current measurement cannot be reliably compared with the reference due to temperature state (\(decision.temperatureInsignia.badgeText)). No determination made.",
                    disclaimerText: observationalDisclaimer,
                    isProvisionalThresholds: thresholds.isProvisional,
                    reasonCodes: decision.reasonCodes
                )
            }
            return GuardComparisonResult(
                status: .invalidMeasurement,
                similarityScore: nil,
                referenceSourceUsed: sourceTag,
                referenceProfileID: activeRef.profileID,
                temperatureInsignia: decision.temperatureInsignia,
                headlineText: GuardOutcomeStatus.invalidMeasurement.rawValue,
                explanationText: "Measurement quality did not meet the acquisition gate; no reference comparison made.",
                disclaimerText: observationalDisclaimer,
                isProvisionalThresholds: thresholds.isProvisional,
                reasonCodes: decision.reasonCodes
            )
        }

        guard let topCand = decision.candidateScores.first else {
            return GuardComparisonResult(
                status: .inconclusive,
                similarityScore: nil,
                referenceSourceUsed: sourceTag,
                referenceProfileID: activeRef.profileID,
                temperatureInsignia: decision.temperatureInsignia,
                headlineText: GuardOutcomeStatus.inconclusive.rawValue,
                explanationText: "The current measurement cannot be reliably compared with the reference. No determination made.",
                disclaimerText: observationalDisclaimer,
                isProvisionalThresholds: thresholds.isProvisional,
                reasonCodes: ["NO_GUARD_SCORE_AVAILABLE"]
            )
        }

        let sim = topCand.totalScore
        if (sim + 1e-12) < thresholds.guardInconclusiveMinSimilarity || !topCand.criticalFailures.isEmpty {
            return GuardComparisonResult(
                status: .significantChangeDetected,
                similarityScore: sim,
                referenceSourceUsed: sourceTag,
                referenceProfileID: activeRef.profileID,
                temperatureInsignia: decision.temperatureInsignia,
                headlineText: GuardOutcomeStatus.significantChangeDetected.rawValue,
                explanationText: "The current measurement differs significantly from the previously recorded reference. The Liquid Analyzer does not determine the cause of this change.",
                disclaimerText: observationalDisclaimer,
                isProvisionalThresholds: thresholds.isProvisional,
                reasonCodes: topCand.criticalFailures.isEmpty ? ["SIMILARITY_BELOW_GUARD_THRESHOLD"] : topCand.criticalFailures
            )
        }

        if (sim + 1e-12) >= thresholds.guardConsistentMinSimilarity {
            return GuardComparisonResult(
                status: .consistentWithReference,
                similarityScore: sim,
                referenceSourceUsed: sourceTag,
                referenceProfileID: activeRef.profileID,
                temperatureInsignia: decision.temperatureInsignia,
                headlineText: GuardOutcomeStatus.consistentWithReference.rawValue,
                explanationText: "No significant measured change from the previously recorded reference was detected.",
                disclaimerText: observationalDisclaimer,
                isProvisionalThresholds: thresholds.isProvisional,
                reasonCodes: ["CONSISTENT_WITH_REFERENCE"]
            )
        }

        return GuardComparisonResult(
            status: .inconclusive,
            similarityScore: sim,
            referenceSourceUsed: sourceTag,
            referenceProfileID: activeRef.profileID,
            temperatureInsignia: decision.temperatureInsignia,
            headlineText: GuardOutcomeStatus.inconclusive.rawValue,
            explanationText: "The current measurement cannot be reliably compared with the reference. No determination made.",
            disclaimerText: observationalDisclaimer,
            isProvisionalThresholds: thresholds.isProvisional,
            reasonCodes: ["GUARD_SIMILARITY_IN_INCONCLUSIVE_BAND"]
        )
    }

    /// Six-block replicate verification (`AT-027`..`AT-030`): never flattens 6x20 scans into 120 votes.
    public static func evaluateSixBlocks(
        blocks: [ConfirmationBlockInput],
        drinkProfile: PersonalDrinkReferenceProfile,
        thresholds: AppliedThresholds = .provisionalDefault,
        minScansPerBlock: Int = 10
    ) throws -> SixBlockVerificationResult {
        guard blocks.count == 6 else {
            throw LibraryComparatorError.invalidSixBlockCount(have: blocks.count)
        }

        var outcomes: [ConfirmationBlockOutcome] = []
        for blk in blocks.sorted(by: { $0.blockIndex < $1.blockIndex }) {
            let results = blk.readings.map {
                compare(reading: $0, drinkProfile: drinkProfile, thresholds: thresholds)
            }
            let sims = results.compactMap(\.similarityScore).sorted()
            let medSim: Double? = sims.isEmpty ? nil : sims[sims.count / 2]
            let validCount = results.filter { $0.status != .invalidMeasurement }.count
            let changedCount = results.filter { $0.status == .significantChangeDetected }.count
            let consistentCount = results.filter { $0.status == .consistentWithReference }.count

            let blockStatus: GuardOutcomeStatus
            if blk.readings.count < minScansPerBlock || validCount < max(1, minScansPerBlock / 2) {
                blockStatus = .invalidMeasurement
            } else if changedCount >= max(1, validCount / 2) || (medSim.map { $0 < thresholds.guardInconclusiveMinSimilarity } ?? false) {
                blockStatus = .significantChangeDetected
            } else if consistentCount > validCount / 2 && (medSim.map { $0 >= thresholds.guardConsistentMinSimilarity } ?? false) {
                blockStatus = .consistentWithReference
            } else {
                blockStatus = .inconclusive
            }

            outcomes.append(
                ConfirmationBlockOutcome(
                    blockIndex: blk.blockIndex,
                    scanCount: blk.readings.count,
                    status: blockStatus,
                    medianSimilarity: medSim,
                    isChanged: blockStatus == .significantChangeDetected
                )
            )
        }

        let changedBlocks = outcomes.filter(\.isChanged).count
        let consistentBlocks = outcomes.filter { $0.status == .consistentWithReference }.count
        let otherBlocks = 6 - changedBlocks - consistentBlocks

        let summary: SixBlockSummaryStatus
        let explanation: String
        switch changedBlocks {
        case 0 where consistentBlocks > 0:
            summary = .noRepeatedChangeDetected
            explanation = "0 of 6 measurement blocks detected a significant change. All valid blocks were consistent with the reference."
        case 1, 2:
            summary = .isolatedChangeResult
            explanation = "\(changedBlocks) of 6 measurement blocks differed from the reference while the remaining blocks did not."
        case 3:
            summary = .mixedResult
            explanation = "3 of 6 measurement blocks detected a significant change. Repeated blocks do not agree strongly enough in either direction."
        case 4, 5:
            summary = .repeatedChangeDetected
            explanation = "\(changedBlocks) of 6 measurement blocks differed significantly from the saved reference. The Liquid Analyzer does not determine the cause of this change."
        case 6:
            summary = .highlyRepeatableChangeDetected
            explanation = "6 of 6 measurement blocks differed significantly from the saved reference. The Liquid Analyzer does not determine the cause (e.g., temperature, dilution, settling, or alteration)."
        default:
            summary = .invalid
            explanation = "Insufficient valid measurement blocks to summarize repeatable change."
        }

        return SixBlockVerificationResult(
            summaryStatus: summary,
            changedBlockCount: changedBlocks,
            consistentBlockCount: consistentBlocks,
            inconclusiveOrInvalidBlockCount: otherBlocks,
            blocks: outcomes,
            headlineText: summary.rawValue,
            explanationText: explanation,
            disclaimerText: observationalDisclaimer
        )
    }
}

// MARK: - Blind Validation Partition & Metrics Engine (`RTM-033`, `AT-031`..`AT-033`)

public struct LabeledValidationReading: Equatable, Sendable {
    public let expectedLabel: String
    public let reading: LiquidReading

    public init(expectedLabel: String, reading: LiquidReading) {
        self.expectedLabel = expectedLabel
        self.reading = reading
    }
}

public struct BlindValidationSummaryReport: Codable, Equatable, Sendable {
    public let totalCount: Int
    public let identifiedCount: Int
    public let ambiguousCount: Int
    public let unknownCount: Int
    public let invalidCount: Int
    public let falseIdentificationCount: Int
    public let falseUnknownCount: Int
    public let falseAmbiguityCount: Int
    public let thresholdVersion: String
    public let thresholdHashSHA256: String
    public let libraryHashSHA256: String
    public let confusionMatrix: [String: [String: Int]]
}

public enum BlindValidationEvaluator {
    public static func evaluateBlindSet(
        samples: [LabeledValidationReading],
        library: LiquidProfileLibrary,
        thresholds: AppliedThresholds = .provisionalDefault
    ) throws -> BlindValidationSummaryReport {
        for s in samples where s.reading.datasetPartition != .blindValidation {
            throw LibraryComparatorError.partitionLeakageViolation(expected: .blindValidation, actual: s.reading.datasetPartition)
        }

        var idCount = 0
        var ambigCount = 0
        var unkCount = 0
        var invCount = 0
        var falseID = 0
        var falseUnk = 0
        var falseAmbig = 0
        var matrix: [String: [String: Int]] = [:]

        let libraryLabels = Set(library.profiles.map(\.liquidLabel))

        for s in samples {
            let dec = LiquidLibraryComparator.evaluateSingleReading(
                reading: s.reading,
                library: library,
                thresholds: thresholds,
                mode: .quickScan1
            )
            let predicted = dec.identifiedLabel ?? dec.disposition.rawValue
            matrix[s.expectedLabel, default: [:]][predicted, default: 0] += 1

            switch dec.disposition {
            case .identified:
                idCount += 1
                if dec.identifiedLabel != s.expectedLabel { falseID += 1 }
            case .ambiguous:
                ambigCount += 1
                if libraryLabels.contains(s.expectedLabel) { falseAmbig += 1 }
            case .unknown:
                unkCount += 1
                if libraryLabels.contains(s.expectedLabel) { falseUnk += 1 }
            case .invalidMeasurement:
                invCount += 1
            }
        }

        return BlindValidationSummaryReport(
            totalCount: samples.count,
            identifiedCount: idCount,
            ambiguousCount: ambigCount,
            unknownCount: unkCount,
            invalidCount: invCount,
            falseIdentificationCount: falseID,
            falseUnknownCount: falseUnk,
            falseAmbiguityCount: falseAmbig,
            thresholdVersion: thresholds.thresholdVersion,
            thresholdHashSHA256: thresholds.configurationHashSHA256,
            libraryHashSHA256: library.libraryHashSHA256,
            confusionMatrix: matrix
        )
    }
}
