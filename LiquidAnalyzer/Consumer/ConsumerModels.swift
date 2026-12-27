import CryptoKit
import Foundation

/// Primary consumer navigation tabs (`Scan | History | Library | Learn | More`).
public enum ConsumerTab: String, CaseIterable, Hashable, Sendable {
    case scan
    case history
    case library
    case learn
    case more
}

/// Consumer Scan tab flow (`HOME -> AIM -> SCAN -> RESULT -> LISTEN`).
public enum ScanFlowStep: Equatable, Sendable {
    case home
    case aim
    case scanning
    case result(ConsumerScanItem)
}

/// Five-state scientific outcome mapped cleanly for consumer & geometry-controlled blind-test display.
public enum ConsumerMatchStatus: String, Codable, Equatable, Sendable {
    case referenceMatch = "REFERENCE_MATCH"
    case unmatchedSignature = "NO_VALIDATED_MATCH"
    case emptyContainer = "EMPTY_CONTAINER"
    case nonLiquidMaterial = "NON_LIQUID_SURFACE"
    case unclearScan = "INVALID_MEASUREMENT"
}

/// Authoritative Phase R2-B (`LA-R2-SPEC-001` Sec. 3.1.4) airborne `MODE_A` physical screening states.
/// `MODE_A` is strictly restricted to verifiable acoustic-structural screening, bubble-scatter detection,
/// and calibrated container baseline shifts (`Delta X_empty`, `Delta X_water`) — never uncalibrated molecular or viscosity claims.
public enum ModeAScreeningState: String, Codable, CaseIterable, Equatable, Sendable {
    case emptyContainer = "EMPTY_CONTAINER"
    case liquidLoaded = "LIQUID_LOADED"
    case bubbleScatterDetected = "BUBBLE_SCATTER_DETECTED"
    case nonstandardSurfaceResponse = "NONSTANDARD_SURFACE_RESPONSE"
    case calibratedClassCandidate = "CALIBRATED_CLASS_CANDIDATE"
    case noValidatedMatch = "NO_VALIDATED_MATCH"
    case rejectedSignalQuality = "REJECTED_SIGNAL_QUALITY"
    case rejectedBaselineMismatch = "REJECTED_BASELINE_MISMATCH"
}

/// Phase R2-B 4-mode multi-parameter acoustic vector (`F = [f_1..f_4]`, `Q = [Q_1..Q_4]`, `alpha = [alpha_1..alpha_4]`)
/// with explicit missing-mode validity masks (`validityMask[i] == 0` -> `frequenciesWithNaN[i].isNaN == true`).
/// Zero-padding, synthetic frequency injection, and band-centroid substitution are strictly prohibited.
public struct ModalVector4: Codable, Equatable, Sendable {
    public let frequenciesHz: [Double?]
    public let validityMask: [Int]
    public let qualityFactorsQ: [Double?]
    public let qValidityMask: [Int]
    public let decayAlphaPerSec: [Double?]
    public let decayDBPerSec: [Double?]
    public let decayRSquared: [Double?]
    public let decayValidityMask: [Int]
    public let spectralAttenuationSlopeDBPerKHz: Double?
    public let bubbleScatter55to85DB: Double?
    public let latePreRollNoiseDBFS: Double

    /// Returns the 4-element modal frequency vector `[f_1..f_4]` with `Double.nan` wherever `validityMask[i] == 0`.
    public var frequenciesWithNaN: [Double] {
        (0..<4).map { idx in
            guard idx < validityMask.count, validityMask[idx] == 1,
                  idx < frequenciesHz.count, let f = frequenciesHz[idx], f.isFinite else {
                return Double.nan
            }
            return f
        }
    }

    public init(
        frequenciesHz: [Double?],
        validityMask: [Int],
        qualityFactorsQ: [Double?],
        qValidityMask: [Int],
        decayAlphaPerSec: [Double?],
        decayDBPerSec: [Double?],
        decayRSquared: [Double?],
        decayValidityMask: [Int],
        spectralAttenuationSlopeDBPerKHz: Double? = nil,
        bubbleScatter55to85DB: Double? = nil,
        latePreRollNoiseDBFS: Double = -82.0
    ) {
        self.frequenciesHz = Self.pad4(frequenciesHz)
        self.validityMask = Self.padMask4(validityMask, values: frequenciesHz)
        self.qualityFactorsQ = Self.pad4(qualityFactorsQ)
        self.qValidityMask = Self.padMask4(qValidityMask, values: qualityFactorsQ)
        self.decayAlphaPerSec = Self.pad4(decayAlphaPerSec)
        self.decayDBPerSec = Self.pad4(decayDBPerSec)
        self.decayRSquared = Self.pad4(decayRSquared)
        self.decayValidityMask = Self.padMask4(decayValidityMask, values: decayAlphaPerSec)
        self.spectralAttenuationSlopeDBPerKHz = spectralAttenuationSlopeDBPerKHz
        self.bubbleScatter55to85DB = bubbleScatter55to85DB
        self.latePreRollNoiseDBFS = latePreRollNoiseDBFS
    }

    public static let emptyMasked = ModalVector4(
        frequenciesHz: [nil, nil, nil, nil],
        validityMask: [0, 0, 0, 0],
        qualityFactorsQ: [nil, nil, nil, nil],
        qValidityMask: [0, 0, 0, 0],
        decayAlphaPerSec: [nil, nil, nil, nil],
        decayDBPerSec: [nil, nil, nil, nil],
        decayRSquared: [nil, nil, nil, nil],
        decayValidityMask: [0, 0, 0, 0],
        spectralAttenuationSlopeDBPerKHz: nil,
        bubbleScatter55to85DB: nil,
        latePreRollNoiseDBFS: -120.0
    )

    private static func pad4(_ arr: [Double?]) -> [Double?] {
        var out: [Double?] = Array(arr.prefix(4)).map { val in
            guard let v = val, v.isFinite else { return nil }
            return v
        }
        while out.count < 4 { out.append(nil) }
        return out
    }

    private static func padMask4(_ mask: [Int], values: [Double?]) -> [Int] {
        let paddedVals = pad4(values)
        return (0..<4).map { idx in
            let flag = idx < mask.count ? mask[idx] : 0
            return (flag == 1 && paddedVals[idx] != nil) ? 1 : 0
        }
    }
}

/// Differential baseline normalization vector (`Delta X_empty` or `Delta X_water`) computed strictly on mutually valid slots.
public struct DifferentialBaselineVector: Codable, Equatable, Sendable {
    public let referenceTargetID: String
    public let compatible: Bool
    public let rejectionCode: String?
    public let relativeFrequencyShifts: [Double?]
    public let shiftMask: [Int]
    public let deltaDecayAlphaPerSec: [Double?]
    public let deltaQualityFactorQ: [Double?]
    public let deltaAttenuationSlopeDBPerKHz: Double?
    public let deltaBubbleScatter55to85DB: Double?

    public init(
        referenceTargetID: String,
        compatible: Bool,
        rejectionCode: String? = nil,
        relativeFrequencyShifts: [Double?] = [nil, nil, nil, nil],
        shiftMask: [Int] = [0, 0, 0, 0],
        deltaDecayAlphaPerSec: [Double?] = [nil, nil, nil, nil],
        deltaQualityFactorQ: [Double?] = [nil, nil, nil, nil],
        deltaAttenuationSlopeDBPerKHz: Double? = nil,
        deltaBubbleScatter55to85DB: Double? = nil
    ) {
        self.referenceTargetID = referenceTargetID
        self.compatible = compatible
        self.rejectionCode = rejectionCode
        self.relativeFrequencyShifts = relativeFrequencyShifts
        self.shiftMask = shiftMask
        self.deltaDecayAlphaPerSec = deltaDecayAlphaPerSec
        self.deltaQualityFactorQ = deltaQualityFactorQ
        self.deltaAttenuationSlopeDBPerKHz = deltaAttenuationSlopeDBPerKHz
        self.deltaBubbleScatter55to85DB = deltaBubbleScatter55to85DB
    }

    public static func compute(
        sample: ModalVector4,
        sampleGeometry: String?,
        reference: ModalVector4,
        referenceTargetID: String,
        referenceGeometry: String?
    ) -> DifferentialBaselineVector {
        if let sg = sampleGeometry, let rg = referenceGeometry, !sg.isEmpty, !rg.isEmpty, sg != rg {
            return DifferentialBaselineVector(
                referenceTargetID: referenceTargetID,
                compatible: false,
                rejectionCode: "REJECTED_BASELINE_MISMATCH_GEOMETRY"
            )
        }

        var relF: [Double?] = [nil, nil, nil, nil]
        var fMask: [Int] = [0, 0, 0, 0]
        var dAlpha: [Double?] = [nil, nil, nil, nil]
        var dQ: [Double?] = [nil, nil, nil, nil]

        // Associate each valid sample slot to the nearest valid reference slot within +-250 Hz (or 12% shift)
        var usedRefSlots = Set<Int>()
        for i in 0..<4 {
            guard sample.validityMask[i] == 1, let fs = sample.frequenciesHz[i], fs > 0 else { continue }
            var bestRefIdx: Int?
            var bestDist = Double.infinity
            for j in 0..<4 where !usedRefSlots.contains(j) {
                guard reference.validityMask[j] == 1, let fr = reference.frequenciesHz[j], fr > 0 else { continue }
                let dist = abs(fs - fr)
                let maxAllowed = max(450.0, 0.28 * fr)
                if dist <= maxAllowed && dist < bestDist {
                    bestDist = dist
                    bestRefIdx = j
                }
            }
            if let rIdx = bestRefIdx, let fr = reference.frequenciesHz[rIdx], fr > 0 {
                usedRefSlots.insert(rIdx)
                relF[i] = (fs - fr) / fr
                fMask[i] = 1
                if sample.decayValidityMask[i] == 1, reference.decayValidityMask[rIdx] == 1,
                   let asmp = sample.decayAlphaPerSec[i], let aref = reference.decayAlphaPerSec[rIdx] {
                    dAlpha[i] = asmp - aref
                }
                if sample.qValidityMask[i] == 1, reference.qValidityMask[rIdx] == 1,
                   let qsmp = sample.qualityFactorsQ[i], let qref = reference.qualityFactorsQ[rIdx] {
                    dQ[i] = qsmp - qref
                }
            }
        }

        let dSlope: Double? = {
            guard let s = sample.spectralAttenuationSlopeDBPerKHz,
                  let r = reference.spectralAttenuationSlopeDBPerKHz else { return nil }
            return s - r
        }()
        let dScatter: Double? = {
            guard let s = sample.bubbleScatter55to85DB,
                  let r = reference.bubbleScatter55to85DB else { return nil }
            return s - r
        }()

        return DifferentialBaselineVector(
            referenceTargetID: referenceTargetID,
            compatible: true,
            rejectionCode: nil,
            relativeFrequencyShifts: relF,
            shiftMask: fMask,
            deltaDecayAlphaPerSec: dAlpha,
            deltaQualityFactorQ: dQ,
            deltaAttenuationSlopeDBPerKHz: dSlope,
            deltaBubbleScatter55to85DB: dScatter
        )
    }
}

/// Geometry condition tag preventing substantially different camera/container distances from being pooled
/// into the same Repeatability Gate R1 summary statistics.
public enum GeometryTestCondition: String, Codable, CaseIterable, Equatable, Sendable {
    case stationary15InBaseline = "STATIONARY_15IN_BASELINE"
    case closeRangeSub8In = "CLOSE_RANGE_SUB_8IN"
    case handheldGeneral = "HANDHELD_GENERAL"

    public var displayLabel: String {
        switch self {
        case .stationary15InBaseline:
            return "15-in Stationary Baseline"
        case .closeRangeSub8In:
            return "Close-Range (<8 in)"
        case .handheldGeneral:
            return "Standard Handheld"
        }
    }
}

/// Post-acquisition audit label for controlled R1 series (strictly firewalled from classifier input).
public enum ControlSeriesTag: String, Codable, CaseIterable, Equatable, Sendable {
    case unlabeledBlind = "UNLABELED_BLIND"
    case emptyContainer = "CONTROL_A_EMPTY_CONTAINER"
    case water = "CONTROL_B_WATER"
    case saltWater = "CONTROL_C_SALT_WATER"
    case hydrogenPeroxide = "CONTROL_D_HYDROGEN_PEROXIDE"
    case vinegar = "CONTROL_E_VINEGAR"
    case cookingOil = "CONTROL_F_COOKING_OIL"
    case solidNonLiquid = "CONTROL_G_SOLID_NON_LIQUID"

    public var displayLabel: String {
        switch self {
        case .unlabeledBlind:
            return "Blind / Unlabeled"
        case .emptyContainer:
            return "A. Empty Container"
        case .water:
            return "B. Water"
        case .saltWater:
            return "C. Salt-Water Standard"
        case .hydrogenPeroxide:
            return "D. Hydrogen Peroxide"
        case .vinegar:
            return "E. Vinegar"
        case .cookingOil:
            return "F. Cooking / Veg Oil"
        case .solidNonLiquid:
            return "G. Solid / Non-Liquid"
        }
    }
}

/// Raw distance score against a single frozen reference profile for Repeatability Gate R1 auditing.
public struct CandidateScoreEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String { profileID }
    public let profileID: String
    public let displayName: String
    public let distance: Double

    public init(profileID: String, displayName: String, distance: Double) {
        self.profileID = profileID
        self.displayName = displayName
        self.distance = distance
    }
}

/// Extracted multi-dimensional acoustic scattering & optical refraction features from a 48 kHz ESS scan.
public struct ExtractedConsumerFeatures: Codable, Equatable, Sendable {
    public let activeSNRDB: Double
    public let activeRMSDBFS: Double
    public let peakDBFS: Double
    public let clippedSamples: Int
    public let dominantPeakHz: Double
    public let primaryPeakAmplitudeDB: Double
    public let secondaryPeaksHz: [Double]
    public let secondaryPeakAmplitudesDB: [Double]
    public let spectralCentroidHz: Double
    public let midToHighBandDB: Double
    public let decaySlopeDBPerSec: Double
    public let highFreqBubbleScatterDB: Double
    public let spectralFlatness: Double
    public let peakProminenceDB: Double
    public let cavityMultipathDB: Double
    public let subBandShapeDB: [Double]
    public let echoReturnDB: Double
    public let echoRMSDBFS: Double
    public let tailSNRDB: Double
    public let alignmentOffsetSamples: Int
    public let echoArrivalDelayMs: Double
    public let intraScanPersistenceRatio: Double
    public let featureVectorChecksum: String
    public let opticalCenterBrightness: Double
    public let opticalInteriorContrast: Double
    public let opticalRimContrast: Double
    public let opticsLocked: Bool
    public let latePreRollNoiseDBFS: Double
    public let preRollExcessHFDB: Double
    public let modalVector: ModalVector4?
    public let visionFeatures: VisionFeatureVector?
    /// 64-bin uniform-resolution log-magnitude spectral envelope (1,200–7,600 Hz, 100 Hz/bin) for bounded shift-invariant NCC.
    public let spectralEnvelopeDB: [Double]?
    public let hasValidAcousticMeasurement: Bool
    public let invalidMeasurementReason: String?

    public init(
        activeSNRDB: Double,
        activeRMSDBFS: Double = -24.0,
        peakDBFS: Double,
        clippedSamples: Int,
        dominantPeakHz: Double,
        primaryPeakAmplitudeDB: Double = -24.0,
        secondaryPeaksHz: [Double] = [],
        secondaryPeakAmplitudesDB: [Double] = [],
        spectralCentroidHz: Double,
        midToHighBandDB: Double,
        decaySlopeDBPerSec: Double,
        highFreqBubbleScatterDB: Double = -8.5,
        spectralFlatness: Double = 0.25,
        peakProminenceDB: Double = 12.0,
        cavityMultipathDB: Double = -3.0,
        subBandShapeDB: [Double] = [0, 0, 0, 0, 0, 0],
        echoReturnDB: Double = -14.0,
        echoRMSDBFS: Double = -52.0,
        tailSNRDB: Double = 12.0,
        alignmentOffsetSamples: Int = 0,
        echoArrivalDelayMs: Double = 2.2,
        intraScanPersistenceRatio: Double = 0.85,
        featureVectorChecksum: String = "00000000",
        opticalCenterBrightness: Double = 0.50,
        opticalInteriorContrast: Double = 0.02,
        opticalRimContrast: Double = 0.04,
        opticsLocked: Bool = false,
        latePreRollNoiseDBFS: Double = -82.0,
        preRollExcessHFDB: Double = 0.0,
        modalVector: ModalVector4? = nil,
        visionFeatures: VisionFeatureVector? = nil,
        spectralEnvelopeDB: [Double]? = nil,
        hasValidAcousticMeasurement: Bool = true,
        invalidMeasurementReason: String? = nil
    ) {
        self.activeSNRDB = activeSNRDB
        self.activeRMSDBFS = activeRMSDBFS
        self.peakDBFS = peakDBFS
        self.clippedSamples = clippedSamples
        self.dominantPeakHz = dominantPeakHz
        self.primaryPeakAmplitudeDB = primaryPeakAmplitudeDB
        self.secondaryPeaksHz = secondaryPeaksHz
        self.secondaryPeakAmplitudesDB = secondaryPeakAmplitudesDB
        self.spectralCentroidHz = spectralCentroidHz
        self.midToHighBandDB = midToHighBandDB
        self.decaySlopeDBPerSec = decaySlopeDBPerSec
        self.highFreqBubbleScatterDB = highFreqBubbleScatterDB
        self.spectralFlatness = spectralFlatness
        self.peakProminenceDB = peakProminenceDB
        self.cavityMultipathDB = cavityMultipathDB
        self.subBandShapeDB = subBandShapeDB
        self.echoReturnDB = echoReturnDB
        self.echoRMSDBFS = echoRMSDBFS
        self.tailSNRDB = tailSNRDB
        self.alignmentOffsetSamples = alignmentOffsetSamples
        self.echoArrivalDelayMs = echoArrivalDelayMs
        self.intraScanPersistenceRatio = intraScanPersistenceRatio
        self.featureVectorChecksum = featureVectorChecksum
        self.opticalCenterBrightness = opticalCenterBrightness
        self.opticalInteriorContrast = opticalInteriorContrast
        self.opticalRimContrast = opticalRimContrast
        self.opticsLocked = opticsLocked
        self.latePreRollNoiseDBFS = latePreRollNoiseDBFS
        self.preRollExcessHFDB = preRollExcessHFDB
        self.modalVector = modalVector
        self.visionFeatures = visionFeatures
        self.spectralEnvelopeDB = spectralEnvelopeDB
        self.hasValidAcousticMeasurement = hasValidAcousticMeasurement
        self.invalidMeasurementReason = invalidMeasurementReason
    }

    private enum CodingKeys: String, CodingKey {
        case activeSNRDB
        case activeRMSDBFS
        case peakDBFS
        case clippedSamples
        case dominantPeakHz
        case primaryPeakAmplitudeDB
        case secondaryPeaksHz
        case secondaryPeakAmplitudesDB
        case spectralCentroidHz
        case midToHighBandDB
        case decaySlopeDBPerSec
        case highFreqBubbleScatterDB
        case spectralFlatness
        case peakProminenceDB
        case cavityMultipathDB
        case subBandShapeDB
        case echoReturnDB
        case echoRMSDBFS
        case tailSNRDB
        case alignmentOffsetSamples
        case echoArrivalDelayMs
        case intraScanPersistenceRatio
        case featureVectorChecksum
        case opticalCenterBrightness
        case opticalInteriorContrast
        case opticalRimContrast
        case opticsLocked
        case latePreRollNoiseDBFS
        case preRollExcessHFDB
        case modalVector
        case visionFeatures
        case spectralEnvelopeDB
        case hasValidAcousticMeasurement
        case invalidMeasurementReason
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.activeSNRDB = try c.decode(Double.self, forKey: .activeSNRDB)
        let actRMS = try c.decodeIfPresent(Double.self, forKey: .activeRMSDBFS) ?? -24.0
        self.activeRMSDBFS = actRMS
        self.peakDBFS = try c.decode(Double.self, forKey: .peakDBFS)
        self.clippedSamples = try c.decode(Int.self, forKey: .clippedSamples)
        self.dominantPeakHz = try c.decode(Double.self, forKey: .dominantPeakHz)
        self.primaryPeakAmplitudeDB = try c.decodeIfPresent(Double.self, forKey: .primaryPeakAmplitudeDB) ?? actRMS
        let secHz = try c.decodeIfPresent([Double].self, forKey: .secondaryPeaksHz) ?? []
        self.secondaryPeaksHz = secHz
        self.secondaryPeakAmplitudesDB = try c.decodeIfPresent([Double].self, forKey: .secondaryPeakAmplitudesDB) ?? []
        self.spectralCentroidHz = try c.decode(Double.self, forKey: .spectralCentroidHz)
        self.midToHighBandDB = try c.decode(Double.self, forKey: .midToHighBandDB)
        self.decaySlopeDBPerSec = try c.decode(Double.self, forKey: .decaySlopeDBPerSec)
        self.highFreqBubbleScatterDB = try c.decodeIfPresent(Double.self, forKey: .highFreqBubbleScatterDB) ?? -8.5
        self.spectralFlatness = try c.decodeIfPresent(Double.self, forKey: .spectralFlatness) ?? 0.25
        self.peakProminenceDB = try c.decodeIfPresent(Double.self, forKey: .peakProminenceDB) ?? 12.0
        self.cavityMultipathDB = try c.decodeIfPresent(Double.self, forKey: .cavityMultipathDB) ?? -3.0
        self.subBandShapeDB = try c.decodeIfPresent([Double].self, forKey: .subBandShapeDB) ?? [0, 0, 0, 0, 0, 0]
        let echoRel = try c.decodeIfPresent(Double.self, forKey: .echoReturnDB) ?? -14.0
        self.echoReturnDB = echoRel
        self.echoRMSDBFS = try c.decodeIfPresent(Double.self, forKey: .echoRMSDBFS) ?? (actRMS + echoRel)
        self.tailSNRDB = try c.decodeIfPresent(Double.self, forKey: .tailSNRDB) ?? 12.0
        self.alignmentOffsetSamples = try c.decodeIfPresent(Int.self, forKey: .alignmentOffsetSamples) ?? 0
        self.echoArrivalDelayMs = try c.decodeIfPresent(Double.self, forKey: .echoArrivalDelayMs) ?? 2.2
        self.intraScanPersistenceRatio = try c.decodeIfPresent(Double.self, forKey: .intraScanPersistenceRatio) ?? 0.85
        self.featureVectorChecksum = try c.decodeIfPresent(String.self, forKey: .featureVectorChecksum) ?? "00000000"
        self.opticalCenterBrightness = try c.decodeIfPresent(Double.self, forKey: .opticalCenterBrightness) ?? 0.50
        self.opticalInteriorContrast = try c.decodeIfPresent(Double.self, forKey: .opticalInteriorContrast) ?? 0.02
        self.opticalRimContrast = try c.decodeIfPresent(Double.self, forKey: .opticalRimContrast) ?? 0.04
        self.opticsLocked = try c.decodeIfPresent(Bool.self, forKey: .opticsLocked) ?? false
        self.latePreRollNoiseDBFS = try c.decodeIfPresent(Double.self, forKey: .latePreRollNoiseDBFS) ?? -82.0
        self.preRollExcessHFDB = try c.decodeIfPresent(Double.self, forKey: .preRollExcessHFDB) ?? 0.0
        self.modalVector = try c.decodeIfPresent(ModalVector4.self, forKey: .modalVector)
        self.visionFeatures = try c.decodeIfPresent(VisionFeatureVector.self, forKey: .visionFeatures)
        self.spectralEnvelopeDB = try c.decodeIfPresent([Double].self, forKey: .spectralEnvelopeDB)
        self.hasValidAcousticMeasurement = try c.decodeIfPresent(Bool.self, forKey: .hasValidAcousticMeasurement) ?? true
        self.invalidMeasurementReason = try c.decodeIfPresent(String.self, forKey: .invalidMeasurementReason)
    }
}

/// Explicit scientific role separating vessel/fixture controls from liquid references (`B1`).
public enum ReferenceClassRole: String, Codable, Equatable, CaseIterable, Sendable {
    case control = "CONTROL"
    case liquid = "LIQUID"
    case solidControl = "SOLID_CONTROL"
    case unresolved = "UNRESOLVED"
}

public enum CanonicalReferenceResolutionStatus: String, Codable, Equatable, Sendable {
    case resolvedCanonical = "RESOLVED_CANONICAL"
    case unresolvedMissingConcentration = "UNRESOLVED_MISSING_CONCENTRATION"
    case unresolvedAmbiguousFormulation = "UNRESOLVED_AMBIGUOUS_FORMULATION"
    case distinctFormulation = "DISTINCT_FORMULATION"
}

public struct CanonicalReferenceResolution: Equatable, Sendable {
    public let rawID: String
    public let canonicalID: String?
    public let role: ReferenceClassRole
    public let status: CanonicalReferenceResolutionStatus
    public let reason: String

    public init(
        rawID: String,
        canonicalID: String?,
        role: ReferenceClassRole,
        status: CanonicalReferenceResolutionStatus,
        reason: String
    ) {
        self.rawID = rawID
        self.canonicalID = canonicalID
        self.role = role
        self.status = status
        self.reason = reason
    }
}

public struct CanonicalBenchEntryDefinition: Equatable, Identifiable, Sendable {
    public let id: String
    public let displayName: String
    public let role: ReferenceClassRole
    public let isPrematureAdmissionBlocked: Bool

    public init(
        id: String,
        displayName: String,
        role: ReferenceClassRole,
        isPrematureAdmissionBlocked: Bool
    ) {
        self.id = id
        self.displayName = displayName
        self.role = role
        self.isPrematureAdmissionBlocked = isPrematureAdmissionBlocked
    }
}

/// Frozen `B1` canonical `1` Control + `4` Liquids registry with strict provenance-gated legacy alias safeguards.
public enum CanonicalReferenceRegistry {
    public static let emptyContainerID = "EMPTY_CONTAINER"
    public static let waterDistilledID = "H2O_DIST"
    public static let vegetableOilSoyID = "OIL_VEG_SOY"
    public static let hydrogenPeroxide3PctID = "H2O_H2O2_3PCT"
    public static let simpleSyrupID = "SUC_SIMPLE_SYRUP"

    public static let authorizedFiveClassEntries: [CanonicalBenchEntryDefinition] = [
        CanonicalBenchEntryDefinition(
            id: emptyContainerID,
            displayName: "Empty Cup (Control)",
            role: .control,
            isPrematureAdmissionBlocked: false
        ),
        CanonicalBenchEntryDefinition(
            id: waterDistilledID,
            displayName: "Water (Distilled)",
            role: .liquid,
            isPrematureAdmissionBlocked: false
        ),
        CanonicalBenchEntryDefinition(
            id: vegetableOilSoyID,
            displayName: "Vegetable Oil (Soybean)",
            role: .liquid,
            isPrematureAdmissionBlocked: true
        ),
        CanonicalBenchEntryDefinition(
            id: hydrogenPeroxide3PctID,
            displayName: "Hydrogen Peroxide (3%)",
            role: .liquid,
            isPrematureAdmissionBlocked: true
        ),
        CanonicalBenchEntryDefinition(
            id: simpleSyrupID,
            displayName: "Simple Syrup",
            role: .liquid,
            isPrematureAdmissionBlocked: true
        ),
    ]

    public static func role(for targetID: String) -> ReferenceClassRole {
        let key = targetID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if key.isEmpty {
            return .unresolved
        }
        if key == emptyContainerID
            || key == "EMPTY_VESSEL_CTRL"
            || key == "CAL_START_EMPTY_CONTAINER"
            || key == "CONTROL_A_EMPTY_CONTAINER" {
            return .control
        }
        if key == CalibratedAcousticPrototype.solidSurfaceTargetID {
            return .solidControl
        }
        return .liquid
    }

    /// Resolves canonical IDs while refusing to conflate distinct formulations or promote ambiguous legacy IDs
    /// (`H2O2_AQ` requires verified `3%` concentration; `OIL_VEG` requires verified soybean/vegetable formulation).
    public static func resolveCanonicalID(
        rawID: String,
        verifiedConcentrationNote: String? = nil,
        verifiedFormulationNote: String? = nil
    ) -> CanonicalReferenceResolution {
        let key = rawID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !key.isEmpty else {
            return CanonicalReferenceResolution(
                rawID: rawID,
                canonicalID: nil,
                role: .unresolved,
                status: .unresolvedAmbiguousFormulation,
                reason: "Empty reference identifier."
            )
        }

        // Exact frozen 5 canonical IDs
        switch key {
        case emptyContainerID, "EMPTY_VESSEL_CTRL", "CAL_START_EMPTY_CONTAINER", "CONTROL_A_EMPTY_CONTAINER":
            return CanonicalReferenceResolution(
                rawID: rawID,
                canonicalID: emptyContainerID,
                role: .control,
                status: .resolvedCanonical,
                reason: "Canonical empty vessel control."
            )
        case waterDistilledID, "WATER_DISTILLED":
            return CanonicalReferenceResolution(
                rawID: rawID,
                canonicalID: waterDistilledID,
                role: .liquid,
                status: .resolvedCanonical,
                reason: "Canonical distilled water liquid reference."
            )
        case vegetableOilSoyID, "OIL_SOY_GREAT_VALUE":
            return CanonicalReferenceResolution(
                rawID: rawID,
                canonicalID: vegetableOilSoyID,
                role: .liquid,
                status: .resolvedCanonical,
                reason: "Canonical soybean vegetable oil liquid reference."
            )
        case hydrogenPeroxide3PctID:
            return CanonicalReferenceResolution(
                rawID: rawID,
                canonicalID: hydrogenPeroxide3PctID,
                role: .liquid,
                status: .resolvedCanonical,
                reason: "Canonical 3% aqueous hydrogen peroxide liquid reference."
            )
        case simpleSyrupID:
            return CanonicalReferenceResolution(
                rawID: rawID,
                canonicalID: simpleSyrupID,
                role: .liquid,
                status: .resolvedCanonical,
                reason: "Canonical simple syrup liquid reference."
            )
        case "H2O2_AQ":
            let note = (verifiedConcentrationNote ?? "").lowercased()
            let hasThreePct = note.contains("3%") || note.contains("3.0%") || note.contains("3_pct") || note.contains("3 pct") || note.contains("h2o_h2o2_3pct")
            let hasOtherPct = note.contains("10%") || note.contains("12%") || note.contains("pure") || note.contains("100%") || note.contains("6%")
            if hasThreePct && !hasOtherPct {
                return CanonicalReferenceResolution(
                    rawID: rawID,
                    canonicalID: hydrogenPeroxide3PctID,
                    role: .liquid,
                    status: .resolvedCanonical,
                    reason: "Legacy H2O2_AQ resolved to H2O_H2O2_3PCT with verified 3% concentration provenance."
                )
            }
            return CanonicalReferenceResolution(
                rawID: rawID,
                canonicalID: nil,
                role: .liquid,
                status: .unresolvedMissingConcentration,
                reason: "Legacy H2O2_AQ lacks verified 3% concentration provenance; kept unresolved."
            )
        case "OIL_VEG":
            let form = (verifiedFormulationNote ?? "").lowercased()
            let isVerifiedSoy = form.contains("soy") || form.contains("oil_veg_soy") || form.contains("oil_soy_great_value")
            let hasDifferentOil = form.contains("olive") || form.contains("canola") || form.contains("corn") || form.contains("mineral") || form.contains("peanut")
            if isVerifiedSoy && !hasDifferentOil {
                return CanonicalReferenceResolution(
                    rawID: rawID,
                    canonicalID: vegetableOilSoyID,
                    role: .liquid,
                    status: .resolvedCanonical,
                    reason: "Legacy OIL_VEG resolved to OIL_VEG_SOY with verified soybean formulation provenance."
                )
            }
            return CanonicalReferenceResolution(
                rawID: rawID,
                canonicalID: nil,
                role: .liquid,
                status: .unresolvedAmbiguousFormulation,
                reason: "Legacy OIL_VEG lacks verified soybean formulation provenance; kept unresolved."
            )
        case "VIN_WHITE":
            return CanonicalReferenceResolution(
                rawID: rawID,
                canonicalID: "VIN_WHITE_5PCT",
                role: .liquid,
                status: .resolvedCanonical,
                reason: "Legacy white vinegar key."
            )
        case "NACL_AQ":
            return CanonicalReferenceResolution(
                rawID: rawID,
                canonicalID: "NACL_AQ_BRINE_MED",
                role: .liquid,
                status: .resolvedCanonical,
                reason: "Legacy medium NaCl brine key."
            )
        case "MILK_DAIRY":
            return CanonicalReferenceResolution(
                rawID: rawID,
                canonicalID: "MILK_WHOLE",
                role: .liquid,
                status: .resolvedCanonical,
                reason: "Legacy whole milk key (held out under B5)."
            )
        default:
            // Preserve tap water, corn/maple syrup, sucrose drink, 10% peroxide, etc. as distinct non-conflated formulations
            return CanonicalReferenceResolution(
                rawID: rawID,
                canonicalID: key,
                role: role(for: key),
                status: .distinctFormulation,
                reason: "Preserved as distinct formulation without cross-formulation aliasing."
            )
        }
    }

    // MARK: - Scoped B5: Frozen Milk Holdout Exclusion Policy (`LA_B5_MILK_HOLDOUT_V1`)

    public static let milkHoldoutExclusionSetID = "LA_B5_MILK_HOLDOUT_V1"
    public static let milkHoldoutPolicyVersion = "1.0.0"
    public static let milkHoldoutRejectionCode = "HOLDOUT_MILK_EXCLUDED_FROM_TRAINING"
    public static let expectedMilkHoldoutPolicySHA256 =
        "09b585c066f689cb2dbfd2d1b26d0a7a79a410a6b2cc42c59bfddb725d7a3261"

    /// Authoritative sorted v1.0.0 Milk/Dairy catalog IDs and legacy aliases held out from training/admission.
    /// Never modified dynamically by secondary prefix or family guards.
    public static let frozenMilkHoldoutIDsV1: [String] = [
        "BUTTERMILK_KEFIR",
        "CREAM_HALF_HALF",
        "CREAM_HEAVY",
        "MILK",
        "MILK_2PCT",
        "MILK_ALMOND",
        "MILK_COCONUT",
        "MILK_DAIRY",
        "MILK_OAT",
        "MILK_SKIM",
        "MILK_SOY",
        "MILK_WHOLE",
        "WHOLE_MILK"
    ]

    public static func milkHoldoutCanonicalJSONPayload() -> String {
        let encodedIDs = frozenMilkHoldoutIDsV1
            .map { "\"\($0)\"" }
            .joined(separator: ",")
        return "{\"exact_excluded_ids_and_aliases\":[\(encodedIDs)],\"exclusion_set_id\":\"\(milkHoldoutExclusionSetID)\",\"version\":\"\(milkHoldoutPolicyVersion)\"}"
    }

    public static func computeMilkHoldoutPolicySHA256() -> String {
        let digest = SHA256.hash(data: Data(milkHoldoutCanonicalJSONPayload().utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public struct MilkHoldoutCheckResult: Equatable, Sendable {
        public let isExcluded: Bool
        public let isInFrozenV1List: Bool
        public let triggeredSecondaryGuard: Bool
        public let reasonCode: String?
        public let detail: String?
    }

    /// Evaluates whether `rawID` (and optional `familyID`) is held out from training, enrollment, compilation,
    /// and Store B / active Library admission under `LA_B5_MILK_HOLDOUT_V1`.
    public static func checkMilkHoldout(rawID: String, familyID: String? = nil) -> MilkHoldoutCheckResult {
        let normalized = rawID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let canonical = resolveCanonicalID(rawID: rawID).canonicalID?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let exactSet = Set(frozenMilkHoldoutIDsV1)

        if exactSet.contains(normalized) || (canonical.map { exactSet.contains($0) } ?? false) {
            return MilkHoldoutCheckResult(
                isExcluded: true,
                isInFrozenV1List: true,
                triggeredSecondaryGuard: false,
                reasonCode: milkHoldoutRejectionCode,
                detail: "\(milkHoldoutRejectionCode): '\(rawID)' is held out under frozen policy \(milkHoldoutExclusionSetID) v\(milkHoldoutPolicyVersion) for unseen unknown testing."
            )
        }

        let normFamily = familyID?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        if normalized.hasPrefix("MILK_") || (canonical?.hasPrefix("MILK_") ?? false) || normFamily == "DAIRY_AND_EMULSIONS" {
            return MilkHoldoutCheckResult(
                isExcluded: true,
                isInFrozenV1List: false,
                triggeredSecondaryGuard: true,
                reasonCode: milkHoldoutRejectionCode,
                detail: "\(milkHoldoutRejectionCode): secondary dairy/prefix guard blocked uncatalogued target '\(rawID)' without altering frozen \(milkHoldoutExclusionSetID) v\(milkHoldoutPolicyVersion)."
            )
        }

        return MilkHoldoutCheckResult(
            isExcluded: false,
            isInFrozenV1List: false,
            triggeredSecondaryGuard: false,
            reasonCode: nil,
            detail: nil
        )
    }

    public static func isMilkHoldoutExcluded(rawID: String, familyID: String? = nil) -> Bool {
        checkMilkHoldout(rawID: rawID, familyID: familyID).isExcluded
    }
}

// MARK: - Scoped B2: Provenance, Multimodal Separation & Held-Out Validation Models

public enum B2EvidenceFailureCategory: String, Codable, Equatable, CaseIterable, Sendable {
    case missing = "MISSING"
    case contradictory = "CONTRADICTORY"
    case invalid = "INVALID"
}

public struct B2DiagnosticFinding: Codable, Equatable, Sendable {
    public let category: B2EvidenceFailureCategory
    public let code: String
    public let detail: String

    public init(category: B2EvidenceFailureCategory, code: String, detail: String) {
        self.category = category
        self.code = code
        self.detail = detail
    }
}

public struct B2OpticalSensorProvenance: Codable, Equatable, Sendable {
    public let opticalCenterBrightness: Double?
    public let opticalInteriorContrast: Double?
    public let opticalRimContrast: Double?
    public let opticsLocked: Bool
    public let opticalModalityNote: String

    public init(
        opticalCenterBrightness: Double? = nil,
        opticalInteriorContrast: Double? = nil,
        opticalRimContrast: Double? = nil,
        opticsLocked: Bool = false,
        opticalModalityNote: String = "Physical optical light-interaction observation only (distinct from barcode/label provenance)."
    ) {
        self.opticalCenterBrightness = opticalCenterBrightness
        self.opticalInteriorContrast = opticalInteriorContrast
        self.opticalRimContrast = opticalRimContrast
        self.opticsLocked = opticsLocked
        self.opticalModalityNote = opticalModalityNote
    }

    public var hasFiniteOpticalMeasurement: Bool {
        [opticalCenterBrightness, opticalInteriorContrast, opticalRimContrast]
            .compactMap { $0 }
            .contains { $0.isFinite }
    }
}

public struct B2ThermalProvenance: Codable, Equatable, Sendable {
    public let measuredLiquidTempC: Double?
    public let measuredAmbientTempC: Double?
    public let temperatureState: TemperatureInsigniaState?
    public let thermalEvidenceConflicting: Bool
    public let temperatureAnchorStable: Bool

    public init(
        measuredLiquidTempC: Double? = nil,
        measuredAmbientTempC: Double? = nil,
        temperatureState: TemperatureInsigniaState? = nil,
        thermalEvidenceConflicting: Bool = false,
        temperatureAnchorStable: Bool = true
    ) {
        self.measuredLiquidTempC = measuredLiquidTempC
        self.measuredAmbientTempC = measuredAmbientTempC
        self.temperatureState = temperatureState
        self.thermalEvidenceConflicting = thermalEvidenceConflicting
        self.temperatureAnchorStable = temperatureAnchorStable
    }
}

public struct B2AcousticValidationEvidence: Codable, Equatable, Sendable {
    public let isIndependentlyValidated: Bool
    public let trainingCaptureIDs: [UUID]
    public let trainingRawWavSHA256s: [String]
    public let trainingSessionIDs: [String]
    public let trainingPhysicalSampleIDs: [String]
    public let heldOutValidationCaptureIDs: [UUID]
    public let heldOutValidationRawWavSHA256s: [String]
    public let heldOutValidationSessionIDs: [String]
    public let heldOutValidationPhysicalSampleIDs: [String]
    public let negativeControlPassed: Bool
    public let validatedAt: Date?

    public init(
        isIndependentlyValidated: Bool,
        trainingCaptureIDs: [UUID],
        trainingRawWavSHA256s: [String],
        trainingSessionIDs: [String],
        trainingPhysicalSampleIDs: [String],
        heldOutValidationCaptureIDs: [UUID],
        heldOutValidationRawWavSHA256s: [String],
        heldOutValidationSessionIDs: [String],
        heldOutValidationPhysicalSampleIDs: [String],
        negativeControlPassed: Bool,
        validatedAt: Date? = nil
    ) {
        self.isIndependentlyValidated = isIndependentlyValidated
        self.trainingCaptureIDs = trainingCaptureIDs
        self.trainingRawWavSHA256s = trainingRawWavSHA256s
        self.trainingSessionIDs = trainingSessionIDs
        self.trainingPhysicalSampleIDs = trainingPhysicalSampleIDs
        self.heldOutValidationCaptureIDs = heldOutValidationCaptureIDs
        self.heldOutValidationRawWavSHA256s = heldOutValidationRawWavSHA256s
        self.heldOutValidationSessionIDs = heldOutValidationSessionIDs
        self.heldOutValidationPhysicalSampleIDs = heldOutValidationPhysicalSampleIDs
        self.negativeControlPassed = negativeControlPassed
        self.validatedAt = validatedAt
    }

    public static func isValidSHA256Hex(_ digest: String?) -> Bool {
        guard let raw = digest?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              raw.count == 64 else {
            return false
        }
        return raw.unicodeScalars.allSatisfy {
            ($0.value >= 48 && $0.value <= 57) || ($0.value >= 97 && $0.value <= 102)
        }
    }

    public var hasDataLeakage: Bool {
        let trainCaps = Set(trainingCaptureIDs)
        if !trainCaps.isDisjoint(with: Set(heldOutValidationCaptureIDs)) {
            return true
        }
        let trainSHAs = Set(trainingRawWavSHA256s.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
        let valSHAs = Set(heldOutValidationRawWavSHA256s.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
        if !trainSHAs.isDisjoint(with: valSHAs) {
            return true
        }
        let trainSessions = Set(trainingSessionIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
        let valSessions = Set(heldOutValidationSessionIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
        if !trainSessions.isDisjoint(with: valSessions) {
            return true
        }
        let trainSamples = Set(trainingPhysicalSampleIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
        let valSamples = Set(heldOutValidationPhysicalSampleIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
        return !trainSamples.isDisjoint(with: valSamples)
    }

    public var hasValidRawWavSHA256s: Bool {
        !trainingRawWavSHA256s.isEmpty
            && !heldOutValidationRawWavSHA256s.isEmpty
            && trainingRawWavSHA256s.allSatisfy { Self.isValidSHA256Hex($0) }
            && heldOutValidationRawWavSHA256s.allSatisfy { Self.isValidSHA256Hex($0) }
    }

    public var hasNonEmptySessionIDs: Bool {
        !trainingSessionIDs.isEmpty
            && !heldOutValidationSessionIDs.isEmpty
            && trainingSessionIDs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            && heldOutValidationSessionIDs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public var isQualifiedAndLeakageFree: Bool {
        isIndependentlyValidated
            && !trainingCaptureIDs.isEmpty
            && !heldOutValidationCaptureIDs.isEmpty
            && hasNonEmptySessionIDs
            && negativeControlPassed
            && !hasDataLeakage
            && hasValidRawWavSHA256s
    }

    public func validationFindings() -> [B2DiagnosticFinding] {
        var findings: [B2DiagnosticFinding] = []
        if !hasValidRawWavSHA256s {
            findings.append(B2DiagnosticFinding(
                category: .missing,
                code: "EVIDENCE_MISSING_RAW_WAV_SHA256",
                detail: "Requires valid 64-hex raw WAV SHA-256 digests on both training and held-out sets."
            ))
        }
        if heldOutValidationCaptureIDs.isEmpty || !hasNonEmptySessionIDs {
            findings.append(B2DiagnosticFinding(
                category: .missing,
                code: "EVIDENCE_MISSING_INDEPENDENT_VALIDATION",
                detail: "Independent held-out validation session and capture IDs are required."
            ))
        }
        if hasDataLeakage {
            findings.append(B2DiagnosticFinding(
                category: .invalid,
                code: "EVIDENCE_INVALID_VALIDATION_LEAKAGE",
                detail: "Training and held-out validation share a captureID, rawWavSHA256, sessionID, or physicalSampleID."
            ))
        }
        if !isIndependentlyValidated || !negativeControlPassed {
            findings.append(B2DiagnosticFinding(
                category: .invalid,
                code: "EVIDENCE_INVALID_UNVALIDATED_REFERENCE",
                detail: "Reference failed or has not completed independent positive/negative control validation."
            ))
        }
        return findings
    }
}

public struct B2MultimodalEvidenceEnvelope: Codable, Equatable, Sendable {
    public let captureID: UUID?
    public let rawWavSHA256: String?
    public let measurementSessionID: String?
    public let physicalSampleID: String?
    public let containerID: String?
    public let recordingConditions: String?
    public let opticalProvenance: B2OpticalSensorProvenance?
    public let barcodeProvenance: ScannerProvenanceMetadata?
    public let thermalProvenance: B2ThermalProvenance?

    public init(
        captureID: UUID? = nil,
        rawWavSHA256: String? = nil,
        measurementSessionID: String? = nil,
        physicalSampleID: String? = nil,
        containerID: String? = nil,
        recordingConditions: String? = nil,
        opticalProvenance: B2OpticalSensorProvenance? = nil,
        barcodeProvenance: ScannerProvenanceMetadata? = nil,
        thermalProvenance: B2ThermalProvenance? = nil
    ) {
        self.captureID = captureID
        self.rawWavSHA256 = rawWavSHA256
        self.measurementSessionID = measurementSessionID
        self.physicalSampleID = physicalSampleID
        self.containerID = containerID
        self.recordingConditions = recordingConditions
        self.opticalProvenance = opticalProvenance
        self.barcodeProvenance = barcodeProvenance
        self.thermalProvenance = thermalProvenance
    }
}

/// Empirical known-standard prototype saved on-device for calibrated indirect acoustic/optical inference.
public struct CalibratedAcousticPrototype: Codable, Equatable, Identifiable, Sendable {
    public static let solidSurfaceTargetID = "SOLID_SURFACE"
    public static let emptyContainerTargetID = CanonicalReferenceRegistry.emptyContainerID
    public static let waterReferenceTargetID = CanonicalReferenceRegistry.waterDistilledID

    public let id: UUID
    public let createdAt: Date
    public let targetID: String
    public let referenceRole: ReferenceClassRole
    public let features: ExtractedConsumerFeatures
    public let geometryCondition: String?
    public let sourceBatchRunID: String?
    public let steadyStateSweepCount: Int?
    public let featureStdDevs: [String: Double]?
    public let placementTrainingReport: LSLPlacementPairReport?
    public let rawWavSHA256: String?
    public let captureID: UUID?
    public let measurementSessionID: String?
    public let physicalSampleID: String?
    public let containerID: String?
    public let recordingConditions: String?
    public let acousticValidationReport: B2AcousticValidationEvidence?
    public let opticalProvenance: B2OpticalSensorProvenance?
    public let barcodeProvenance: ScannerProvenanceMetadata?
    public let thermalProvenance: B2ThermalProvenance?
    public let admissionAuthorityID: String?
    public let decisionAuthority: DecisionReferenceAuthority?

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        targetID: String,
        referenceRole: ReferenceClassRole? = nil,
        features: ExtractedConsumerFeatures,
        geometryCondition: String? = nil,
        sourceBatchRunID: String? = nil,
        steadyStateSweepCount: Int? = nil,
        featureStdDevs: [String: Double]? = nil,
        placementTrainingReport: LSLPlacementPairReport? = nil,
        rawWavSHA256: String? = nil,
        captureID: UUID? = nil,
        measurementSessionID: String? = nil,
        physicalSampleID: String? = nil,
        containerID: String? = nil,
        recordingConditions: String? = nil,
        acousticValidationReport: B2AcousticValidationEvidence? = nil,
        opticalProvenance: B2OpticalSensorProvenance? = nil,
        barcodeProvenance: ScannerProvenanceMetadata? = nil,
        thermalProvenance: B2ThermalProvenance? = nil,
        admissionAuthorityID: String? = nil,
        decisionAuthority: DecisionReferenceAuthority? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.targetID = targetID
        self.referenceRole = referenceRole ?? CanonicalReferenceRegistry.role(for: targetID)
        self.features = features
        self.geometryCondition = geometryCondition
        self.sourceBatchRunID = sourceBatchRunID
        self.steadyStateSweepCount = steadyStateSweepCount
        self.featureStdDevs = featureStdDevs
        self.placementTrainingReport = placementTrainingReport
        self.rawWavSHA256 = rawWavSHA256
        self.captureID = captureID
        self.measurementSessionID = measurementSessionID
        self.physicalSampleID = physicalSampleID
        self.containerID = containerID
        self.recordingConditions = recordingConditions
        self.acousticValidationReport = acousticValidationReport
        self.opticalProvenance = opticalProvenance
        self.barcodeProvenance = barcodeProvenance
        self.thermalProvenance = thermalProvenance
        self.admissionAuthorityID = admissionAuthorityID
        self.decisionAuthority = decisionAuthority
    }

    private enum CodingKeys: String, CodingKey {
        case id, createdAt, targetID, referenceRole, features, geometryCondition, sourceBatchRunID, steadyStateSweepCount, featureStdDevs, placementTrainingReport
        case rawWavSHA256, captureID, measurementSessionID, physicalSampleID, containerID, recordingConditions
        case acousticValidationReport, opticalProvenance, barcodeProvenance, thermalProvenance, admissionAuthorityID, decisionAuthority
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.createdAt = try c.decode(Date.self, forKey: .createdAt)
        let decodedTargetID = try c.decode(String.self, forKey: .targetID)
        self.targetID = decodedTargetID
        self.referenceRole = try c.decodeIfPresent(ReferenceClassRole.self, forKey: .referenceRole)
            ?? CanonicalReferenceRegistry.role(for: decodedTargetID)
        self.features = try c.decode(ExtractedConsumerFeatures.self, forKey: .features)
        self.geometryCondition = try c.decodeIfPresent(String.self, forKey: .geometryCondition)
        self.sourceBatchRunID = try c.decodeIfPresent(String.self, forKey: .sourceBatchRunID)
        self.steadyStateSweepCount = try c.decodeIfPresent(Int.self, forKey: .steadyStateSweepCount)
        self.featureStdDevs = try c.decodeIfPresent([String: Double].self, forKey: .featureStdDevs)
        self.placementTrainingReport = try c.decodeIfPresent(LSLPlacementPairReport.self, forKey: .placementTrainingReport)
        self.rawWavSHA256 = try c.decodeIfPresent(String.self, forKey: .rawWavSHA256)
        self.captureID = try c.decodeIfPresent(UUID.self, forKey: .captureID)
        self.measurementSessionID = try c.decodeIfPresent(String.self, forKey: .measurementSessionID)
        self.physicalSampleID = try c.decodeIfPresent(String.self, forKey: .physicalSampleID)
        self.containerID = try c.decodeIfPresent(String.self, forKey: .containerID)
        self.recordingConditions = try c.decodeIfPresent(String.self, forKey: .recordingConditions)
        self.acousticValidationReport = try c.decodeIfPresent(B2AcousticValidationEvidence.self, forKey: .acousticValidationReport)
        self.opticalProvenance = try c.decodeIfPresent(B2OpticalSensorProvenance.self, forKey: .opticalProvenance)
        self.barcodeProvenance = try c.decodeIfPresent(ScannerProvenanceMetadata.self, forKey: .barcodeProvenance)
        self.thermalProvenance = try c.decodeIfPresent(B2ThermalProvenance.self, forKey: .thermalProvenance)
        self.admissionAuthorityID = try c.decodeIfPresent(String.self, forKey: .admissionAuthorityID)
        self.decisionAuthority = try c.decodeIfPresent(DecisionReferenceAuthority.self, forKey: .decisionAuthority)
    }
}

/// Typed calibration failure surfaced to the UI whenever baseline aggregation or persistence fails,
/// preventing ghost Step 1 (Empty Cup) or Step 2 (Water Blank) calibration saves.
public enum CalibrationError: LocalizedError, Equatable, Sendable {
    case baselineCaptureFailed(targetID: String, reason: String)
    case persistenceFailed(targetID: String, underlyingDescription: String)

    public var errorDescription: String? {
        switch self {
        case .baselineCaptureFailed(let targetID, let reason):
            let label = Self.displayLabel(for: targetID)
            return "\(label) calibration failed: \(reason) Hold steady in a quiet spot and re-scan."
        case .persistenceFailed(let targetID, let underlyingDescription):
            let label = Self.displayLabel(for: targetID)
            return "Could not save \(label) baseline to storage (\(underlyingDescription)). Please try again."
        }
    }

    private static func displayLabel(for targetID: String) -> String {
        if targetID == CalibratedAcousticPrototype.emptyContainerTargetID { return "Empty Cup" }
        if targetID == CalibratedAcousticPrototype.waterReferenceTargetID { return "Water Blank" }
        if targetID == CalibratedAcousticPrototype.solidSurfaceTargetID { return "Solid Surface" }
        return ReferenceLiquidProfile.fusionLibrary.first(where: { $0.id == targetID })?.displayName ?? targetID
    }
}

/// Thread-safe persistent store for user-calibrated known liquid & solid-surface acoustic standards.
public final class CalibratedPrototypeStore: @unchecked Sendable {
    public let fileURL: URL
    private let lock = NSLock()

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = docs
                .appendingPathComponent("LiquidAnalyzerSessions", isDirectory: true)
                .appendingPathComponent("calibrated_prototypes.json")
        }
    }

    public func loadAll() -> [CalibratedAcousticPrototype] {
        lock.lock()
        defer { lock.unlock() }
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([CalibratedAcousticPrototype].self, from: data)) ?? []
    }

    public func append(_ prototype: CalibratedAcousticPrototype) {
        var current = loadAll()
        current.insert(prototype, at: 0)
        if current.count > 120 {
            current = Array(current.prefix(120))
        }
        saveAll(current)
    }

    /// Replaces any prior baseline sharing the same `(targetID, geometryCondition)` with the newly calibrated steady-state baseline.
    public func upsertBaseline(_ prototype: CalibratedAcousticPrototype) {
        try? upsertBaselineVerified(prototype)
    }

    /// Replaces any prior baseline sharing `(targetID, geometryCondition)`, writes atomically to disk,
    /// and verifies the persisted record reloads cleanly (throws `CalibrationError.persistenceFailed` on failure).
    /// Blocks any frozen B5 Milk holdout target before touching persistent Store B state.
    public func upsertBaselineVerified(_ prototype: CalibratedAcousticPrototype) throws {
        let holdoutCheck = CanonicalReferenceRegistry.checkMilkHoldout(rawID: prototype.targetID)
        if holdoutCheck.isExcluded {
            throw CalibrationError.baselineCaptureFailed(
                targetID: prototype.targetID,
                reason: holdoutCheck.detail ?? CanonicalReferenceRegistry.milkHoldoutRejectionCode
            )
        }
        var current = loadAll()
        current.removeAll { existing in
            existing.targetID == prototype.targetID &&
                (existing.geometryCondition ?? "") == (prototype.geometryCondition ?? "")
        }
        current.insert(prototype, at: 0)
        if current.count > 120 {
            current = Array(current.prefix(120))
        }
        do {
            try saveAllVerified(current)
        } catch {
            throw CalibrationError.persistenceFailed(
                targetID: prototype.targetID,
                underlyingDescription: error.localizedDescription
            )
        }
        let reloaded = loadAll()
        guard reloaded.contains(where: { $0.id == prototype.id }) else {
            throw CalibrationError.persistenceFailed(
                targetID: prototype.targetID,
                underlyingDescription: "Persisted baseline verification readback failed"
            )
        }
    }

    /// Removes stored baselines matching `(targetID, geometryCondition)` (e.g., invalidating a stale Water Blank
    /// whenever a new Empty Cup baseline is locked for that geometry).
    public func removeBaselines(targetID: String, geometryCondition: String?) {
        var current = loadAll()
        let before = current.count
        current.removeAll { existing in
            existing.targetID == targetID &&
                (existing.geometryCondition ?? "") == (geometryCondition ?? "")
        }
        if current.count != before {
            saveAll(current)
        }
    }

    public func remove(id: UUID) {
        var current = loadAll()
        let before = current.count
        current.removeAll { $0.id == id }
        if current.count != before {
            saveAll(current)
        }
    }

    public func clearAll() {
        saveAll([])
    }

    public func saveAllVerified(_ items: [CalibratedAcousticPrototype]) throws {
        lock.lock()
        defer { lock.unlock() }
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(items)
        try data.write(to: fileURL, options: .atomic)
    }

    public func saveAll(_ items: [CalibratedAcousticPrototype]) {
        try? saveAllVerified(items)
    }
}

/// Constituent item displayed in the separated Composition panel.
/// Never claims unvalidated purity percentages during experimental operation.
public struct ReferenceConstituent: Codable, Equatable, Identifiable, Sendable {
    public var id: String { "\(symbol)-\(name)" }
    public let symbol: String
    public let name: String
    public let roleDescription: String

    public init(symbol: String, name: String, roleDescription: String) {
        self.symbol = symbol
        self.name = name
        self.roleDescription = roleDescription
    }
}

/// Musical pitch & harmonic mapping specification for a reference profile.
public struct ChemicalTuneProfile: Codable, Equatable, Sendable {
    public let formulaDisplay: String
    public let subtitle: String
    public let mappingSummary: String
    public let baseFrequenciesHz: [Double]
    public let shimmerMultiplier: Double
    public let warmthDecayPerSec: Double

    public init(
        formulaDisplay: String,
        subtitle: String = "Chemical Tune",
        mappingSummary: String,
        baseFrequenciesHz: [Double],
        shimmerMultiplier: Double = 1.0,
        warmthDecayPerSec: Double = 1.6
    ) {
        self.formulaDisplay = formulaDisplay
        self.subtitle = subtitle
        self.mappingSummary = mappingSummary
        self.baseFrequenciesHz = baseFrequenciesHz
        self.shimmerMultiplier = shimmerMultiplier
        self.warmthDecayPerSec = warmthDecayPerSec
    }
}

/// Experimental reference profile in the on-device reference library.
public struct ReferenceLiquidProfile: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let displayName: String
    public let formulaDisplay: String
    public let categorySummary: String
    public let constituents: [ReferenceConstituent]
    public let expectedCentroidHz: Double
    public let expectedPeakHz: Double
    public let expectedMidToHighDB: Double
    public let expectedDecayDBPerSec: Double
    public let expectedHighScatterDB: Double
    public let typicalPHRange: String
    public let typicalCompositionBreakdown: [String]
    public let physicalReferenceNote: String
    public let tuneProfile: ChemicalTuneProfile

    public init(
        id: String,
        displayName: String,
        formulaDisplay: String,
        categorySummary: String,
        constituents: [ReferenceConstituent],
        expectedCentroidHz: Double,
        expectedPeakHz: Double,
        expectedMidToHighDB: Double,
        expectedDecayDBPerSec: Double,
        expectedHighScatterDB: Double = -8.0,
        typicalPHRange: String? = nil,
        typicalCompositionBreakdown: [String]? = nil,
        physicalReferenceNote: String? = nil,
        tuneProfile: ChemicalTuneProfile
    ) {
        self.id = id
        self.displayName = displayName
        self.formulaDisplay = formulaDisplay
        self.categorySummary = categorySummary
        self.constituents = constituents
        self.expectedCentroidHz = expectedCentroidHz
        self.expectedPeakHz = expectedPeakHz
        self.expectedMidToHighDB = expectedMidToHighDB
        self.expectedDecayDBPerSec = expectedDecayDBPerSec
        self.expectedHighScatterDB = expectedHighScatterDB
        self.typicalPHRange = typicalPHRange ?? Self.typicalPHRange(forProfileID: id)
        self.typicalCompositionBreakdown = typicalCompositionBreakdown ?? Self.typicalCompositionBreakdown(forProfileID: id)
        self.physicalReferenceNote = physicalReferenceNote ?? Self.physicalReferenceNote(forProfileID: id)
        self.tuneProfile = tuneProfile
    }

    public static let provisionalLibrary: [ReferenceLiquidProfile] = [
        ReferenceLiquidProfile(
            id: "H2O_DIST",
            displayName: "Water",
            formulaDisplay: "H₂O",
            categorySummary: "Aqueous Reference Profile",
            constituents: [
                ReferenceConstituent(
                    symbol: "H₂O",
                    name: "Water",
                    roleDescription: "Primary aqueous reference constituent"
                )
            ],
            expectedCentroidHz: 2_560.0,
            expectedPeakHz: 2_220.0,
            expectedMidToHighDB: 3.8,
            expectedDecayDBPerSec: 76.0,
            expectedHighScatterDB: -8.8,
            tuneProfile: ChemicalTuneProfile(
                formulaDisplay: "H₂O",
                mappingSummary: "Mapped musical representation of hydrogen-oxygen reference intervals and measured resonance.",
                baseFrequenciesHz: [392.00, 493.88, 587.33, 783.99, 880.00], // G4, B4, D5, G5, A5
                shimmerMultiplier: 1.06,
                warmthDecayPerSec: 1.45
            )
        ),
        ReferenceLiquidProfile(
            id: "NACL_AQ",
            displayName: "Salt / Saline Water",
            formulaDisplay: "H₂O + NaCl",
            categorySummary: "Aqueous Electrolyte Reference",
            constituents: [
                ReferenceConstituent(
                    symbol: "H₂O",
                    name: "Water",
                    roleDescription: "Aqueous solvent reference"
                ),
                ReferenceConstituent(
                    symbol: "NaCl",
                    name: "Sodium Chloride",
                    roleDescription: "Dissolved salt / electrolyte constituent"
                )
            ],
            expectedCentroidHz: 3_320.0,
            expectedPeakHz: 2_780.0,
            expectedMidToHighDB: 1.8,
            expectedDecayDBPerSec: 64.0,
            expectedHighScatterDB: -9.5,
            tuneProfile: ChemicalTuneProfile(
                formulaDisplay: "H₂O + NaCl",
                mappingSummary: "Mapped musical representation combining water harmonics with bright high-Q ionic fifth and ninth intervals.",
                baseFrequenciesHz: [392.00, 587.33, 659.25, 739.99, 987.77], // G4, D5, E5, F#5, B5
                shimmerMultiplier: 1.24,
                warmthDecayPerSec: 1.55
            )
        ),
        ReferenceLiquidProfile(
            id: "H2O2_AQ",
            displayName: "Hydrogen Peroxide Solution",
            formulaDisplay: "H₂O + H₂O₂",
            categorySummary: "Dilute Peroxide / Micro-Bubble Aqueous Reference",
            constituents: [
                ReferenceConstituent(
                    symbol: "H₂O",
                    name: "Water",
                    roleDescription: "Primary aqueous stabilizer phase"
                ),
                ReferenceConstituent(
                    symbol: "H₂O₂",
                    name: "Hydrogen Peroxide",
                    roleDescription: "Reactive oxygen & micro-bubble constituent"
                )
            ],
            expectedCentroidHz: 3_760.0,
            expectedPeakHz: 2_480.0,
            expectedMidToHighDB: 1.2,
            expectedDecayDBPerSec: 78.0,
            expectedHighScatterDB: -2.8,
            tuneProfile: ChemicalTuneProfile(
                formulaDisplay: "H₂O + H₂O₂",
                mappingSummary: "Mapped musical representation pairing aqueous fundamentals with sparkling high-register oxygen-bond overtones.",
                baseFrequenciesHz: [329.63, 493.88, 659.25, 830.61, 987.77], // E4, B4, E5, G#5, B5
                shimmerMultiplier: 1.30,
                warmthDecayPerSec: 1.68
            )
        ),
        ReferenceLiquidProfile(
            id: "VIN_WHITE",
            displayName: "Vinegar",
            formulaDisplay: "H₂O + CH₃COOH",
            categorySummary: "Dilute Organic Acid Reference",
            constituents: [
                ReferenceConstituent(
                    symbol: "H₂O",
                    name: "Water",
                    roleDescription: "Primary aqueous base"
                ),
                ReferenceConstituent(
                    symbol: "CH₃COOH",
                    name: "Acetic Acid",
                    roleDescription: "Dilute organic acid constituent"
                )
            ],
            expectedCentroidHz: 2_880.0,
            expectedPeakHz: 2_520.0,
            expectedMidToHighDB: 2.1,
            expectedDecayDBPerSec: 92.0,
            expectedHighScatterDB: -6.2,
            tuneProfile: ChemicalTuneProfile(
                formulaDisplay: "H₂O + CH₃COOH",
                mappingSummary: "Mapped musical representation blending carbon-oxygen intervals with crisp upper harmonics.",
                baseFrequenciesHz: [293.66, 440.00, 554.37, 659.25, 880.00], // D4, A4, C#5, E5, A5
                shimmerMultiplier: 1.15,
                warmthDecayPerSec: 1.70
            )
        ),
        ReferenceLiquidProfile(
            id: "SUC_AQ",
            displayName: "Sweetened Beverage",
            formulaDisplay: "H₂O + C₁₂H₂₂O₁₁",
            categorySummary: "Aqueous Carbohydrate Reference",
            constituents: [
                ReferenceConstituent(
                    symbol: "H₂O",
                    name: "Water",
                    roleDescription: "Aqueous solvent reference"
                ),
                ReferenceConstituent(
                    symbol: "C₁₂H₂₂O₁₁",
                    name: "Dissolved Sugars",
                    roleDescription: "Carbohydrate solute reference constituent"
                )
            ],
            expectedCentroidHz: 2_020.0,
            expectedPeakHz: 1_740.0,
            expectedMidToHighDB: 6.6,
            expectedDecayDBPerSec: 116.0,
            expectedHighScatterDB: -10.5,
            tuneProfile: ChemicalTuneProfile(
                formulaDisplay: "H₂O + C₁₂H₂₂O₁₁",
                mappingSummary: "Mapped musical representation pairing carbon bass intervals with warm damped water harmonics.",
                baseFrequenciesHz: [261.63, 392.00, 493.88, 587.33, 659.25], // C4, G4, B4, D5, E5
                shimmerMultiplier: 0.90,
                warmthDecayPerSec: 1.95
            )
        ),
        ReferenceLiquidProfile(
            id: "MILK_DAIRY",
            displayName: "Milk",
            formulaDisplay: "H₂O + Lactose · Lipids",
            categorySummary: "Aqueous Colloidal Emulsion Reference",
            constituents: [
                ReferenceConstituent(
                    symbol: "H₂O",
                    name: "Water",
                    roleDescription: "Primary aqueous phase"
                ),
                ReferenceConstituent(
                    symbol: "C₁₂H₂₂O₁₁",
                    name: "Lactose & Milk Solids",
                    roleDescription: "Dissolved carbohydrate & protein phase"
                ),
                ReferenceConstituent(
                    symbol: "Lipids",
                    name: "Emulsified Milk Fat",
                    roleDescription: "Dispersed colloidal lipid droplets"
                )
            ],
            expectedCentroidHz: 2_240.0,
            expectedPeakHz: 1_940.0,
            expectedMidToHighDB: 4.9,
            expectedDecayDBPerSec: 112.0,
            expectedHighScatterDB: -9.8,
            tuneProfile: ChemicalTuneProfile(
                formulaDisplay: "H₂O + Lactose",
                mappingSummary: "Mapped musical representation using soft, warm F-major ninth intervals reflecting colloidal damping.",
                baseFrequenciesHz: [349.23, 440.00, 523.25, 659.25, 783.99], // F4, A4, C5, E5, G5
                shimmerMultiplier: 0.86,
                warmthDecayPerSec: 2.05
            )
        ),
        ReferenceLiquidProfile(
            id: "COFFEE_DARK",
            displayName: "Coffee / Dark Beverage",
            formulaDisplay: "H₂O + C₈H₁₀N₄O₂",
            categorySummary: "Brewed Aqueous Solute Reference",
            constituents: [
                ReferenceConstituent(
                    symbol: "H₂O",
                    name: "Water",
                    roleDescription: "Primary brewed solvent"
                ),
                ReferenceConstituent(
                    symbol: "C₈H₁₀N₄O₂",
                    name: "Caffeine & Roasted Solutes",
                    roleDescription: "Dissolved aromatic & alkaloid compounds"
                )
            ],
            expectedCentroidHz: 2_680.0,
            expectedPeakHz: 2_340.0,
            expectedMidToHighDB: 3.0,
            expectedDecayDBPerSec: 90.0,
            expectedHighScatterDB: -7.2,
            tuneProfile: ChemicalTuneProfile(
                formulaDisplay: "H₂O + C₈H₁₀N₄O₂",
                mappingSummary: "Mapped musical representation blending resonant E-minor ninth harmonics with warm mid-band overtones.",
                baseFrequenciesHz: [329.63, 392.00, 493.88, 587.33, 739.99], // E4, G4, B4, D5, F#5
                shimmerMultiplier: 0.98,
                warmthDecayPerSec: 1.75
            )
        ),
        ReferenceLiquidProfile(
            id: "CITRUS_JUICE",
            displayName: "Citrus / Fruit Juice",
            formulaDisplay: "H₂O + C₆H₈O₇ · Sugars",
            categorySummary: "Organic Acid & Sugar Beverage Reference",
            constituents: [
                ReferenceConstituent(
                    symbol: "H₂O",
                    name: "Water",
                    roleDescription: "Primary juice base"
                ),
                ReferenceConstituent(
                    symbol: "C₆H₈O₇",
                    name: "Citric & Organic Acids",
                    roleDescription: "Fruit acid reference constituent"
                ),
                ReferenceConstituent(
                    symbol: "C₆H₁₂O₆",
                    name: "Natural Sugars",
                    roleDescription: "Dissolved carbohydrate constituent"
                )
            ],
            expectedCentroidHz: 2_400.0,
            expectedPeakHz: 2_060.0,
            expectedMidToHighDB: 4.2,
            expectedDecayDBPerSec: 102.0,
            expectedHighScatterDB: -8.8,
            tuneProfile: ChemicalTuneProfile(
                formulaDisplay: "H₂O + C₆H₈O₇",
                mappingSummary: "Mapped musical representation featuring bright C-Lydian intervals for fruit acids and warm harmonic sustain.",
                baseFrequenciesHz: [261.63, 329.63, 392.00, 493.88, 739.99], // C4, E4, G4, B4, F#5
                shimmerMultiplier: 1.12,
                warmthDecayPerSec: 1.80
            )
        ),
        ReferenceLiquidProfile(
            id: "AQUA_SURFACTANT",
            displayName: "Packaged Aqueous Solution",
            formulaDisplay: "H₂O + Dissolved Solutes",
            categorySummary: "Formulated Household / Bottled Solution",
            constituents: [
                ReferenceConstituent(
                    symbol: "H₂O",
                    name: "Water",
                    roleDescription: "Primary liquid carrier"
                ),
                ReferenceConstituent(
                    symbol: "Solutes",
                    name: "Formulated Active & Ionic Agents",
                    roleDescription: "Packaged household, personal-care, or flavored solute class"
                )
            ],
            expectedCentroidHz: 2_820.0,
            expectedPeakHz: 2_440.0,
            expectedMidToHighDB: 2.2,
            expectedDecayDBPerSec: 98.0,
            expectedHighScatterDB: -6.5,
            tuneProfile: ChemicalTuneProfile(
                formulaDisplay: "H₂O + Solutes",
                mappingSummary: "Mapped musical representation pairing shimmering A-major add9 intervals with clean container resonance.",
                baseFrequenciesHz: [440.00, 554.37, 659.25, 880.00, 987.77], // A4, C#5, E5, A5, B5
                shimmerMultiplier: 1.18,
                warmthDecayPerSec: 1.72
            )
        ),
        ReferenceLiquidProfile(
            id: "ISOPROPYL_ALC",
            displayName: "Rubbing Alcohol Solution",
            formulaDisplay: "H₂O + C₃H₈O",
            categorySummary: "Volatile Alcohol-Water Reference",
            constituents: [
                ReferenceConstituent(
                    symbol: "C₃H₈O",
                    name: "Isopropyl / Ethyl Alcohol",
                    roleDescription: "Volatile alcohol reference constituent"
                ),
                ReferenceConstituent(
                    symbol: "H₂O",
                    name: "Water",
                    roleDescription: "Aqueous cosolvent"
                )
            ],
            expectedCentroidHz: 3_520.0,
            expectedPeakHz: 3_180.0,
            expectedMidToHighDB: -0.8,
            expectedDecayDBPerSec: 80.0,
            expectedHighScatterDB: -5.4,
            tuneProfile: ChemicalTuneProfile(
                formulaDisplay: "H₂O + C₃H₈O",
                mappingSummary: "Mapped musical representation using crisp high-register B-minor pentatonic harmonics.",
                baseFrequenciesHz: [493.88, 587.33, 659.25, 739.99, 987.77], // B4, D5, E5, F#5, B5
                shimmerMultiplier: 1.26,
                warmthDecayPerSec: 1.50
            )
        ),
        ReferenceLiquidProfile(
            id: "OIL_VEG",
            displayName: "Cooking / Vegetable Oil",
            formulaDisplay: "Triglyceride",
            categorySummary: "Lipid Reference Profile (Optical / Calibrated Shift Only — No Airborne Viscosity Claim)",
            constituents: [
                ReferenceConstituent(
                    symbol: "C · H · O",
                    name: "Plant Triglycerides",
                    roleDescription: "Lipid reference class (airborne MODE_A makes no uncalibrated viscosity claim)"
                )
            ],
            expectedCentroidHz: 1_860.0,
            expectedPeakHz: 1_560.0,
            expectedMidToHighDB: 6.8,
            expectedDecayDBPerSec: 128.0,
            expectedHighScatterDB: -11.2,
            tuneProfile: ChemicalTuneProfile(
                formulaDisplay: "C · H · O",
                mappingSummary: "Mapped musical representation featuring low-register carbon-chain intervals.",
                baseFrequenciesHz: [196.00, 293.66, 392.00, 440.00, 587.33], // G3, D4, G4, A4, D5
                shimmerMultiplier: 0.72,
                warmthDecayPerSec: 2.35
            )
        )
    ]

    /// Additional consumer beverage classes resolved exclusively via v0.5.0 Multi-Modal Acoustic + Vision Fusion
    /// (keeps `provisionalLibrary` untouched so Phase R2 frozen acoustic distances remain bit-for-bit identical).
    public static let fusionSupplementaryProfiles: [ReferenceLiquidProfile] = [
        ReferenceLiquidProfile(
            id: "SELTZER_CARBONATED",
            displayName: "Carbonated Seltzer",
            formulaDisplay: "H₂O + CO₂(aq)",
            categorySummary: "Effervescent Carbonated Water Profile",
            constituents: [
                ReferenceConstituent(
                    symbol: "H₂O",
                    name: "Sparkling Water",
                    roleDescription: "Clear aqueous base"
                ),
                ReferenceConstituent(
                    symbol: "CO₂",
                    name: "Dissolved Carbon Dioxide",
                    roleDescription: "Active micro-bubble effervescence & HF scatter"
                )
            ],
            expectedCentroidHz: 3_620.0,
            expectedPeakHz: 2_380.0,
            expectedMidToHighDB: 1.4,
            expectedDecayDBPerSec: 84.0,
            expectedHighScatterDB: -3.2,
            tuneProfile: ChemicalTuneProfile(
                formulaDisplay: "H₂O + CO₂",
                mappingSummary: "Bright sparkling Lydian arpeggio mapped to active CO₂ micro-bubble effervescence.",
                baseFrequenciesHz: [392.00, 493.88, 659.25, 739.99, 987.77],
                shimmerMultiplier: 1.34,
                warmthDecayPerSec: 1.48
            )
        ),
        ReferenceLiquidProfile(
            id: "COLA_CARBONATED",
            displayName: "Cola / Carbonated Soda",
            formulaDisplay: "H₂O + CO₂ · Caramel",
            categorySummary: "Effervescent Dark Carbonated Beverage",
            constituents: [
                ReferenceConstituent(
                    symbol: "H₂O + CO₂",
                    name: "Carbonated Base",
                    roleDescription: "Active effervescence verified acoustically"
                ),
                ReferenceConstituent(
                    symbol: "H₃PO₄ · Sugars",
                    name: "Caramel & Acidulant Solutes",
                    roleDescription: "Dark absorptive beverage phase"
                )
            ],
            expectedCentroidHz: 3_240.0,
            expectedPeakHz: 2_260.0,
            expectedMidToHighDB: 2.0,
            expectedDecayDBPerSec: 94.0,
            expectedHighScatterDB: -3.5,
            tuneProfile: ChemicalTuneProfile(
                formulaDisplay: "H₂O + CO₂",
                mappingSummary: "Syncopated warm-root seventh chord with sparkling upper CO₂ overtones.",
                baseFrequenciesHz: [293.66, 369.99, 440.00, 523.25, 880.00],
                shimmerMultiplier: 1.28,
                warmthDecayPerSec: 1.62
            )
        ),
        ReferenceLiquidProfile(
            id: "WINE_RED",
            displayName: "Red Wine",
            formulaDisplay: "H₂O + C₂H₅OH · Polyphenols",
            categorySummary: "Fermented Aqueous-Ethanol Polyphenol Beverage",
            constituents: [
                ReferenceConstituent(
                    symbol: "H₂O",
                    name: "Aqueous Base",
                    roleDescription: "Primary fermented carrier"
                ),
                ReferenceConstituent(
                    symbol: "C₂H₅OH",
                    name: "Ethanol",
                    roleDescription: "Fermented alcohol cosolvent"
                ),
                ReferenceConstituent(
                    symbol: "Anthocyanins",
                    name: "Ruby Polyphenol Pigments",
                    roleDescription: "Characteristic ruby meniscus halo absorption"
                )
            ],
            expectedCentroidHz: 2_790.0,
            expectedPeakHz: 2_310.0,
            expectedMidToHighDB: 2.4,
            expectedDecayDBPerSec: 88.0,
            expectedHighScatterDB: -7.8,
            tuneProfile: ChemicalTuneProfile(
                formulaDisplay: "H₂O + C₂H₅OH",
                mappingSummary: "Velvety D-minor ninth voicing mapped to fermented ethanol-polyphenol resonance.",
                baseFrequenciesHz: [293.66, 349.23, 440.00, 523.25, 659.25],
                shimmerMultiplier: 1.02,
                warmthDecayPerSec: 1.82
            )
        ),
        ReferenceLiquidProfile(
            id: "TEA_AMBER",
            displayName: "Iced Tea / Amber Brew",
            formulaDisplay: "H₂O + Polyphenols",
            categorySummary: "Translucent Amber Botanical Infusion",
            constituents: [
                ReferenceConstituent(
                    symbol: "H₂O",
                    name: "Brewed Water",
                    roleDescription: "Clear aqueous carrier"
                ),
                ReferenceConstituent(
                    symbol: "Tannins",
                    name: "Botanical Polyphenols",
                    roleDescription: "Translucent amber chromophores"
                )
            ],
            expectedCentroidHz: 2_640.0,
            expectedPeakHz: 2_290.0,
            expectedMidToHighDB: 3.1,
            expectedDecayDBPerSec: 85.0,
            expectedHighScatterDB: -8.2,
            tuneProfile: ChemicalTuneProfile(
                formulaDisplay: "H₂O + Tannins",
                mappingSummary: "Warm acoustic G-major pentatonic voicing.",
                baseFrequenciesHz: [392.00, 440.00, 493.88, 587.33, 783.99],
                shimmerMultiplier: 1.04,
                warmthDecayPerSec: 1.66
            )
        )
    ]

    public static var fusionLibrary: [ReferenceLiquidProfile] {
        provisionalLibrary + fusionSupplementaryProfiles
    }

    /// Resolves typical reference pH range and molecular metadata for any positively matched `ConsumerScanItem`.
    public static func matchingProfile(for item: ConsumerScanItem) -> ReferenceLiquidProfile? {
        guard item.status == .referenceMatch else { return nil }
        if let exactTitle = fusionLibrary.first(where: { $0.displayName.caseInsensitiveCompare(item.title) == .orderedSame }) {
            return exactTitle
        }
        if let exactFormula = fusionLibrary.first(where: { $0.formulaDisplay == item.formulaDisplay }) {
            return exactFormula
        }
        return nil
    }

    public static func typicalPHRange(forProfileID id: String) -> String {
        switch id {
        case "H2O_DIST": return "pH 6.5 – 7.5 (Neutral Aqueous)"
        case "NACL_AQ": return "pH 6.5 – 7.5 (Neutral Electrolyte)"
        case "H2O2_AQ": return "pH 4.5 – 6.2 (Mildly Acidic Peroxide)"
        case "VIN_WHITE": return "pH 2.4 – 3.0 (Acetic Acid)"
        case "SUC_AQ": return "pH 3.0 – 6.5 (Aqueous Carbohydrate)"
        case "MILK_DAIRY": return "pH 6.5 – 6.7 (Mildly Acidic Colloid)"
        case "COFFEE_DARK": return "pH 4.8 – 5.2 (Mildly Acidic Brew)"
        case "CITRUS_JUICE": return "pH 2.8 – 4.2 (Citric Acidic)"
        case "AQUA_SURFACTANT": return "pH 5.5 – 8.5 (Formulated Aqueous)"
        case "ISOPROPYL_ALC": return "Neutral Alcohol-Water (~pH 7)"
        case "OIL_VEG": return "Non-Aqueous Lipid (No pH Scale)"
        case "SELTZER_CARBONATED": return "pH 4.5 – 5.5 (Carbonic Acid)"
        case "COLA_CARBONATED": return "pH 2.4 – 3.2 (Phosphoric / Carbonic Acid)"
        case "WINE_RED": return "pH 3.3 – 3.8 (Tartaric / Malic Acid)"
        case "TEA_AMBER": return "pH 4.9 – 5.5 (Botanical Infusion)"
        default: return "Reference Range Unavailable"
        }
    }

    public static func typicalCompositionBreakdown(forProfileID id: String) -> [String] {
        switch id {
        case "H2O_DIST":
            return [
                "Dihydrogen Monoxide (H₂O) — primary neutral solvent",
                "Trace dissolved minerals (Ca²⁺, Mg²⁺, HCO₃⁻) in potable tap water"
            ]
        case "NACL_AQ":
            return [
                "Aqueous solvent (H₂O)",
                "Dissolved Sodium (Na⁺) & Chloride (Cl⁻) electrolyte ions"
            ]
        case "H2O2_AQ":
            return [
                "Purified Water (~97% in household grade)",
                "Hydrogen Peroxide (H₂O₂, ~3%)"
            ]
        case "VIN_WHITE":
            return [
                "Water (~95% in household white vinegar)",
                "Acetic Acid (CH₃COOH, ~5%)"
            ]
        case "SUC_AQ":
            return [
                "Water (~88–90%)",
                "Dissolved Sucrose / Fructose (C₁₂H₂₂O₁₁ / C₆H₁₂O₆)"
            ]
        case "MILK_DAIRY":
            return [
                "Water (~87%)",
                "Lactose (~4.8%)",
                "Emulsified Milkfat (~3.8%)",
                "Casein & Whey Proteins (~3.2%)"
            ]
        case "COFFEE_DARK":
            return [
                "Brewed Water (>98%)",
                "Chlorogenic Acids & Roasted Melanoidins",
                "Caffeine (C₈H₁₀N₄O₂)"
            ]
        case "CITRUS_JUICE":
            return [
                "Water (~88%)",
                "Citric & Ascorbic Acids (C₆H₈O₇)",
                "Natural Fruit Sugars & Suspended Pulp"
            ]
        case "AQUA_SURFACTANT":
            return [
                "Aqueous Carrier (H₂O)",
                "Formulated Ionic & Non-Ionic Surfactants"
            ]
        case "ISOPROPYL_ALC":
            return [
                "Isopropyl Alcohol (C₃H₈O, ~70% typical)",
                "Purified Water (~30%)"
            ]
        case "OIL_VEG":
            return [
                "Plant Triacylglycerols (C₅₅H₉₈O₆ family)",
                "Oleic Acid esters (~43%)",
                "Linoleic Acid esters (~35%)",
                "Palmitic Acid esters (~10%)"
            ]
        case "SELTZER_CARBONATED":
            return [
                "Water (H₂O)",
                "Dissolved CO₂ ⇌ Carbonic Acid (H₂O + CO₂ ⇌ H₂CO₃)"
            ]
        case "COLA_CARBONATED":
            return [
                "Carbonated Water (H₂O + CO₂ ⇌ H₂CO₃)",
                "Phosphoric / Citric Acidulants",
                "Caramel Color & Dissolved Sugars"
            ]
        case "WINE_RED":
            return [
                "Water (~85%)",
                "Ethanol (C₂H₅OH, ~12–14%)",
                "Tartaric / Malic Acids & Ruby Anthocyanin Pigments"
            ]
        case "TEA_AMBER":
            return [
                "Brewed Water (>99%)",
                "Botanical Polyphenol Tannins & Catechins",
                "Trace Caffeine"
            ]
        default:
            return ["Experimental reference liquid profile"]
        }
    }

    public static func physicalReferenceNote(forProfileID id: String) -> String {
        switch id {
        case "H2O_DIST":
            return "Neutral calibration blank • Refractive index n ≈ 1.333 • Bulk sound speed c ≈ 1,482 m/s (20 °C)."
        case "NACL_AQ":
            return "Ionic electrolyte • Elevated density & bulk sound speed (c ≈ 1,535–1,585 m/s at 5–10% NaCl)."
        case "H2O2_AQ":
            return "Dilute peroxide • Micro-oxygen bubble nucleation on container walls • c ≈ 1,490–1,496 m/s."
        case "VIN_WHITE":
            return "Dilute organic acid • Lower surface tension (wider meniscus angle) • c ≈ 1,495–1,505 m/s."
        case "SUC_AQ":
            return "Aqueous carbohydrate • Elevated density, refractive index, & bulk sound speed (c ≈ 1,520–1,650 m/s)."
        case "MILK_DAIRY":
            return "Colloidal emulsion of fat globules & casein micelles • High optical turbidity & white scattering."
        case "COFFEE_DARK":
            return "Dark absorptive brew • Low optical transmission with no active effervescent bubble scatter."
        case "CITRUS_JUICE":
            return "Acidic fruit suspension • Chromatic citrus/berry hue paired with suspended pulp turbidity."
        case "AQUA_SURFACTANT":
            return "Formulated aqueous solution • Reduced surface tension & packaged container optics."
        case "ISOPROPYL_ALC":
            return "Volatile alcohol-water blend • Distinctly lower bulk sound speed (c ≈ 1,160–1,280 m/s)."
        case "OIL_VEG":
            return "Lipophilic triglyceride • High refractive index (n ≈ 1.47) & high acoustic attenuation • c ≈ 1,455 m/s."
        case "SELTZER_CARBONATED":
            return "Carbonated equilibrium (H₂O + CO₂ ⇌ H₂CO₃) • Active micro-bubble effervescence in HF scatter band."
        case "COLA_CARBONATED":
            return "Dark carbonated soda • Low optical transmission paired with active CO₂ micro-bubble scatter."
        case "WINE_RED":
            return "Fermented ethanol-polyphenol beverage • Translucent ruby meniscus halo & ethanolic wetting."
        case "TEA_AMBER":
            return "Translucent amber infusion • Moderate warm hue with low particulate turbidity."
        default:
            return "Typical textbook reference properties (literature values, not measured purity)."
        }
    }
}

/// Persisted consumer-friendly scan item used by Result, Chemical Tune, Calibration, and History.
public struct ConsumerScanItem: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let scannedAt: Date
    public let scanSequenceNumber: Int?
    public let batchRunID: String?
    public let batchScanIndex: Int?
    public let batchTotalCount: Int?
    public let geometryCondition: String?
    public let controlSeriesTag: String?
    public let aeAfWbLockState: String?
    public let targetLockState: String?
    public let targetLockScore: Double?
    public let gateDecision: String?
    public let rejectionReason: String?
    public let status: ConsumerMatchStatus
    public let title: String
    public let formulaDisplay: String
    public let statusBadgeText: String
    public let confidencePercent: Int?
    public let scientificNote: String
    public let constituents: [ReferenceConstituent]
    public let tuneProfile: ChemicalTuneProfile
    public let measuredPeakHz: Double
    public let measuredCentroidHz: Double
    public let measuredDecayDBPerSec: Double
    public let measuredFeatures: ExtractedConsumerFeatures?
    public let topCandidateName: String?
    public let topCandidateDistance: Double?
    public let runnerUpTitle: String?
    public let runnerUpSimilarityPercent: Int?
    public let secondCandidateDistance: Double?
    public let winningMargin: Double?
    public let allCandidateDistances: [CandidateScoreEntry]?
    public let thumbnailJPEGData: Data?
    public let isConditioningCycle: Bool
    public let conditioningTag: String?
    public let modeAScreeningState: ModeAScreeningState?
    public let deltaEmptyBaseline: DifferentialBaselineVector?
    public let deltaWaterBaseline: DifferentialBaselineVector?
    public let fusionAttribution: MultiModalAttribution?
    public let temperatureInsignia: TemperatureInsigniaAssessment?
    public let rawWavSHA256: String?
    public let measurementSessionID: String?
    public let physicalSampleID: String?
    public let containerID: String?
    public let recordingConditions: String?
    public let measuredLiquidTempC: Double?
    public let measuredAmbientTempC: Double?
    public let barcodeProvenance: ScannerProvenanceMetadata?
    public let testModeParameters: TestModeParameters?

    public init(
        id: UUID = UUID(),
        scannedAt: Date = Date(),
        scanSequenceNumber: Int? = nil,
        batchRunID: String? = nil,
        batchScanIndex: Int? = nil,
        batchTotalCount: Int? = nil,
        geometryCondition: String? = nil,
        controlSeriesTag: String? = nil,
        aeAfWbLockState: String? = nil,
        targetLockState: String? = nil,
        targetLockScore: Double? = nil,
        gateDecision: String? = nil,
        rejectionReason: String? = nil,
        status: ConsumerMatchStatus,
        title: String,
        formulaDisplay: String,
        statusBadgeText: String,
        confidencePercent: Int?,
        scientificNote: String,
        constituents: [ReferenceConstituent],
        tuneProfile: ChemicalTuneProfile,
        measuredPeakHz: Double,
        measuredCentroidHz: Double,
        measuredDecayDBPerSec: Double,
        measuredFeatures: ExtractedConsumerFeatures? = nil,
        topCandidateName: String? = nil,
        topCandidateDistance: Double? = nil,
        runnerUpTitle: String? = nil,
        runnerUpSimilarityPercent: Int? = nil,
        secondCandidateDistance: Double? = nil,
        winningMargin: Double? = nil,
        allCandidateDistances: [CandidateScoreEntry]? = nil,
        thumbnailJPEGData: Data? = nil,
        isConditioningCycle: Bool? = nil,
        conditioningTag: String? = nil,
        modeAScreeningState: ModeAScreeningState? = nil,
        deltaEmptyBaseline: DifferentialBaselineVector? = nil,
        deltaWaterBaseline: DifferentialBaselineVector? = nil,
        fusionAttribution: MultiModalAttribution? = nil,
        temperatureInsignia: TemperatureInsigniaAssessment? = nil,
        rawWavSHA256: String? = nil,
        measurementSessionID: String? = nil,
        physicalSampleID: String? = nil,
        containerID: String? = nil,
        recordingConditions: String? = nil,
        measuredLiquidTempC: Double? = nil,
        measuredAmbientTempC: Double? = nil,
        barcodeProvenance: ScannerProvenanceMetadata? = nil,
        testModeParameters: TestModeParameters? = nil
    ) {
        self.id = id
        self.scannedAt = scannedAt
        self.scanSequenceNumber = scanSequenceNumber
        self.batchRunID = batchRunID
        self.batchScanIndex = batchScanIndex
        self.batchTotalCount = batchTotalCount
        self.geometryCondition = geometryCondition
        self.controlSeriesTag = controlSeriesTag
        self.aeAfWbLockState = aeAfWbLockState
        self.targetLockState = targetLockState
        self.targetLockScore = targetLockScore
        self.gateDecision = gateDecision
        self.rejectionReason = rejectionReason
        self.status = status
        self.title = title
        self.formulaDisplay = formulaDisplay
        self.statusBadgeText = statusBadgeText
        self.confidencePercent = confidencePercent
        self.scientificNote = scientificNote
        self.constituents = constituents
        self.tuneProfile = tuneProfile
        self.measuredPeakHz = measuredPeakHz
        self.measuredCentroidHz = measuredCentroidHz
        self.measuredDecayDBPerSec = measuredDecayDBPerSec
        self.measuredFeatures = measuredFeatures
        self.topCandidateName = topCandidateName
        self.topCandidateDistance = topCandidateDistance
        self.runnerUpTitle = runnerUpTitle
        self.runnerUpSimilarityPercent = runnerUpSimilarityPercent
        self.secondCandidateDistance = secondCandidateDistance
        self.winningMargin = winningMargin
        self.allCandidateDistances = allCandidateDistances
        self.thumbnailJPEGData = thumbnailJPEGData
        let autoCond = WarmBatchAudioEngine.isConditioningSweep(
            batchIndex: batchScanIndex ?? 0,
            batchTotalCount: batchTotalCount ?? 1
        )
        let resolvedCond = isConditioningCycle ?? autoCond
        self.isConditioningCycle = resolvedCond
        self.conditioningTag = conditioningTag ?? (resolvedCond ? "ACQ_WARMUP_PURGE_K2" : nil)
        self.modeAScreeningState = modeAScreeningState
        self.deltaEmptyBaseline = deltaEmptyBaseline
        self.deltaWaterBaseline = deltaWaterBaseline
        self.fusionAttribution = fusionAttribution
        self.temperatureInsignia = temperatureInsignia
        self.rawWavSHA256 = rawWavSHA256
        self.measurementSessionID = measurementSessionID
        self.physicalSampleID = physicalSampleID
        self.containerID = containerID
        self.recordingConditions = recordingConditions
        self.measuredLiquidTempC = measuredLiquidTempC
        self.measuredAmbientTempC = measuredAmbientTempC
        self.barcodeProvenance = barcodeProvenance
        self.testModeParameters = testModeParameters
    }

    private enum CodingKeys: String, CodingKey {
        case id, scannedAt, scanSequenceNumber, batchRunID, batchScanIndex, batchTotalCount
        case geometryCondition, controlSeriesTag, aeAfWbLockState, targetLockState, targetLockScore
        case gateDecision, rejectionReason, status, title, formulaDisplay, statusBadgeText
        case confidencePercent, scientificNote, constituents, tuneProfile
        case measuredPeakHz, measuredCentroidHz, measuredDecayDBPerSec, measuredFeatures
        case topCandidateName, topCandidateDistance, runnerUpTitle, runnerUpSimilarityPercent
        case secondCandidateDistance, winningMargin, allCandidateDistances, thumbnailJPEGData
        case isConditioningCycle, conditioningTag, modeAScreeningState
        case deltaEmptyBaseline, deltaWaterBaseline, fusionAttribution, temperatureInsignia
        case rawWavSHA256, measurementSessionID, physicalSampleID, containerID, recordingConditions
        case measuredLiquidTempC, measuredAmbientTempC, barcodeProvenance, testModeParameters
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.scannedAt = try c.decode(Date.self, forKey: .scannedAt)
        self.scanSequenceNumber = try c.decodeIfPresent(Int.self, forKey: .scanSequenceNumber)
        self.batchRunID = try c.decodeIfPresent(String.self, forKey: .batchRunID)
        let bIdx = try c.decodeIfPresent(Int.self, forKey: .batchScanIndex)
        let bTot = try c.decodeIfPresent(Int.self, forKey: .batchTotalCount)
        self.batchScanIndex = bIdx
        self.batchTotalCount = bTot
        self.geometryCondition = try c.decodeIfPresent(String.self, forKey: .geometryCondition)
        self.controlSeriesTag = try c.decodeIfPresent(String.self, forKey: .controlSeriesTag)
        self.aeAfWbLockState = try c.decodeIfPresent(String.self, forKey: .aeAfWbLockState)
        self.targetLockState = try c.decodeIfPresent(String.self, forKey: .targetLockState)
        self.targetLockScore = try c.decodeIfPresent(Double.self, forKey: .targetLockScore)
        self.gateDecision = try c.decodeIfPresent(String.self, forKey: .gateDecision)
        self.rejectionReason = try c.decodeIfPresent(String.self, forKey: .rejectionReason)
        self.status = try c.decode(ConsumerMatchStatus.self, forKey: .status)
        self.title = try c.decode(String.self, forKey: .title)
        self.formulaDisplay = try c.decode(String.self, forKey: .formulaDisplay)
        self.statusBadgeText = try c.decode(String.self, forKey: .statusBadgeText)
        self.confidencePercent = try c.decodeIfPresent(Int.self, forKey: .confidencePercent)
        self.scientificNote = try c.decode(String.self, forKey: .scientificNote)
        self.constituents = try c.decode([ReferenceConstituent].self, forKey: .constituents)
        self.tuneProfile = try c.decode(ChemicalTuneProfile.self, forKey: .tuneProfile)
        self.measuredPeakHz = try c.decode(Double.self, forKey: .measuredPeakHz)
        self.measuredCentroidHz = try c.decode(Double.self, forKey: .measuredCentroidHz)
        self.measuredDecayDBPerSec = try c.decode(Double.self, forKey: .measuredDecayDBPerSec)
        self.measuredFeatures = try c.decodeIfPresent(ExtractedConsumerFeatures.self, forKey: .measuredFeatures)
        self.topCandidateName = try c.decodeIfPresent(String.self, forKey: .topCandidateName)
        self.topCandidateDistance = try c.decodeIfPresent(Double.self, forKey: .topCandidateDistance)
        self.runnerUpTitle = try c.decodeIfPresent(String.self, forKey: .runnerUpTitle)
        self.runnerUpSimilarityPercent = try c.decodeIfPresent(Int.self, forKey: .runnerUpSimilarityPercent)
        self.secondCandidateDistance = try c.decodeIfPresent(Double.self, forKey: .secondCandidateDistance)
        self.winningMargin = try c.decodeIfPresent(Double.self, forKey: .winningMargin)
        self.allCandidateDistances = try c.decodeIfPresent([CandidateScoreEntry].self, forKey: .allCandidateDistances)
        self.thumbnailJPEGData = try c.decodeIfPresent(Data.self, forKey: .thumbnailJPEGData)
        let decodedCond = try c.decodeIfPresent(Bool.self, forKey: .isConditioningCycle)
            ?? WarmBatchAudioEngine.isConditioningSweep(batchIndex: bIdx ?? 0, batchTotalCount: bTot ?? 1)
        self.isConditioningCycle = decodedCond
        self.conditioningTag = try c.decodeIfPresent(String.self, forKey: .conditioningTag)
            ?? (decodedCond ? "ACQ_WARMUP_PURGE_K2" : nil)
        self.modeAScreeningState = try c.decodeIfPresent(ModeAScreeningState.self, forKey: .modeAScreeningState)
        self.deltaEmptyBaseline = try c.decodeIfPresent(DifferentialBaselineVector.self, forKey: .deltaEmptyBaseline)
        self.deltaWaterBaseline = try c.decodeIfPresent(DifferentialBaselineVector.self, forKey: .deltaWaterBaseline)
        self.fusionAttribution = try c.decodeIfPresent(MultiModalAttribution.self, forKey: .fusionAttribution)
        self.temperatureInsignia = try c.decodeIfPresent(TemperatureInsigniaAssessment.self, forKey: .temperatureInsignia)
        self.rawWavSHA256 = try c.decodeIfPresent(String.self, forKey: .rawWavSHA256)
        self.measurementSessionID = try c.decodeIfPresent(String.self, forKey: .measurementSessionID)
        self.physicalSampleID = try c.decodeIfPresent(String.self, forKey: .physicalSampleID)
        self.containerID = try c.decodeIfPresent(String.self, forKey: .containerID)
        self.recordingConditions = try c.decodeIfPresent(String.self, forKey: .recordingConditions)
        self.measuredLiquidTempC = try c.decodeIfPresent(Double.self, forKey: .measuredLiquidTempC)
        self.measuredAmbientTempC = try c.decodeIfPresent(Double.self, forKey: .measuredAmbientTempC)
        self.barcodeProvenance = try c.decodeIfPresent(ScannerProvenanceMetadata.self, forKey: .barcodeProvenance)
        self.testModeParameters = try c.decodeIfPresent(TestModeParameters.self, forKey: .testModeParameters)
    }

    public func withB2Provenance(
        rawWavSHA256: String?,
        measurementSessionID: String?,
        physicalSampleID: String? = nil,
        containerID: String? = nil,
        recordingConditions: String? = nil,
        measuredLiquidTempC: Double? = nil,
        measuredAmbientTempC: Double? = nil,
        barcodeProvenance: ScannerProvenanceMetadata? = nil,
        testModeParameters: TestModeParameters? = nil
    ) -> ConsumerScanItem {
        ConsumerScanItem(
            id: id,
            scannedAt: scannedAt,
            scanSequenceNumber: scanSequenceNumber,
            batchRunID: batchRunID,
            batchScanIndex: batchScanIndex,
            batchTotalCount: batchTotalCount,
            geometryCondition: geometryCondition,
            controlSeriesTag: controlSeriesTag,
            aeAfWbLockState: aeAfWbLockState,
            targetLockState: targetLockState,
            targetLockScore: targetLockScore,
            gateDecision: gateDecision,
            rejectionReason: rejectionReason,
            status: status,
            title: title,
            formulaDisplay: formulaDisplay,
            statusBadgeText: statusBadgeText,
            confidencePercent: confidencePercent,
            scientificNote: scientificNote,
            constituents: constituents,
            tuneProfile: tuneProfile,
            measuredPeakHz: measuredPeakHz,
            measuredCentroidHz: measuredCentroidHz,
            measuredDecayDBPerSec: measuredDecayDBPerSec,
            measuredFeatures: measuredFeatures,
            topCandidateName: topCandidateName,
            topCandidateDistance: topCandidateDistance,
            runnerUpTitle: runnerUpTitle,
            runnerUpSimilarityPercent: runnerUpSimilarityPercent,
            secondCandidateDistance: secondCandidateDistance,
            winningMargin: winningMargin,
            allCandidateDistances: allCandidateDistances,
            thumbnailJPEGData: thumbnailJPEGData,
            isConditioningCycle: isConditioningCycle,
            conditioningTag: conditioningTag,
            modeAScreeningState: modeAScreeningState,
            deltaEmptyBaseline: deltaEmptyBaseline,
            deltaWaterBaseline: deltaWaterBaseline,
            fusionAttribution: fusionAttribution,
            temperatureInsignia: temperatureInsignia,
            rawWavSHA256: rawWavSHA256 ?? self.rawWavSHA256,
            measurementSessionID: Self.normalizedSessionID(measurementSessionID) ?? Self.normalizedSessionID(self.measurementSessionID),
            physicalSampleID: physicalSampleID ?? self.physicalSampleID,
            containerID: containerID ?? self.containerID,
            recordingConditions: recordingConditions ?? self.recordingConditions,
            measuredLiquidTempC: measuredLiquidTempC ?? self.measuredLiquidTempC,
            measuredAmbientTempC: measuredAmbientTempC ?? self.measuredAmbientTempC,
            barcodeProvenance: barcodeProvenance ?? self.barcodeProvenance,
            testModeParameters: testModeParameters ?? self.testModeParameters
        )
    }

    /// Preserves non-empty session identifiers verbatim and keeps empty or whitespace-only IDs as `nil`
    /// so missing session metadata never receives a synthetic UUID fallback.
    public static func normalizedSessionID(_ rawID: String?) -> String? {
        guard let trimmed = rawID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

// MARK: - R1 (20x) Multi-Scan Spectral Peak-Stability Analyzer (Modal Integrity Only — Never Chemical Identity)

/// Five-category modal classification for recurring candidate bands & noisy acquisitions across an N-scan series.
public enum SpectralPeakBandCategory: String, Codable, Equatable, Sendable {
    case persistentPeak = "PERSISTENT_PEAK"
    case intermittentPeak = "INTERMITTENT_PEAK"
    case likelyHarmonicOrSubharmonic = "LIKELY_HARMONIC_OR_SUBHARMONIC"
    case isolatedTransientPeak = "ISOLATED_TRANSIENT_PEAK"
}

public struct TrackedSpectralBand: Codable, Equatable, Identifiable, Sendable {
    public var id: String { String(format: "%.1f_%@", centerMeanHz, category.rawValue) }
    public let centerMeanHz: Double
    public let centerSDHz: Double
    public let minHz: Double
    public let maxHz: Double
    public let cvPercent: Double
    public let presenceCount: Int
    public let validScanCount: Int
    public let primaryWinCount: Int
    public let meanAmplitudeDB: Double
    public let category: SpectralPeakBandCategory
    public let harmonicRelationNote: String?

    public var persistenceFraction: Double {
        guard validScanCount > 0 else { return 0.0 }
        return Double(presenceCount) / Double(validScanCount)
    }

    public init(
        centerMeanHz: Double,
        centerSDHz: Double,
        minHz: Double,
        maxHz: Double,
        cvPercent: Double,
        presenceCount: Int,
        validScanCount: Int,
        primaryWinCount: Int,
        meanAmplitudeDB: Double,
        category: SpectralPeakBandCategory,
        harmonicRelationNote: String? = nil
    ) {
        self.centerMeanHz = centerMeanHz
        self.centerSDHz = centerSDHz
        self.minHz = minHz
        self.maxHz = maxHz
        self.cvPercent = cvPercent
        self.presenceCount = presenceCount
        self.validScanCount = validScanCount
        self.primaryWinCount = primaryWinCount
        self.meanAmplitudeDB = meanAmplitudeDB
        self.category = category
        self.harmonicRelationNote = harmonicRelationNote
    }
}

public struct NoisyAcquisitionEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String { "\(scanSequenceNumber ?? 0)_\(batchScanIndex ?? 0)" }
    public let scanSequenceNumber: Int?
    public let batchScanIndex: Int?
    public let measuredPeakHz: Double
    public let activeSNRDB: Double
    public let tailSNRDB: Double
    public let reason: String

    public init(
        scanSequenceNumber: Int?,
        batchScanIndex: Int?,
        measuredPeakHz: Double,
        activeSNRDB: Double,
        tailSNRDB: Double,
        reason: String
    ) {
        self.scanSequenceNumber = scanSequenceNumber
        self.batchScanIndex = batchScanIndex
        self.measuredPeakHz = measuredPeakHz
        self.activeSNRDB = activeSNRDB
        self.tailSNRDB = tailSNRDB
        self.reason = reason
    }
}

public struct RepeatabilityPeakStabilityReport: Codable, Equatable, Sendable {
    public let totalAcquisitions: Int
    public let validQualityAcquisitions: Int
    public let primaryPeakMeanHz: Double
    public let primaryPeakSDHz: Double
    public let primaryPeakCVPercent: Double
    public let primaryPeakMinHz: Double
    public let primaryPeakMaxHz: Double
    public let persistentBands: [TrackedSpectralBand]
    public let intermittentBands: [TrackedSpectralBand]
    public let harmonicOrSubharmonicBands: [TrackedSpectralBand]
    public let isolatedTransientBands: [TrackedSpectralBand]
    public let lowConfidenceNoisyScans: [NoisyAcquisitionEntry]
    public let stabilityDisposition: String

    public init(
        totalAcquisitions: Int,
        validQualityAcquisitions: Int,
        primaryPeakMeanHz: Double,
        primaryPeakSDHz: Double,
        primaryPeakCVPercent: Double,
        primaryPeakMinHz: Double,
        primaryPeakMaxHz: Double,
        persistentBands: [TrackedSpectralBand],
        intermittentBands: [TrackedSpectralBand],
        harmonicOrSubharmonicBands: [TrackedSpectralBand],
        isolatedTransientBands: [TrackedSpectralBand],
        lowConfidenceNoisyScans: [NoisyAcquisitionEntry],
        stabilityDisposition: String
    ) {
        self.totalAcquisitions = totalAcquisitions
        self.validQualityAcquisitions = validQualityAcquisitions
        self.primaryPeakMeanHz = primaryPeakMeanHz
        self.primaryPeakSDHz = primaryPeakSDHz
        self.primaryPeakCVPercent = primaryPeakCVPercent
        self.primaryPeakMinHz = primaryPeakMinHz
        self.primaryPeakMaxHz = primaryPeakMaxHz
        self.persistentBands = persistentBands
        self.intermittentBands = intermittentBands
        self.harmonicOrSubharmonicBands = harmonicOrSubharmonicBands
        self.isolatedTransientBands = isolatedTransientBands
        self.lowConfidenceNoisyScans = lowConfidenceNoisyScans
        self.stabilityDisposition = stabilityDisposition
    }
}

public enum RepeatabilityPeakStabilityAnalyzer {
    private struct PeakObservation {
        let scanIdx: Int
        let freqHz: Double
        let ampDB: Double
        let isPrimary: Bool
    }

    private struct MutableCluster {
        var observations: [PeakObservation]
        var meanHz: Double {
            guard !observations.isEmpty else { return 0.0 }
            return observations.reduce(0.0) { $0 + $1.freqHz } / Double(observations.count)
        }
    }

    /// Evaluates spectral peak persistence across a fixed-geometry scan series without assigning chemical identity.
    public static func analyze(items: [ConsumerScanItem]) -> RepeatabilityPeakStabilityReport {
        var noisyEntries: [NoisyAcquisitionEntry] = []
        var validItems: [(idx: Int, item: ConsumerScanItem)] = []

        for (offset, item) in items.enumerated() {
            let feat = item.measuredFeatures
            let actSNR = feat?.activeSNRDB ?? 0.0
            let tailSNR = feat?.tailSNRDB ?? 12.0
            let clipped = feat?.clippedSamples ?? 0

            if item.status == .unclearScan || clipped > 8 || (feat != nil && actSNR < 1.8) || (feat != nil && tailSNR < 2.2) {
                let reason = item.rejectionReason ?? (
                    clipped > 8 ? "CLIPPING (\(clipped) samples)" :
                    actSNR < 1.8 ? String(format: "LOW_ACTIVE_SNR (%.1f dB)", actSNR) :
                    tailSNR < 2.2 ? String(format: "LOW_TAIL_SNR (%.1f dB)", tailSNR) :
                    "INVALID_MEASUREMENT"
                )
                noisyEntries.append(
                    NoisyAcquisitionEntry(
                        scanSequenceNumber: item.scanSequenceNumber,
                        batchScanIndex: item.batchScanIndex ?? (offset + 1),
                        measuredPeakHz: item.measuredPeakHz,
                        activeSNRDB: actSNR,
                        tailSNRDB: tailSNR,
                        reason: reason
                    )
                )
            } else if item.status != .nonLiquidMaterial {
                validItems.append((offset, item))
            }
        }

        let validCount = validItems.count
        let primaryPeaks = validItems.map { $0.item.measuredPeakHz }
        let (pkMean, pkSD, pkMin, pkMax) = Self.basicStats(primaryPeaks)
        let pkCV = pkMean > 1e-6 ? (100.0 * pkSD / pkMean) : 0.0

        // Gather primary + secondary candidate peaks per valid scan
        var allObs: [PeakObservation] = []
        for (scanKey, item) in validItems {
            let f = item.measuredFeatures
            let pAmp = f?.primaryPeakAmplitudeDB ?? f?.activeRMSDBFS ?? -30.0
            allObs.append(PeakObservation(scanIdx: scanKey, freqHz: item.measuredPeakHz, ampDB: pAmp, isPrimary: true))

            if let secHz = f?.secondaryPeaksHz {
                let secAmps = f?.secondaryPeakAmplitudesDB ?? []
                for (k, hz) in secHz.enumerated() where hz > 100.0 {
                    let sAmp = k < secAmps.count ? secAmps[k] : (pAmp - 4.0)
                    allObs.append(PeakObservation(scanIdx: scanKey, freqHz: hz, ampDB: sAmp, isPrimary: false))
                }
            }
        }

        // Greedy agglomerative clustering into recurring frequency bands (tolerance max(75 Hz, 4.0% of center))
        let sortedObs = allObs.sorted { $0.freqHz < $1.freqHz }
        var clusters: [MutableCluster] = []
        for obs in sortedObs {
            var bestIdx: Int?
            var bestDist = Double.infinity
            for (cIdx, cluster) in clusters.enumerated() {
                // Only one peak per scan can belong to a given modal band
                if cluster.observations.contains(where: { $0.scanIdx == obs.scanIdx }) { continue }
                let center = cluster.meanHz
                let tol = max(75.0, 0.040 * center)
                let dist = abs(obs.freqHz - center)
                if dist <= tol && dist < bestDist {
                    bestDist = dist
                    bestIdx = cIdx
                }
            }
            if let idx = bestIdx {
                clusters[idx].observations.append(obs)
            } else {
                clusters.append(MutableCluster(observations: [obs]))
            }
        }

        // Identify persistent core bands first (>= 60% presence & CV <= 4.5%) to check harmonic/subharmonic ratios
        struct RawBandStats {
            let meanHz: Double
            let sdHz: Double
            let minHz: Double
            let maxHz: Double
            let cvPct: Double
            let presence: Int
            let primaryWins: Int
            let meanAmpDB: Double
            let fraction: Double
        }

        let rawBands: [RawBandStats] = clusters.map { c in
            let freqs = c.observations.map(\.freqHz)
            let (m, sd, mn, mx) = Self.basicStats(freqs)
            let cv = m > 1e-6 ? (100.0 * sd / m) : 0.0
            let pres = Set(c.observations.map(\.scanIdx)).count
            let wins = c.observations.filter(\.isPrimary).count
            let meanAmp = c.observations.reduce(0.0) { $0 + $1.ampDB } / Double(max(1, c.observations.count))
            let frac = validCount > 0 ? Double(pres) / Double(validCount) : 0.0
            return RawBandStats(
                meanHz: m, sdHz: sd, minHz: mn, maxHz: mx, cvPct: cv,
                presence: pres, primaryWins: wins, meanAmpDB: meanAmp, fraction: frac
            )
        }.sorted {
            if $0.presence != $1.presence { return $0.presence > $1.presence }
            return $0.meanAmpDB > $1.meanAmpDB
        }

        let persistentAnchors = rawBands.filter { $0.fraction >= 0.60 && $0.cvPct <= 4.5 }

        var persistentOut: [TrackedSpectralBand] = []
        var intermittentOut: [TrackedSpectralBand] = []
        var harmonicOut: [TrackedSpectralBand] = []
        var transientOut: [TrackedSpectralBand] = []

        for band in rawBands {
            var harmonicNote: String?
            for anchor in persistentAnchors where abs(anchor.meanHz - band.meanHz) > 120.0 {
                // Only classify the weaker or secondary-winning mode as harmonic/subharmonic of the dominant persistent mode
                let anchorDominates = (anchor.primaryWins > band.primaryWins) ||
                    (anchor.primaryWins == band.primaryWins && anchor.meanAmpDB >= band.meanAmpDB)
                guard anchorDominates else { continue }

                let ratio = band.meanHz / max(1.0, anchor.meanHz)
                for mult in [2, 3, 4] {
                    if abs(ratio - Double(mult)) <= (0.042 * Double(mult)) {
                        harmonicNote = String(format: "%dx harmonic of %.0f Hz (ratio %.2f)", mult, anchor.meanHz, ratio)
                        break
                    }
                }
                if harmonicNote == nil {
                    for div in [2, 3] {
                        let target = 1.0 / Double(div)
                        if abs(ratio - target) <= (0.042 * target) {
                            harmonicNote = String(format: "1/%d subharmonic of %.0f Hz (ratio %.2f)", div, anchor.meanHz, ratio)
                            break
                        }
                    }
                }
                if harmonicNote != nil { break }
            }

            let isIsolated = (validCount >= 5) ? (band.presence <= 1 || band.fraction < 0.15) : (band.presence == 1 && validCount >= 3)
            let category: SpectralPeakBandCategory
            if harmonicNote != nil && !(band.primaryWins > validCount / 2 && band.fraction >= 0.75) {
                category = .likelyHarmonicOrSubharmonic
            } else if band.fraction >= 0.60 && band.cvPct <= 4.5 {
                category = .persistentPeak
            } else if isIsolated {
                category = .isolatedTransientPeak
            } else {
                category = .intermittentPeak
            }

            let tracked = TrackedSpectralBand(
                centerMeanHz: band.meanHz,
                centerSDHz: band.sdHz,
                minHz: band.minHz,
                maxHz: band.maxHz,
                cvPercent: band.cvPct,
                presenceCount: band.presence,
                validScanCount: validCount,
                primaryWinCount: band.primaryWins,
                meanAmplitudeDB: band.meanAmpDB,
                category: category,
                harmonicRelationNote: harmonicNote
            )

            switch category {
            case .persistentPeak:
                persistentOut.append(tracked)
            case .intermittentPeak:
                intermittentOut.append(tracked)
            case .likelyHarmonicOrSubharmonic:
                harmonicOut.append(tracked)
            case .isolatedTransientPeak:
                transientOut.append(tracked)
            }
        }

        let disposition: String
        if validCount < 2 {
            disposition = "INSUFFICIENT_VALID_ACQUISITIONS"
        } else if !persistentOut.isEmpty && pkCV <= 3.5 {
            disposition = "REPEATABLE_PERSISTENT_MODE"
        } else if persistentOut.count >= 1 && pkCV > 8.0 {
            disposition = "COMPETING_PEAK_REGIMES"
        } else {
            disposition = "UNSTABLE_SPECTRAL_SCATTER"
        }

        return RepeatabilityPeakStabilityReport(
            totalAcquisitions: items.count,
            validQualityAcquisitions: validCount,
            primaryPeakMeanHz: pkMean,
            primaryPeakSDHz: pkSD,
            primaryPeakCVPercent: pkCV,
            primaryPeakMinHz: pkMin,
            primaryPeakMaxHz: pkMax,
            persistentBands: persistentOut,
            intermittentBands: intermittentOut,
            harmonicOrSubharmonicBands: harmonicOut,
            isolatedTransientBands: transientOut,
            lowConfidenceNoisyScans: noisyEntries,
            stabilityDisposition: disposition
        )
    }

    private static func basicStats(_ values: [Double]) -> (mean: Double, sd: Double, min: Double, max: Double) {
        guard !values.isEmpty else { return (0, 0, 0, 0) }
        let n = Double(values.count)
        let mean = values.reduce(0.0, +) / n
        let variance = values.count > 1
            ? values.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) } / (n - 1.0)
            : 0.0
        return (mean, sqrt(max(0.0, variance)), values.min() ?? mean, values.max() ?? mean)
    }
}

/// Phase R2-B (`LA-R2-A-SANDBOX-REPORT-001`) continuity-preserving 4-mode vector tracker across multi-sweep bursts.
/// Purges `K_cond = 2` conditioning sweeps on calibration bursts, associates modal peaks via Hungarian minimum-cost
/// bipartite matching, and emits `mask_i = 0` (`frequenciesWithNaN[i] == .nan`) for any absent mode without zero-padding.
public enum BatchModalVectorTracker {
    public struct SweepModeObservation: Sendable, Equatable {
        public let freqHz: Double
        public let ampDB: Double
        public let qFactor: Double?
        public let alphaPerSec: Double?
        public let alphaDBPerSec: Double?
        public let alphaRSquared: Double?

        public init(
            freqHz: Double,
            ampDB: Double,
            qFactor: Double? = nil,
            alphaPerSec: Double? = nil,
            alphaDBPerSec: Double? = nil,
            alphaRSquared: Double? = nil
        ) {
            self.freqHz = freqHz
            self.ampDB = ampDB
            self.qFactor = qFactor
            self.alphaPerSec = alphaPerSec
            self.alphaDBPerSec = alphaDBPerSec
            self.alphaRSquared = alphaRSquared
        }
    }

    private struct ActiveTrack {
        let trackID: Int
        let birthSweep: Int
        let fInit: Double
        var lastSweep: Int
        var fHat: Double
        var vHat: Double
        var ampHat: Double
        var qHat: Double?
        var alphaHat: Double?
        var observations: [SweepModeObservation]
    }

    public static func aggregateSteadyStateModalVector(
        items: [ConsumerScanItem],
        purgeConditioningK2: Bool = true,
        persistenceFraction: Double = 0.65,
        allowNonLiquidSolid: Bool = false
    ) -> ModalVector4 {
        let ordered = items.sorted { ($0.batchScanIndex ?? 0) < ($1.batchScanIndex ?? 0) }
        let eligible = ordered.filter { item in
            guard item.status != .unclearScan && (allowNonLiquidSolid || item.status != .nonLiquidMaterial) else { return false }
            if purgeConditioningK2 && item.isConditioningCycle { return false }
            return true
        }
        guard !eligible.isEmpty else { return .emptyMasked }

        var sweepList: [(sweepIdx: Int, modes: [SweepModeObservation])] = []
        var slopes: [Double] = []
        var scatters: [Double] = []
        var latePreRolls: [Double] = []

        for (offset, item) in eligible.enumerated() {
            let sIdx = item.batchScanIndex ?? (offset + 1)
            guard let feat = item.measuredFeatures else { continue }
            latePreRolls.append(feat.latePreRollNoiseDBFS)
            if let mv = feat.modalVector {
                if let s = mv.spectralAttenuationSlopeDBPerKHz, s.isFinite { slopes.append(s) }
                if let sc = mv.bubbleScatter55to85DB, sc.isFinite { scatters.append(sc) }
                var cands: [SweepModeObservation] = []
                for k in 0..<4 where mv.validityMask[k] == 1 {
                    if let f = mv.frequenciesHz[k], f.isFinite {
                        let amp = k == 0
                            ? feat.primaryPeakAmplitudeDB
                            : (k - 1 < feat.secondaryPeakAmplitudesDB.count ? feat.secondaryPeakAmplitudesDB[k - 1] : feat.primaryPeakAmplitudeDB - 3.0)
                        cands.append(
                            SweepModeObservation(
                                freqHz: f,
                                ampDB: amp,
                                qFactor: mv.qValidityMask[k] == 1 ? mv.qualityFactorsQ[k] : nil,
                                alphaPerSec: mv.decayValidityMask[k] == 1 ? mv.decayAlphaPerSec[k] : nil,
                                alphaDBPerSec: mv.decayValidityMask[k] == 1 ? mv.decayDBPerSec[k] : nil,
                                alphaRSquared: mv.decayValidityMask[k] == 1 ? mv.decayRSquared[k] : nil
                            )
                        )
                    }
                }
                sweepList.append((sIdx, cands))
            } else {
                var cands = [SweepModeObservation(freqHz: item.measuredPeakHz, ampDB: feat.primaryPeakAmplitudeDB)]
                for (k, sf) in feat.secondaryPeaksHz.enumerated() where sf > 0 {
                    let sa = k < feat.secondaryPeakAmplitudesDB.count ? feat.secondaryPeakAmplitudesDB[k] : (feat.primaryPeakAmplitudeDB - 3.0)
                    cands.append(SweepModeObservation(freqHz: sf, ampDB: sa))
                }
                sweepList.append((sIdx, cands))
            }
        }

        return trackSweeps(
            sweeps: sweepList,
            persistenceFraction: persistenceFraction,
            medianSlope: median(slopes),
            medianScatter: median(scatters),
            medianLatePreRoll: median(latePreRolls) ?? -82.0
        )
    }

    public static func trackSweeps(
        sweeps: [(sweepIdx: Int, modes: [SweepModeObservation])],
        persistenceFraction: Double = 0.65,
        enableDriftVelocity: Bool = false,
        medianSlope: Double? = nil,
        medianScatter: Double? = nil,
        medianLatePreRoll: Double = -82.0
    ) -> ModalVector4 {
        guard !sweeps.isEmpty else { return .emptyMasked }
        var tracks: [ActiveTrack] = []
        var nextID = 1
        let unmatchedCost = 9.0

        for (sweepIdx, cands) in sweeps {
            if tracks.isEmpty {
                for c in cands.sorted(by: { $0.freqHz < $1.freqHz }) {
                    tracks.append(
                        ActiveTrack(
                            trackID: nextID,
                            birthSweep: sweepIdx,
                            fInit: c.freqHz,
                            lastSweep: sweepIdx,
                            fHat: c.freqHz,
                            vHat: 0.0,
                            ampHat: c.ampDB,
                            qHat: c.qFactor,
                            alphaHat: c.alphaPerSec,
                            observations: [c]
                        )
                    )
                    nextID += 1
                }
                continue
            }

            let nT = tracks.count
            let nC = cands.count
            var costMat = Array(repeating: Array(repeating: unmatchedCost, count: nC + nT), count: nT)

            for i in 0..<nT {
                let tr = tracks[i]
                let dt = Double(max(1, sweepIdx - tr.lastSweep))
                let fPred = tr.fHat + (enableDriftVelocity ? tr.vHat * dt : 0.0)
                let effSigmaF = 45.0 * sqrt(dt)
                let maxDisp = max(150.0 * sqrt(dt), 0.045 * tr.fHat)

                for j in 0..<nC {
                    let c = cands[j]
                    let df = abs(c.freqHz - fPred)
                    if df > maxDisp {
                        costMat[i][j] = 1e5
                        continue
                    }
                    var cost = (df / effSigmaF) * (df / effSigmaF)
                    let dAmp = (c.ampDB - tr.ampHat) / 6.0
                    cost += 0.35 * dAmp * dAmp
                    if let qc = c.qFactor, let qt = tr.qHat, qc > 0, qt > 0 {
                        let lq = log(qc / qt)
                        cost += 0.80 * lq * lq
                    }
                    if let ac = c.alphaPerSec, let at = tr.alphaHat, ac > 0, at > 0 {
                        let la = log(ac / at)
                        cost += 0.80 * la * la
                    }
                    costMat[i][j] = cost
                }
                costMat[i][nC + i] = unmatchedCost
            }

            let assignment = solveHungarian(costMatrix: costMat)
            var matchedCand = Set<Int>()
            for i in 0..<nT {
                let col = assignment[i]
                if col >= 0 && col < nC && costMat[i][col] < unmatchedCost {
                    matchedCand.insert(col)
                    let c = cands[col]
                    let dt = Double(max(1, sweepIdx - tracks[i].lastSweep))
                    let fPred = tracks[i].fHat + (enableDriftVelocity ? tracks[i].vHat * dt : 0.0)
                    let res = c.freqHz - fPred
                    if enableDriftVelocity {
                        if tracks[i].observations.count == 1 {
                            tracks[i].vHat = (c.freqHz - tracks[i].fHat) / dt
                            tracks[i].fHat = c.freqHz
                        } else {
                            tracks[i].fHat = fPred + 0.70 * res
                            tracks[i].vHat += 0.35 * (res / dt)
                        }
                    } else {
                        tracks[i].fHat = 0.35 * tracks[i].fHat + 0.65 * c.freqHz
                    }
                    tracks[i].ampHat = 0.5 * tracks[i].ampHat + 0.5 * c.ampDB
                    if let qc = c.qFactor { tracks[i].qHat = tracks[i].qHat.map { 0.5 * $0 + 0.5 * qc } ?? qc }
                    if let ac = c.alphaPerSec { tracks[i].alphaHat = tracks[i].alphaHat.map { 0.5 * $0 + 0.5 * ac } ?? ac }
                    tracks[i].lastSweep = sweepIdx
                    tracks[i].observations.append(c)
                }
            }

            for j in 0..<nC where !matchedCand.contains(j) {
                let c = cands[j]
                tracks.append(
                    ActiveTrack(
                        trackID: nextID,
                        birthSweep: sweepIdx,
                        fInit: c.freqHz,
                        lastSweep: sweepIdx,
                        fHat: c.freqHz,
                        vHat: 0.0,
                        ampHat: c.ampDB,
                        qHat: c.qFactor,
                        alphaHat: c.alphaPerSec,
                        observations: [c]
                    )
                )
                nextID += 1
            }
        }

        let minCount = max(1, Int(ceil(persistenceFraction * Double(sweeps.count))))
        let qualified = tracks.filter { $0.observations.count >= minCount }
        let topStrength = qualified.sorted {
            (median($0.observations.map(\.ampDB)) ?? -120.0) > (median($1.observations.map(\.ampDB)) ?? -120.0)
        }
        let selected = Array(topStrength.prefix(4)).sorted {
            if $0.birthSweep != $1.birthSweep { return $0.birthSweep < $1.birthSweep }
            return $0.fInit < $1.fInit
        }

        var fOut: [Double?] = [nil, nil, nil, nil]
        var fMask: [Int] = [0, 0, 0, 0]
        var qOut: [Double?] = [nil, nil, nil, nil]
        var qMask: [Int] = [0, 0, 0, 0]
        var aOut: [Double?] = [nil, nil, nil, nil]
        var aDBOut: [Double?] = [nil, nil, nil, nil]
        var aR2Out: [Double?] = [nil, nil, nil, nil]
        var aMask: [Int] = [0, 0, 0, 0]

        for (slot, tr) in selected.enumerated() where slot < 4 {
            if let fm = median(tr.observations.map(\.freqHz)) {
                fOut[slot] = fm
                fMask[slot] = 1
            }
            let qs = tr.observations.compactMap(\.qFactor).filter(\.isFinite)
            if let qm = median(qs) {
                qOut[slot] = qm
                qMask[slot] = 1
            }
            let alphas = tr.observations.compactMap(\.alphaPerSec).filter(\.isFinite)
            if let am = median(alphas) {
                aOut[slot] = am
                aDBOut[slot] = (20.0 / log(10.0)) * am
                aR2Out[slot] = median(tr.observations.compactMap(\.alphaRSquared).filter(\.isFinite))
                aMask[slot] = 1
            }
        }

        return ModalVector4(
            frequenciesHz: fOut,
            validityMask: fMask,
            qualityFactorsQ: qOut,
            qValidityMask: qMask,
            decayAlphaPerSec: aOut,
            decayDBPerSec: aDBOut,
            decayRSquared: aR2Out,
            decayValidityMask: aMask,
            spectralAttenuationSlopeDBPerKHz: medianSlope,
            bubbleScatter55to85DB: medianScatter,
            latePreRollNoiseDBFS: medianLatePreRoll
        )
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        let mid = s.count / 2
        return (s.count % 2 != 0) ? s[mid] : 0.5 * (s[mid - 1] + s[mid])
    }

    private static func solveHungarian(costMatrix: [[Double]]) -> [Int] {
        let nRows = costMatrix.count
        guard nRows > 0 else { return [] }
        let nCols = costMatrix[0].count
        let n = max(nRows, nCols)
        let padCost = 1e6
        var a = Array(repeating: Array(repeating: 0.0, count: n + 1), count: n + 1)
        for i in 1...n {
            for j in 1...n {
                a[i][j] = (i <= nRows && j <= nCols) ? costMatrix[i - 1][j - 1] : padCost
            }
        }
        var u = Array(repeating: 0.0, count: n + 1)
        var v = Array(repeating: 0.0, count: n + 1)
        var p = Array(repeating: 0, count: n + 1)
        var way = Array(repeating: 0, count: n + 1)

        for i in 1...n {
            p[0] = i
            var j0 = 0
            var minv = Array(repeating: Double.infinity, count: n + 1)
            var used = Array(repeating: false, count: n + 1)
            repeat {
                used[j0] = true
                let i0 = p[j0]
                var delta = Double.infinity
                var j1 = 0
                for j in 1...n where !used[j] {
                    let cur = a[i0][j] - u[i0] - v[j]
                    if cur < minv[j] {
                        minv[j] = cur
                        way[j] = j0
                    }
                    if minv[j] < delta {
                        delta = minv[j]
                        j1 = j
                    }
                }
                for j in 0...n {
                    if used[j] {
                        u[p[j]] += delta
                        v[j] -= delta
                    } else {
                        minv[j] -= delta
                    }
                }
                j0 = j1
            } while p[j0] != 0

            repeat {
                let j1 = way[j0]
                p[j0] = p[j1]
                j0 = j1
            } while j0 != 0
        }

        var rowToCol = Array(repeating: -1, count: nRows)
        for j in 1...nCols where p[j] >= 1 && p[j] <= nRows {
            rowToCol[p[j] - 1] = j - 1
        }
        return rowToCol
    }
}

/// Phase R2-C (`LA-R2-C-PLAN-001` Sec. 2.1): Steady-state (`Sweeps 3..20`, `K_cond = 2` purged) median feature aggregator
/// for one-tap 20x batch baseline calibration (`EMPTY_CONTAINER`, `H2O_DIST`, `SOLID_SURFACE`, or reference liquid standards).
public enum BatchSteadyStateFeatureAggregator {
    public struct AggregatedBatchBaseline: Sendable, Equatable {
        public let features: ExtractedConsumerFeatures
        public let geometryCondition: String?
        public let batchRunID: String?
        public let steadyStateSweepCount: Int
        public let featureStdDevs: [String: Double]
    }

    public static func aggregate(
        items: [ConsumerScanItem],
        targetID: String
    ) -> AggregatedBatchBaseline? {
        // Never drop dry Empty Container calibration sweeps if optical liquid heuristics tag the empty glass as non-liquid!
        let allowsNonLiquidOptics = (targetID == CalibratedAcousticPrototype.solidSurfaceTargetID)
            || (targetID == CalibratedAcousticPrototype.emptyContainerTargetID)
        let ordered = items.sorted { ($0.batchScanIndex ?? 0) < ($1.batchScanIndex ?? 0) }
        let strictValid = ordered.filter { item in
            guard let f = item.measuredFeatures, f.hasValidAcousticMeasurement, item.status != .unclearScan else { return false }
            if !allowsNonLiquidOptics && item.status == .nonLiquidMaterial { return false }
            return true
        }
        // Fallback: if all sweeps were flagged low-SNR (common on a dry Empty Cup at 3 inches)
        // yet valid finite acoustic features were extracted, still allow explicit user pairing!
        // Truly dropped/empty frames (measuredFeatures == nil, !hasValidAcousticMeasurement, or peak <= 0) remain rejected.
        let fallbackMeasured = ordered.filter { item in
            guard let f = item.measuredFeatures, f.hasValidAcousticMeasurement else { return false }
            return f.dominantPeakHz.isFinite && f.dominantPeakHz > 0.0
        }
        let validAll = strictValid.isEmpty ? fallbackMeasured : strictValid
        guard !validAll.isEmpty else { return nil }

        let purged = validAll.filter { !$0.isConditioningCycle }
        let steadyItems = purged.isEmpty ? validAll : purged
        let feats = steadyItems.compactMap(\.measuredFeatures)
        guard let first = feats.first else { return nil }

        func med(_ vals: [Double], fallback: Double = 0.0) -> Double {
            let finite = vals.filter(\.isFinite).sorted()
            guard !finite.isEmpty else { return fallback }
            let m = finite.count / 2
            return (finite.count % 2 != 0) ? finite[m] : 0.5 * (finite[m - 1] + finite[m])
        }

        let bandLen = first.subBandShapeDB.count
        var medBands = [Double](repeating: 0.0, count: bandLen)
        if bandLen > 0 {
            for k in 0..<bandLen {
                let col = feats.compactMap { k < $0.subBandShapeDB.count ? $0.subBandShapeDB[k] : nil }
                medBands[k] = med(col)
            }
        }

        let envLen = feats.compactMap(\.spectralEnvelopeDB).first?.count ?? 0
        var medEnvelope: [Double]? = nil
        if envLen >= 8 {
            let envs = feats.compactMap(\.spectralEnvelopeDB).filter { $0.count == envLen }
            if !envs.isEmpty {
                medEnvelope = (0..<envLen).map { k in
                    med(envs.map { $0[k] })
                }
            }
        }

        let steadyMV = BatchModalVectorTracker.aggregateSteadyStateModalVector(
            items: steadyItems,
            purgeConditioningK2: false,
            persistenceFraction: 0.50,
            allowNonLiquidSolid: allowsNonLiquidOptics
        )

        let aggPeakHz = med(feats.map(\.dominantPeakHz), fallback: first.dominantPeakHz)
        guard aggPeakHz.isFinite && aggPeakHz > 0.0 else { return nil }

        let aggFeatures = ExtractedConsumerFeatures(
            activeSNRDB: med(feats.map(\.activeSNRDB), fallback: first.activeSNRDB),
            activeRMSDBFS: med(feats.map(\.activeRMSDBFS), fallback: first.activeRMSDBFS),
            peakDBFS: med(feats.map(\.peakDBFS), fallback: first.peakDBFS),
            clippedSamples: 0,
            dominantPeakHz: aggPeakHz,
            primaryPeakAmplitudeDB: med(feats.map(\.primaryPeakAmplitudeDB), fallback: first.primaryPeakAmplitudeDB),
            secondaryPeaksHz: steadyMV.frequenciesHz.dropFirst().compactMap { $0 },
            secondaryPeakAmplitudesDB: first.secondaryPeakAmplitudesDB,
            spectralCentroidHz: med(feats.map(\.spectralCentroidHz), fallback: first.spectralCentroidHz),
            midToHighBandDB: med(feats.map(\.midToHighBandDB), fallback: first.midToHighBandDB),
            decaySlopeDBPerSec: med(feats.map(\.decaySlopeDBPerSec), fallback: first.decaySlopeDBPerSec),
            highFreqBubbleScatterDB: med(feats.map(\.highFreqBubbleScatterDB), fallback: first.highFreqBubbleScatterDB),
            spectralFlatness: med(feats.map(\.spectralFlatness), fallback: first.spectralFlatness),
            peakProminenceDB: med(feats.map(\.peakProminenceDB), fallback: first.peakProminenceDB),
            cavityMultipathDB: med(feats.map(\.cavityMultipathDB), fallback: first.cavityMultipathDB),
            subBandShapeDB: medBands,
            echoReturnDB: med(feats.map(\.echoReturnDB), fallback: first.echoReturnDB),
            echoRMSDBFS: med(feats.map(\.echoRMSDBFS), fallback: first.echoRMSDBFS),
            tailSNRDB: med(feats.map(\.tailSNRDB), fallback: first.tailSNRDB),
            alignmentOffsetSamples: first.alignmentOffsetSamples,
            echoArrivalDelayMs: med(feats.map(\.echoArrivalDelayMs), fallback: first.echoArrivalDelayMs),
            intraScanPersistenceRatio: med(feats.map(\.intraScanPersistenceRatio), fallback: first.intraScanPersistenceRatio),
            featureVectorChecksum: first.featureVectorChecksum,
            opticalCenterBrightness: med(feats.map(\.opticalCenterBrightness), fallback: first.opticalCenterBrightness),
            opticalInteriorContrast: med(feats.map(\.opticalInteriorContrast), fallback: first.opticalInteriorContrast),
            opticalRimContrast: med(feats.map(\.opticalRimContrast), fallback: first.opticalRimContrast),
            opticsLocked: feats.allSatisfy(\.opticsLocked),
            latePreRollNoiseDBFS: med(feats.map(\.latePreRollNoiseDBFS), fallback: first.latePreRollNoiseDBFS),
            preRollExcessHFDB: med(feats.map(\.preRollExcessHFDB), fallback: first.preRollExcessHFDB),
            modalVector: steadyMV,
            visionFeatures: first.visionFeatures,
            spectralEnvelopeDB: medEnvelope
        )

        let steadyFeatureMaps = feats.map { LSLSignatureLibraryEvaluator.canonicalFeatureMap(from: $0) }
        var measuredSDs: [String: Double] = [:]
        if steadyFeatureMaps.count > 1, let keys = steadyFeatureMaps.first?.keys {
            let n = Double(steadyFeatureMaps.count)
            for key in keys {
                let vals = steadyFeatureMaps.compactMap { $0[key] }.filter(\.isFinite)
                guard vals.count > 1 else { continue }
                let mean = vals.reduce(0.0, +) / n
                let variance = vals.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) } / Double(vals.count - 1)
                measuredSDs[key] = sqrt(max(0.0, variance))
            }
        }

        let geom = steadyItems.first?.geometryCondition
        let bID = steadyItems.first?.batchRunID
        return AggregatedBatchBaseline(
            features: aggFeatures,
            geometryCondition: geom,
            batchRunID: bID,
            steadyStateSweepCount: steadyItems.count,
            featureStdDevs: measuredSDs
        )
    }
}
