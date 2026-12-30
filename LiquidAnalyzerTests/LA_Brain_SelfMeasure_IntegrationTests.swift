import Foundation
import XCTest
@testable import LiquidAnalyzer

// Integration tests (I01–I04) for SelfMeasureBrainBridge, OpticalEscalation,
// IOSThermalContext, and non-destructive LiquidAnalyzerUnifiedBrainAdapter.
final class LABrainSelfMeasureIntegrationTests: XCTestCase {
    private func makeConsistentMeasurement() -> SelfMeasurement {
        SelfMeasurement(
            status: .consistent,
            acousticDistanceMM: 300.0,
            operatorDistanceMM: 300.0,
            estimatedAirTemperatureC: 20.0,
            predictedEchoMS: 1.897,
            observedEchoMS: 1.898,
            residualMS: 0.001,
            directCorrelation: 0.99,
            echoCorrelation: 0.92,
            phoneThermalState: "nominal",
            reason: "CALIBRATED_AIR_PATH_CONSISTENT"
        )
    }

    private func makeScan(_ id: String) -> AcousticScan {
        AcousticScan(
            scanID: id,
            peaks: [
                Resonance(hz: 2240, db: -97.0, decayDBPerS: 760.0),
                Resonance(hz: 2505, db: -96.0, decayDBPerS: 1000.0)
            ],
            centroidHz: 4200,
            hfScatterDB: -2.5,
            subbandsDB: [1.5, 5.0, 1.5, -0.9, -0.9, -6.2],
            context: UnifiedBrainContext(
                vesselID: "CUP_01",
                nominalFillML: 450,
                roomTempC: 21.4,
                liquidTempC: 27.0,
                phoneThermalState: "nominal",
                operatorDistanceMM: 300,
                pathDistanceMM: 300,
                pathCalibrationLatencyMS: 0.15,
                echoDelayMS: 1.89,
                elapsedSinceFillS: 60,
                timestamp: Date(timeIntervalSince1970: 1_798_585_000)
            ),
            rawRecordingID: "raw_\(id).wav"
        )
    }

    func testI01BridgeBlocksRecognitionAndAsksToSeeWhenSelfMeasureRequestsVision() {
        let scans = (0..<10).map { makeScan("t\($0)") }
        let fp = FingerprintBuilder.build(scans)!
        let validatedWater = Identity(
            id: UUID(),
            label: "Municipal Tap Water",
            state: .validated,
            fingerprint: fp,
            validationReceipt: "rcpt-1",
            signiaSoundFile: "water_signia_v1.wav",
            soundVersion: 1
        )
        let missingEcho = SelfMeasurement(
            status: .requestVision,
            acousticDistanceMM: nil,
            operatorDistanceMM: 300,
            estimatedAirTemperatureC: nil,
            predictedEchoMS: nil,
            observedEchoMS: nil,
            residualMS: nil,
            directCorrelation: nil,
            echoCorrelation: nil,
            phoneThermalState: "nominal",
            reason: "NO_TIMING_CONSISTENT_ECHO"
        )
        let fusion = FusionEvidence(
            thermometerSupported: true,
            visionSupported: true,
            contextCompatible: true,
            independentValidationSatisfied: true
        )
        let decision = SelfMeasureBrainBridge.decide(
            scan: makeScan("probe"),
            library: [validatedWater],
            fusion: fusion,
            measurement: missingEcho,
            calibratedMultibandGate: 2.5
        )
        XCTAssertEqual(decision.result.verdict, .insufficientEvidence)
        XCTAssertNil(decision.result.soundFile)
        XCTAssertTrue(decision.askToSee)
        XCTAssertEqual(decision.prompt, "Can I see it?")
    }

    func testI02BridgeRecognizesValidatedSigniaOnlyWhenConsistentCalibratedAndIndependent() {
        let scans = (0..<10).map { makeScan("t\($0)") }
        let fp = FingerprintBuilder.build(scans)!
        let validatedWater = Identity(
            id: UUID(),
            label: "Municipal Tap Water",
            state: .validated,
            fingerprint: fp,
            validationReceipt: "rcpt-1",
            signiaSoundFile: "water_signia_v1.wav",
            soundVersion: 1
        )
        let fusion = FusionEvidence(
            thermometerSupported: true,
            visionSupported: true,
            contextCompatible: true,
            independentValidationSatisfied: true
        )
        let decision = SelfMeasureBrainBridge.decide(
            scan: makeScan("probe"),
            library: [validatedWater],
            fusion: fusion,
            measurement: makeConsistentMeasurement(),
            calibratedMultibandGate: 2.5
        )
        XCTAssertEqual(decision.result.verdict, .recognized)
        XCTAssertEqual(decision.result.label, "Municipal Tap Water")
        XCTAssertEqual(decision.result.soundFile, "water_signia_v1.wav")
        XCTAssertFalse(decision.askToSee)
        XCTAssertNil(decision.prompt)
    }

    func testI03OpticalEscalationConsentAndIndependentValidationGuards() {
        let unresolved = BrainResult(
            verdict: .unknown,
            label: nil,
            soundFile: nil,
            reason: "NO_VALIDATED_MATCH",
            distance: nil
        )
        let consistent = makeConsistentMeasurement()
        XCTAssertTrue(OpticalEscalation.shouldAskToSee(consistent, recognition: unresolved))
        XCTAssertEqual(OpticalEscalation.prompt(consistent, recognition: unresolved), "Can I see it?")

        let unconsented = OpticalReviewRecord(
            status: .independentlyValidated,
            userConsent: false,
            imageReferenceID: "img-1",
            reviewedReferenceID: "H2O_DIST",
            validationReceipt: "rcpt-1"
        )
        let unvalidated = OpticalReviewRecord(
            status: .imageProvided,
            userConsent: true,
            imageReferenceID: "img-1",
            reviewedReferenceID: "H2O_DIST",
            validationReceipt: nil
        )
        let validated = OpticalReviewRecord(
            status: .independentlyValidated,
            userConsent: true,
            imageReferenceID: "img-1",
            reviewedReferenceID: "H2O_DIST",
            validationReceipt: "rcpt-1"
        )
        XCTAssertFalse(OpticalEscalation.canSupportIdentity(unconsented))
        XCTAssertFalse(OpticalEscalation.canSupportIdentity(unvalidated))
        XCTAssertTrue(OpticalEscalation.canSupportIdentity(validated))
    }

    func testI04ThermalContextAndFrozenCompilerPolicyRemainUntouched() {
        let state = IOSThermalContext.currentState()
        XCTAssertTrue(["nominal", "fair", "serious", "critical", "unknown"].contains(state))

        // Verify frozen Build 54 validation policy constants remain untouched after integration.
        let p = CompilerValidationPolicy.frozen
        XCTAssertEqual(p.acceptanceDistanceThreshold, 2.50, accuracy: 1e-12)
        XCTAssertEqual(p.maxNegativeFalseAccepts, 0)
        XCTAssertEqual(p.minimumPositiveRecall, 0.80, accuracy: 1e-12)
        XCTAssertEqual(p.minimumSeparationRatio, 1.50, accuracy: 1e-12)
        XCTAssertEqual(AcousticFeatureVector.defaultFeatureWeights, [1,1,1,1,1,1,1,1,1,1,1,0,0,0,0])
    }
}
