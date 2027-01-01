import Foundation
import XCTest
@testable import LiquidAnalyzer

// LA-TRUNCATED-REG-TESTS-001 | Verification of Truncated Normal MLE, Tobit Censored MLE,
// WLS Baseline F-Test, and the 4 Post-Clipping Diagnostics (RESET/Funnel, Boundary Proximity,
// Gate-Perturbation ±1.5%/±2.0%/±2.5% Slope Stability, and Dry-Air Holdout MBE t-Test).

final class LA_Truncated_Regression_Diagnostics_Tests: XCTestCase {

    /// Deterministic Box-Muller Gaussian generator for reproducible statistical tests.
    private func deterministicNormals(count: Int, seed: UInt64 = 42) -> [Double] {
        var state = seed
        func nextUniform() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let val = Double((state >> 11) & 0x1FFFFFFFFFFFFF) / Double(1 << 53)
            return max(1e-12, min(1.0 - 1e-12, val))
        }
        var out: [Double] = []
        out.reserveCapacity(count)
        while out.count < count {
            let u1 = nextUniform()
            let u2 = nextUniform()
            let r = sqrt(-2.0 * log(u1))
            let theta = 2.0 * Double.pi * u2
            out.append(r * cos(theta))
            if out.count < count { out.append(r * sin(theta)) }
        }
        return out
    }

    // MARK: - TR01: Truncated Normal MLE Corrects OLS Attenuation Bias Under Two-Sided Clipping

    func testTR01_TruncatedNormalMLERecoversTrueSlopeBetterThanBiasedOLS() {
        let trueBeta0 = 331.3
        let trueBeta1 = 0.606
        let trueSigma = 3.2
        let lowerBound = 338.0
        let upperBound = 350.0

        let noise = deterministicNormals(count: 400, seed: 2027)
        var kept: [LAGatedObservation] = []
        for i in 0..<400 {
            let x = 5.0 + Double(i % 40) * 0.75 // 5..34.25 °C
            let y = trueBeta0 + trueBeta1 * x + trueSigma * noise[i]
            if y >= lowerBound && y <= upperBound {
                kept.append(LAGatedObservation(x: x, y: y, lowerBound: lowerBound, upperBound: upperBound))
            }
        }
        XCTAssertGreaterThan(kept.count, 100)

        guard let est = LATruncatedRegressionEngine.fitTruncatedNormalMLE(observations: kept) else {
            XCTFail("TR01: Truncated Normal MLE failed to converge")
            return
        }

        let olsError = abs(est.olsBeta1 - trueBeta1)
        let mleError = abs(est.beta1 - trueBeta1)
        XCTAssertLessThan(mleError, olsError, "TR01: Truncated Normal MLE must reduce OLS truncation bias (OLS err \(olsError), MLE err \(mleError))")
        XCTAssertEqual(est.beta1, trueBeta1, accuracy: 0.08, "TR01: MLE slope must closely recover true dry-air slope 0.606")
    }

    // MARK: - TR02: Tobit Censored MLE Recovers True Slope When Clipped Values Are Pinned to [L, U]

    func testTR02_TobitCensoredMLERecoversTrueSlopeWhenBoundaryPinned() {
        let trueBeta0 = 331.3
        let trueBeta1 = 0.606
        let trueSigma = 2.5
        let lowerBound = 338.5
        let upperBound = 349.5

        let noise = deterministicNormals(count: 240, seed: 777)
        var tobitObs: [LATobitObservation] = []
        for i in 0..<240 {
            let x = 6.0 + Double(i % 30) * 0.90
            let yRaw = trueBeta0 + trueBeta1 * x + trueSigma * noise[i]
            if yRaw <= lowerBound {
                tobitObs.append(LATobitObservation(x: x, y: lowerBound, lowerBound: lowerBound, upperBound: upperBound, censoring: .leftCensoredAtLower))
            } else if yRaw >= upperBound {
                tobitObs.append(LATobitObservation(x: x, y: upperBound, lowerBound: lowerBound, upperBound: upperBound, censoring: .rightCensoredAtUpper))
            } else {
                tobitObs.append(LATobitObservation(x: x, y: yRaw, lowerBound: lowerBound, upperBound: upperBound, censoring: .uncensored))
            }
        }

        guard let est = LATruncatedRegressionEngine.fitTobitCensoredMLE(observations: tobitObs) else {
            XCTFail("TR02: Tobit MLE failed")
            return
        }

        XCTAssertLessThan(abs(est.beta1 - trueBeta1), abs(est.olsBeta1 - trueBeta1), "TR02: Tobit MLE must beat naive OLS on censored boundary data")
        XCTAssertEqual(est.beta1, trueBeta1, accuracy: 0.08)
    }

    // MARK: - TR03: WLS + Baseline Slope F-Test

    func testTR03_WLSBaselineFTestAcceptsConsistentSlopeAndRejectsShiftedSlope() {
        let trueSlope = 0.606
        let noise = deterministicNormals(count: 30, seed: 101)
        let goodObs = (0..<30).map { i -> LAGatedObservation in
            let x = 10.0 + Double(i) * 0.6
            let y = 331.3 + trueSlope * x + 0.35 * noise[i]
            return LAGatedObservation(x: x, y: y, lowerBound: 320, upperBound: 370, weight: 1.0 + 0.1 * Double(i % 5))
        }
        let passComp = LATruncatedRegressionEngine.fitWLSWithBaselineFTest(observations: goodObs, baselineSlope: trueSlope)
        XCTAssertTrue(passComp?.consistentWithBaseline ?? false)

        // Shifted slope (0.95 instead of 0.606) MUST fail F-test against baseline slope
        let badObs = (0..<30).map { i -> LAGatedObservation in
            let x = 10.0 + Double(i) * 0.6
            let y = 331.3 + 0.95 * x + 0.35 * noise[i]
            return LAGatedObservation(x: x, y: y, lowerBound: 320, upperBound: 370, weight: 1.0)
        }
        let failComp = LATruncatedRegressionEngine.fitWLSWithBaselineFTest(observations: badObs, baselineSlope: trueSlope)
        XCTAssertFalse(failComp?.consistentWithBaseline ?? true)
        XCTAssertGreaterThan(failComp?.fStatistic ?? 0, 20.0)
    }

    // MARK: - TR04: Residual-vs.-Fitted Diagnostics Match All 3 Regimes (Random Cloud, U-Shape, Funnel)

    func testTR04_RESETAndFunnelDiagnosticsDistinguishIdealUShapeAndHeteroscedasticFunnel() {
        let noise = deterministicNormals(count: 40, seed: 303)

        // 1. Ideal: Random Cloud (linear + homoscedastic noise)
        let idealObs = (0..<40).map { i -> LAGatedObservation in
            let x = Double(i)
            let y = 10.0 + 2.0 * x + 0.5 * noise[i]
            return LAGatedObservation(x: x, y: y, lowerBound: -100, upperBound: 200)
        }
        let idealEst = LATruncatedRegressionEngine.fitTruncatedNormalMLE(observations: idealObs)!
        let idealDiag = LATruncatedRegressionEngine.runRESETAndFunnelDiagnostic(observations: idealObs, estimate: idealEst)
        XCTAssertFalse(idealDiag.hasSignificantCurvature, "TR04: Ideal linear cloud must not trigger curvature flag")
        XCTAssertFalse(idealDiag.hasSignificantHeteroscedasticity, "TR04: Ideal homoscedastic cloud must not trigger funnel flag")

        // 2. Non-linear: U-Shape (quadratic term)
        let uShapeObs = (0..<40).map { i -> LAGatedObservation in
            let x = Double(i) - 20.0
            let y = 50.0 + 1.5 * x + 0.08 * x * x + 0.4 * noise[i]
            return LAGatedObservation(x: x, y: y, lowerBound: -100, upperBound: 300)
        }
        let uEst = LATruncatedRegressionEngine.fitTruncatedNormalMLE(observations: uShapeObs)!
        let uDiag = LATruncatedRegressionEngine.runRESETAndFunnelDiagnostic(observations: uShapeObs, estimate: uEst)
        XCTAssertTrue(uDiag.hasSignificantCurvature, "TR04: U-shape residuals must trigger RESET curvature diagnostic")

        // 3. Heteroscedastic: Funnel (variance grows sharply with fitted value)
        let funnelObs = (0..<40).map { i -> LAGatedObservation in
            let x = Double(i) + 1.0
            let spread = 0.05 + 0.35 * x
            let y = 10.0 + 2.0 * x + spread * (i % 2 == 0 ? 1.0 : -1.0)
            return LAGatedObservation(x: x, y: y, lowerBound: -100, upperBound: 250)
        }
        let fEst = LATruncatedRegressionEngine.fitTruncatedNormalMLE(observations: funnelObs)!
        let fDiag = LATruncatedRegressionEngine.runRESETAndFunnelDiagnostic(observations: funnelObs, estimate: fEst)
        XCTAssertTrue(fDiag.hasSignificantHeteroscedasticity, "TR04: Funnel residuals must trigger heteroscedasticity diagnostic")
    }

    // MARK: - TR05: Boundary-Proximity Check Detects Edge Clustering Near Clip Bounds

    func testTR05_BoundaryProximityDetectsEdgeClustering() {
        let est = LATruncatedRegressionEstimate(
            beta0: 331.3, beta1: 0.606, sigma: 1.0, logLikelihood: -10, sampleCount: 10, olsBeta0: 331.3, olsBeta1: 0.606, estimatorName: "Test"
        )
        // Clean interior points well away from [L, U]
        let interior = (0..<10).map { i in
            LAGatedObservation(x: Double(i) + 15.0, y: 344.0, lowerBound: 337.0, upperBound: 351.0)
        }
        XCTAssertFalse(LATruncatedRegressionEngine.runBoundaryProximityDiagnostic(observations: interior, estimate: est).boundaryClusteringDetected)

        // Points piled right against lower/upper clip boundaries
        let edgePiled = (0..<10).map { i in
            LAGatedObservation(x: Double(i) + 15.0, y: i % 2 == 0 ? 337.3 : 350.7, lowerBound: 337.0, upperBound: 351.0)
        }
        let edgeDiag = LATruncatedRegressionEngine.runBoundaryProximityDiagnostic(observations: edgePiled, estimate: est)
        XCTAssertTrue(edgeDiag.boundaryClusteringDetected)
        XCTAssertGreaterThan(edgeDiag.edgeFraction, 0.80)
    }

    // MARK: - TR06: Gate-Perturbation (±1.5%, ±2.0%, ±2.5%) & Jackknife Stability

    func testTR06_GatePerturbationStabilityConfirmsConvergedPhysicalSlope() {
        let noise = deterministicNormals(count: 25, seed: 555)
        let samples: [(x: Double, y: Double, expectedCenter: Double)] = (0..<25).map { i in
            let x = 15.0 + Double(i) * 0.5
            let center = 331.3 + 0.606 * x
            let y = center + 0.45 * noise[i]
            return (x: x, y: y, expectedCenter: center)
        }

        let diag = LATruncatedRegressionEngine.runGatePerturbationDiagnostic(rawSamples: samples)
        XCTAssertNotNil(diag)
        XCTAssertTrue(diag?.isGateStable ?? false, "TR06: Converged physical linear relation must stay stable across ±1.5%, ±2.0%, ±2.5% gates")
        XCTAssertNotNil(diag?.slopeAt1_5Pct)
        XCTAssertNotNil(diag?.slopeAt2_5Pct)
    }

    // MARK: - TR07: Out-of-Sample Dry-Air Holdout MBE Zero-Mean t-Test & Full Combined Suite

    func testTR07_HoldoutDryAirBiasTestAndCombinedSuiteReport() {
        let ambient = [19.5, 20.0, 20.4, 21.0, 21.3, 21.8, 22.1, 22.6, 23.0, 23.4]
        let unbiasedPred = [19.6, 19.9, 20.5, 20.9, 21.4, 21.7, 22.2, 22.5, 23.1, 23.3]
        let shiftedPred = ambient.map { $0 + 1.8 } // +1.8 °C scale shift

        let passBias = LATruncatedRegressionEngine.runHoldoutDryAirBiasTest(predictedTempsC: unbiasedPred, ambientAnchorTempsC: ambient)
        XCTAssertTrue(passBias?.zeroMeanBiasPassed ?? false)
        XCTAssertEqual(passBias?.meanBiasError ?? 99, 0.0, accuracy: 0.1)

        let failBias = LATruncatedRegressionEngine.runHoldoutDryAirBiasTest(predictedTempsC: shiftedPred, ambientAnchorTempsC: ambient)
        XCTAssertFalse(failBias?.zeroMeanBiasPassed ?? true, "TR07: +1.8 °C systematic temperature shift MUST fail holdout zero-mean t-test")
        XCTAssertEqual(failBias?.meanBiasError ?? 0, 1.8, accuracy: 0.05)

        // End-to-end combined suite pass check on clean linear data
        let noise = deterministicNormals(count: 24, seed: 808)
        let obs = (0..<24).map { i -> LAGatedObservation in
            let x = 16.0 + Double(i) * 0.4
            let center = 331.3 + 0.606 * x
            let y = center + 0.35 * noise[i]
            return LAGatedObservation(x: x, y: y, lowerBound: center * 0.98, upperBound: center * 1.02)
        }
        let raw = obs.map { (x: $0.x, y: $0.y, expectedCenter: 331.3 + 0.606 * $0.x) }
        let report = LATruncatedRegressionEngine.evaluateFullPostClippingSuite(
            observations: obs,
            rawGateSamples: raw,
            holdoutPredictedTempsC: unbiasedPred,
            holdoutAmbientTempsC: ambient
        )
        XCTAssertNotNil(report)
        XCTAssertTrue(report?.overallLinearProgressionValid ?? false)
    }
}
