import Foundation

// LA-WAVE-REGRESSION-001 | Standalone Predictive Wave Thermal-Regression Inference.
// Foundation-only and read-only. Ranks predicted multiband wave responses conditioned on
// qualified liquid temperature; intentionally does NOT issue a chemical identity, alter
// frozen validation thresholds, mutate the Chemical Library, or touch M2 peak selection.

public struct WaveObservation: Codable, Equatable, Sendable {
    public let featureNames: [String]
    public let values: [Double]
    public let variances: [Double]
    public let validMask: [Bool]
    public let temperatureC: Double?
    public let temperatureVarianceC2: Double?
    public let thermalProvenance: String
    public let setupID: String
    public let captureID: String

    public init(
        featureNames: [String],
        values: [Double],
        variances: [Double],
        validMask: [Bool],
        temperatureC: Double?,
        temperatureVarianceC2: Double?,
        thermalProvenance: String,
        setupID: String,
        captureID: String
    ) {
        self.featureNames = featureNames
        self.values = values
        self.variances = variances
        self.validMask = validMask
        self.temperatureC = temperatureC
        self.temperatureVarianceC2 = temperatureVarianceC2
        self.thermalProvenance = thermalProvenance
        self.setupID = setupID
        self.captureID = captureID
    }
}

public struct LiquidWaveLinearProfile: Codable, Equatable, Sendable {
    public let liquidID: String
    public let setupID: String
    public let featureNames: [String]
    public let referenceTempC: Double
    public let minTempC: Double
    public let maxTempC: Double
    public let intercepts: [Double]
    public let slopesPerC: [Double]
    public let residualVariances: [Double]
    public let validated: Bool
    public let modelVersion: String

    public init(
        liquidID: String,
        setupID: String,
        featureNames: [String],
        referenceTempC: Double,
        minTempC: Double,
        maxTempC: Double,
        intercepts: [Double],
        slopesPerC: [Double],
        residualVariances: [Double],
        validated: Bool,
        modelVersion: String
    ) {
        self.liquidID = liquidID
        self.setupID = setupID
        self.featureNames = featureNames
        self.referenceTempC = referenceTempC
        self.minTempC = minTempC
        self.maxTempC = maxTempC
        self.intercepts = intercepts
        self.slopesPerC = slopesPerC
        self.residualVariances = residualVariances
        self.validated = validated
        self.modelVersion = modelVersion
    }
}

public struct WaveCandidateScore: Codable, Equatable, Sendable {
    public let liquidID: String
    public let score: Double
    public let featureCount: Int
    public let modelVersion: String

    public init(liquidID: String, score: Double, featureCount: Int, modelVersion: String) {
        self.liquidID = liquidID
        self.score = score
        self.featureCount = featureCount
        self.modelVersion = modelVersion
    }
}

public enum WaveRegressionResult: Codable, Equatable, Sendable {
    case ranked([WaveCandidateScore])
    case insufficientEvidence(String)
}

public enum WaveDecisionOutcome: Codable, Equatable, Sendable {
    case boundedCandidate(WaveCandidateScore)
    case abstain(reason: String, visualPrompt: String)
}

/// Quarantined provisional label record created by visual or user input (R08).
/// Never automatically enrolls in or activates any validated chemical library signature.
public struct ProvisionalVisualLabel: Codable, Equatable, Sendable {
    public let captureID: String
    public let proposedLabel: String
    public let provenance: String
    public let recordedAt: Date
    public let enrolledInClassifier: Bool

    public init(
        captureID: String,
        proposedLabel: String,
        provenance: String,
        recordedAt: Date
    ) {
        self.captureID = captureID
        self.proposedLabel = proposedLabel
        self.provenance = provenance
        self.recordedAt = recordedAt
        self.enrolledInClassifier = false
    }
}

public struct ProvisionalLabelQueue: Codable, Equatable, Sendable {
    public private(set) var items: [ProvisionalVisualLabel] = []

    public init(items: [ProvisionalVisualLabel] = []) {
        self.items = items
    }

    public mutating func enqueue(_ item: ProvisionalVisualLabel) {
        items.append(item)
    }
}

public struct WaveHoldoutRecord: Codable, Equatable, Sendable {
    public let captureID: String
    public let trueLiquidID: String
    public let outcome: WaveDecisionOutcome

    public init(captureID: String, trueLiquidID: String, outcome: WaveDecisionOutcome) {
        self.captureID = captureID
        self.trueLiquidID = trueLiquidID
        self.outcome = outcome
    }
}

public struct WaveHoldoutEvaluation: Codable, Equatable, Sendable {
    public let totalCount: Int
    public let predictedCount: Int
    public let correctCount: Int
    public let errorCount: Int
    public let abstainedCount: Int
    public let errorRateAmongPredicted: Double?
    public let abstentionRate: Double?
    public let empiricalFivePercentClaimSupported: Bool

    public init(
        totalCount: Int,
        predictedCount: Int,
        correctCount: Int,
        errorCount: Int,
        abstainedCount: Int,
        errorRateAmongPredicted: Double?,
        abstentionRate: Double?,
        empiricalFivePercentClaimSupported: Bool
    ) {
        self.totalCount = totalCount
        self.predictedCount = predictedCount
        self.correctCount = correctCount
        self.errorCount = errorCount
        self.abstainedCount = abstainedCount
        self.errorRateAmongPredicted = errorRateAmongPredicted
        self.abstentionRate = abstentionRate
        self.empiricalFivePercentClaimSupported = empiricalFivePercentClaimSupported
    }
}

public enum WaveThermalRegression {
    public static let visualConfirmationPrompt =
        "Acoustic evidence is inconclusive. Can I use the camera to check visible features?"

    public static func rank(
        _ scan: WaveObservation,
        profiles: [LiquidWaveLinearProfile],
        minimumValidFeatures: Int
    ) -> WaveRegressionResult {
        let n = scan.values.count
        guard n > 0,
              minimumValidFeatures > 0,
              scan.featureNames.count == n,
              scan.variances.count == n,
              scan.validMask.count == n,
              let t = scan.temperatureC, t.isFinite,
              let tv = scan.temperatureVarianceC2, tv.isFinite, tv >= 0,
              scan.thermalProvenance == "qualifiedLiquidTemperature" else {
            return .insufficientEvidence("No qualified thermal/feature context")
        }

        var scores: [WaveCandidateScore] = []
        for profile in profiles where profile.validated &&
            profile.setupID == scan.setupID &&
            t >= profile.minTempC && t <= profile.maxTempC {
            guard profile.featureNames == scan.featureNames,
                  profile.intercepts.count == n,
                  profile.slopesPerC.count == n,
                  profile.residualVariances.count == n else { continue }
            var total = 0.0
            var count = 0
            var invalid = false
            for j in 0..<n where scan.validMask[j] {
                let x = scan.values[j]
                let v = scan.variances[j]
                let a = profile.intercepts[j]
                let b = profile.slopesPerC[j]
                let r = profile.residualVariances[j]
                let denom = v + r + b * b * tv
                guard x.isFinite, v.isFinite, v >= 0,
                      a.isFinite, b.isFinite, r.isFinite, r >= 0,
                      denom.isFinite, denom > 0 else {
                    invalid = true
                    break
                }
                let predicted = a + b * (t - profile.referenceTempC)
                let z = (x - predicted) / sqrt(denom)
                guard z.isFinite else {
                    invalid = true
                    break
                }
                total += min(z * z, 100.0) // bounded outlier influence
                count += 1
            }
            if !invalid && count >= minimumValidFeatures && total.isFinite {
                scores.append(WaveCandidateScore(
                    liquidID: profile.liquidID,
                    score: total / Double(count),
                    featureCount: count,
                    modelVersion: profile.modelVersion
                ))
            }
        }
        guard !scores.isEmpty else {
            return .insufficientEvidence("No eligible validated profile")
        }
        scores.sort { $0.score < $1.score }
        return .ranked(scores) // Never infer identity from ranking alone.
    }

    /// Fail-closed decision wrapper over ranked scores: rejects unknown (high score) and
    /// overlapping competing classes (insufficient multiplicative ratio OR additive margin
    /// when both classes sit near score 0), requesting visual confirmation instead.
    /// Decision limits must be supplied explicitly by an approved prospective policy (never invented).
    public static func evaluateDecision(
        _ result: WaveRegressionResult,
        maxAcceptedScore: Double,
        minimumSeparationRatio: Double,
        minimumAdditiveMargin: Double = 0.50
    ) -> WaveDecisionOutcome {
        guard maxAcceptedScore.isFinite, maxAcceptedScore > 0,
              minimumSeparationRatio.isFinite, minimumSeparationRatio > 1.0,
              minimumAdditiveMargin.isFinite, minimumAdditiveMargin >= 0 else {
            return .abstain(reason: "INVALID_DECISION_BOUNDS", visualPrompt: visualConfirmationPrompt)
        }
        switch result {
        case .insufficientEvidence(let msg):
            return .abstain(reason: msg, visualPrompt: visualConfirmationPrompt)
        case .ranked(let candidates):
            guard let best = candidates.first else {
                return .abstain(reason: "NO_CANDIDATES", visualPrompt: visualConfirmationPrompt)
            }
            guard best.score <= maxAcceptedScore else {
                return .abstain(reason: "OUTSIDE_VALIDATED_DISTRIBUTION_UNKNOWN", visualPrompt: visualConfirmationPrompt)
            }
            if candidates.count > 1 {
                let runnerUp = candidates[1]
                let failsRatio = runnerUp.score < best.score * minimumSeparationRatio
                let failsMargin = (runnerUp.score - best.score) < minimumAdditiveMargin
                if failsRatio || failsMargin {
                    return .abstain(reason: "OVERLAPPING_CANDIDATE_DISTRIBUTIONS", visualPrompt: visualConfirmationPrompt)
                }
            }
            return .boundedCandidate(best)
        }
    }

    /// Computes read-only held-out error and abstention metrics without claiming a 5% guarantee (R09).
    public static func evaluateHoldout(_ records: [WaveHoldoutRecord]) -> WaveHoldoutEvaluation {
        var predicted = 0
        var correct = 0
        var abstained = 0
        for rec in records {
            switch rec.outcome {
            case .boundedCandidate(let cand):
                predicted += 1
                if cand.liquidID == rec.trueLiquidID {
                    correct += 1
                }
            case .abstain:
                abstained += 1
            }
        }
        let errors = predicted - correct
        let errRate = predicted > 0 ? Double(errors) / Double(predicted) : nil
        let abstRate = !records.isEmpty ? Double(abstained) / Double(records.count) : nil
        return WaveHoldoutEvaluation(
            totalCount: records.count,
            predictedCount: predicted,
            correctCount: correct,
            errorCount: errors,
            abstainedCount: abstained,
            errorRateAmongPredicted: errRate,
            abstentionRate: abstRate,
            empiricalFivePercentClaimSupported: false
        )
    }
}
