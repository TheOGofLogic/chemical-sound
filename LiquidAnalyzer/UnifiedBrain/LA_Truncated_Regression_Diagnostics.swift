import Foundation

// LA-TRUNCATED-REG-001 | Post-Clipping Statistical Estimators & Diagnostics for Acoustic Distance / Temperature Regression
//
// Addresses truncation bias, censoring bias, and restriction-of-range variance inflation caused by hard ToF gating [L, U]:
//   1. Truncated Normal Maximum Likelihood Estimator (MLE) when out-of-gate waves are discarded.
//   2. Tobit Censored Likelihood Estimator when clipped waves are pinned to gate boundaries L / U.
//   3. Inverse-Probability / SNR Weighted Least Squares (WLS) + F-test against dry-air baseline slope.
//   4. Four Exact Post-Clipping Diagnostics (never relying on R^2 alone):
//        - Residual-vs.-Fitted Quadratic Curvature (RESET) + Funnel Heteroscedasticity check
//        - Boundary-Proximity Edge Clustering check (truncated standardized residuals)
//        - Gate-Perturbation Slope Stability (±1.5%, ±2.0%, ±2.5%) vs Leave-One-Out Jackknife CI
//        - Out-of-Sample Dry-Air Holdout Mean Bias Error (MBE) & Zero-Mean t-Test
//
// Pure additive statistical module — preserves all frozen scientific files untouched.

public enum LANormalMath {
    private static let invSqrt2Pi = 1.0 / sqrt(2.0 * Double.pi)
    private static let invSqrt2 = 1.0 / sqrt(2.0)

    /// Standard normal PDF phi(z).
    public static func pdf(_ z: Double) -> Double {
        invSqrt2Pi * exp(-0.5 * z * z)
    }

    /// Standard normal CDF Phi(z) via erfc.
    public static func cdf(_ z: Double) -> Double {
        0.5 * erfc(-z * invSqrt2)
    }

    /// Log of standard normal PDF, numerically safe.
    public static func logPDF(_ z: Double) -> Double {
        -0.5 * log(2.0 * Double.pi) - 0.5 * z * z
    }

    /// Numerically stable log(Phi(z)).
    public static func logCDF(_ z: Double) -> Double {
        let p = cdf(z)
        if p > 1e-300 { return log(p) }
        // Asymptotic expansion for extreme negative tail
        return logPDF(z) - log(max(1.0, abs(z)))
    }

    /// Numerically stable log(1 - Phi(z)) = log(Phi(-z)).
    public static func logUpperTail(_ z: Double) -> Double {
        logCDF(-z)
    }
}

// MARK: - Observation & Fit Models

public struct LAGatedObservation: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let lowerBound: Double
    public let upperBound: Double
    public let weight: Double

    public init(x: Double, y: Double, lowerBound: Double, upperBound: Double, weight: Double = 1.0) {
        self.x = x
        self.y = y
        self.lowerBound = lowerBound
        self.upperBound = upperBound
        self.weight = max(1e-6, weight)
    }
}

public enum LATobitCensoringKind: String, Codable, Equatable, Sendable {
    case uncensored
    case leftCensoredAtLower
    case rightCensoredAtUpper
}

public struct LATobitObservation: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let lowerBound: Double
    public let upperBound: Double
    public let censoring: LATobitCensoringKind

    public init(x: Double, y: Double, lowerBound: Double, upperBound: Double, censoring: LATobitCensoringKind) {
        self.x = x
        self.y = y
        self.lowerBound = lowerBound
        self.upperBound = upperBound
        self.censoring = censoring
    }
}

public struct LATruncatedRegressionEstimate: Codable, Equatable, Sendable {
    public let beta0: Double
    public let beta1: Double
    public let sigma: Double
    public let logLikelihood: Double
    public let sampleCount: Int
    public let olsBeta0: Double
    public let olsBeta1: Double
    public let estimatorName: String

    public func predict(_ x: Double) -> Double {
        beta0 + beta1 * x
    }
}

public struct LAWLSBaselineComparison: Codable, Equatable, Sendable {
    public let wlsBeta0: Double
    public let wlsBeta1: Double
    public let wlsSlopeStdError: Double
    public let baselineSlope: Double
    public let fStatistic: Double
    public let consistentWithBaseline: Bool
    public let sampleCount: Int
}

public struct LARESETCurvatureDiagnostic: Codable, Equatable, Sendable {
    public let quadraticCoeff: Double
    public let quadraticTStat: Double
    public let hasSignificantCurvature: Bool
    public let funnelSlopeTStat: Double
    public let hasSignificantHeteroscedasticity: Bool
}

public struct LABoundaryProximityDiagnostic: Codable, Equatable, Sendable {
    public let edgeFraction: Double
    public let maxAbsStandardizedResidual: Double
    public let boundaryClusteringDetected: Bool
}

public struct LAGatePerturbationDiagnostic: Codable, Equatable, Sendable {
    public let slopeAt1_5Pct: Double?
    public let slopeAt2_0Pct: Double
    public let slopeAt2_5Pct: Double?
    public let jackknifeSlopeSE: Double
    public let maxSlopeShiftAcrossGates: Double
    public let isGateStable: Bool
}

public struct LAHoldoutBiasDiagnostic: Codable, Equatable, Sendable {
    public let sampleCount: Int
    public let meanBiasError: Double
    public let stdError: Double
    public let tStatistic: Double
    public let zeroMeanBiasPassed: Bool
}

public struct LAPostClippingDiagnosticSuiteReport: Codable, Equatable, Sendable {
    public let estimate: LATruncatedRegressionEstimate
    public let resetDiagnostic: LARESETCurvatureDiagnostic
    public let boundaryDiagnostic: LABoundaryProximityDiagnostic
    public let gatePerturbation: LAGatePerturbationDiagnostic?
    public let holdoutBias: LAHoldoutBiasDiagnostic?

    public var overallLinearProgressionValid: Bool {
        !resetDiagnostic.hasSignificantCurvature
            && !resetDiagnostic.hasSignificantHeteroscedasticity
            && !boundaryDiagnostic.boundaryClusteringDetected
            && (gatePerturbation?.isGateStable ?? true)
            && (holdoutBias?.zeroMeanBiasPassed ?? true)
    }
}

// MARK: - Statistical Engine

public enum LATruncatedRegressionEngine {

    // MARK: Basic OLS Helper

    public static func fitOLS(xs: [Double], ys: [Double]) -> (beta0: Double, beta1: Double, sigma: Double)? {
        let n = min(xs.count, ys.count)
        guard n >= 2 else { return nil }
        let dn = Double(n)
        let mx = xs.prefix(n).reduce(0.0, +) / dn
        let my = ys.prefix(n).reduce(0.0, +) / dn
        var sxx = 0.0
        var sxy = 0.0
        for i in 0..<n {
            let dx = xs[i] - mx
            sxx += dx * dx
            sxy += dx * (ys[i] - my)
        }
        guard sxx > 1e-12 else { return nil }
        let b1 = sxy / sxx
        let b0 = my - b1 * mx
        var sse = 0.0
        for i in 0..<n {
            let r = ys[i] - (b0 + b1 * xs[i])
            sse += r * r
        }
        let sigma = sqrt(max(1e-12, sse / max(1.0, dn - 2.0)))
        return (b0, b1, sigma)
    }

    // MARK: A. Truncated Normal MLE (Deleted Out-of-Gate Observations)

    /// Maximizes sum log [ (1/sigma) * phi((y_i - mu_i)/sigma) / (Phi((U_i - mu_i)/sigma) - Phi((L_i - mu_i)/sigma)) ]
    /// using standardized x coordinates and deterministic Nelder-Mead simplex optimization.
    public static func fitTruncatedNormalMLE(observations: [LAGatedObservation]) -> LATruncatedRegressionEstimate? {
        let kept = observations.filter { $0.y >= $0.lowerBound && $0.y <= $0.upperBound && $0.upperBound > $0.lowerBound }
        guard kept.count >= 4 else { return nil }

        let xs = kept.map(\.x)
        let ys = kept.map(\.y)
        guard let ols = fitOLS(xs: xs, ys: ys) else { return nil }

        let dn = Double(kept.count)
        let xMean = xs.reduce(0.0, +) / dn
        let xStd = max(1e-6, sqrt(xs.map { pow($0 - xMean, 2) }.reduce(0.0, +) / dn))
        let zxs = xs.map { ($0 - xMean) / xStd }

        // Initial params in standardized x-space: y = a0 + a1 * zx, sigma = exp(logS)
        let a0Init = ols.beta0 + ols.beta1 * xMean
        let a1Init = ols.beta1 * xStd
        let logSInit = log(max(1e-4, ols.sigma))

        func negLogLik(_ p: [Double]) -> Double {
            let a0 = p[0]
            let a1 = p[1]
            let logS = p[2]
            if logS < -12.0 || logS > 12.0 { return 1e12 }
            let s = exp(logS)
            var ll = 0.0
            for i in 0..<kept.count {
                let mu = a0 + a1 * zxs[i]
                let z = (ys[i] - mu) / s
                let zL = (kept[i].lowerBound - mu) / s
                let zU = (kept[i].upperBound - mu) / s
                let denom = LANormalMath.cdf(zU) - LANormalMath.cdf(zL)
                if denom <= 1e-14 || !denom.isFinite {
                    return 1e12
                }
                ll += (-logS + LANormalMath.logPDF(z) - log(denom))
            }
            return ll.isFinite ? -ll : 1e12
        }

        let stepScale = max(0.05, abs(a1Init) * 0.35)
        let pass1 = nelderMeadMinimize(
            start: [a0Init, a1Init, logSInit],
            steps: [max(0.05, ols.sigma * 0.5), stepScale, 0.35],
            maxIterations: 600,
            objective: negLogLik
        )
        let best = nelderMeadMinimize(
            start: pass1,
            steps: [max(0.02, ols.sigma * 0.15), max(0.02, abs(pass1[1]) * 0.12), 0.12],
            maxIterations: 600,
            objective: negLogLik
        )
        let optLL = -negLogLik(best)
        let beta1 = best[1] / xStd
        let beta0 = best[0] - beta1 * xMean
        let sigma = exp(best[2])

        return LATruncatedRegressionEstimate(
            beta0: beta0,
            beta1: beta1,
            sigma: sigma,
            logLikelihood: optLL,
            sampleCount: kept.count,
            olsBeta0: ols.beta0,
            olsBeta1: ols.beta1,
            estimatorName: "TruncatedNormalMLE"
        )
    }

    // MARK: B. Tobit Censored Likelihood (Boundary-Pinned Observations Retained)

    public static func fitTobitCensoredMLE(observations: [LATobitObservation]) -> LATruncatedRegressionEstimate? {
        guard observations.count >= 4 else { return nil }
        let xs = observations.map(\.x)
        let ys = observations.map(\.y)
        guard let ols = fitOLS(xs: xs, ys: ys) else { return nil }

        let dn = Double(observations.count)
        let xMean = xs.reduce(0.0, +) / dn
        let xStd = max(1e-6, sqrt(xs.map { pow($0 - xMean, 2) }.reduce(0.0, +) / dn))
        let zxs = xs.map { ($0 - xMean) / xStd }

        let a0Init = ols.beta0 + ols.beta1 * xMean
        let a1Init = ols.beta1 * xStd
        let logSInit = log(max(1e-4, ols.sigma))

        func negLogLik(_ p: [Double]) -> Double {
            let a0 = p[0]
            let a1 = p[1]
            let logS = p[2]
            if logS < -12.0 || logS > 12.0 { return 1e12 }
            let s = exp(logS)
            var ll = 0.0
            for i in 0..<observations.count {
                let obs = observations[i]
                let mu = a0 + a1 * zxs[i]
                switch obs.censoring {
                case .uncensored:
                    ll += (-logS + LANormalMath.logPDF((obs.y - mu) / s))
                case .leftCensoredAtLower:
                    ll += LANormalMath.logCDF((obs.lowerBound - mu) / s)
                case .rightCensoredAtUpper:
                    ll += LANormalMath.logUpperTail((obs.upperBound - mu) / s)
                }
            }
            return ll.isFinite ? -ll : 1e12
        }

        let best = nelderMeadMinimize(
            start: [a0Init, a1Init, logSInit],
            steps: [max(0.05, ols.sigma * 0.5), max(0.05, abs(a1Init) * 0.25), 0.25],
            maxIterations: 450,
            objective: negLogLik
        )
        let optLL = -negLogLik(best)
        let beta1 = best[1] / xStd
        let beta0 = best[0] - beta1 * xMean
        let sigma = exp(best[2])

        return LATruncatedRegressionEstimate(
            beta0: beta0,
            beta1: beta1,
            sigma: sigma,
            logLikelihood: optLL,
            sampleCount: observations.count,
            olsBeta0: ols.beta0,
            olsBeta1: ols.beta1,
            estimatorName: "TobitCensoredMLE"
        )
    }

    // MARK: C. Inverse-Probability / SNR Weighted Least Squares (WLS) + F-Test vs Dry-Air Baseline Slope

    public static func fitWLSWithBaselineFTest(
        observations: [LAGatedObservation],
        baselineSlope: Double,
        criticalF: Double = 4.0
    ) -> LAWLSBaselineComparison? {
        guard observations.count >= 4 else { return nil }
        var sumW = 0.0
        var sumWX = 0.0
        var sumWY = 0.0
        for o in observations {
            sumW += o.weight
            sumWX += o.weight * o.x
            sumWY += o.weight * o.y
        }
        guard sumW > 1e-12 else { return nil }
        let xBar = sumWX / sumW
        let yBar = sumWY / sumW

        var sXX = 0.0
        var sXY = 0.0
        for o in observations {
            let dx = o.x - xBar
            sXX += o.weight * dx * dx
            sXY += o.weight * dx * (o.y - yBar)
        }
        guard sXX > 1e-12 else { return nil }
        let b1 = sXY / sXX
        let b0 = yBar - b1 * xBar

        // Unconstrained weighted RSS
        var rssUnconstrained = 0.0
        for o in observations {
            let r = o.y - (b0 + b1 * o.x)
            rssUnconstrained += o.weight * r * r
        }

        // Constrained weighted RSS with slope fixed to baselineSlope
        let b0Constrained = yBar - baselineSlope * xBar
        var rssConstrained = 0.0
        for o in observations {
            let r = o.y - (b0Constrained + baselineSlope * o.x)
            rssConstrained += o.weight * r * r
        }

        let dof = Double(max(1, observations.count - 2))
        let mse = max(1e-12, rssUnconstrained / dof)
        let fStat = max(0.0, (rssConstrained - rssUnconstrained) / mse)
        let slopeSE = sqrt(mse / sXX)

        return LAWLSBaselineComparison(
            wlsBeta0: b0,
            wlsBeta1: b1,
            wlsSlopeStdError: slopeSE,
            baselineSlope: baselineSlope,
            fStatistic: fStat,
            consistentWithBaseline: fStat <= criticalF,
            sampleCount: observations.count
        )
    }

    // MARK: Exact Diagnostic 1: Residual-vs.-Fitted Quadratic Curvature (RESET) & Funnel Heteroscedasticity

    public static func runRESETAndFunnelDiagnostic(
        observations: [LAGatedObservation],
        estimate: LATruncatedRegressionEstimate
    ) -> LARESETCurvatureDiagnostic {
        let n = observations.count
        guard n >= 5 else {
            return LARESETCurvatureDiagnostic(
                quadraticCoeff: 0,
                quadraticTStat: 0,
                hasSignificantCurvature: false,
                funnelSlopeTStat: 0,
                hasSignificantHeteroscedasticity: false
            )
        }

        let fitted = observations.map { estimate.predict($0.x) }
        let residuals = zip(observations, fitted).map { $0.0.y - $0.1 }

        // Standardize fitted values z_f for numerical stability when regressing e ~ 1 + z_f + z_f^2
        let fMean = fitted.reduce(0.0, +) / Double(n)
        let fStd = max(1e-6, sqrt(fitted.map { pow($0 - fMean, 2) }.reduce(0.0, +) / Double(n)))
        let zf = fitted.map { ($0 - fMean) / fStd }

        // Solve 3x3 normal equations for e_i = c0 + c1 * zf_i + c2 * zf_i^2
        var xtx = [[Double]](repeating: [Double](repeating: 0.0, count: 3), count: 3)
        var xty = [Double](repeating: 0.0, count: 3)
        for i in 0..<n {
            let row = [1.0, zf[i], zf[i] * zf[i]]
            for r in 0..<3 {
                xty[r] += row[r] * residuals[i]
                for c in 0..<3 {
                    xtx[r][c] += row[r] * row[c]
                }
            }
        }

        var quadCoeff = 0.0
        var quadTStat = 0.0
        if let inv = invert3x3(xtx) {
            let beta = (0..<3).map { r in (0..<3).reduce(0.0) { $0 + inv[r][$1] * xty[$1] } }
            quadCoeff = beta[2]
            var sse = 0.0
            for i in 0..<n {
                let pred = beta[0] + beta[1] * zf[i] + beta[2] * zf[i] * zf[i]
                let d = residuals[i] - pred
                sse += d * d
            }
            let mse = max(1e-12, sse / Double(max(1, n - 3)))
            let seQuad = sqrt(max(1e-12, mse * inv[2][2]))
            quadTStat = abs(quadCoeff) / seQuad
        }

        // Funnel / Heteroscedasticity check: regress e_i^2 on zf_i
        let sqRes = residuals.map { $0 * $0 }
        var funnelT = 0.0
        if let bp = fitOLS(xs: zf, ys: sqRes) {
            let sxx = zf.map { $0 * $0 }.reduce(0.0, +)
            let seSlope = bp.sigma / max(1e-6, sqrt(sxx))
            funnelT = abs(bp.beta1) / max(1e-9, seSlope)
        }

        return LARESETCurvatureDiagnostic(
            quadraticCoeff: quadCoeff,
            quadraticTStat: quadTStat,
            hasSignificantCurvature: quadTStat > 2.35,
            funnelSlopeTStat: funnelT,
            hasSignificantHeteroscedasticity: funnelT > 2.35
        )
    }

    // MARK: Exact Diagnostic 2: Boundary-Proximity Check (Truncated Residuals)

    public static func runBoundaryProximityDiagnostic(
        observations: [LAGatedObservation],
        estimate: LATruncatedRegressionEstimate
    ) -> LABoundaryProximityDiagnostic {
        guard !observations.isEmpty else {
            return LABoundaryProximityDiagnostic(edgeFraction: 0, maxAbsStandardizedResidual: 0, boundaryClusteringDetected: false)
        }
        var edgeHits = 0
        var maxZ = 0.0
        for o in observations {
            let span = max(1e-9, o.upperBound - o.lowerBound)
            let margin = 0.10 * span
            if (o.y - o.lowerBound) <= margin || (o.upperBound - o.y) <= margin {
                edgeHits += 1
            }
            let z = abs(o.y - estimate.predict(o.x)) / max(1e-6, estimate.sigma)
            if z > maxZ { maxZ = z }
        }
        let frac = Double(edgeHits) / Double(observations.count)
        // For uniform/normal well inside [L, U], outer 20% band holds <= ~35%; >= 45% signals edge piling/clipping into distribution
        return LABoundaryProximityDiagnostic(
            edgeFraction: frac,
            maxAbsStandardizedResidual: maxZ,
            boundaryClusteringDetected: frac >= 0.45
        )
    }

    // MARK: Exact Diagnostic 3: Gate-Perturbation (±1.5%, ±2.0%, ±2.5%) & Leave-One-Out Jackknife Slope Stability

    public static func runGatePerturbationDiagnostic(
        rawSamples: [(x: Double, y: Double, expectedCenter: Double)],
        gates: (narrow: Double, nominal: Double, wide: Double) = (0.015, 0.020, 0.025)
    ) -> LAGatePerturbationDiagnostic? {
        func buildObs(relGate: Double) -> [LAGatedObservation] {
            rawSamples.compactMap { s in
                let lo = s.expectedCenter * (1.0 - relGate)
                let hi = s.expectedCenter * (1.0 + relGate)
                guard s.y >= lo && s.y <= hi else { return nil }
                return LAGatedObservation(x: s.x, y: s.y, lowerBound: lo, upperBound: hi)
            }
        }

        let nominalObs = buildObs(relGate: gates.nominal)
        guard let estNom = fitTruncatedNormalMLE(observations: nominalObs) else { return nil }
        let estNarrow = fitTruncatedNormalMLE(observations: buildObs(relGate: gates.narrow))
        let estWide = fitTruncatedNormalMLE(observations: buildObs(relGate: gates.wide))

        // Leave-One-Out Jackknife SE on nominal gate
        var looSlopes: [Double] = []
        if nominalObs.count >= 5 {
            for skip in 0..<nominalObs.count {
                var sub = nominalObs
                sub.remove(at: skip)
                if let e = fitTruncatedNormalMLE(observations: sub) {
                    looSlopes.append(e.beta1)
                }
            }
        }
        let jkSE: Double
        if looSlopes.count >= 3 {
            let m = Double(looSlopes.count)
            let meanLoo = looSlopes.reduce(0.0, +) / m
            let sumSq = looSlopes.map { pow($0 - meanLoo, 2) }.reduce(0.0, +)
            jkSE = max(1e-6, sqrt(((m - 1.0) / m) * sumSq))
        } else {
            jkSE = max(1e-4, abs(estNom.beta1) * 0.05)
        }

        let shiftNarrow = estNarrow.map { abs($0.beta1 - estNom.beta1) } ?? 0.0
        let shiftWide = estWide.map { abs($0.beta1 - estNom.beta1) } ?? 0.0
        let maxShift = max(shiftNarrow, shiftWide)
        // Stable if perturbed slopes stay within 2.5x Jackknife SE (or within 3% relative slope shift for near-noiseless fits)
        let allowedShift = max(2.5 * jkSE, abs(estNom.beta1) * 0.03)

        return LAGatePerturbationDiagnostic(
            slopeAt1_5Pct: estNarrow?.beta1,
            slopeAt2_0Pct: estNom.beta1,
            slopeAt2_5Pct: estWide?.beta1,
            jackknifeSlopeSE: jkSE,
            maxSlopeShiftAcrossGates: maxShift,
            isGateStable: maxShift <= allowedShift
        )
    }

    // MARK: Exact Diagnostic 4: Out-of-Sample Dry-Air Holdout Mean Bias Error (MBE) & Zero-Mean t-Test

    public static func runHoldoutDryAirBiasTest(
        predictedTempsC: [Double],
        ambientAnchorTempsC: [Double],
        criticalT: Double = 2.262 // ~two-tailed alpha=0.05 for df~9
    ) -> LAHoldoutBiasDiagnostic? {
        let n = min(predictedTempsC.count, ambientAnchorTempsC.count)
        guard n >= 3 else { return nil }
        let diffs = (0..<n).map { predictedTempsC[$0] - ambientAnchorTempsC[$0] }
        let dn = Double(n)
        let mbe = diffs.reduce(0.0, +) / dn
        let varDiff = diffs.map { pow($0 - mbe, 2) }.reduce(0.0, +) / max(1.0, dn - 1.0)
        let se = sqrt(max(0.0, varDiff) / dn)
        let tStat: Double
        if se < 1e-9 {
            tStat = abs(mbe) < 1e-6 ? 0.0 : 1e6
        } else {
            tStat = abs(mbe) / se
        }
        return LAHoldoutBiasDiagnostic(
            sampleCount: n,
            meanBiasError: mbe,
            stdError: se,
            tStatistic: tStat,
            zeroMeanBiasPassed: tStat <= criticalT
        )
    }

    // MARK: Full Combined Diagnostic Suite

    public static func evaluateFullPostClippingSuite(
        observations: [LAGatedObservation],
        rawGateSamples: [(x: Double, y: Double, expectedCenter: Double)]? = nil,
        holdoutPredictedTempsC: [Double]? = nil,
        holdoutAmbientTempsC: [Double]? = nil
    ) -> LAPostClippingDiagnosticSuiteReport? {
        guard let est = fitTruncatedNormalMLE(observations: observations) else { return nil }
        let reset = runRESETAndFunnelDiagnostic(observations: observations, estimate: est)
        let boundary = runBoundaryProximityDiagnostic(observations: observations, estimate: est)
        let gatePert = rawGateSamples.flatMap { runGatePerturbationDiagnostic(rawSamples: $0) }
        let holdout: LAHoldoutBiasDiagnostic? = {
            guard let p = holdoutPredictedTempsC, let a = holdoutAmbientTempsC else { return nil }
            return runHoldoutDryAirBiasTest(predictedTempsC: p, ambientAnchorTempsC: a)
        }()
        return LAPostClippingDiagnosticSuiteReport(
            estimate: est,
            resetDiagnostic: reset,
            boundaryDiagnostic: boundary,
            gatePerturbation: gatePert,
            holdoutBias: holdout
        )
    }

    // MARK: - Deterministic 3D Nelder-Mead & 3x3 Matrix Inversion Helpers

    private static func nelderMeadMinimize(
        start: [Double],
        steps: [Double],
        maxIterations: Int,
        objective: ([Double]) -> Double
    ) -> [Double] {
        let dim = start.count
        var simplex: [[Double]] = [start]
        for i in 0..<dim {
            var v = start
            v[i] += steps[i]
            simplex.append(v)
        }
        var vals = simplex.map(objective)

        for _ in 0..<maxIterations {
            let order = vals.indices.sorted { vals[$0] < vals[$1] }
            simplex = order.map { simplex[$0] }
            vals = order.map { vals[$0] }

            if abs(vals[dim] - vals[0]) < 1e-10 { break }

            // Centroid of best dim points
            var centroid = [Double](repeating: 0.0, count: dim)
            for i in 0..<dim {
                for j in 0..<dim { centroid[j] += simplex[i][j] / Double(dim) }
            }

            // Reflection
            let xr = (0..<dim).map { j in centroid[j] + 1.0 * (centroid[j] - simplex[dim][j]) }
            let fr = objective(xr)
            if fr < vals[0] {
                let xe = (0..<dim).map { j in centroid[j] + 2.0 * (xr[j] - centroid[j]) }
                let fe = objective(xe)
                if fe < fr {
                    simplex[dim] = xe; vals[dim] = fe
                } else {
                    simplex[dim] = xr; vals[dim] = fr
                }
            } else if fr < vals[dim - 1] {
                simplex[dim] = xr; vals[dim] = fr
            } else {
                let xc = (0..<dim).map { j in centroid[j] + 0.5 * (simplex[dim][j] - centroid[j]) }
                let fc = objective(xc)
                if fc < vals[dim] {
                    simplex[dim] = xc; vals[dim] = fc
                } else {
                    for i in 1...dim {
                        for j in 0..<dim {
                            simplex[i][j] = simplex[0][j] + 0.5 * (simplex[i][j] - simplex[0][j])
                        }
                        vals[i] = objective(simplex[i])
                    }
                }
            }
        }
        return simplex[0]
    }

    private static func invert3x3(_ m: [[Double]]) -> [[Double]]? {
        let a = m[0][0], b = m[0][1], c = m[0][2]
        let d = m[1][0], e = m[1][1], f = m[1][2]
        let g = m[2][0], h = m[2][1], i = m[2][2]

        let c00 = (e * i - f * h)
        let c01 = -(d * i - f * g)
        let c02 = (d * h - e * g)
        let det = a * c00 + b * c01 + c * c02
        guard abs(det) > 1e-14 else { return nil }
        let invDet = 1.0 / det

        return [
            [c00 * invDet, -(b * i - c * h) * invDet, (b * f - c * e) * invDet],
            [c01 * invDet, (a * i - c * g) * invDet, -(a * f - c * d) * invDet],
            [c02 * invDet, -(a * h - b * g) * invDet, (a * e - b * d) * invDet]
        ]
    }
}
