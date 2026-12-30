import Foundation

// MARK: - Layer 3: Static Chemical Knowledge Base Record (Zero Acoustic Knowledge)

/// Static chemical/substance knowledge entry stored in the Chemical Library.
/// Knows substance metadata (name, formula, properties) but never contains invented acoustic values.
public struct ChemicalRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public var commonName: String
    public var formula: String?
    public var category: String?
    public var description: String?
    public var aliases: [String]
    public var properties: [String: String]
    public var referencePhysics: ReferencePhysicalProperties?
    public var sourceNotes: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        commonName: String,
        formula: String? = nil,
        category: String? = nil,
        description: String? = nil,
        aliases: [String] = [],
        properties: [String: String] = [:],
        referencePhysics: ReferencePhysicalProperties? = nil,
        sourceNotes: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.commonName = commonName
        self.formula = formula
        self.category = category
        self.description = description
        self.aliases = aliases
        self.properties = properties
        self.referencePhysics = referencePhysics
        self.sourceNotes = sourceNotes
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

// MARK: - Layer 1: Scanner Language (Physical Context + Named Acoustic Feature Vector)

/// Physical operating conditions captured alongside every training, validation, and evaluation scan.
public struct AcquisitionContext: Codable, Equatable, Sendable {
    public static let defaultFeatureSchemaVersion = "AFV-1.0"
    public static let defaultExtractorVersion = "OnDeviceAcousticClassifier-v0.9"
    public static let defaultExcitationProtocolID = "SIG_ESS_v1_48kHz"

    public var deviceModel: String
    public var appBuild: String
    public var extractorVersion: String
    public var featureSchemaVersion: String
    public var vesselID: String?
    public var vesselType: String?
    public var fillVolumeML: Double?
    public var temperatureC: Double?
    public var placementID: String?
    public var couplingMode: String?
    public var excitationProtocolID: String
    public var sessionID: UUID
    public var acquiredAt: Date
    public var secondaryTemperatureC: Double?
    public var temperatureAnchorStable: Bool
    public var thermalEvidenceConflicting: Bool

    public init(
        deviceModel: String = "iPhone",
        appBuild: String = "0.9.0-b41",
        extractorVersion: String = AcquisitionContext.defaultExtractorVersion,
        featureSchemaVersion: String = AcquisitionContext.defaultFeatureSchemaVersion,
        vesselID: String? = nil,
        vesselType: String? = nil,
        fillVolumeML: Double? = nil,
        temperatureC: Double? = nil,
        placementID: String? = nil,
        couplingMode: String? = "DRY_CONTACT_SIDEWALL",
        excitationProtocolID: String = AcquisitionContext.defaultExcitationProtocolID,
        sessionID: UUID = UUID(),
        acquiredAt: Date = Date(),
        secondaryTemperatureC: Double? = nil,
        temperatureAnchorStable: Bool = true,
        thermalEvidenceConflicting: Bool = false
    ) {
        self.deviceModel = deviceModel
        self.appBuild = appBuild
        self.extractorVersion = extractorVersion
        self.featureSchemaVersion = featureSchemaVersion
        self.vesselID = vesselID
        self.vesselType = vesselType
        self.fillVolumeML = fillVolumeML
        self.temperatureC = temperatureC
        self.placementID = placementID
        self.couplingMode = couplingMode
        self.excitationProtocolID = excitationProtocolID
        self.sessionID = sessionID
        self.acquiredAt = acquiredAt
        self.secondaryTemperatureC = secondaryTemperatureC
        self.temperatureAnchorStable = temperatureAnchorStable
        self.thermalEvidenceConflicting = thermalEvidenceConflicting
    }

    private enum CodingKeys: String, CodingKey {
        case deviceModel, appBuild, extractorVersion, featureSchemaVersion
        case vesselID, vesselType, fillVolumeML, temperatureC
        case placementID, couplingMode, excitationProtocolID, sessionID, acquiredAt
        case secondaryTemperatureC, temperatureAnchorStable, thermalEvidenceConflicting
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.deviceModel = try c.decode(String.self, forKey: .deviceModel)
        self.appBuild = try c.decode(String.self, forKey: .appBuild)
        self.extractorVersion = try c.decode(String.self, forKey: .extractorVersion)
        self.featureSchemaVersion = try c.decode(String.self, forKey: .featureSchemaVersion)
        self.vesselID = try c.decodeIfPresent(String.self, forKey: .vesselID)
        self.vesselType = try c.decodeIfPresent(String.self, forKey: .vesselType)
        self.fillVolumeML = try c.decodeIfPresent(Double.self, forKey: .fillVolumeML)
        self.temperatureC = try c.decodeIfPresent(Double.self, forKey: .temperatureC)
        self.placementID = try c.decodeIfPresent(String.self, forKey: .placementID)
        self.couplingMode = try c.decodeIfPresent(String.self, forKey: .couplingMode)
        self.excitationProtocolID = try c.decode(String.self, forKey: .excitationProtocolID)
        self.sessionID = try c.decode(UUID.self, forKey: .sessionID)
        self.acquiredAt = try c.decode(Date.self, forKey: .acquiredAt)
        self.secondaryTemperatureC = try c.decodeIfPresent(Double.self, forKey: .secondaryTemperatureC)
        self.temperatureAnchorStable = try c.decodeIfPresent(Bool.self, forKey: .temperatureAnchorStable) ?? true
        self.thermalEvidenceConflicting = try c.decodeIfPresent(Bool.self, forKey: .thermalEvidenceConflicting) ?? false
    }
}

/// Named, schema-versioned acoustic measurement vector (`AFV-1.0`).
/// Keeps 11 always-present broadband/sub-band dimensions plus 4 mask-aware optional modal peaks (`nil` when masked—never zero-padded).
public struct AcousticFeatureVector: Codable, Equatable, Sendable {
    public static let schemaVersion = "AFV-1.0"
    public static let dimensionCount = 15

    public static let featureNames: [String] = [
        "dominantPeakHz",
        "decaySlopeDBPerSecond",
        "spectralCentroidHz",
        "midToHighBandDB",
        "highFreqScatterDB",
        "subBandEnergy1",
        "subBandEnergy2",
        "subBandEnergy3",
        "subBandEnergy4",
        "subBandEnergy5",
        "subBandEnergy6",
        "modalPeak1Hz",
        "modalPeak2Hz",
        "modalPeak3Hz",
        "modalPeak4Hz"
    ]

    /// Frozen per-dimension variance floors preventing zero-variance collapse on tight stationary sessions.
    public static let defaultVarianceFloors: [Double] = [
        45.0,   // dominantPeakHz (Hz)
        60.0,   // decaySlopeDBPerSecond (dB/s)
        55.0,   // spectralCentroidHz (Hz)
        0.75,   // midToHighBandDB (dB)
        1.00,   // highFreqScatterDB (dB)
        1.00,   // subBandEnergy1 (dB)
        1.00,   // subBandEnergy2 (dB)
        1.00,   // subBandEnergy3 (dB)
        1.00,   // subBandEnergy4 (dB)
        1.00,   // subBandEnergy5 (dB)
        1.00,   // subBandEnergy6 (dB)
        45.0,   // modalPeak1Hz (Hz)
        55.0,   // modalPeak2Hz (Hz)
        65.0,   // modalPeak3Hz (Hz)
        75.0    // modalPeak4Hz (Hz)
    ]

    /// Per-dimension distance weights (LA-MODAL-INDEX-001):
    /// The 11 continuous, index-free acoustic features (indices 0..<11) carry weight 1.0.
    /// The 4 slot-indexed modal frequency fields (indices 11..<15: modalPeak1Hz..modalPeak4Hz)
    /// remain recorded in AcousticFeatureVector, CSV exports, and UI diagnostics, but carry
    /// weight 0.0 so inserted, missing, or reordered peaks cannot cause cross-slot misalignment.
    public static let defaultFeatureWeights: [Double] = [
        1.0,    // dominantPeakHz
        1.0,    // decaySlopeDBPerSecond
        1.0,    // spectralCentroidHz
        1.0,    // midToHighBandDB
        1.0,    // highFreqScatterDB
        1.0,    // subBandEnergy1
        1.0,    // subBandEnergy2
        1.0,    // subBandEnergy3
        1.0,    // subBandEnergy4
        1.0,    // subBandEnergy5
        1.0,    // subBandEnergy6
        0.0,    // modalPeak1Hz (preserved in telemetry/UI; excluded from slot-indexed distance)
        0.0,    // modalPeak2Hz (preserved in telemetry/UI; excluded from slot-indexed distance)
        0.0,    // modalPeak3Hz (preserved in telemetry/UI; excluded from slot-indexed distance)
        0.0     // modalPeak4Hz (preserved in telemetry/UI; excluded from slot-indexed distance)
    ]

    public var dominantPeakHz: Double
    public var decaySlopeDBPerSecond: Double
    public var spectralCentroidHz: Double
    public var midToHighBandDB: Double
    public var highFreqScatterDB: Double
    public var subBandEnergy1: Double
    public var subBandEnergy2: Double
    public var subBandEnergy3: Double
    public var subBandEnergy4: Double
    public var subBandEnergy5: Double
    public var subBandEnergy6: Double
    public var modalPeak1Hz: Double?
    public var modalPeak2Hz: Double?
    public var modalPeak3Hz: Double?
    public var modalPeak4Hz: Double?

    public init(
        dominantPeakHz: Double,
        decaySlopeDBPerSecond: Double,
        spectralCentroidHz: Double,
        midToHighBandDB: Double,
        highFreqScatterDB: Double,
        subBandEnergy1: Double,
        subBandEnergy2: Double,
        subBandEnergy3: Double,
        subBandEnergy4: Double,
        subBandEnergy5: Double,
        subBandEnergy6: Double,
        modalPeak1Hz: Double? = nil,
        modalPeak2Hz: Double? = nil,
        modalPeak3Hz: Double? = nil,
        modalPeak4Hz: Double? = nil
    ) {
        self.dominantPeakHz = dominantPeakHz
        self.decaySlopeDBPerSecond = decaySlopeDBPerSecond
        self.spectralCentroidHz = spectralCentroidHz
        self.midToHighBandDB = midToHighBandDB
        self.highFreqScatterDB = highFreqScatterDB
        self.subBandEnergy1 = subBandEnergy1
        self.subBandEnergy2 = subBandEnergy2
        self.subBandEnergy3 = subBandEnergy3
        self.subBandEnergy4 = subBandEnergy4
        self.subBandEnergy5 = subBandEnergy5
        self.subBandEnergy6 = subBandEnergy6
        self.modalPeak1Hz = modalPeak1Hz
        self.modalPeak2Hz = modalPeak2Hz
        self.modalPeak3Hz = modalPeak3Hz
        self.modalPeak4Hz = modalPeak4Hz
    }

    public func orderedOptionalValues() -> [Double?] {
        [
            dominantPeakHz.isFinite ? dominantPeakHz : nil,
            decaySlopeDBPerSecond.isFinite ? decaySlopeDBPerSecond : nil,
            spectralCentroidHz.isFinite ? spectralCentroidHz : nil,
            midToHighBandDB.isFinite ? midToHighBandDB : nil,
            highFreqScatterDB.isFinite ? highFreqScatterDB : nil,
            subBandEnergy1.isFinite ? subBandEnergy1 : nil,
            subBandEnergy2.isFinite ? subBandEnergy2 : nil,
            subBandEnergy3.isFinite ? subBandEnergy3 : nil,
            subBandEnergy4.isFinite ? subBandEnergy4 : nil,
            subBandEnergy5.isFinite ? subBandEnergy5 : nil,
            subBandEnergy6.isFinite ? subBandEnergy6 : nil,
            modalPeak1Hz.flatMap { $0.isFinite ? $0 : nil },
            modalPeak2Hz.flatMap { $0.isFinite ? $0 : nil },
            modalPeak3Hz.flatMap { $0.isFinite ? $0 : nil },
            modalPeak4Hz.flatMap { $0.isFinite ? $0 : nil }
        ]
    }

    /// Maps real on-device `ExtractedConsumerFeatures` (preserving `ModalVector4` validity masks without zero-padding).
    public static func from(features: ExtractedConsumerFeatures) -> AcousticFeatureVector {
        let sb = features.subBandShapeDB
        func sbAt(_ idx: Int) -> Double {
            idx < sb.count && sb[idx].isFinite ? sb[idx] : 0.0
        }
        func modalAt(_ idx: Int) -> Double? {
            guard let mv = features.modalVector,
                  idx < mv.validityMask.count,
                  mv.validityMask[idx] == 1,
                  idx < mv.frequenciesHz.count,
                  let hz = mv.frequenciesHz[idx],
                  hz.isFinite,
                  hz > 0.0 else {
                return nil
            }
            return hz
        }

        let hfScatter = features.modalVector?.bubbleScatter55to85DB ?? features.highFreqBubbleScatterDB

        return AcousticFeatureVector(
            dominantPeakHz: features.dominantPeakHz,
            decaySlopeDBPerSecond: features.decaySlopeDBPerSec,
            spectralCentroidHz: features.spectralCentroidHz,
            midToHighBandDB: features.midToHighBandDB,
            highFreqScatterDB: hfScatter,
            subBandEnergy1: sbAt(0),
            subBandEnergy2: sbAt(1),
            subBandEnergy3: sbAt(2),
            subBandEnergy4: sbAt(3),
            subBandEnergy5: sbAt(4),
            subBandEnergy6: sbAt(5),
            modalPeak1Hz: modalAt(0),
            modalPeak2Hz: modalAt(1),
            modalPeak3Hz: modalAt(2),
            modalPeak4Hz: modalAt(3)
        )
    }
}

// MARK: - Layer 2: Compiler Evidence, Statistics, Signatures & Validation Governance

public enum QualityDecision: String, Codable, Equatable, Sendable {
    case accepted
    case rejected
    case reviewRequired
}

public struct AcquisitionQualitySnapshot: Codable, Equatable, Sendable {
    public let activeSNRDB: Double
    public let tailSNRDB: Double
    public let clippedSamples: Int
    public let intraScanPersistenceRatio: Double
    public let isConditioningCycle: Bool

    public init(
        activeSNRDB: Double,
        tailSNRDB: Double,
        clippedSamples: Int,
        intraScanPersistenceRatio: Double = 0.85,
        isConditioningCycle: Bool = false
    ) {
        self.activeSNRDB = activeSNRDB
        self.tailSNRDB = tailSNRDB
        self.clippedSamples = clippedSamples
        self.intraScanPersistenceRatio = intraScanPersistenceRatio
        self.isConditioningCycle = isConditioningCycle
    }

    public static func from(scanItem: ConsumerScanItem) -> AcquisitionQualitySnapshot {
        AcquisitionQualitySnapshot(
            activeSNRDB: scanItem.measuredFeatures?.activeSNRDB ?? 0.0,
            tailSNRDB: scanItem.measuredFeatures?.tailSNRDB ?? 0.0,
            clippedSamples: scanItem.measuredFeatures?.clippedSamples ?? 0,
            intraScanPersistenceRatio: scanItem.measuredFeatures?.intraScanPersistenceRatio ?? 0.0,
            isConditioningCycle: scanItem.isConditioningCycle
        )
    }
}

/// Preserved labeled acquisition (including rejected scans and their rejection reasons).
public struct TrainingAcquisition: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let rawRecordingID: UUID
    public let rawFeatures: AcousticFeatureVector
    public let chemicalRecordID: String
    public let context: AcquisitionContext
    public let qualitySnapshot: AcquisitionQualitySnapshot
    public let qualityDecision: QualityDecision
    public let qualityReasons: [String]
    public let operatorConfirmedIdentity: Bool

    public init(
        id: UUID = UUID(),
        rawRecordingID: UUID,
        rawFeatures: AcousticFeatureVector,
        chemicalRecordID: String,
        context: AcquisitionContext,
        qualitySnapshot: AcquisitionQualitySnapshot,
        qualityDecision: QualityDecision,
        qualityReasons: [String],
        operatorConfirmedIdentity: Bool
    ) {
        self.id = id
        self.rawRecordingID = rawRecordingID
        self.rawFeatures = rawFeatures
        self.chemicalRecordID = chemicalRecordID
        self.context = context
        self.qualitySnapshot = qualitySnapshot
        self.qualityDecision = qualityDecision
        self.qualityReasons = qualityReasons
        self.operatorConfirmedIdentity = operatorConfirmedIdentity
    }
}

/// Mask-aware per-dimension statistical profile compiled from accepted training acquisitions.
public struct FeatureStatistics: Codable, Equatable, Sendable {
    public var mean: [Double?]
    public var standardDeviation: [Double?]
    public var median: [Double?]
    public var minimum: [Double?]
    public var maximum: [Double?]
    public var validCounts: [Int]
    public var featureWeights: [Double]
    public var varianceFloors: [Double]

    public init(
        mean: [Double?],
        standardDeviation: [Double?],
        median: [Double?],
        minimum: [Double?],
        maximum: [Double?],
        validCounts: [Int],
        featureWeights: [Double],
        varianceFloors: [Double]
    ) {
        self.mean = mean
        self.standardDeviation = standardDeviation
        self.median = median
        self.minimum = minimum
        self.maximum = maximum
        self.validCounts = validCounts
        self.featureWeights = featureWeights
        self.varianceFloors = varianceFloors
    }
}

public enum SignatureStatus: String, Codable, Equatable, CaseIterable, Sendable {
    case draft
    case training
    case compiled
    case validationPending
    case validated
    case rejected
    case retired

    public var displayLabel: String {
        switch self {
        case .draft: return "Draft"
        case .training: return "Training"
        case .compiled: return "Compiled"
        case .validationPending: return "Validation Pending"
        case .validated: return "Validated"
        case .rejected: return "Rejected"
        case .retired: return "Retired"
        }
    }
}

/// Pre-compilation training-batch coherence outcome (LA-BIMODAL-001).
/// Evaluates dominant-peak selection consistency prior to signature persistence
/// without modifying distance scoring, feature weights, variance floors, or frozen validation thresholds.
public enum TrainingCoherenceOutcome: String, Codable, Equatable, CaseIterable, Sendable {
    case coherent = "COHERENT"
    case multimodalWarning = "MULTIMODAL_WARNING"
    case insufficientData = "INSUFFICIENT_DATA"

    public var displayLabel: String {
        switch self {
        case .coherent: return "Coherent"
        case .multimodalWarning: return "Multimodal Warning"
        case .insufficientData: return "Insufficient Data"
        }
    }
}

/// Preregistered candidate policy for LA-BIMODAL-001 pre-compilation coherence evaluation.
/// Note: `maxCoherentPeakSDHz` (67.5 Hz) and `maxCoherentPeakGapHz` (100.0 Hz) are frozen
/// candidate criteria derived from 11 archived training batches prior to prospective testing.
/// Sample standard deviation (N - 1, matching `SignatureCompiler.calculateStatistics`) is used.
public struct TrainingCoherencePolicy: Codable, Equatable, Sendable {
    public let minimumUsableScans: Int
    public let dominantPeakVarianceFloorHz: Double
    public let maxCoherentPeakSDHz: Double
    public let maxCoherentPeakGapHz: Double
    /// Diagnostic telemetry threshold only — does not independently trigger `MULTIMODAL_WARNING`.
    public let coupledDecaySDTelemetryThresholdDBPerS: Double

    public static let frozen = TrainingCoherencePolicy(
        minimumUsableScans: CompilerValidationPolicy.frozen.minimumAcceptedTrainingScans,
        dominantPeakVarianceFloorHz: 45.0,
        maxCoherentPeakSDHz: 67.5,
        maxCoherentPeakGapHz: 100.0,
        coupledDecaySDTelemetryThresholdDBPerS: 120.0
    )

    public init(
        minimumUsableScans: Int,
        dominantPeakVarianceFloorHz: Double,
        maxCoherentPeakSDHz: Double,
        maxCoherentPeakGapHz: Double,
        coupledDecaySDTelemetryThresholdDBPerS: Double
    ) {
        self.minimumUsableScans = minimumUsableScans
        self.dominantPeakVarianceFloorHz = dominantPeakVarianceFloorHz
        self.maxCoherentPeakSDHz = maxCoherentPeakSDHz
        self.maxCoherentPeakGapHz = maxCoherentPeakGapHz
        self.coupledDecaySDTelemetryThresholdDBPerS = coupledDecaySDTelemetryThresholdDBPerS
    }
}

/// Immutable, JSON-safe pre-compilation training-batch coherence report (LA-BIMODAL-001).
/// All optional numeric fields are guaranteed finite when non-nil (never persisting NaN/Infinity).
public struct TrainingCoherenceReport: Codable, Equatable, Sendable {
    public let outcome: TrainingCoherenceOutcome
    public let usableScanCount: Int
    public let totalInputScanCount: Int
    /// Sample standard deviation (N - 1) of finite dominantPeakHz measurements.
    public let dominantPeakSDHz: Double?
    public let dominantPeakFloorRatio: Double?
    public let largestSortedPeakGapHz: Double?
    public let dominantPeakMinHz: Double?
    public let dominantPeakMaxHz: Double?
    /// Sample standard deviation (N - 1) of finite decaySlopeDBPerSecond measurements (diagnostic telemetry).
    public let decaySlopeSDDBPerS: Double?
    public let reasonCodes: [String]
    public let operatorAcknowledged: Bool
    public let acknowledgedAt: Date?
    public let evaluatedAt: Date

    public init(
        outcome: TrainingCoherenceOutcome,
        usableScanCount: Int,
        totalInputScanCount: Int,
        dominantPeakSDHz: Double? = nil,
        dominantPeakFloorRatio: Double? = nil,
        largestSortedPeakGapHz: Double? = nil,
        dominantPeakMinHz: Double? = nil,
        dominantPeakMaxHz: Double? = nil,
        decaySlopeSDDBPerS: Double? = nil,
        reasonCodes: [String],
        operatorAcknowledged: Bool = false,
        acknowledgedAt: Date? = nil,
        evaluatedAt: Date = Date()
    ) {
        self.outcome = outcome
        self.usableScanCount = usableScanCount
        self.totalInputScanCount = totalInputScanCount
        self.dominantPeakSDHz = dominantPeakSDHz.flatMap { $0.isFinite ? $0 : nil }
        self.dominantPeakFloorRatio = dominantPeakFloorRatio.flatMap { $0.isFinite ? $0 : nil }
        self.largestSortedPeakGapHz = largestSortedPeakGapHz.flatMap { $0.isFinite ? $0 : nil }
        self.dominantPeakMinHz = dominantPeakMinHz.flatMap { $0.isFinite ? $0 : nil }
        self.dominantPeakMaxHz = dominantPeakMaxHz.flatMap { $0.isFinite ? $0 : nil }
        self.decaySlopeSDDBPerS = decaySlopeSDDBPerS.flatMap { $0.isFinite ? $0 : nil }
        self.reasonCodes = reasonCodes
        self.operatorAcknowledged = operatorAcknowledged
        self.acknowledgedAt = acknowledgedAt
        self.evaluatedAt = evaluatedAt
    }

    public func withOperatorAcknowledgment(at timestamp: Date = Date()) -> TrainingCoherenceReport {
        TrainingCoherenceReport(
            outcome: outcome,
            usableScanCount: usableScanCount,
            totalInputScanCount: totalInputScanCount,
            dominantPeakSDHz: dominantPeakSDHz,
            dominantPeakFloorRatio: dominantPeakFloorRatio,
            largestSortedPeakGapHz: largestSortedPeakGapHz,
            dominantPeakMinHz: dominantPeakMinHz,
            dominantPeakMaxHz: dominantPeakMaxHz,
            decaySlopeSDDBPerS: decaySlopeSDDBPerS,
            reasonCodes: reasonCodes,
            operatorAcknowledged: true,
            acknowledgedAt: timestamp,
            evaluatedAt: evaluatedAt
        )
    }
}

public struct ValidationReport: Codable, Equatable, Sendable {
    public let targetAccepted: Bool
    public let requiredControlsPassed: Bool
    public let positiveCount: Int
    public let negativeCount: Int
    public let trueAcceptCount: Int
    public let falseRejectCount: Int
    public let falseAcceptCount: Int
    public let trueRejectCount: Int
    public let medianPositiveDistance: Double
    public let medianNegativeDistance: Double
    public let separationRatio: Double
    public let reasonCodes: [String]
    public let evaluatedAt: Date

    public var positiveRecall: Double {
        guard positiveCount > 0 else { return 0.0 }
        return Double(trueAcceptCount) / Double(positiveCount)
    }

    public var negativeFalseAcceptRate: Double {
        guard negativeCount > 0 else { return 0.0 }
        return Double(falseAcceptCount) / Double(negativeCount)
    }

    public init(
        targetAccepted: Bool,
        requiredControlsPassed: Bool,
        positiveCount: Int,
        negativeCount: Int,
        trueAcceptCount: Int,
        falseRejectCount: Int,
        falseAcceptCount: Int,
        trueRejectCount: Int,
        medianPositiveDistance: Double,
        medianNegativeDistance: Double,
        separationRatio: Double,
        reasonCodes: [String],
        evaluatedAt: Date = Date()
    ) {
        self.targetAccepted = targetAccepted
        self.requiredControlsPassed = requiredControlsPassed
        self.positiveCount = positiveCount
        self.negativeCount = negativeCount
        self.trueAcceptCount = trueAcceptCount
        self.falseRejectCount = falseRejectCount
        self.falseAcceptCount = falseAcceptCount
        self.trueRejectCount = trueRejectCount
        self.medianPositiveDistance = medianPositiveDistance
        self.medianNegativeDistance = medianNegativeDistance
        self.separationRatio = separationRatio
        self.reasonCodes = reasonCodes
        self.evaluatedAt = evaluatedAt
    }
}

/// Learned translation entry mapping a statistical region in acoustic feature space to a Chemical Library ID.
public struct AcousticSignature: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let chemicalRecordID: String
    public var displayLabel: String
    public var statistics: FeatureStatistics
    public var featureSchemaVersion: String
    public var normalizationProfileID: String
    public var supportedDeviceModels: [String]
    public var supportedVesselTypes: [String]
    public var supportedCouplingModes: [String]
    public var temperatureRangeMinC: Double?
    public var temperatureRangeMaxC: Double?
    public var volumeRangeMinML: Double?
    public var volumeRangeMaxML: Double?
    public var excitationProtocolID: String
    public var trainingAcquisitionIDs: [UUID]
    public var validationAcquisitionIDs: [UUID]
    public var trainingSampleCount: Int
    public var validationSampleCount: Int
    public var status: SignatureStatus
    public var isActive: Bool
    public var lastValidationReport: ValidationReport?
    /// Immutable LA-BIMODAL-001 training coherence provenance. `nil` for legacy signatures compiled
    /// before LA-BIMODAL-001 (interpreted as `NOT_EVALUATED_LEGACY`, never as `COHERENT`).
    public var trainingCoherenceReport: TrainingCoherenceReport?
    public var createdAt: Date
    public var updatedAt: Date
    public var thermalModel: ThermalCompensationModel?
    public var requiresTemperatureValidation: Bool

    /// Provenance state string distinguishing evaluated signatures from pre-LA-BIMODAL-001 legacy records.
    public var coherenceProvenanceState: String {
        trainingCoherenceReport?.outcome.rawValue ?? "NOT_EVALUATED_LEGACY"
    }

    /// Human-readable provenance label for UI cards and audit reports.
    public var coherenceProvenanceLabel: String {
        guard let report = trainingCoherenceReport else {
            return "Not Evaluated (Legacy)"
        }
        if report.outcome == .multimodalWarning && report.operatorAcknowledged {
            return "Multimodal Warning (Reviewed)"
        }
        return report.outcome.displayLabel
    }

    public init(
        id: UUID = UUID(),
        chemicalRecordID: String,
        displayLabel: String,
        statistics: FeatureStatistics,
        featureSchemaVersion: String = AcousticFeatureVector.schemaVersion,
        normalizationProfileID: String = "DIAG_ZSCORE_FLOOR_V1",
        supportedDeviceModels: [String],
        supportedVesselTypes: [String],
        supportedCouplingModes: [String],
        temperatureRangeMinC: Double? = nil,
        temperatureRangeMaxC: Double? = nil,
        volumeRangeMinML: Double? = nil,
        volumeRangeMaxML: Double? = nil,
        excitationProtocolID: String,
        trainingAcquisitionIDs: [UUID],
        validationAcquisitionIDs: [UUID] = [],
        trainingSampleCount: Int,
        validationSampleCount: Int = 0,
        status: SignatureStatus = .validationPending,
        isActive: Bool = false,
        lastValidationReport: ValidationReport? = nil,
        trainingCoherenceReport: TrainingCoherenceReport? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        thermalModel: ThermalCompensationModel? = nil,
        requiresTemperatureValidation: Bool = false
    ) {
        self.id = id
        self.chemicalRecordID = chemicalRecordID
        self.displayLabel = displayLabel
        self.statistics = statistics
        self.featureSchemaVersion = featureSchemaVersion
        self.normalizationProfileID = normalizationProfileID
        self.supportedDeviceModels = supportedDeviceModels
        self.supportedVesselTypes = supportedVesselTypes
        self.supportedCouplingModes = supportedCouplingModes
        self.temperatureRangeMinC = temperatureRangeMinC
        self.temperatureRangeMaxC = temperatureRangeMaxC
        self.volumeRangeMinML = volumeRangeMinML
        self.volumeRangeMaxML = volumeRangeMaxML
        self.excitationProtocolID = excitationProtocolID
        self.trainingAcquisitionIDs = trainingAcquisitionIDs
        self.validationAcquisitionIDs = validationAcquisitionIDs
        self.trainingSampleCount = trainingSampleCount
        self.validationSampleCount = validationSampleCount
        self.status = status
        self.isActive = isActive
        self.lastValidationReport = lastValidationReport
        self.trainingCoherenceReport = trainingCoherenceReport
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.thermalModel = thermalModel
        self.requiresTemperatureValidation = requiresTemperatureValidation
    }

    private enum CodingKeys: String, CodingKey {
        case id, chemicalRecordID, displayLabel, statistics, featureSchemaVersion
        case normalizationProfileID, supportedDeviceModels, supportedVesselTypes, supportedCouplingModes
        case temperatureRangeMinC, temperatureRangeMaxC, volumeRangeMinML, volumeRangeMaxML
        case excitationProtocolID, trainingAcquisitionIDs, validationAcquisitionIDs
        case trainingSampleCount, validationSampleCount, status, isActive
        case lastValidationReport, trainingCoherenceReport, createdAt, updatedAt
        case thermalModel, requiresTemperatureValidation
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.chemicalRecordID = try c.decode(String.self, forKey: .chemicalRecordID)
        self.displayLabel = try c.decode(String.self, forKey: .displayLabel)
        self.statistics = try c.decode(FeatureStatistics.self, forKey: .statistics)
        self.featureSchemaVersion = try c.decode(String.self, forKey: .featureSchemaVersion)
        self.normalizationProfileID = try c.decode(String.self, forKey: .normalizationProfileID)
        self.supportedDeviceModels = try c.decode([String].self, forKey: .supportedDeviceModels)
        self.supportedVesselTypes = try c.decode([String].self, forKey: .supportedVesselTypes)
        self.supportedCouplingModes = try c.decode([String].self, forKey: .supportedCouplingModes)
        self.temperatureRangeMinC = try c.decodeIfPresent(Double.self, forKey: .temperatureRangeMinC)
        self.temperatureRangeMaxC = try c.decodeIfPresent(Double.self, forKey: .temperatureRangeMaxC)
        self.volumeRangeMinML = try c.decodeIfPresent(Double.self, forKey: .volumeRangeMinML)
        self.volumeRangeMaxML = try c.decodeIfPresent(Double.self, forKey: .volumeRangeMaxML)
        self.excitationProtocolID = try c.decode(String.self, forKey: .excitationProtocolID)
        self.trainingAcquisitionIDs = try c.decode([UUID].self, forKey: .trainingAcquisitionIDs)
        self.validationAcquisitionIDs = try c.decodeIfPresent([UUID].self, forKey: .validationAcquisitionIDs) ?? []
        self.trainingSampleCount = try c.decode(Int.self, forKey: .trainingSampleCount)
        self.validationSampleCount = try c.decodeIfPresent(Int.self, forKey: .validationSampleCount) ?? 0
        self.status = try c.decode(SignatureStatus.self, forKey: .status)
        self.isActive = try c.decode(Bool.self, forKey: .isActive)
        self.lastValidationReport = try c.decodeIfPresent(ValidationReport.self, forKey: .lastValidationReport)
        self.trainingCoherenceReport = try c.decodeIfPresent(TrainingCoherenceReport.self, forKey: .trainingCoherenceReport)
        self.createdAt = try c.decode(Date.self, forKey: .createdAt)
        self.updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        self.thermalModel = try c.decodeIfPresent(ThermalCompensationModel.self, forKey: .thermalModel)
        self.requiresTemperatureValidation = try c.decodeIfPresent(Bool.self, forKey: .requiresTemperatureValidation) ?? false
    }
}

// MARK: - Classification Results & Preregistered Governance Policy

public enum ClassificationStatus: String, Codable, Equatable, Sendable {
    case recognized
    case ambiguous
    case unknown
    case poorQuality
    case outOfOperatingDomain
    case noValidatedModels

    public var displayLabel: String {
        switch self {
        case .recognized: return "Recognized (Validated Association)"
        case .ambiguous: return "Ambiguous"
        case .unknown: return "Unknown"
        case .poorQuality: return "Poor Signal Quality"
        case .outOfOperatingDomain: return "Outside Trained Conditions"
        case .noValidatedModels: return "No Validated Models"
        }
    }
}

public struct CandidateMatch: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID { signatureID }
    public let signatureID: UUID
    public let chemicalRecordID: String
    public let displayLabel: String
    public let distance: Double
    public let similarity: Double
    public let passedAcceptanceGate: Bool
    public let comparedDimensionCount: Int
    public let domainBreakdown: [DomainAgreementScore]

    public init(
        signatureID: UUID,
        chemicalRecordID: String,
        displayLabel: String,
        distance: Double,
        similarity: Double,
        passedAcceptanceGate: Bool,
        comparedDimensionCount: Int,
        domainBreakdown: [DomainAgreementScore] = []
    ) {
        self.signatureID = signatureID
        self.chemicalRecordID = chemicalRecordID
        self.displayLabel = displayLabel
        self.distance = distance
        self.similarity = similarity
        self.passedAcceptanceGate = passedAcceptanceGate
        self.comparedDimensionCount = comparedDimensionCount
        self.domainBreakdown = domainBreakdown
    }
}

public struct CompilerResult: Codable, Equatable, Sendable {
    public static let nonProofDisclaimer =
        "Accepted by a validated acoustic signature linked to this Library record under tested conditions—acoustic similarity is not chemical proof."

    public let status: ClassificationStatus
    public let acceptedChemicalRecordID: String?
    public let acceptedSignatureID: UUID?
    public let candidates: [CandidateMatch]
    public let reasonCodes: [String]
    public let temperatureInsignia: TemperatureInsigniaAssessment?

    public init(
        status: ClassificationStatus,
        acceptedChemicalRecordID: String? = nil,
        acceptedSignatureID: UUID? = nil,
        candidates: [CandidateMatch] = [],
        reasonCodes: [String] = [],
        temperatureInsignia: TemperatureInsigniaAssessment? = nil
    ) {
        self.status = status
        self.acceptedChemicalRecordID = acceptedChemicalRecordID
        self.acceptedSignatureID = acceptedSignatureID
        self.candidates = candidates
        self.reasonCodes = reasonCodes
        self.temperatureInsignia = temperatureInsignia
    }
}

public enum EnrollmentSessionState: String, Codable, Equatable, Sendable {
    case collecting
    case awaitingValidation
    case completed
    case cancelled
}

public struct EnrollmentSession: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let chemicalRecordID: String
    public var baseContext: AcquisitionContext
    public var acquisitionIDs: [UUID]
    public var compiledSignatureID: UUID?
    public var state: EnrollmentSessionState
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        chemicalRecordID: String,
        baseContext: AcquisitionContext,
        acquisitionIDs: [UUID] = [],
        compiledSignatureID: UUID? = nil,
        state: EnrollmentSessionState = .collecting,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.chemicalRecordID = chemicalRecordID
        self.baseContext = baseContext
        self.acquisitionIDs = acquisitionIDs
        self.compiledSignatureID = compiledSignatureID
        self.state = state
        self.createdAt = createdAt
    }
}

/// Preregistered thresholds locked prior to live Build 41 testing (`BUILD41_COMPILER_VALIDATION_PLAN.md`).
public struct CompilerValidationPolicy: Codable, Equatable, Sendable {
    public let maxClippedSamples: Int
    public let minActiveSNRDB: Double
    public let minTailSNRDB: Double
    public let minPersistenceRatio: Double
    public let minimumAcceptedTrainingScans: Int
    public let minimumPositiveValidationScans: Int
    public let minimumNegativeValidationScans: Int
    public let acceptanceDistanceThreshold: Double
    public let ambiguityMarginThreshold: Double
    public let ambiguityRunnerUpCeiling: Double
    public let minimumPositiveRecall: Double
    public let maxNegativeFalseAccepts: Int
    public let minimumSeparationRatio: Double

    public static let frozen = CompilerValidationPolicy(
        maxClippedSamples: 8,
        minActiveSNRDB: 6.0,
        minTailSNRDB: 2.2,
        minPersistenceRatio: 0.05,
        minimumAcceptedTrainingScans: 10,
        minimumPositiveValidationScans: 5,
        minimumNegativeValidationScans: 5,
        acceptanceDistanceThreshold: 2.50,
        ambiguityMarginThreshold: 0.50,
        ambiguityRunnerUpCeiling: 3.25,
        minimumPositiveRecall: 0.80,
        maxNegativeFalseAccepts: 0,
        minimumSeparationRatio: 1.50
    )

    public init(
        maxClippedSamples: Int,
        minActiveSNRDB: Double,
        minTailSNRDB: Double,
        minPersistenceRatio: Double = 0.05,
        minimumAcceptedTrainingScans: Int,
        minimumPositiveValidationScans: Int,
        minimumNegativeValidationScans: Int,
        acceptanceDistanceThreshold: Double,
        ambiguityMarginThreshold: Double,
        ambiguityRunnerUpCeiling: Double,
        minimumPositiveRecall: Double,
        maxNegativeFalseAccepts: Int,
        minimumSeparationRatio: Double
    ) {
        self.maxClippedSamples = maxClippedSamples
        self.minActiveSNRDB = minActiveSNRDB
        self.minTailSNRDB = minTailSNRDB
        self.minPersistenceRatio = minPersistenceRatio
        self.minimumAcceptedTrainingScans = minimumAcceptedTrainingScans
        self.minimumPositiveValidationScans = minimumPositiveValidationScans
        self.minimumNegativeValidationScans = minimumNegativeValidationScans
        self.acceptanceDistanceThreshold = acceptanceDistanceThreshold
        self.ambiguityMarginThreshold = ambiguityMarginThreshold
        self.ambiguityRunnerUpCeiling = ambiguityRunnerUpCeiling
        self.minimumPositiveRecall = minimumPositiveRecall
        self.maxNegativeFalseAccepts = maxNegativeFalseAccepts
        self.minimumSeparationRatio = minimumSeparationRatio
    }
}

public enum CompilerEnrollmentError: Error, Equatable, LocalizedError, Sendable {
    case missingChemicalRecord(String)
    case sessionNotCollecting
    case insufficientAcceptedTrainingData(have: Int, required: Int)
    case incompatibleAcquisitionConditions(String)
    case signatureNotFound(UUID)
    case signatureNotAwaitingValidation(SignatureStatus)
    case validationLeakageDetected(Int)
    case insufficientPositiveControls(have: Int, required: Int)
    case insufficientNegativeControls(have: Int, required: Int)
    case holdoutMilkExcludedFromTraining(String)
    case multimodalWarningRequiresAcknowledgment(TrainingCoherenceReport)

    public var errorDescription: String? {
        switch self {
        case .missingChemicalRecord(let id):
            return "Chemical Library record '\(id)' was not found."
        case .sessionNotCollecting:
            return "Enrollment session is no longer collecting scans."
        case .insufficientAcceptedTrainingData(let have, let req):
            return "Need at least \(req) accepted training scans to compile (currently \(have))."
        case .incompatibleAcquisitionConditions(let reason):
            return "Training acquisitions have incompatible test conditions: \(reason)."
        case .signatureNotFound(let id):
            return "Acoustic signature '\(id.uuidString)' was not found."
        case .signatureNotAwaitingValidation(let status):
            return "Signature is in state '\(status.displayLabel)' and cannot be validated."
        case .validationLeakageDetected(let count):
            return "Validation rejected: \(count) scan(s) overlap with training acquisitions."
        case .insufficientPositiveControls(let have, let req):
            return "Need at least \(req) held-out positive scans to validate (currently \(have))."
        case .insufficientNegativeControls(let have, let req):
            return "Need at least \(req) negative-control scans from another class to validate (currently \(have))."
        case .holdoutMilkExcludedFromTraining(let detail):
            return detail
        case .multimodalWarningRequiresAcknowledgment(let report):
            let sdTxt = report.dominantPeakSDHz.map { String(format: "%.1f Hz", $0) } ?? "N/A"
            let gapTxt = report.largestSortedPeakGapHz.map { String(format: "%.1f Hz", $0) } ?? "N/A"
            return "Multiple competing resonance groups were detected (Peak SD \(sdTxt), max peak gap \(gapTxt)), and the current single-dominant-peak representation may be inadequate. Explicit review and acknowledgment are required before compiling."
        }
    }
}
