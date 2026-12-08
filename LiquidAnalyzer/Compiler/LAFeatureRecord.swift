import CryptoKit
import Foundation

// MARK: - LA-FEATURES/1.0 Strict Schema Enums & Enforcement

public enum LAMeasurementStatus: String, Codable, Equatable, CaseIterable, Sendable {
    case directlyMeasured = "DIRECTLY_MEASURED"
    case derivedCalibrated = "DERIVED_CALIBRATED"
    case experimentalProxy = "EXPERIMENTAL_PROXY"
    case referenceOnly = "REFERENCE_ONLY"
    case unavailable = "UNAVAILABLE"
    case invalid = "INVALID"
}

public enum LAFeatureValidity: String, Codable, Equatable, CaseIterable, Sendable {
    case valid = "VALID"
    case lowSignal = "LOW_SIGNAL"
    case clipped = "CLIPPED"
    case ambiguousPeak = "AMBIGUOUS_PEAK"
    case poorFit = "POOR_FIT"
    case insufficientCoherence = "INSUFFICIENT_COHERENCE"
    case calibrationRequired = "CALIBRATION_REQUIRED"
    case notMeasured = "NOT_MEASURED"
    case invalid = "INVALID"
}

public enum LAFeatureClassLabel: String, Codable, Equatable, CaseIterable, Sendable {
    case emptyContainer = "EMPTY_CONTAINER"
    case water = "WATER"
    case wholeMilk = "WHOLE_MILK"
    case unknown = "UNKNOWN"
}

public enum LAGroundTruthStatus: String, Codable, Equatable, CaseIterable, Sendable {
    case labeledControl = "LABELED_CONTROL"
    case blinded = "BLINDED"
    case unlabeled = "UNLABELED"
}

public enum LABubbleCondition: String, Codable, Equatable, CaseIterable, Sendable {
    case noneVisible = "NONE_VISIBLE"
    case visible = "VISIBLE"
    case unknown = "UNKNOWN"
}

public enum LAFeatureSchemaViolation: Error, Equatable, LocalizedError, Sendable {
    case uncalibratedFieldMarkedDirectlyMeasured(String)
    case derivedCalibratedMissingCalibrationID(String)
    case referencePropertyMissingCitation(String)
    case referencePropertyInvalidStatus(String)
    case blindRevealAttemptedBeforePredictionFreeze

    public var errorDescription: String? {
        switch self {
        case .uncalibratedFieldMarkedDirectlyMeasured(let field):
            return "Schema violation: calibrated/unsupported physical field '\(field)' cannot be marked DIRECTLY_MEASURED."
        case .derivedCalibratedMissingCalibrationID(let field):
            return "Schema violation: DERIVED_CALIBRATED field '\(field)' must specify a non-empty calibrationID."
        case .referencePropertyMissingCitation(let prop):
            return "Schema violation: reference property '\(prop)' is missing a primary sourceCitation."
        case .referencePropertyInvalidStatus(let prop):
            return "Schema violation: reference property '\(prop)' must carry status REFERENCE_ONLY."
        case .blindRevealAttemptedBeforePredictionFreeze:
            return "Validation rule violation: ground truth cannot be revealed before classifier prediction is frozen."
        }
    }
}

// MARK: - LA-FEATURES/1.0 Core Structures

public struct LAScalarFeature: Codable, Equatable, Sendable {
    public let name: String
    public let value: Double?
    public let unit: String?
    public let status: LAMeasurementStatus
    public let validity: LAFeatureValidity
    public let uncertainty: Double?
    public let uncertaintyUnit: String?
    public let frequencyHz: Double?
    public let frequencyBandHz: [Double]?
    public let fitRSquared: Double?
    public let method: String?
    public let calibrationID: String?
    public let notes: String?

    public init(
        name: String,
        value: Double? = nil,
        unit: String? = nil,
        status: LAMeasurementStatus,
        validity: LAFeatureValidity,
        uncertainty: Double? = nil,
        uncertaintyUnit: String? = nil,
        frequencyHz: Double? = nil,
        frequencyBandHz: [Double]? = nil,
        fitRSquared: Double? = nil,
        method: String? = nil,
        calibrationID: String? = nil,
        notes: String? = nil
    ) {
        self.name = name
        self.value = value.flatMap { $0.isFinite ? $0 : nil }
        self.unit = unit
        self.status = status
        self.validity = validity
        self.uncertainty = uncertainty
        self.uncertaintyUnit = uncertaintyUnit
        self.frequencyHz = frequencyHz
        self.frequencyBandHz = frequencyBandHz
        self.fitRSquared = fitRSquared
        self.method = method
        self.calibrationID = calibrationID
        self.notes = notes
    }

    public static func calibrationRequired(name: String, unit: String?, notes: String? = nil) -> LAScalarFeature {
        LAScalarFeature(
            name: name,
            value: nil,
            unit: unit,
            status: .unavailable,
            validity: .calibrationRequired,
            notes: notes
        )
    }

    public static func notMeasured(name: String, unit: String?, notes: String? = nil) -> LAScalarFeature {
        LAScalarFeature(
            name: name,
            value: nil,
            unit: unit,
            status: .unavailable,
            validity: .notMeasured,
            notes: notes
        )
    }
}

public struct LAAcquisitionMetadata: Codable, Equatable, Sendable {
    public let timestamp: String
    public let deviceModel: String
    public let appBuild: String
    public let sampleRateHz: Double
    public let channelCount: Int
    public let containerID: String
    public let geometryID: String
    public let temperatureC: Double?
    public let fillVolumeMl: Double?
    public let fillHeightMm: Double?
    public let settlingTimeSec: Double?
    public let sourceProductID: String?
    public let bubbleCondition: LABubbleCondition

    public init(
        timestamp: String,
        deviceModel: String,
        appBuild: String,
        sampleRateHz: Double,
        channelCount: Int = 1,
        containerID: String,
        geometryID: String,
        temperatureC: Double?,
        fillVolumeMl: Double?,
        fillHeightMm: Double? = nil,
        settlingTimeSec: Double? = nil,
        sourceProductID: String? = nil,
        bubbleCondition: LABubbleCondition = .unknown
    ) {
        self.timestamp = timestamp
        self.deviceModel = deviceModel
        self.appBuild = appBuild
        self.sampleRateHz = sampleRateHz
        self.channelCount = channelCount
        self.containerID = containerID
        self.geometryID = geometryID
        self.temperatureC = temperatureC
        self.fillVolumeMl = fillVolumeMl
        self.fillHeightMm = fillHeightMm
        self.settlingTimeSec = settlingTimeSec
        self.sourceProductID = sourceProductID
        self.bubbleCondition = bubbleCondition
    }
}

public struct LAQualityBlock: Codable, Equatable, Sendable {
    public let attemptedBursts: Int
    public let acceptedBursts: Int
    public let clippedSamples: Int
    public let activeSNRDb: Double?
    public let alignmentCorrelation: Double?
    public let phaseConcentration: Double?
    public let acquisitionValidity: LAFeatureValidity
    public let rejectionReasons: [String]

    public init(
        attemptedBursts: Int,
        acceptedBursts: Int,
        clippedSamples: Int,
        activeSNRDb: Double?,
        alignmentCorrelation: Double?,
        phaseConcentration: Double? = nil,
        acquisitionValidity: LAFeatureValidity,
        rejectionReasons: [String] = []
    ) {
        self.attemptedBursts = attemptedBursts
        self.acceptedBursts = acceptedBursts
        self.clippedSamples = clippedSamples
        self.activeSNRDb = activeSNRDb
        self.alignmentCorrelation = alignmentCorrelation
        self.phaseConcentration = phaseConcentration
        self.acquisitionValidity = acquisitionValidity
        self.rejectionReasons = rejectionReasons
    }
}

public struct LAAttenuationAndDecayDomain: Codable, Equatable, Sendable {
    public let temporalDecayDbPerSec: LAScalarFeature?
    public let tailEnergyRatio: LAScalarFeature?
    public let spectralAttenuationSlopeDbPerKhz: LAScalarFeature?
    public let lowMidEnergyRatioDb: LAScalarFeature?
    public let highLowEnergyRatioDb: LAScalarFeature?
    public let intrinsicAttenuationDbPerM: LAScalarFeature?
}

public struct LAPropagationDomain: Codable, Equatable, Sendable {
    public let relativeDelayMs: LAScalarFeature?
    public let fractionalDelaySamples: LAScalarFeature?
    public let groupDelayMs: LAScalarFeature?
    public let soundVelocityMPerSec: LAScalarFeature?
}

public struct LAFrequencyDelayPoint: Codable, Equatable, Sendable {
    public let frequencyHz: Double
    public let relativeDelayUs: Double?
    public let validity: LAFeatureValidity
}

public struct LADispersionDomain: Codable, Equatable, Sendable {
    public let groupDelaySlopeUsPerKhz: LAScalarFeature?
    public let phaseSlopeRadPerKhz: LAScalarFeature?
    public let dispersionCoefficient: LAScalarFeature?
    public let frequencyDelayCurve: [LAFrequencyDelayPoint]?
}

public struct LAPeakEstimate: Codable, Equatable, Sendable {
    public let peakID: String
    public let familyID: String?
    public let frequencyHz: Double
    public let qFactor: Double?
    public let bandwidthHz: Double?
    public let prominenceDb: Double?
    public let amplitudeDb: Double?
    public let decayDbPerSec: Double?
    public let fitRSquared: Double?
    public let validity: LAFeatureValidity
}

public struct LAResonanceDomain: Codable, Equatable, Sendable {
    public let dominantDetectedPeakHz: LAScalarFeature?
    public let detectedPeaks: [LAPeakEstimate]?
    public let peakCount: Int?
}

public struct LANonlinearityDomain: Codable, Equatable, Sendable {
    public let secondHarmonicRatioDb: LAScalarFeature?
    public let thirdHarmonicRatioDb: LAScalarFeature?
    public let totalHarmonicDistortion: LAScalarFeature?
    public let amplitudeDependenceSlope: LAScalarFeature?
    public let nonlinearityBA: LAScalarFeature?
}

public struct LAImpedanceAndReflectionDomain: Codable, Equatable, Sendable {
    public let normalizedEchoEnergy: LAScalarFeature?
    public let reflectionAmplitudeRatio: LAScalarFeature?
    public let reflectionLossDb: LAScalarFeature?
    public let acousticImpedanceRayl: LAScalarFeature?
}

public struct LASurfaceAndInterfaceDomain: Codable, Equatable, Sendable {
    public let interfaceResponseProxy: LAScalarFeature?
    public let meniscusSensitivityProxy: LAScalarFeature?
    public let surfaceWaveVelocityMPerSec: LAScalarFeature?
    public let capillaryWavelengthMm: LAScalarFeature?
    public let surfaceTensionNPerM: LAScalarFeature?
}

public struct LASpectralShapeDomain: Codable, Equatable, Sendable {
    public let spectralCentroidHz: LAScalarFeature?
    public let spectralFlatness: LAScalarFeature?
    public let highFrequencyScatterDb: LAScalarFeature?
    public let midToHighBandDb: LAScalarFeature?
    public let spectralEnvelopeDb: [Double]?
    public let subBandShapeDb: [Double]?
}

public struct LAFeatureDomains: Codable, Equatable, Sendable {
    public let attenuationAndDecay: LAAttenuationAndDecayDomain
    public let propagation: LAPropagationDomain
    public let dispersion: LADispersionDomain
    public let resonance: LAResonanceDomain
    public let nonlinearity: LANonlinearityDomain
    public let impedanceAndReflection: LAImpedanceAndReflectionDomain
    public let surfaceAndInterface: LASurfaceAndInterfaceDomain
    public let spectralShape: LASpectralShapeDomain
}

public struct LAReferencePropertyEntry: Codable, Equatable, Sendable {
    public let propertyName: String
    public let value: Double
    public let unit: String
    public let temperatureC: Double?
    public let pressureKPa: Double?
    public let frequencyHz: Double?
    public let sourceCitation: String
    public let status: String
    public let notes: String?

    public init(
        propertyName: String,
        value: Double,
        unit: String,
        temperatureC: Double?,
        pressureKPa: Double? = nil,
        frequencyHz: Double? = nil,
        sourceCitation: String,
        status: String = "REFERENCE_ONLY",
        notes: String? = nil
    ) {
        self.propertyName = propertyName
        self.value = value
        self.unit = unit
        self.temperatureC = temperatureC
        self.pressureKPa = pressureKPa
        self.frequencyHz = frequencyHz
        self.sourceCitation = sourceCitation
        self.status = status
        self.notes = notes
    }
}

public struct LAProcessingProvenance: Codable, Equatable, Sendable {
    public let pipelineVersion: String
    public let referenceKernelID: String
    public let configurationDigest: String
    public let waveformSHA256: String?
    public let featureRecordSHA256: String?
}

/// Complete `LA-FEATURES/1.0` compliant measurement record.
public struct LAFeatureRecord: Codable, Equatable, Sendable {
    public static let canonicalSchemaVersion = "LA-FEATURES/1.0"

    public let schemaVersion: String
    public let recordID: String
    public let sessionID: String
    public let placementID: String
    public let sweepID: String
    public let classLabel: LAFeatureClassLabel
    public let groundTruthStatus: LAGroundTruthStatus?
    public let acquisition: LAAcquisitionMetadata
    public let quality: LAQualityBlock
    public let featureDomains: LAFeatureDomains
    public let referenceProperties: [LAReferencePropertyEntry]?
    public let processing: LAProcessingProvenance?

    /// Enforces LA-MDMP-1 Section 9 Final Gate Rule:
    /// - Calibrated/unsupported physical quantities can NEVER be encoded as DIRECTLY_MEASURED.
    /// - DERIVED_CALIBRATED requires an explicit calibrationID.
    /// - Reference properties MUST carry REFERENCE_ONLY and a non-empty primary citation.
    public func validateGateCompliance() throws {
        let calibrationGatedFields: [(String, LAScalarFeature?)] = [
            ("attenuationAndDecay.intrinsicAttenuationDbPerM", featureDomains.attenuationAndDecay.intrinsicAttenuationDbPerM),
            ("propagation.soundVelocityMPerSec", featureDomains.propagation.soundVelocityMPerSec),
            ("dispersion.dispersionCoefficient", featureDomains.dispersion.dispersionCoefficient),
            ("nonlinearity.nonlinearityBA", featureDomains.nonlinearity.nonlinearityBA),
            ("impedanceAndReflection.acousticImpedanceRayl", featureDomains.impedanceAndReflection.acousticImpedanceRayl),
            ("surfaceAndInterface.surfaceWaveVelocityMPerSec", featureDomains.surfaceAndInterface.surfaceWaveVelocityMPerSec),
            ("surfaceAndInterface.capillaryWavelengthMm", featureDomains.surfaceAndInterface.capillaryWavelengthMm),
            ("surfaceAndInterface.surfaceTensionNPerM", featureDomains.surfaceAndInterface.surfaceTensionNPerM)
        ]

        for (path, maybeFeat) in calibrationGatedFields {
            guard let feat = maybeFeat else { continue }
            if feat.status == .directlyMeasured {
                throw LAFeatureSchemaViolation.uncalibratedFieldMarkedDirectlyMeasured(path)
            }
            if feat.status == .derivedCalibrated,
               (feat.calibrationID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                throw LAFeatureSchemaViolation.derivedCalibratedMissingCalibrationID(path)
            }
        }

        for ref in referenceProperties ?? [] {
            if ref.status != "REFERENCE_ONLY" {
                throw LAFeatureSchemaViolation.referencePropertyInvalidStatus(ref.propertyName)
            }
            if ref.sourceCitation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw LAFeatureSchemaViolation.referencePropertyMissingCitation(ref.propertyName)
            }
        }
    }

    /// Encodes to pretty JSON after strictly enforcing `validateGateCompliance()`.
    public func validatedJSONData() throws -> Data {
        try validateGateCompliance()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Builds a schema-valid `LA-FEATURES/1.0` record from a real `ConsumerScanItem`,
    /// strictly keeping calibrated quantities at `CALIBRATION_REQUIRED` and unsupported quantities at `NOT_MEASURED`.
    public static func from(
        scanItem item: ConsumerScanItem,
        sessionID: String,
        placementID: String,
        classLabel: LAFeatureClassLabel = .unknown,
        groundTruthStatus: LAGroundTruthStatus = .unlabeled,
        deviceModel: String = "iPhone",
        appBuild: String = "0.9.0-b43",
        containerID: String = "DESIGNATED_VESSEL",
        geometryID: String = "DRY_CONTACT_CRADLE",
        temperatureC: Double? = nil,
        fillVolumeMl: Double? = nil,
        referencePhysics: ReferencePhysicalProperties? = nil
    ) -> LAFeatureRecord {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let feat = item.measuredFeatures
        let clipped = feat?.clippedSamples ?? 0
        let snr = feat?.activeSNRDB
        let isLowSig = (snr ?? 0.0) < 6.0 || clipped > 8

        let acqValidity: LAFeatureValidity = {
            if feat == nil { return .invalid }
            if clipped > 8 { return .clipped }
            if (snr ?? 0.0) < 6.0 { return .lowSignal }
            return .valid
        }()

        // Peaks strictly from ModalVector4 validity masks
        var peaks: [LAPeakEstimate] = []
        if let mv = feat?.modalVector {
            for idx in 0..<4 {
                guard idx < mv.validityMask.count, mv.validityMask[idx] == 1,
                      idx < mv.frequenciesHz.count, let fHz = mv.frequenciesHz[idx], fHz.isFinite, fHz > 0 else {
                    continue
                }
                let qVal = (idx < mv.qValidityMask.count && mv.qValidityMask[idx] == 1) ? mv.qualityFactorsQ[idx] : nil
                let dValid = (idx < mv.decayValidityMask.count && mv.decayValidityMask[idx] == 1)
                let dVal = dValid ? mv.decayDBPerSec[idx] : nil
                let r2Val = dValid ? mv.decayRSquared[idx] : nil
                let pVal: LAFeatureValidity = isLowSig ? .lowSignal : (dValid ? .valid : .poorFit)
                peaks.append(
                    LAPeakEstimate(
                        peakID: "PEAK_\(idx + 1)",
                        familyID: nil,
                        frequencyHz: fHz,
                        qFactor: qVal,
                        bandwidthHz: (qVal != nil && qVal! > 0) ? (fHz / qVal!) : nil,
                        prominenceDb: nil,
                        amplitudeDb: nil,
                        decayDbPerSec: dVal,
                        fitRSquared: r2Val,
                        validity: pVal
                    )
                )
            }
        }

        let attenuation = LAAttenuationAndDecayDomain(
            temporalDecayDbPerSec: LAScalarFeature(
                name: "temporalDecayDbPerSec",
                value: feat?.decaySlopeDBPerSec,
                unit: "dB/s",
                status: .directlyMeasured,
                validity: (feat != nil && !isLowSig) ? .valid : acqValidity,
                method: "Chu-compensated Schroeder EDC"
            ),
            tailEnergyRatio: LAScalarFeature(
                name: "tailEnergyRatio",
                value: feat?.tailSNRDB,
                unit: "dB",
                status: .directlyMeasured,
                validity: (feat != nil) ? .valid : .invalid
            ),
            spectralAttenuationSlopeDbPerKhz: LAScalarFeature(
                name: "spectralAttenuationSlopeDbPerKhz",
                value: feat?.modalVector?.spectralAttenuationSlopeDBPerKHz,
                unit: "dB/kHz",
                status: .experimentalProxy,
                validity: (feat?.modalVector?.spectralAttenuationSlopeDBPerKHz != nil) ? .valid : .notMeasured
            ),
            lowMidEnergyRatioDb: nil,
            highLowEnergyRatioDb: LAScalarFeature(
                name: "highLowEnergyRatioDb",
                value: feat?.midToHighBandDB,
                unit: "dB",
                status: .directlyMeasured,
                validity: (feat != nil) ? .valid : .invalid
            ),
            intrinsicAttenuationDbPerM: .calibrationRequired(
                name: "intrinsicAttenuationDbPerM",
                unit: "dB/m",
                notes: "Requires known propagation path lengths and calibrated source/receiver response."
            )
        )

        let propagation = LAPropagationDomain(
            relativeDelayMs: LAScalarFeature(
                name: "relativeDelayMs",
                value: feat?.echoArrivalDelayMs,
                unit: "ms",
                status: .directlyMeasured,
                validity: (feat != nil) ? .valid : .invalid
            ),
            fractionalDelaySamples: LAScalarFeature(
                name: "fractionalDelaySamples",
                value: feat.map { Double($0.alignmentOffsetSamples) },
                unit: "samples",
                status: .directlyMeasured,
                validity: (feat != nil) ? .valid : .invalid
            ),
            groupDelayMs: .notMeasured(name: "groupDelayMs", unit: "ms"),
            soundVelocityMPerSec: .calibrationRequired(
                name: "soundVelocityMPerSec",
                unit: "m/s",
                notes: "Requires calibrated liquid-only path length and wall-delay characterization."
            )
        )

        let dispersion = LADispersionDomain(
            groupDelaySlopeUsPerKhz: .notMeasured(name: "groupDelaySlopeUsPerKhz", unit: "us/kHz"),
            phaseSlopeRadPerKhz: .notMeasured(name: "phaseSlopeRadPerKhz", unit: "rad/kHz"),
            dispersionCoefficient: .calibrationRequired(name: "dispersionCoefficient", unit: "m/(s*kHz)"),
            frequencyDelayCurve: nil
        )

        let resonance = LAResonanceDomain(
            dominantDetectedPeakHz: LAScalarFeature(
                name: "dominantDetectedPeakHz",
                value: feat?.dominantPeakHz,
                unit: "Hz",
                status: .directlyMeasured,
                validity: (feat != nil && !isLowSig) ? .valid : acqValidity
            ),
            detectedPeaks: peaks,
            peakCount: peaks.count
        )

        let nonlinearity = LANonlinearityDomain(
            secondHarmonicRatioDb: .notMeasured(name: "secondHarmonicRatioDb", unit: "dB"),
            thirdHarmonicRatioDb: .notMeasured(name: "thirdHarmonicRatioDb", unit: "dB"),
            totalHarmonicDistortion: .notMeasured(name: "totalHarmonicDistortion", unit: "ratio"),
            amplitudeDependenceSlope: .notMeasured(name: "amplitudeDependenceSlope", unit: "dB/dB"),
            nonlinearityBA: .calibrationRequired(
                name: "nonlinearityBA",
                unit: "dimensionless",
                notes: "Requires finite-amplitude multi-drive calibration with diffraction and attenuation correction."
            )
        )

        let impedance = LAImpedanceAndReflectionDomain(
            normalizedEchoEnergy: LAScalarFeature(
                name: "normalizedEchoEnergy",
                value: feat?.echoReturnDB,
                unit: "dB",
                status: .experimentalProxy,
                validity: (feat != nil) ? .valid : .invalid
            ),
            reflectionAmplitudeRatio: .notMeasured(name: "reflectionAmplitudeRatio", unit: "ratio"),
            reflectionLossDb: .notMeasured(name: "reflectionLossDb", unit: "dB"),
            acousticImpedanceRayl: .calibrationRequired(
                name: "acousticImpedanceRayl",
                unit: "Pa*s/m",
                notes: "Requires calibrated boundary-reflection model or independent density and sound velocity."
            )
        )

        let surface = LASurfaceAndInterfaceDomain(
            interfaceResponseProxy: LAScalarFeature(
                name: "interfaceResponseProxy",
                value: feat?.highFreqBubbleScatterDB,
                unit: "dB",
                status: .experimentalProxy,
                validity: (feat != nil) ? .valid : .invalid
            ),
            meniscusSensitivityProxy: .notMeasured(name: "meniscusSensitivityProxy", unit: "dB"),
            surfaceWaveVelocityMPerSec: .notMeasured(name: "surfaceWaveVelocityMPerSec", unit: "m/s"),
            capillaryWavelengthMm: .notMeasured(name: "capillaryWavelengthMm", unit: "mm"),
            surfaceTensionNPerM: .notMeasured(name: "surfaceTensionNPerM", unit: "N/m")
        )

        let spectral = LASpectralShapeDomain(
            spectralCentroidHz: LAScalarFeature(
                name: "spectralCentroidHz",
                value: feat?.spectralCentroidHz,
                unit: "Hz",
                status: .directlyMeasured,
                validity: (feat != nil) ? .valid : .invalid
            ),
            spectralFlatness: LAScalarFeature(
                name: "spectralFlatness",
                value: feat?.spectralFlatness,
                unit: "ratio",
                status: .directlyMeasured,
                validity: (feat != nil) ? .valid : .invalid
            ),
            highFrequencyScatterDb: LAScalarFeature(
                name: "highFrequencyScatterDb",
                value: feat?.highFreqBubbleScatterDB,
                unit: "dB",
                status: .experimentalProxy,
                validity: (feat != nil) ? .valid : .invalid
            ),
            midToHighBandDb: LAScalarFeature(
                name: "midToHighBandDb",
                value: feat?.midToHighBandDB,
                unit: "dB",
                status: .directlyMeasured,
                validity: (feat != nil) ? .valid : .invalid
            ),
            spectralEnvelopeDb: feat?.spectralEnvelopeDB,
            subBandShapeDb: feat?.subBandShapeDB
        )

        // Strictly cited REFERENCE_ONLY properties (never fabricated)
        var refEntries: [LAReferencePropertyEntry] = []
        if let phys = referencePhysics, let cite = phys.sourceCitation, !cite.isEmpty {
            if let c = phys.soundSpeedMPerS {
                refEntries.append(LAReferencePropertyEntry(propertyName: "sound_speed", value: c, unit: "m/s", temperatureC: phys.referenceTemperatureC, pressureKPa: phys.pressureKPa, sourceCitation: cite))
            }
            if let rho = phys.densityKgPerM3 {
                refEntries.append(LAReferencePropertyEntry(propertyName: "density", value: rho, unit: "kg/m^3", temperatureC: phys.referenceTemperatureC, pressureKPa: phys.pressureKPa, sourceCitation: cite))
            }
            if let z = phys.acousticImpedanceRayl {
                refEntries.append(LAReferencePropertyEntry(propertyName: "acoustic_impedance", value: z, unit: "Rayl", temperatureC: phys.referenceTemperatureC, pressureKPa: phys.pressureKPa, sourceCitation: cite))
            }
            if let vis = phys.dynamicViscosityPaS {
                refEntries.append(LAReferencePropertyEntry(propertyName: "dynamic_viscosity", value: vis, unit: "Pa*s", temperatureC: phys.referenceTemperatureC, pressureKPa: phys.pressureKPa, sourceCitation: cite))
            }
            if let att = phys.attenuationDBPerMAt1MHz {
                refEntries.append(LAReferencePropertyEntry(propertyName: "attenuation_1mhz", value: att, unit: "dB/m", temperatureC: phys.referenceTemperatureC, pressureKPa: phys.pressureKPa, frequencyHz: 1_000_000.0, sourceCitation: cite))
            }
        }

        return LAFeatureRecord(
            schemaVersion: Self.canonicalSchemaVersion,
            recordID: item.id.uuidString.lowercased(),
            sessionID: sessionID,
            placementID: placementID,
            sweepID: "SCAN_\(String(format: "%04d", item.scanSequenceNumber ?? 1))",
            classLabel: classLabel,
            groundTruthStatus: groundTruthStatus,
            acquisition: LAAcquisitionMetadata(
                timestamp: iso.string(from: item.scannedAt),
                deviceModel: deviceModel,
                appBuild: appBuild,
                sampleRateHz: 48_000.0,
                channelCount: 1,
                containerID: containerID,
                geometryID: geometryID,
                temperatureC: temperatureC,
                fillVolumeMl: fillVolumeMl
            ),
            quality: LAQualityBlock(
                attemptedBursts: 1,
                acceptedBursts: (acqValidity == .valid) ? 1 : 0,
                clippedSamples: clipped,
                activeSNRDb: snr,
                alignmentCorrelation: nil,
                phaseConcentration: nil,
                acquisitionValidity: acqValidity,
                rejectionReasons: item.rejectionReason.map { [$0] } ?? []
            ),
            featureDomains: LAFeatureDomains(
                attenuationAndDecay: attenuation,
                propagation: propagation,
                dispersion: dispersion,
                resonance: resonance,
                nonlinearity: nonlinearity,
                impedanceAndReflection: impedance,
                surfaceAndInterface: surface,
                spectralShape: spectral
            ),
            referenceProperties: refEntries.isEmpty ? nil : refEntries,
            processing: nil
        )
    }
}

// MARK: - LA-VALIDATION-RECORD/1.0 (Blind Prediction Freeze Before Ground-Truth Reveal)

public enum LAValidationDecision: String, Codable, Equatable, Sendable {
    case match = "MATCH"
    case possibleMatch = "POSSIBLE_MATCH"
    case ambiguous = "AMBIGUOUS"
    case noMatch = "NO_MATCH"
    case insufficientData = "INSUFFICIENT_DATA"
}

public enum LAValidationOutcomeStatus: String, Codable, Equatable, Sendable {
    case pass = "PASS"
    case fail = "FAIL"
    case ambiguous = "AMBIGUOUS"
    case noMatch = "NO_MATCH"
    case insufficientData = "INSUFFICIENT_DATA"
    case notEvaluated = "NOT_EVALUATED"
}

public struct LARawMeasuredFeature: Codable, Equatable, Sendable {
    public let feature_id: String
    public let feature_value: Double?
    public let unit: String
}

public struct LAUnknownAcquisitionEntry: Codable, Equatable, Sendable {
    public let acquisition_id: String
    public let training_group_id: String?
    public let run_number: Int
    public let device_model: String?
    public let placement_id: String
    public let setup_type: String
    public let temperature_f: Double?
    public let reference_status: String
    public let measured_features: [LARawMeasuredFeature]
}

public struct LAFeatureComparisonEntry: Codable, Equatable, Sendable {
    public let feature_id: String
    public let unit: String?
    public let feature_min: Double?
    public let feature_max: Double?
    public let feature_center: Double?
    public let feature_spread: Double?
    public let feature_weight: Double?
    public let query_value: Double?
    public let difference: Double?
    public let normalized_difference: Double?
    public let tolerance_level: Double
    public let within_tolerance: Bool
    public let feature_match_score: Double
}

public struct LACandidateComparisonEntry: Codable, Equatable, Sendable {
    public let candidate_sample_id: String
    public let sample_name: String?
    public let chemical_formula: String?
    public let library_class: String?
    public let usable_feature_count: Int
    public let feature_comparisons: [LAFeatureComparisonEntry]
    public let matched_feature_count: Int
    public let overall_match_score: Double
    public let candidate_rank: Int
}

public struct LAFrozenClassifierResult: Codable, Equatable, Sendable {
    public let predicted_sample_id: String?
    public let decision: LAValidationDecision
    public let best_match_score: Double?
    public let second_best_sample_id: String?
    public let second_best_score: Double?
    public let confidence_margin: Double?
    public let frozen_at_utc: String
    public let prediction_sha256: String

    public static func freeze(
        predictedSampleID: String?,
        decision: LAValidationDecision,
        bestMatchScore: Double?,
        secondBestSampleID: String?,
        secondBestScore: Double?,
        confidenceMargin: Double?,
        frozenAt: Date = Date()
    ) -> LAFrozenClassifierResult {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let ts = iso.string(from: frozenAt)
        let payload = "\(predictedSampleID ?? "NIL")|\(decision.rawValue)|\(bestMatchScore.map { String(format: "%.6f", $0) } ?? "NIL")|\(secondBestSampleID ?? "NIL")|\(confidenceMargin.map { String(format: "%.6f", $0) } ?? "NIL")|\(ts)"
        let digest = SHA256.hash(data: Data(payload.utf8)).map { String(format: "%02x", $0) }.joined()
        return LAFrozenClassifierResult(
            predicted_sample_id: predictedSampleID,
            decision: decision,
            best_match_score: bestMatchScore,
            second_best_sample_id: secondBestSampleID,
            second_best_score: secondBestScore,
            confidence_margin: confidenceMargin,
            frozen_at_utc: ts,
            prediction_sha256: digest
        )
    }
}

public struct LAGroundTruthReveal: Codable, Equatable, Sendable {
    public let true_sample_id: String
    public let prediction_correct: Bool?
    public let validation_status: LAValidationOutcomeStatus
    public let revealed_at_utc: String?
    public let notes: String?
}

public struct LAValidationTestIdentification: Codable, Equatable, Sendable {
    public let validation_test_id: String
    public let protocol_version: String
    public let library_version: String
    public let blind_test: Bool
}

public struct LAUnknownAcquisitionBlock: Codable, Equatable, Sendable {
    public let test_sample_code: String
    public let acquisitions: [LAUnknownAcquisitionEntry]
}

/// Complete `LA-VALIDATION-RECORD/1.0` enforcing blind prediction freeze prior to ground-truth reveal.
public struct LAValidationRecord: Codable, Equatable, Sendable {
    public static let canonicalSchemaVersion = "LA-VALIDATION-RECORD/1.0"

    public let schema_version: String
    public let test_identification: LAValidationTestIdentification
    public let unknown_acquisition: LAUnknownAcquisitionBlock
    public let candidate_comparisons: [LACandidateComparisonEntry]
    public let classifier_result: LAFrozenClassifierResult
    public private(set) var ground_truth_reveal: LAGroundTruthReveal?

    public init(
        testIdentification: LAValidationTestIdentification,
        unknownAcquisition: LAUnknownAcquisitionBlock,
        candidateComparisons: [LACandidateComparisonEntry],
        frozenClassifierResult: LAFrozenClassifierResult
    ) {
        self.schema_version = Self.canonicalSchemaVersion
        self.test_identification = testIdentification
        self.unknown_acquisition = unknownAcquisition
        self.candidate_comparisons = candidateComparisons
        self.classifier_result = frozenClassifierResult
        self.ground_truth_reveal = nil
    }

    /// Reveals ground truth strictly AFTER `classifier_result` has been frozen with a SHA-256 digest.
    /// Keeps AMBIGUOUS, NO_MATCH, and INSUFFICIENT_DATA distinct from FAIL per specification.
    public mutating func revealGroundTruth(
        trueSampleID: String,
        notes: String? = nil,
        revealedAt: Date = Date()
    ) throws {
        guard classifier_result.prediction_sha256.count == 64 else {
            throw LAFeatureSchemaViolation.blindRevealAttemptedBeforePredictionFreeze
        }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        let correct: Bool?
        let outcome: LAValidationOutcomeStatus
        switch classifier_result.decision {
        case .match, .possibleMatch:
            let isMatch = (classifier_result.predicted_sample_id == trueSampleID)
            correct = isMatch
            outcome = isMatch ? .pass : .fail
        case .ambiguous:
            correct = nil
            outcome = .ambiguous
        case .noMatch:
            correct = nil
            outcome = .noMatch
        case .insufficientData:
            correct = nil
            outcome = .insufficientData
        }

        self.ground_truth_reveal = LAGroundTruthReveal(
            true_sample_id: trueSampleID,
            prediction_correct: correct,
            validation_status: outcome,
            revealed_at_utc: iso.string(from: revealedAt),
            notes: notes
        )
    }
}
