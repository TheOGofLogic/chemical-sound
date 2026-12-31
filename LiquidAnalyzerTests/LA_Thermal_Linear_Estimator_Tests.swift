import Foundation
import XCTest
@testable import LiquidAnalyzer

// LA-THERM-STAT-001 tests (T01–T08).
// Synthetic software verification only; does not establish physical temperature accuracy or coverage.
final class LAThermalLinearEstimatorTests: XCTestCase {
    private func sampleModel() -> LinearTemperatureModel {
        // Synthetic known-answer model: T_air = 20.0 + 0.0*delay + 0.0*dist + 1.0*(ambient - 20.0)?
        // Feature vector: [1, delayMS, distanceM, ambientC, humidityFraction]
        // Example linear model: 10.0 - 0.5*delayMS + 0.2*distanceM + 0.55*ambientC + 0.1*humidity
        LinearTemperatureModel(
            coefficients: [10.0, -0.5, 0.2, 0.55, 0.1],
            residualSDC: 0.40,
            modelID: "THERM-LIN-SYNTH-V1",
            minFeatures: [1.0, 1.0, 0.20, 15.0, 0.10],
            maxFeatures: [1.0, 6.0, 0.80, 32.0, 0.90]
        )
    }

    func testT01TwoValidReferenceReadingsYieldReferenceOnlyWithNonzeroUncertainty() throws {
        let taylor = TemperatureObservation(valueC: 21.0, standardUncertaintyC: 0.3, source: "TaylorProbe")
        let wall = TemperatureObservation(valueC: 21.2, standardUncertaintyC: 0.5, source: "WallThermostat")
        let est = ThermalLinearEstimator.referenceOnly(
            taylor: taylor,
            ambient: wall,
            baselineCenterC: nil,
            baselineToleranceC: nil
        )
        XCTAssertEqual(est.basis, .referenceOnly)
        XCTAssertEqual(est.status, .provisional)
        let mean = try XCTUnwrap(est.estimatedTempC)
        let lo = try XCTUnwrap(est.intervalLowC)
        let hi = try XCTUnwrap(est.intervalHighC)
        XCTAssertTrue(mean.isFinite)
        XCTAssertGreaterThan(mean, 21.0)
        XCTAssertLessThan(mean, 21.2)
        XCTAssertGreaterThan(hi - lo, 0.0, "Uncertainty interval must be nonzero")
        XCTAssertEqual(est.sources, ["TaylorProbe", "WallThermostat"])
    }

    func testT02DifferentReadingsIncreaseUncertaintyAndInvalidUncertaintiesRejected() throws {
        let tClose1 = TemperatureObservation(valueC: 21.0, standardUncertaintyC: 0.3, source: "Taylor")
        let tClose2 = TemperatureObservation(valueC: 21.0, standardUncertaintyC: 0.3, source: "Wall")
        let estClose = ThermalLinearEstimator.referenceOnly(
            taylor: tClose1,
            ambient: tClose2,
            baselineCenterC: nil,
            baselineToleranceC: nil
        )

        let tFar2 = TemperatureObservation(valueC: 23.0, standardUncertaintyC: 0.3, source: "Wall")
        let estFar = ThermalLinearEstimator.referenceOnly(
            taylor: tClose1,
            ambient: tFar2,
            baselineCenterC: nil,
            baselineToleranceC: nil
        )
        let closeHi = try XCTUnwrap(estClose.intervalHighC)
        let closeLo = try XCTUnwrap(estClose.intervalLowC)
        let farHi = try XCTUnwrap(estFar.intervalHighC)
        let farLo = try XCTUnwrap(estFar.intervalLowC)
        let widthClose = closeHi - closeLo
        let widthFar = farHi - farLo
        XCTAssertGreaterThan(widthFar, widthClose, "Disagreeing readings must widen uncertainty")

        // Zero, negative, and non-finite uncertainties must be rejected.
        let badObs: [TemperatureObservation] = [
            TemperatureObservation(valueC: 21.0, standardUncertaintyC: 0.0, source: "ZeroSD"),
            TemperatureObservation(valueC: 21.0, standardUncertaintyC: -0.2, source: "NegSD"),
            TemperatureObservation(valueC: 21.0, standardUncertaintyC: .nan, source: "NaNSD"),
            TemperatureObservation(valueC: 21.0, standardUncertaintyC: .infinity, source: "InfSD")
        ]
        for bad in badObs {
            let rej = ThermalLinearEstimator.referenceOnly(
                taylor: bad,
                ambient: nil,
                baselineCenterC: nil,
                baselineToleranceC: nil
            )
            XCTAssertEqual(rej.status, .insufficientEvidence)
            XCTAssertNil(rej.estimatedTempC)
            XCTAssertEqual(rej.basis, .none)
        }
    }

    func testT03MissingReadingsReturnInsufficientEvidenceWithNoInventedEstimate() {
        let est = ThermalLinearEstimator.referenceOnly(
            taylor: nil,
            ambient: nil,
            baselineCenterC: 21.0,
            baselineToleranceC: 2.0
        )
        XCTAssertEqual(est.status, .insufficientEvidence)
        XCTAssertEqual(est.basis, .none)
        XCTAssertNil(est.estimatedTempC)
        XCTAssertNil(est.intervalLowC)
        XCTAssertNil(est.intervalHighC)
    }

    func testT04QualifiedAcousticFeaturesAndValidModelReturnProvisionalEstimateAndModelID() throws {
        let model = sampleModel()
        let est = ThermalLinearEstimator.acoustic(
            model: model,
            delayMS: 2.0,
            distanceM: 0.35,
            ambientC: 21.0,
            humidityFraction: 0.45,
            validEcho: true,
            calibrationID: "CAL-2026-001",
            baselineCenterC: nil,
            baselineToleranceC: nil
        )
        XCTAssertEqual(est.status, .provisional)
        XCTAssertEqual(est.basis, .acousticRegression)
        XCTAssertEqual(est.modelID, "THERM-LIN-SYNTH-V1")
        // Expected: 10.0 - 0.5*2.0 + 0.2*0.35 + 0.55*21.0 + 0.1*0.45 = 10 - 1 + 0.07 + 11.55 + 0.045 = 20.665
        XCTAssertEqual(try XCTUnwrap(est.estimatedTempC), 20.665, accuracy: 1e-9)
        XCTAssertEqual(est.nominalCoverage, 0.95, accuracy: 1e-12)
        XCTAssertGreaterThan(try XCTUnwrap(est.intervalHighC), try XCTUnwrap(est.intervalLowC))
    }

    func testT05UncalibratedAmbiguousMissingOrOutOfDomainAcousticFeaturesFailClosed() {
        let model = sampleModel()

        // 1. Uncalibrated (nil calibrationID).
        let uncal = ThermalLinearEstimator.acoustic(
            model: model, delayMS: 2.0, distanceM: 0.35, ambientC: 21.0, humidityFraction: 0.45,
            validEcho: true, calibrationID: nil, baselineCenterC: 21.0, baselineToleranceC: 3.0
        )
        XCTAssertEqual(uncal.status, .insufficientEvidence)
        XCTAssertNil(uncal.estimatedTempC)

        // 2. Ambiguous / invalid echo (validEcho == false).
        let ambig = ThermalLinearEstimator.acoustic(
            model: model, delayMS: 2.0, distanceM: 0.35, ambientC: 21.0, humidityFraction: 0.45,
            validEcho: false, calibrationID: "CAL-1", baselineCenterC: 21.0, baselineToleranceC: 3.0
        )
        XCTAssertEqual(ambig.status, .insufficientEvidence)
        XCTAssertNil(ambig.estimatedTempC)

        // 3. Missing humidity (never silently substituted).
        let noHum = ThermalLinearEstimator.acoustic(
            model: model, delayMS: 2.0, distanceM: 0.35, ambientC: 21.0, humidityFraction: nil,
            validEcho: true, calibrationID: "CAL-1", baselineCenterC: 21.0, baselineToleranceC: 3.0
        )
        XCTAssertEqual(noHum.status, .insufficientEvidence)
        XCTAssertNil(noHum.estimatedTempC)

        // 4. Out-of-domain feature (ambientC = 40.0 > max 32.0).
        let ood = ThermalLinearEstimator.acoustic(
            model: model, delayMS: 2.0, distanceM: 0.35, ambientC: 40.0, humidityFraction: 0.45,
            validEcho: true, calibrationID: "CAL-1", baselineCenterC: 21.0, baselineToleranceC: 3.0
        )
        XCTAssertEqual(ood.status, .outOfDomain)
        XCTAssertNil(ood.estimatedTempC)
        XCTAssertEqual(ood.modelID, "THERM-LIN-SYNTH-V1")
    }

    func testT06ExternalBaselineToleranceRequiresEntire95PercentIntervalInside() throws {
        let model = sampleModel() // residualSDC = 0.40 -> half-width ~ 0.784 C, pred = 20.665 C

        // Tolerance 1.5 C around 21.0 C -> [19.5, 22.5]; interval [19.881, 21.449] fits completely inside.
        let inside = ThermalLinearEstimator.acoustic(
            model: model, delayMS: 2.0, distanceM: 0.35, ambientC: 21.0, humidityFraction: 0.45,
            validEcho: true, calibrationID: "CAL-1", baselineCenterC: 21.0, baselineToleranceC: 1.5
        )
        XCTAssertEqual(inside.status, .estimatedWithinBaseline)

        // Tolerance 0.6 C around 21.0 C -> [20.4, 21.6]; point 20.665 is inside,
        // but interval low (19.881) extends outside -> MUST stay .provisional, NOT within baseline!
        let partial = ThermalLinearEstimator.acoustic(
            model: model, delayMS: 2.0, distanceM: 0.35, ambientC: 21.0, humidityFraction: 0.45,
            validEcho: true, calibrationID: "CAL-1", baselineCenterC: 21.0, baselineToleranceC: 0.6
        )
        XCTAssertEqual(partial.status, .provisional)
        XCTAssertLessThan(try XCTUnwrap(partial.intervalLowC), 20.4)
    }

    func testT07CodableJSONRoundTripRetainsSourcesReasonsModelIDAndInterval() throws {
        let model = sampleModel()
        let est = ThermalLinearEstimator.acoustic(
            model: model, delayMS: 2.0, distanceM: 0.35, ambientC: 21.0, humidityFraction: 0.45,
            validEcho: true, calibrationID: "CAL-99", baselineCenterC: 21.0, baselineToleranceC: 2.0
        )
        let data = try JSONEncoder().encode(est)
        let decoded = try JSONDecoder().decode(ThermalEstimate.self, from: data)
        XCTAssertEqual(decoded, est)
        XCTAssertEqual(decoded.modelID, "THERM-LIN-SYNTH-V1")
        XCTAssertEqual(decoded.sources, ["qualified acoustic capture", "ambient context"])
        XCTAssertEqual(decoded.reasons, ["Interval provisional until independent coverage validation"])
        XCTAssertNotNil(decoded.intervalLowC)
        XCTAssertNotNil(decoded.intervalHighC)
    }

    func testT08HoldoutReportComputesCoverageErrorBiasSubgroupsAndPreservesFrozenPolicy() throws {
        let model = sampleModel()
        let est1 = ThermalLinearEstimator.acoustic(
            model: model, delayMS: 2.0, distanceM: 0.35, ambientC: 21.0, humidityFraction: 0.45,
            validEcho: true, calibrationID: "CAL-1", baselineCenterC: 21.0, baselineToleranceC: 2.0
        ) // pred = 20.665, [19.881, 21.449]
        let estAbstain = ThermalLinearEstimator.acoustic(
            model: model, delayMS: 2.0, distanceM: 0.35, ambientC: 21.0, humidityFraction: nil,
            validEcho: true, calibrationID: "CAL-1", baselineCenterC: 21.0, baselineToleranceC: 2.0
        )

        let holdout: [ThermalHoldoutCase] = [
            ThermalHoldoutCase(recordID: "H1", roomLocation: "Bench_North", subgroup: "Cool", referenceAirTempC: 20.5, estimate: est1),
            ThermalHoldoutCase(recordID: "H2", roomLocation: "Bench_South", subgroup: "Warm", referenceAirTempC: 22.0, estimate: est1),
            ThermalHoldoutCase(recordID: "H3", roomLocation: "Bench_South", subgroup: "Warm", referenceAirTempC: 21.0, estimate: estAbstain)
        ]

        let report = ThermalLinearEstimator.evaluateHoldout(holdout)
        XCTAssertEqual(report.overall.totalCount, 3)
        XCTAssertEqual(report.overall.evaluatedCount, 2)
        XCTAssertEqual(report.overall.abstainedCount, 1)
        // H1 (20.5) is inside [19.881, 21.449]; H2 (22.0) is outside -> 1/2 = 0.50 coverage.
        XCTAssertEqual(try XCTUnwrap(report.overall.empiricalIntervalCoverage), 0.50, accuracy: 1e-12)
        XCTAssertNotNil(report.overall.meanAbsoluteErrorC)
        XCTAssertNotNil(report.overall.meanSignedBiasC)
        XCTAssertEqual(report.bySubgroup.map(\.key), ["Cool", "Warm"])
        XCTAssertEqual(report.byRoomLocation.map(\.key), ["Bench_North", "Bench_South"])

        // Frozen chemical classifier & validation policy remain completely untouched.
        XCTAssertEqual(CompilerValidationPolicy.frozen.acceptanceDistanceThreshold, 2.50, accuracy: 1e-12)
        XCTAssertEqual(CompilerValidationPolicy.frozen.maxNegativeFalseAccepts, 0)
        XCTAssertEqual(CompilerValidationPolicy.frozen.minimumPositiveRecall, 0.80, accuracy: 1e-12)
        XCTAssertEqual(CompilerValidationPolicy.frozen.minimumSeparationRatio, 1.50, accuracy: 1e-12)
    }
}
