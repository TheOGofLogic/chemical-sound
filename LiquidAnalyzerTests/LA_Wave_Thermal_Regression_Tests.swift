import Foundation
import XCTest
@testable import LiquidAnalyzer

// LA-WAVE-REGRESSION-001 tests (R01–R09).
// Synthetic software verification only; does not establish chemical identification accuracy.
final class LAWaveThermalRegressionTests: XCTestCase {
    private let features = ["lowBandPowerDB", "lowBandRatio", "midBandPowerDB", "dominantPeakHz", "decaySlopeDBPerS"]
    private let setupID = "CUP_01_5MM_W1_48K"

    private func profileA(validated: Bool = true, setup: String? = nil) -> LiquidWaveLinearProfile {
        // Liquid A and Liquid B share identical dominantPeakHz (2500 Hz),
        // but differ cleanly in lower-band response (lowBandPowerDB & lowBandRatio).
        LiquidWaveLinearProfile(
            liquidID: "LIQUID_A",
            setupID: setup ?? setupID,
            featureNames: features,
            referenceTempC: 20.0,
            minTempC: 10.0,
            maxTempC: 35.0,
            intercepts: [-18.0, 0.42, -12.0, 2500.0, 820.0],
            slopesPerC: [0.15, 0.005, -0.05, -2.0, -4.0],
            residualVariances: [0.25, 0.0004, 0.30, 100.0, 25.0],
            validated: validated,
            modelVersion: "WAVE-REG-V1"
        )
    }

    private func profileB(validated: Bool = true, setup: String? = nil) -> LiquidWaveLinearProfile {
        LiquidWaveLinearProfile(
            liquidID: "LIQUID_B",
            setupID: setup ?? setupID,
            featureNames: features,
            referenceTempC: 20.0,
            minTempC: 10.0,
            maxTempC: 35.0,
            intercepts: [-26.0, 0.14, -12.0, 2500.0, 820.0],
            slopesPerC: [-0.10, -0.002, -0.05, -2.0, -4.0],
            residualVariances: [0.25, 0.0004, 0.30, 100.0, 25.0],
            validated: validated,
            modelVersion: "WAVE-REG-V1"
        )
    }

    func testR01SameDominantPeakDistinguishedByLowerBandResponse() throws {
        // Scan matches Liquid A at 20 C (same 2500 Hz dominant peak as Liquid B, different lower band).
        let scan = WaveObservation(
            featureNames: features,
            values: [-18.1, 0.41, -12.0, 2500.0, 820.0],
            variances: [0.04, 0.0001, 0.04, 16.0, 4.0],
            validMask: [true, true, true, true, true],
            temperatureC: 20.0,
            temperatureVarianceC2: 0.04,
            thermalProvenance: "qualifiedLiquidTemperature",
            setupID: setupID,
            captureID: "CAP-R01"
        )
        let res = WaveThermalRegression.rank(scan, profiles: [profileA(), profileB()], minimumValidFeatures: 4)
        guard case .ranked(let list) = res else {
            return XCTFail("Expected ranked candidates")
        }
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list[0].liquidID, "LIQUID_A")
        XCTAssertEqual(list[1].liquidID, "LIQUID_B")
        XCTAssertLessThan(list[0].score, 0.5)
        XCTAssertGreaterThan(list[1].score, 20.0, "Lower-band separation must drive strong ranking separation")
    }

    func testR02ChangingTemperatureShiftsPredictionsAndTemperatureUncertaintyBroadensDenominator() throws {
        // At T = 30 C (+10 C from ref 20 C), Liquid A predicted values shift by 10 * slopesPerC:
        // [-18 + 1.5 = -16.5, 0.42 + 0.05 = 0.47, -12.5, 2480.0, 780.0]
        let scan30 = WaveObservation(
            featureNames: features,
            values: [-16.5, 0.47, -12.5, 2480.0, 780.0],
            variances: [0.04, 0.0001, 0.04, 16.0, 4.0],
            validMask: [true, true, true, true, true],
            temperatureC: 30.0,
            temperatureVarianceC2: 0.01,
            thermalProvenance: "qualifiedLiquidTemperature",
            setupID: setupID,
            captureID: "CAP-R02A"
        )
        let r30 = WaveThermalRegression.rank(scan30, profiles: [profileA()], minimumValidFeatures: 4)
        guard case .ranked(let c30) = r30 else { return XCTFail("Expected ranked at 30 C") }
        XCTAssertEqual(c30[0].score, 0.0, accuracy: 1e-12, "Exact temperature-shifted prediction should yield 0 residual")

        // Now offset values slightly from prediction and increase temperatureVarianceC2:
        // larger temperature uncertainty increases denom = v + r + b^2 * Var(T), lowering z^2.
        let lowVarScan = WaveObservation(
            featureNames: features,
            values: [-15.5, 0.49, -12.5, 2475.0, 770.0],
            variances: [0.04, 0.0001, 0.04, 16.0, 4.0],
            validMask: [true, true, true, true, true],
            temperatureC: 30.0,
            temperatureVarianceC2: 0.01,
            thermalProvenance: "qualifiedLiquidTemperature",
            setupID: setupID,
            captureID: "CAP-R02B"
        )
        let highVarScan = WaveObservation(
            featureNames: features,
            values: [-15.5, 0.49, -12.5, 2475.0, 770.0],
            variances: [0.04, 0.0001, 0.04, 16.0, 4.0],
            validMask: [true, true, true, true, true],
            temperatureC: 30.0,
            temperatureVarianceC2: 4.0,
            thermalProvenance: "qualifiedLiquidTemperature",
            setupID: setupID,
            captureID: "CAP-R02C"
        )
        guard case .ranked(let lowR) = WaveThermalRegression.rank(lowVarScan, profiles: [profileA()], minimumValidFeatures: 4),
              case .ranked(let highR) = WaveThermalRegression.rank(highVarScan, profiles: [profileA()], minimumValidFeatures: 4) else {
            return XCTFail("Expected ranked results")
        }
        XCTAssertLessThan(highR[0].score, lowR[0].score, "Propagated temperature uncertainty b^2*Var(T) must broaden denominator")
    }

    func testR03TooFewValidFeaturesReturnsInsufficientEvidence() {
        let scan = WaveObservation(
            featureNames: features,
            values: [-18.0, 0.42, -12.0, 2500.0, 820.0],
            variances: [0.04, 0.0001, 0.04, 16.0, 4.0],
            validMask: [false, false, false, true, true], // only 2 valid, lower-band masked out
            temperatureC: 20.0,
            temperatureVarianceC2: 0.04,
            thermalProvenance: "qualifiedLiquidTemperature",
            setupID: setupID,
            captureID: "CAP-R03"
        )
        let res = WaveThermalRegression.rank(scan, profiles: [profileA()], minimumValidFeatures: 4)
        guard case .insufficientEvidence = res else {
            return XCTFail("Expected insufficientEvidence when fewer than minimumValidFeatures are valid")
        }
    }

    func testR04UnqualifiedAmbientTemperatureNeverSilentlySubstitutedForLiquidTemperature() {
        let scan = WaveObservation(
            featureNames: features,
            values: [-18.0, 0.42, -12.0, 2500.0, 820.0],
            variances: [0.04, 0.0001, 0.04, 16.0, 4.0],
            validMask: [true, true, true, true, true],
            temperatureC: 20.0,
            temperatureVarianceC2: 0.04,
            thermalProvenance: "ambientRoomProxy",
            setupID: setupID,
            captureID: "CAP-R04"
        )
        let res = WaveThermalRegression.rank(scan, profiles: [profileA()], minimumValidFeatures: 4)
        guard case .insufficientEvidence(let reason) = res else {
            return XCTFail("Unqualified ambient proxy must fail closed")
        }
        XCTAssertTrue(reason.contains("thermal"))
    }

    func testR05UnknownLiquidAndOverlappingDistributionsProduceAbstentionNotForcedWinner() {
        // 1. Unknown liquid far from both A and B.
        let unknownScan = WaveObservation(
            featureNames: features,
            values: [-5.0, 0.90, -2.0, 3900.0, 300.0],
            variances: [0.04, 0.0001, 0.04, 16.0, 4.0],
            validMask: [true, true, true, true, true],
            temperatureC: 20.0,
            temperatureVarianceC2: 0.04,
            thermalProvenance: "qualifiedLiquidTemperature",
            setupID: setupID,
            captureID: "CAP-R05-UNK"
        )
        let unkRank = WaveThermalRegression.rank(unknownScan, profiles: [profileA(), profileB()], minimumValidFeatures: 4)
        let unkDec = WaveThermalRegression.evaluateDecision(unkRank, maxAcceptedScore: 2.5, minimumSeparationRatio: 1.5)
        guard case .abstain(let unkReason, let unkPrompt) = unkDec else {
            return XCTFail("Unknown liquid must abstain")
        }
        XCTAssertEqual(unkReason, "OUTSIDE_VALIDATED_DISTRIBUTION_UNKNOWN")
        XCTAssertEqual(unkPrompt, WaveThermalRegression.visualConfirmationPrompt)

        // 2. Overlapping class distributions (scan sits right between two close profiles).
        let overlapB = LiquidWaveLinearProfile(
            liquidID: "LIQUID_A_TWIN",
            setupID: setupID,
            featureNames: features,
            referenceTempC: 20.0,
            minTempC: 10.0,
            maxTempC: 35.0,
            intercepts: [-18.2, 0.41, -12.1, 2502.0, 822.0],
            slopesPerC: [0.15, 0.005, -0.05, -2.0, -4.0],
            residualVariances: [0.25, 0.0004, 0.30, 100.0, 25.0],
            validated: true,
            modelVersion: "WAVE-REG-V1"
        )
        let midScan = WaveObservation(
            featureNames: features,
            values: [-18.1, 0.415, -12.05, 2501.0, 821.0],
            variances: [0.04, 0.0001, 0.04, 16.0, 4.0],
            validMask: [true, true, true, true, true],
            temperatureC: 20.0,
            temperatureVarianceC2: 0.04,
            thermalProvenance: "qualifiedLiquidTemperature",
            setupID: setupID,
            captureID: "CAP-R05-OVL"
        )
        let ovlRank = WaveThermalRegression.rank(midScan, profiles: [profileA(), overlapB], minimumValidFeatures: 4)
        let ovlDec = WaveThermalRegression.evaluateDecision(ovlRank, maxAcceptedScore: 2.5, minimumSeparationRatio: 1.5)
        guard case .abstain(let ovlReason, _) = ovlDec else {
            return XCTFail("Overlapping distributions must abstain rather than forcing a winner")
        }
        XCTAssertEqual(ovlReason, "OVERLAPPING_CANDIDATE_DISTRIBUTIONS")
    }

    func testR06DifferentSetupOrUnvalidatedProfileIsIneligible() {
        let scan = WaveObservation(
            featureNames: features,
            values: [-18.0, 0.42, -12.0, 2500.0, 820.0],
            variances: [0.04, 0.0001, 0.04, 16.0, 4.0],
            validMask: [true, true, true, true, true],
            temperatureC: 20.0,
            temperatureVarianceC2: 0.04,
            thermalProvenance: "qualifiedLiquidTemperature",
            setupID: setupID,
            captureID: "CAP-R06"
        )
        let wrongSetup = profileA(validated: true, setup: "DIFFERENT_VESSEL_CUP_02")
        let unvalidated = profileA(validated: false, setup: setupID)

        let res = WaveThermalRegression.rank(scan, profiles: [wrongSetup, unvalidated], minimumValidFeatures: 4)
        guard case .insufficientEvidence(let msg) = res else {
            return XCTFail("Different setup and unvalidated profiles must be excluded")
        }
        XCTAssertEqual(msg, "No eligible validated profile")
    }

    func testR07FrozenPolicyAndM2PeakSelectionStayIsolatedAndUntouched() {
        // Frozen chemical classifier policy unchanged.
        XCTAssertEqual(CompilerValidationPolicy.frozen.acceptanceDistanceThreshold, 2.50, accuracy: 1e-12)
        XCTAssertEqual(CompilerValidationPolicy.frozen.maxNegativeFalseAccepts, 0)
        XCTAssertEqual(CompilerValidationPolicy.frozen.minimumPositiveRecall, 0.80, accuracy: 1e-12)
        XCTAssertEqual(CompilerValidationPolicy.frozen.minimumSeparationRatio, 1.50, accuracy: 1e-12)
        XCTAssertEqual(AcousticFeatureVector.defaultFeatureWeights, [1,1,1,1,1,1,1,1,1,1,1,0,0,0,0])

        // M2 isolated enum & default mode untouched.
        XCTAssertEqual(EchoDetectionMode.positiveCorrelationM0.rawValue, "M0_POSITIVE_CORR")
        XCTAssertEqual(EchoDetectionMode.analyticEnvelopeM2.rawValue, "M2_ANALYTIC_ENVELOPE")
    }

    func testR08ProvisionalVisualLabelsQuarantinedWithoutClassifierEnrollment() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LA_WaveReg_R08_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let store = AcousticCompilerStore(directoryURL: tempDir, preloadBundledSignatures: false)
        XCTAssertTrue(store.loadAllSignatures().isEmpty)

        var queue = ProvisionalLabelQueue()
        let label = ProvisionalVisualLabel(
            captureID: "CAP-R08",
            proposedLabel: "Clear Liquid (User Visual Note)",
            provenance: "operatorVisualConfirmation",
            recordedAt: Date(timeIntervalSince1970: 1_798_725_000)
        )
        queue.enqueue(label)

        XCTAssertEqual(queue.items.count, 1)
        XCTAssertFalse(queue.items[0].enrolledInClassifier, "Provisional visual labels must never auto-enroll")
        XCTAssertTrue(store.loadAllSignatures().isEmpty, "Compiler store must remain untouched")

        let data = try JSONEncoder().encode(queue)
        let decoded = try JSONDecoder().decode(ProvisionalLabelQueue.self, from: data)
        XCTAssertEqual(decoded, queue)
    }

    func testR09IndependentHoldoutReportsActualErrorAndAbstentionWithNoFivePercentClaim() throws {
        let records: [WaveHoldoutRecord] = [
            WaveHoldoutRecord(
                captureID: "H1",
                trueLiquidID: "LIQUID_A",
                outcome: .boundedCandidate(WaveCandidateScore(liquidID: "LIQUID_A", score: 0.3, featureCount: 5, modelVersion: "V1"))
            ),
            WaveHoldoutRecord(
                captureID: "H2",
                trueLiquidID: "LIQUID_A",
                outcome: .boundedCandidate(WaveCandidateScore(liquidID: "LIQUID_B", score: 0.8, featureCount: 5, modelVersion: "V1"))
            ),
            WaveHoldoutRecord(
                captureID: "H3",
                trueLiquidID: "UNKNOWN_OIL",
                outcome: .abstain(reason: "OUTSIDE_VALIDATED_DISTRIBUTION_UNKNOWN", visualPrompt: WaveThermalRegression.visualConfirmationPrompt)
            )
        ]

        let eval = WaveThermalRegression.evaluateHoldout(records)
        XCTAssertEqual(eval.totalCount, 3)
        XCTAssertEqual(eval.predictedCount, 2)
        XCTAssertEqual(eval.correctCount, 1)
        XCTAssertEqual(eval.errorCount, 1)
        XCTAssertEqual(eval.abstainedCount, 1)
        XCTAssertEqual(try XCTUnwrap(eval.errorRateAmongPredicted), 0.50, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(eval.abstentionRate), 1.0 / 3.0, accuracy: 1e-12)
        XCTAssertFalse(eval.empiricalFivePercentClaimSupported, "Must never assert a 5% guarantee without independent evidence")
    }
}
