import Foundation

// MARK: - 5-State Temperature Insignia & Validated Thermal Compensation (`chemical-sound`)
// Scope Note:
// Build 12 echo-ranging logs (`Temperature range`) are treated strictly as experimental
// reference evidence motivating anchor-stability & fail-closed checks here; raw Build 12
// acoustic-ToF temperature estimation is NOT imported into this classification library.

/// Five-state measurement insignia communicating temperature reliability on scans and profiles.
/// Only `.valid` and `.compensated` permit temperature-dependent classification;
/// `.outOfRange`, `.unresolved`, and `.notCalibrated` MUST fail closed.
public enum TemperatureInsigniaState: String, Codable, Equatable, CaseIterable, Sendable {
    case valid = "VALID"
    case compensated = "COMPENSATED"
    case outOfRange = "OUT OF RANGE"
    case unresolved = "UNRESOLVED"
    case notCalibrated = "NOT CALIBRATED"

    /// Canonical status badge label (no decorative graphics).
    public var badgeText: String { rawValue }

    /// True strictly when temperature evidence supports temperature-dependent classification.
    public var allowsClassification: Bool {
        switch self {
        case .valid, .compensated:
            return true
        case .outOfRange, .unresolved, .notCalibrated:
            return false
        }
    }

    /// True when the classifier must fail closed rather than invent or extrapolate a thermal correction.
    public var failsClosed: Bool {
        !allowsClassification
    }
}

/// Validated thermal drift polynomial curve for one acoustic feature around `referenceTemperatureC`:
///   delta(T) = linearCoeffPerC * (T - T_ref) + quadraticCoeffPerC2 * (T - T_ref)^2
public struct ThermalFeatureCurve: Codable, Equatable, Sendable {
    public let linearCoeffPerC: Double
    public let quadraticCoeffPerC2: Double
    public let provenanceLabel: String

    private enum CodingKeys: String, CodingKey {
        case linearCoeffPerC = "linear_coeff_per_c"
        case quadraticCoeffPerC2 = "quadratic_coeff_per_c2"
        case provenanceLabel = "provenance_label"
    }

    public init(
        linearCoeffPerC: Double,
        quadraticCoeffPerC2: Double = 0.0,
        provenanceLabel: String = "CALIBRATED_EMPIRICAL"
    ) {
        self.linearCoeffPerC = linearCoeffPerC
        self.quadraticCoeffPerC2 = quadraticCoeffPerC2
        self.provenanceLabel = provenanceLabel
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.linearCoeffPerC = try c.decode(Double.self, forKey: .linearCoeffPerC)
        self.quadraticCoeffPerC2 = try c.decodeIfPresent(Double.self, forKey: .quadraticCoeffPerC2) ?? 0.0
        self.provenanceLabel = try c.decodeIfPresent(String.self, forKey: .provenanceLabel) ?? "CALIBRATED_EMPIRICAL"
    }

    public func delta(forTemperatureOffset deltaT: Double) -> Double? {
        guard deltaT.isFinite, linearCoeffPerC.isFinite, quadraticCoeffPerC2.isFinite else {
            return nil
        }
        let val = linearCoeffPerC * deltaT + quadraticCoeffPerC2 * deltaT * deltaT
        return val.isFinite ? val : nil
    }
}

/// Validated thermal calibration contract bound to a library entry, signature, or setup config.
public struct ThermalCompensationModel: Codable, Equatable, Sendable {
    public let isCalibrated: Bool
    public let calibrationID: String?
    public let calibrationAnchorID: String?
    public let anchorStable: Bool
    public let referenceTemperatureC: Double
    public let validatedMinTempC: Double
    public let validatedMaxTempC: Double
    public let maxConflictDeltaC: Double
    public let compensationDeadbandC: Double
    public let calibrationSampleCount: Int
    public let featureCurves: [String: ThermalFeatureCurve]

    private enum CodingKeys: String, CodingKey {
        case isCalibrated = "is_calibrated"
        case calibrationID = "calibration_id"
        case calibrationAnchorID = "calibration_anchor_id"
        case anchorStable = "anchor_stable"
        case referenceTemperatureC = "reference_temperature_c"
        case validatedMinTempC = "validated_min_temp_c"
        case validatedMaxTempC = "validated_max_temp_c"
        case maxConflictDeltaC = "max_conflict_delta_c"
        case compensationDeadbandC = "compensation_deadband_c"
        case calibrationSampleCount = "calibration_sample_count"
        case featureCurves = "feature_curves"
    }

    public init(
        isCalibrated: Bool,
        calibrationID: String? = nil,
        calibrationAnchorID: String? = nil,
        anchorStable: Bool = true,
        referenceTemperatureC: Double = 22.0,
        validatedMinTempC: Double = 18.0,
        validatedMaxTempC: Double = 28.0,
        maxConflictDeltaC: Double = 2.5,
        compensationDeadbandC: Double = 0.25,
        calibrationSampleCount: Int = 0,
        featureCurves: [String: ThermalFeatureCurve] = [:]
    ) {
        self.isCalibrated = isCalibrated
        self.calibrationID = calibrationID
        self.calibrationAnchorID = calibrationAnchorID
        self.anchorStable = anchorStable
        self.referenceTemperatureC = referenceTemperatureC
        self.validatedMinTempC = validatedMinTempC
        self.validatedMaxTempC = validatedMaxTempC
        self.maxConflictDeltaC = maxConflictDeltaC
        self.compensationDeadbandC = compensationDeadbandC
        self.calibrationSampleCount = calibrationSampleCount
        self.featureCurves = featureCurves
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.isCalibrated = try c.decode(Bool.self, forKey: .isCalibrated)
        self.calibrationID = try c.decodeIfPresent(String.self, forKey: .calibrationID)
        self.calibrationAnchorID = try c.decodeIfPresent(String.self, forKey: .calibrationAnchorID)
        self.anchorStable = try c.decodeIfPresent(Bool.self, forKey: .anchorStable) ?? true
        self.referenceTemperatureC = try c.decode(Double.self, forKey: .referenceTemperatureC)
        self.validatedMinTempC = try c.decode(Double.self, forKey: .validatedMinTempC)
        self.validatedMaxTempC = try c.decode(Double.self, forKey: .validatedMaxTempC)
        self.maxConflictDeltaC = try c.decodeIfPresent(Double.self, forKey: .maxConflictDeltaC) ?? 2.5
        self.compensationDeadbandC = try c.decodeIfPresent(Double.self, forKey: .compensationDeadbandC) ?? 0.25
        self.calibrationSampleCount = try c.decodeIfPresent(Int.self, forKey: .calibrationSampleCount) ?? 0
        self.featureCurves = try c.decodeIfPresent([String: ThermalFeatureCurve].self, forKey: .featureCurves) ?? [:]
    }

    /// True strictly when the temperature calibration record is structurally complete and valid.
    public var hasValidCalibrationStructure: Bool {
        guard isCalibrated,
              referenceTemperatureC.isFinite,
              validatedMinTempC.isFinite,
              validatedMaxTempC.isFinite,
              validatedMinTempC < validatedMaxTempC,
              maxConflictDeltaC.isFinite && maxConflictDeltaC > 0.0,
              compensationDeadbandC.isFinite && compensationDeadbandC >= 0.0,
              calibrationSampleCount > 0 else {
            return false
        }
        return referenceTemperatureC >= validatedMinTempC && referenceTemperatureC <= validatedMaxTempC
    }
}

/// Temperature evidence observed for an individual measurement event.
public struct ThermalEvidenceInput: Codable, Equatable, Sendable {
    public let primaryTemperatureC: Double?
    public let secondaryTemperatureC: Double?
    public let anchorStable: Bool
    public let hasConflictingEvidence: Bool

    public init(
        primaryTemperatureC: Double? = nil,
        secondaryTemperatureC: Double? = nil,
        anchorStable: Bool = true,
        hasConflictingEvidence: Bool = false
    ) {
        self.primaryTemperatureC = primaryTemperatureC
        self.secondaryTemperatureC = secondaryTemperatureC
        self.anchorStable = anchorStable
        self.hasConflictingEvidence = hasConflictingEvidence
    }
}

/// Complete replayable Temperature Insignia decision record (`Library.docx` provenance contract).
public struct TemperatureInsigniaAssessment: Codable, Equatable, Sendable {
    public let state: TemperatureInsigniaState
    public let badgeText: String
    public let allowsClassification: Bool
    public let failsClosed: Bool
    public let measuredTemperatureC: Double?
    public let referenceTemperatureC: Double?
    public let validatedRangeC: [Double]?
    public let temperatureOffsetC: Double?
    public let appliedCorrectionsByFeature: [String: Double]
    public let reasonCodes: [String]
    public let statusSummary: String

    private enum CodingKeys: String, CodingKey {
        case state
        case badgeText = "badge_text"
        case allowsClassification = "allows_classification"
        case failsClosed = "fails_closed"
        case measuredTemperatureC = "measured_temperature_c"
        case referenceTemperatureC = "reference_temperature_c"
        case validatedRangeC = "validated_range_c"
        case temperatureOffsetC = "temperature_offset_c"
        case appliedCorrectionsByFeature = "applied_corrections_by_feature"
        case reasonCodes = "reason_codes"
        case statusSummary = "status_summary"
    }

    public init(
        state: TemperatureInsigniaState,
        measuredTemperatureC: Double? = nil,
        referenceTemperatureC: Double? = nil,
        validatedRangeC: [Double]? = nil,
        temperatureOffsetC: Double? = nil,
        appliedCorrectionsByFeature: [String: Double] = [:],
        reasonCodes: [String] = [],
        statusSummary: String
    ) {
        self.state = state
        self.badgeText = state.badgeText
        self.allowsClassification = state.allowsClassification
        self.failsClosed = state.failsClosed
        self.measuredTemperatureC = measuredTemperatureC
        self.referenceTemperatureC = referenceTemperatureC
        self.validatedRangeC = validatedRangeC
        self.temperatureOffsetC = temperatureOffsetC
        self.appliedCorrectionsByFeature = appliedCorrectionsByFeature
        self.reasonCodes = reasonCodes
        self.statusSummary = statusSummary
    }

    /// Shifts a base class mean vector using validated thermal corrections.
    /// When the insignia fails closed, returns nil so no invented adjustment is ever used.
    public func compensatedMeanVector(
        featureNames: [String],
        baseMeanVector: [Double]
    ) -> [Double]? {
        guard allowsClassification, featureNames.count == baseMeanVector.count else {
            return nil
        }
        guard state == .compensated, !appliedCorrectionsByFeature.isEmpty else {
            return baseMeanVector
        }
        var adjusted = baseMeanVector
        for i in 0..<featureNames.count {
            if let delta = appliedCorrectionsByFeature[featureNames[i]] {
                guard delta.isFinite else { return nil }
                adjusted[i] += delta
            }
        }
        return adjusted
    }
}

/// Deterministic 5-state evaluator enforcing fail-closed thermal boundaries.
public enum TemperatureInsigniaEvaluator {

    public static func assess(
        evidence: ThermalEvidenceInput,
        model: ThermalCompensationModel?
    ) -> TemperatureInsigniaAssessment {
        let rangeArray: [Double]? = model.map { [$0.validatedMinTempC, $0.validatedMaxTempC] }

        // 1. NOT CALIBRATED: Temperature path lacks a valid calibration.
        guard let model, model.hasValidCalibrationStructure else {
            return TemperatureInsigniaAssessment(
                state: .notCalibrated,
                measuredTemperatureC: evidence.primaryTemperatureC,
                referenceTemperatureC: model?.referenceTemperatureC,
                validatedRangeC: rangeArray,
                temperatureOffsetC: nil,
                appliedCorrectionsByFeature: [:],
                reasonCodes: ["TEMPERATURE_PATH_NOT_CALIBRATED"],
                statusSummary: "Temperature path lacks a valid calibration; failing closed without invented correction."
            )
        }

        // 2. UNRESOLVED: Anchor instability, conflicting thermal sensors, or missing/non-finite reading.
        if !model.anchorStable || !evidence.anchorStable {
            return TemperatureInsigniaAssessment(
                state: .unresolved,
                measuredTemperatureC: evidence.primaryTemperatureC,
                referenceTemperatureC: model.referenceTemperatureC,
                validatedRangeC: [model.validatedMinTempC, model.validatedMaxTempC],
                temperatureOffsetC: nil,
                appliedCorrectionsByFeature: [:],
                reasonCodes: ["TEMPERATURE_ANCHOR_UNSTABLE"],
                statusSummary: "Thermal calibration anchor is unstable; classification failed closed."
            )
        }

        if evidence.hasConflictingEvidence {
            return TemperatureInsigniaAssessment(
                state: .unresolved,
                measuredTemperatureC: evidence.primaryTemperatureC,
                referenceTemperatureC: model.referenceTemperatureC,
                validatedRangeC: [model.validatedMinTempC, model.validatedMaxTempC],
                temperatureOffsetC: nil,
                appliedCorrectionsByFeature: [:],
                reasonCodes: ["TEMPERATURE_EVIDENCE_CONFLICT"],
                statusSummary: "Conflicting thermal evidence detected; classification failed closed."
            )
        }

        guard let primaryT = evidence.primaryTemperatureC else {
            return TemperatureInsigniaAssessment(
                state: .unresolved,
                measuredTemperatureC: nil,
                referenceTemperatureC: model.referenceTemperatureC,
                validatedRangeC: [model.validatedMinTempC, model.validatedMaxTempC],
                temperatureOffsetC: nil,
                appliedCorrectionsByFeature: [:],
                reasonCodes: ["TEMPERATURE_EVIDENCE_MISSING"],
                statusSummary: "No temperature measurement available for calibrated thermal path; failed closed."
            )
        }

        guard primaryT.isFinite else {
            return TemperatureInsigniaAssessment(
                state: .unresolved,
                measuredTemperatureC: nil,
                referenceTemperatureC: model.referenceTemperatureC,
                validatedRangeC: [model.validatedMinTempC, model.validatedMaxTempC],
                temperatureOffsetC: nil,
                appliedCorrectionsByFeature: [:],
                reasonCodes: ["TEMPERATURE_NON_FINITE"],
                statusSummary: "Temperature input is non-finite; failed closed."
            )
        }

        if let secondaryT = evidence.secondaryTemperatureC {
            if !secondaryT.isFinite || abs(primaryT - secondaryT) > model.maxConflictDeltaC {
                return TemperatureInsigniaAssessment(
                    state: .unresolved,
                    measuredTemperatureC: primaryT,
                    referenceTemperatureC: model.referenceTemperatureC,
                    validatedRangeC: [model.validatedMinTempC, model.validatedMaxTempC],
                    temperatureOffsetC: nil,
                    appliedCorrectionsByFeature: [:],
                    reasonCodes: ["TEMPERATURE_SENSOR_DISAGREEMENT"],
                    statusSummary: "Primary and secondary temperature readings conflict beyond tolerance; failed closed."
                )
            }
        }

        // 3. OUT OF RANGE: Temperature outside validated profile bounds [validatedMinTempC, validatedMaxTempC].
        if primaryT < model.validatedMinTempC || primaryT > model.validatedMaxTempC {
            return TemperatureInsigniaAssessment(
                state: .outOfRange,
                measuredTemperatureC: primaryT,
                referenceTemperatureC: model.referenceTemperatureC,
                validatedRangeC: [model.validatedMinTempC, model.validatedMaxTempC],
                temperatureOffsetC: nil,
                appliedCorrectionsByFeature: [:],
                reasonCodes: [
                    String(
                        format: "TEMPERATURE_OUT_OF_RANGE: %.2f C not in [%.2f, %.2f] C",
                        primaryT,
                        model.validatedMinTempC,
                        model.validatedMaxTempC
                    )
                ],
                statusSummary: String(
                    format: "Temperature %.1f °C is outside validated range [%.1f, %.1f] °C; failed closed.",
                    primaryT,
                    model.validatedMinTempC,
                    model.validatedMaxTempC
                )
            )
        }

        // 4. COMPENSATED vs VALID within calibrated operating range.
        let offsetC = primaryT - model.referenceTemperatureC
        if !model.featureCurves.isEmpty && abs(offsetC) >= model.compensationDeadbandC {
            var applied: [String: Double] = [:]
            for (featureName, curve) in model.featureCurves {
                guard let delta = curve.delta(forTemperatureOffset: offsetC) else {
                    return TemperatureInsigniaAssessment(
                        state: .unresolved,
                        measuredTemperatureC: primaryT,
                        referenceTemperatureC: model.referenceTemperatureC,
                        validatedRangeC: [model.validatedMinTempC, model.validatedMaxTempC],
                        temperatureOffsetC: nil,
                        appliedCorrectionsByFeature: [:],
                        reasonCodes: ["THERMAL_CURVE_NON_FINITE"],
                        statusSummary: "Thermal correction curve produced non-finite value; failed closed."
                    )
                }
                if abs(delta) > 1e-12 {
                    applied[featureName] = delta
                }
            }
            if !applied.isEmpty {
                return TemperatureInsigniaAssessment(
                    state: .compensated,
                    measuredTemperatureC: primaryT,
                    referenceTemperatureC: model.referenceTemperatureC,
                    validatedRangeC: [model.validatedMinTempC, model.validatedMaxTempC],
                    temperatureOffsetC: offsetC,
                    appliedCorrectionsByFeature: applied,
                    reasonCodes: ["TEMPERATURE_COMPENSATION_APPLIED"],
                    statusSummary: String(
                        format: "Validated thermal compensation applied for %.1f °C (ΔT = %+.2f °C across %d feature(s)).",
                        primaryT,
                        offsetC,
                        applied.count
                    )
                )
            }
        }

        return TemperatureInsigniaAssessment(
            state: .valid,
            measuredTemperatureC: primaryT,
            referenceTemperatureC: model.referenceTemperatureC,
            validatedRangeC: [model.validatedMinTempC, model.validatedMaxTempC],
            temperatureOffsetC: offsetC,
            appliedCorrectionsByFeature: [:],
            reasonCodes: ["TEMPERATURE_WITHIN_VALIDATED_RANGE"],
            statusSummary: String(
                format: "Temperature %.1f °C is within validated range [%.1f, %.1f] °C; compensation applicable.",
                primaryT,
                model.validatedMinTempC,
                model.validatedMaxTempC
            )
        )
    }

    /// Evaluates a passive configuration when only operating bounds exist without a calibrated thermal curve.
    /// Explicitly reports `.notCalibrated` unless calibration is valid, or `.outOfRange` / `.unresolved` when violated.
    public static func assessPassiveBounds(
        temperatureC: Double?,
        secondaryTemperatureC: Double? = nil,
        anchorStable: Bool = true,
        hasConflictingEvidence: Bool = false,
        minTempC: Double?,
        maxTempC: Double?
    ) -> TemperatureInsigniaAssessment {
        let range: [Double]? = {
            if let lo = minTempC, let hi = maxTempC, lo.isFinite, hi.isFinite {
                return [lo, hi]
            }
            return nil
        }()
        if !anchorStable || hasConflictingEvidence {
            return TemperatureInsigniaAssessment(
                state: .unresolved,
                measuredTemperatureC: temperatureC,
                validatedRangeC: range,
                reasonCodes: [!anchorStable ? "TEMPERATURE_ANCHOR_UNSTABLE" : "TEMPERATURE_EVIDENCE_CONFLICT"],
                statusSummary: "Thermal evidence is unstable or conflicting; failed closed."
            )
        }
        if let t = temperatureC {
            if !t.isFinite {
                return TemperatureInsigniaAssessment(
                    state: .unresolved,
                    measuredTemperatureC: nil,
                    validatedRangeC: range,
                    reasonCodes: ["TEMPERATURE_NON_FINITE"],
                    statusSummary: "Temperature input is non-finite."
                )
            }
            if let t2 = secondaryTemperatureC, !t2.isFinite || abs(t - t2) > 2.5 {
                return TemperatureInsigniaAssessment(
                    state: .unresolved,
                    measuredTemperatureC: t,
                    validatedRangeC: range,
                    reasonCodes: ["TEMPERATURE_SENSOR_DISAGREEMENT"],
                    statusSummary: "Primary and secondary temperatures conflict."
                )
            }
            if let lo = minTempC, let hi = maxTempC, lo.isFinite, hi.isFinite, (t < lo || t > hi) {
                return TemperatureInsigniaAssessment(
                    state: .outOfRange,
                    measuredTemperatureC: t,
                    validatedRangeC: [lo, hi],
                    reasonCodes: [String(format: "TEMPERATURE_OUT_OF_RANGE: %.2f C not in [%.2f, %.2f] C", t, lo, hi)],
                    statusSummary: String(format: "Temperature %.1f °C is outside bounds [%.1f, %.1f] °C.", t, lo, hi)
                )
            }
        }
        return TemperatureInsigniaAssessment(
            state: .notCalibrated,
            measuredTemperatureC: temperatureC,
            validatedRangeC: range,
            reasonCodes: ["TEMPERATURE_PATH_NOT_CALIBRATED"],
            statusSummary: "No calibrated thermal compensation curve is bound to this profile."
        )
    }
}

// MARK: - Library.docx Guard Mode & Replayable Threshold Snapshots

/// Guard Mode comparison verdict between a test sample burst and an active reference profile.
public enum LibraryGuardComparisonStatus: String, Codable, Equatable, Sendable {
    case consistentWithReference = "CONSISTENT_WITH_REFERENCE"
    case significantChangeDetected = "SIGNIFICANT_CHANGE_DETECTED"
    case inconclusive = "INCONCLUSIVE"
    case invalidMeasurement = "INVALID_MEASUREMENT"
}

/// Replayable snapshot of thresholds applied when evaluating a scan or library batch (`Library.docx`).
public struct AppliedLibraryThresholds: Codable, Equatable, Sendable {
    public let thresholdVersion: String
    public let minimumSNRDB: Double
    public let maximumClippingFraction: Double
    public let minimumQualityValidReadings: Int
    public let maximumOutlierFraction: Double
    public let enforceTemperatureInsignia: Bool

    public init(
        thresholdVersion: String = "LA-TH-1.0",
        minimumSNRDB: Double = 15.0,
        maximumClippingFraction: Double = 0.001,
        minimumQualityValidReadings: Int = 8,
        maximumOutlierFraction: Double = 0.20,
        enforceTemperatureInsignia: Bool = true
    ) {
        self.thresholdVersion = thresholdVersion
        self.minimumSNRDB = minimumSNRDB
        self.maximumClippingFraction = maximumClippingFraction
        self.minimumQualityValidReadings = minimumQualityValidReadings
        self.maximumOutlierFraction = maximumOutlierFraction
        self.enforceTemperatureInsignia = enforceTemperatureInsignia
    }
}
