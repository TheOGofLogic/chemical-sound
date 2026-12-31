import Foundation

// LA-THERM-STAT-001 | Standalone Acoustic Thermometer Linear Estimator.
// Foundation-only inference & holdout-reporting module. Does NOT touch DSP, camera,
// frozen chemical validation policy, M2 peak-selection code, or Library persistence.
// Primary estimand: effective AIR-PATH temperature (°C), NOT liquid temperature.

public enum ThermalBasis: String, Codable, Equatable, Sendable {
    case none
    case referenceOnly
    case acousticRegression
}

public enum ThermalStatus: String, Codable, Equatable, Sendable {
    case estimatedWithinBaseline
    case provisional
    case insufficientEvidence
    case outOfDomain
    case conflict
}

public struct TemperatureObservation: Codable, Equatable, Sendable {
    public let valueC: Double
    public let standardUncertaintyC: Double
    public let source: String

    public init(valueC: Double, standardUncertaintyC: Double, source: String) {
        self.valueC = valueC
        self.standardUncertaintyC = standardUncertaintyC
        self.source = source
    }
}

public struct ThermalEstimate: Codable, Equatable, Sendable {
    public let estimatedTempC: Double?
    public let intervalLowC: Double?
    public let intervalHighC: Double?
    public let nominalCoverage: Double
    public let status: ThermalStatus
    public let basis: ThermalBasis
    public let reasons: [String]
    public let sources: [String]
    public let modelID: String?

    public init(
        estimatedTempC: Double?,
        intervalLowC: Double?,
        intervalHighC: Double?,
        nominalCoverage: Double,
        status: ThermalStatus,
        basis: ThermalBasis,
        reasons: [String],
        sources: [String],
        modelID: String?
    ) {
        self.estimatedTempC = estimatedTempC
        self.intervalLowC = intervalLowC
        self.intervalHighC = intervalHighC
        self.nominalCoverage = nominalCoverage
        self.status = status
        self.basis = basis
        self.reasons = reasons
        self.sources = sources
        self.modelID = modelID
    }
}

public struct LinearTemperatureModel: Codable, Equatable, Sendable {
    // Feature vector: [1, delayMS, distanceM, ambientC, humidityFraction]
    // Coefficients must be trained on independent, preregistered labeled records (never on Build 56's 6 captures).
    public let coefficients: [Double]
    public let residualSDC: Double
    public let modelID: String
    public let minFeatures: [Double]
    public let maxFeatures: [Double]

    public init(
        coefficients: [Double],
        residualSDC: Double,
        modelID: String,
        minFeatures: [Double],
        maxFeatures: [Double]
    ) {
        self.coefficients = coefficients
        self.residualSDC = residualSDC
        self.modelID = modelID
        self.minFeatures = minFeatures
        self.maxFeatures = maxFeatures
    }
}

public struct ThermalHoldoutCase: Codable, Equatable, Sendable {
    public let recordID: String
    public let roomLocation: String
    public let subgroup: String
    public let referenceAirTempC: Double
    public let estimate: ThermalEstimate

    public init(
        recordID: String,
        roomLocation: String,
        subgroup: String,
        referenceAirTempC: Double,
        estimate: ThermalEstimate
    ) {
        self.recordID = recordID
        self.roomLocation = roomLocation
        self.subgroup = subgroup
        self.referenceAirTempC = referenceAirTempC
        self.estimate = estimate
    }
}

public struct ThermalSubgroupMetrics: Codable, Equatable, Sendable {
    public let key: String
    public let totalCount: Int
    public let evaluatedCount: Int
    public let abstainedCount: Int
    public let meanAbsoluteErrorC: Double?
    public let meanSignedBiasC: Double?
    public let empiricalIntervalCoverage: Double?

    public init(
        key: String,
        totalCount: Int,
        evaluatedCount: Int,
        abstainedCount: Int,
        meanAbsoluteErrorC: Double?,
        meanSignedBiasC: Double?,
        empiricalIntervalCoverage: Double?
    ) {
        self.key = key
        self.totalCount = totalCount
        self.evaluatedCount = evaluatedCount
        self.abstainedCount = abstainedCount
        self.meanAbsoluteErrorC = meanAbsoluteErrorC
        self.meanSignedBiasC = meanSignedBiasC
        self.empiricalIntervalCoverage = empiricalIntervalCoverage
    }
}

public struct ThermalHoldoutReport: Codable, Equatable, Sendable {
    public let overall: ThermalSubgroupMetrics
    public let bySubgroup: [ThermalSubgroupMetrics]
    public let byRoomLocation: [ThermalSubgroupMetrics]

    public init(
        overall: ThermalSubgroupMetrics,
        bySubgroup: [ThermalSubgroupMetrics],
        byRoomLocation: [ThermalSubgroupMetrics]
    ) {
        self.overall = overall
        self.bySubgroup = bySubgroup
        self.byRoomLocation = byRoomLocation
    }
}

public enum ThermalLinearEstimator {
    private static let z95 = 1.959963984540054

    private static func valid(_ x: TemperatureObservation?) -> Bool {
        guard let x = x else { return false }
        return x.valueC.isFinite && x.standardUncertaintyC.isFinite &&
            x.standardUncertaintyC > 0 && !x.source.isEmpty
    }

    private static func result(
        _ mean: Double?,
        _ sd: Double?,
        _ basis: ThermalBasis,
        _ sources: [String],
        _ reasons: [String],
        _ baselineCenterC: Double?,
        _ baselineToleranceC: Double?,
        _ modelID: String? = nil
    ) -> ThermalEstimate {
        guard let m = mean, let s = sd, m.isFinite, s.isFinite, s > 0 else {
            return ThermalEstimate(
                estimatedTempC: nil,
                intervalLowC: nil,
                intervalHighC: nil,
                nominalCoverage: 0.95,
                status: .insufficientEvidence,
                basis: .none,
                reasons: reasons,
                sources: sources,
                modelID: modelID
            )
        }
        let lo = m - z95 * s
        let hi = m + z95 * s
        let approved = baselineCenterC != nil && baselineToleranceC != nil &&
            baselineCenterC!.isFinite && baselineToleranceC!.isFinite &&
            baselineToleranceC! > 0
        let inside = approved &&
            lo >= baselineCenterC! - baselineToleranceC! &&
            hi <= baselineCenterC! + baselineToleranceC!
        return ThermalEstimate(
            estimatedTempC: m,
            intervalLowC: lo,
            intervalHighC: hi,
            nominalCoverage: 0.95,
            status: inside ? .estimatedWithinBaseline : .provisional,
            basis: basis,
            reasons: reasons,
            sources: sources,
            modelID: modelID
        )
    }

    public static func referenceOnly(
        taylor: TemperatureObservation?,
        ambient: TemperatureObservation?,
        baselineCenterC: Double?,
        baselineToleranceC: Double?
    ) -> ThermalEstimate {
        let observations = [taylor, ambient].compactMap { $0 }.filter { valid($0) }
        guard !observations.isEmpty else {
            return result(nil, nil, .none, [], ["No valid reference"], baselineCenterC, baselineToleranceC)
        }
        let weights = observations.map { 1.0 / ($0.standardUncertaintyC * $0.standardUncertaintyC) }
        let total = weights.reduce(0.0, +)
        guard total.isFinite, total > 0 else {
            return result(nil, nil, .none, [], ["Invalid weights"], baselineCenterC, baselineToleranceC)
        }
        let mean = zip(observations, weights).reduce(0.0) { $0 + $1.0.valueC * $1.1 } / total
        // Inflate for spatial disagreement; not a substitute for calibration.
        let disagreement = observations.map { abs($0.valueC - mean) }.max() ?? 0.0
        let sd = hypot(sqrt(1.0 / total), disagreement)
        return result(
            mean,
            sd,
            .referenceOnly,
            observations.map { $0.source },
            ["Reference-only: indoor spatial gradients may remain"],
            baselineCenterC,
            baselineToleranceC
        )
    }

    public static func acoustic(
        model: LinearTemperatureModel?,
        delayMS: Double?,
        distanceM: Double?,
        ambientC: Double?,
        humidityFraction: Double?,
        validEcho: Bool,
        calibrationID: String?,
        baselineCenterC: Double?,
        baselineToleranceC: Double?
    ) -> ThermalEstimate {
        guard validEcho,
              let calID = calibrationID, !calID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let model = model,
              let delay = delayMS,
              let distance = distanceM,
              let ambient = ambientC,
              let humidity = humidityFraction else {
            return result(
                nil,
                nil,
                .none,
                [],
                ["Missing qualified acoustic features or calibration"],
                baselineCenterC,
                baselineToleranceC
            )
        }
        let features = [1.0, delay, distance, ambient, humidity]
        guard features.allSatisfy({ $0.isFinite }),
              distance > 0,
              (0.0...1.0).contains(humidity),
              model.coefficients.count == 5,
              model.coefficients.allSatisfy({ $0.isFinite }),
              model.minFeatures.count == 5,
              model.maxFeatures.count == 5,
              model.residualSDC.isFinite,
              model.residualSDC > 0 else {
            return result(
                nil,
                nil,
                .none,
                [],
                ["Invalid model or input"],
                baselineCenterC,
                baselineToleranceC
            )
        }
        guard (1..<5).allSatisfy({ i in
            features[i] >= model.minFeatures[i] && features[i] <= model.maxFeatures[i]
        }) else {
            return ThermalEstimate(
                estimatedTempC: nil,
                intervalLowC: nil,
                intervalHighC: nil,
                nominalCoverage: 0.95,
                status: .outOfDomain,
                basis: .none,
                reasons: ["Outside trained feature domain"],
                sources: [],
                modelID: model.modelID
            )
        }
        let predicted = zip(features, model.coefficients).reduce(0.0) { $0 + $1.0 * $1.1 }
        return result(
            predicted,
            model.residualSDC,
            .acousticRegression,
            ["qualified acoustic capture", "ambient context"],
            ["Interval provisional until independent coverage validation"],
            baselineCenterC,
            baselineToleranceC,
            model.modelID
        )
    }

    /// Computes read-only held-out coverage, error, bias, subgroup, and room-location metrics (T08).
    public static func evaluateHoldout(_ cases: [ThermalHoldoutCase]) -> ThermalHoldoutReport {
        func summarize(key: String, subset: [ThermalHoldoutCase]) -> ThermalSubgroupMetrics {
            var errors: [Double] = []
            var absErrors: [Double] = []
            var covered = 0
            for c in subset {
                guard c.referenceAirTempC.isFinite,
                      let est = c.estimate.estimatedTempC, est.isFinite,
                      let lo = c.estimate.intervalLowC, let hi = c.estimate.intervalHighC,
                      lo.isFinite, hi.isFinite else {
                    continue
                }
                let err = est - c.referenceAirTempC
                errors.append(err)
                absErrors.append(abs(err))
                if c.referenceAirTempC >= lo && c.referenceAirTempC <= hi {
                    covered += 1
                }
            }
            let evalCount = errors.count
            let abstCount = subset.count - evalCount
            let mae = evalCount > 0 ? absErrors.reduce(0.0, +) / Double(evalCount) : nil
            let bias = evalCount > 0 ? errors.reduce(0.0, +) / Double(evalCount) : nil
            let cov = evalCount > 0 ? Double(covered) / Double(evalCount) : nil
            return ThermalSubgroupMetrics(
                key: key,
                totalCount: subset.count,
                evaluatedCount: evalCount,
                abstainedCount: abstCount,
                meanAbsoluteErrorC: mae,
                meanSignedBiasC: bias,
                empiricalIntervalCoverage: cov
            )
        }

        let overall = summarize(key: "overall", subset: cases)
        let subgroups = Dictionary(grouping: cases, by: \.subgroup)
            .keys.sorted()
            .map { key in summarize(key: key, subset: cases.filter { $0.subgroup == key }) }
        let locations = Dictionary(grouping: cases, by: \.roomLocation)
            .keys.sorted()
            .map { key in summarize(key: key, subset: cases.filter { $0.roomLocation == key }) }

        return ThermalHoldoutReport(
            overall: overall,
            bySubgroup: subgroups,
            byRoomLocation: locations
        )
    }
}
