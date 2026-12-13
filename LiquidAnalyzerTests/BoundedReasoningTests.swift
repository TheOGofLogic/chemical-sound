import Foundation
import XCTest
@testable import LiquidAnalyzer

/// Deterministic Slice 1 known-answer suite verifying:
/// - 5-state `EvidenceState` (`VALID`, `DEGRADED`, `MISSING`, `CONTEXT_UNRESOLVED`, `CONTRADICTORY`)
/// - Explicit `Channel A` / `Channel B` provenance & `CouplingQualityState` (`LA-ACOUSTIC-CHANNEL-ADDENDUM-001`)
/// - 9-state `InterpretationState` (`IDENTIFIED`, `RESEMBLES`, `AMBIGUOUS`, `UNKNOWN`, `REPEATED UNKNOWN`,
///   `CONTEXT CHANGE`, `MEASUREMENT DEGRADED`, `INSUFFICIENT EVIDENCE`, `CONFLICTING EVIDENCE`)
/// - Visible 5-axis `ConfidenceVector` (zero hidden scalar percentage)
/// - Strict ordered abstention `A1`–`A8`
/// - 5-question `BoundedExplanationReceipt` (`ILP-17`) and strict non-learning invariants.
final class BoundedReasoningTests: XCTestCase {

    private let spectrumFreqs = [1_500.0, 3_000.0, 6_000.0, 9_000.0]
    private let spectrumLosses = [2.0, 4.0, 6.0, 8.0]

    private func makeSpectrum(_ losses: [Double]) throws -> [AttenuationPoint] {
        try zip(spectrumFreqs, losses).map { f, l in
            try AttenuationPoint(
                frequencyHz: f,
                transmittedAmplitude: 1.0,
                receivedAmplitude: pow(10.0, -l / 20.0),
                insertionLossDB: l,
                snrDB: 26.0,
                qualityOutcome: .pass
            )
        }
    }

    private func makeProfile(
        id: String = "WATER_BENCH_V1",
        label: String = "Reference Water",
        peakMeanHz: Double = 12_345.0,
        tofMeanSeconds: Double = 0.0012345,
        thermalModel: ThermalCompensationModel? = nil
    ) -> LiquidProfile {
        LiquidProfile(
            profileID: id,
            liquidLabel: label,
            geometryCondition: "FIXED_JIG_V1",
            couplingMode: "DIRECT_CONTACT",
            featureDistributions: [
                "resonance_frequency_hz": GaussianFeatureDistribution(mean: 12_300.0, standardDeviation: 150.0, weight: 0.12, critical: false, minimumSimilarity: 0.60),
                "peak_frequency_hz": GaussianFeatureDistribution(mean: peakMeanHz, standardDeviation: 150.0, weight: 0.10, critical: false, minimumSimilarity: 0.60),
                "normalized_amplitude": GaussianFeatureDistribution(mean: 0.500, standardDeviation: 0.03, weight: 0.12, critical: true, minimumSimilarity: 0.70),
                "insertion_loss_db": GaussianFeatureDistribution(mean: 6.0206, standardDeviation: 0.25, weight: 0.10, critical: false, minimumSimilarity: 0.60),
                "time_of_flight_seconds": GaussianFeatureDistribution(mean: tofMeanSeconds, standardDeviation: 0.000010, weight: 0.15, critical: true, minimumSimilarity: 0.75),
                "waveform_shape_score": GaussianFeatureDistribution(mean: 0.980, standardDeviation: 0.02, weight: 0.13, critical: true, minimumSimilarity: 0.85),
                "thermal_time_constant_seconds": GaussianFeatureDistribution(mean: 1.2345, standardDeviation: 0.05, weight: 0.08, critical: false, minimumSimilarity: 0.60)
            ],
            attenuationSpectrum: SpectrumDistribution(
                frequenciesHz: spectrumFreqs,
                means: spectrumLosses,
                standardDeviations: [0.25, 0.25, 0.25, 0.25],
                weight: 0.20,
                critical: true,
                minimumSimilarity: 0.80
            ),
            thermalModel: thermalModel,
            requiresTemperatureValidation: thermalModel != nil
        )
    }

    private func makeReading(
        id: String = "SLICE1_READ_1",
        resHz: Double = 12_300.0,
        peakHz: Double = 12_345.0,
        normAmp: Double = 0.500,
        lossDB: Double = 6.0206,
        tofSec: Double = 0.0012345,
        shape: Double = 0.980,
        thermalTau: Double = 1.2345,
        tempC: Double? = 20.0,
        secondaryTempC: Double? = 20.0,
        anchorStable: Bool = true,
        snrDB: Double = 26.0,
        specLosses: [Double]? = nil,
        omitSpectrum: Bool = false
    ) throws -> LiquidReading {
        LiquidReading(
            readingID: id,
            temperatureC: tempC,
            secondaryTemperatureC: secondaryTempC,
            temperatureAnchorStable: anchorStable,
            resonanceFrequencyHz: resHz,
            peakFrequencyHz: peakHz,
            transmittedAmplitude: 1.0,
            receivedAmplitude: normAmp,
            normalizedAmplitude: normAmp,
            insertionLossDB: lossDB,
            attenuationSpectrum: omitSpectrum ? [] : try makeSpectrum(specLosses ?? spectrumLosses),
            timeOfFlightSeconds: tofSec,
            waveformShapeScore: shape,
            thermalResponse: ThermalResponseFingerprint(thermalTimeConstantSeconds: thermalTau),
            geometryCondition: "FIXED_JIG_V1",
            couplingMode: "DIRECT_CONTACT",
            snrDB: snrDB,
            clippingFraction: 0.0
        )
    }

    func testSlice1_IdentifiedHasHigh5AxisVector5QuestionsAndZeroScalarScore() throws {
        let p1 = makeProfile()
        let p2 = makeProfile(id: "MILK_BENCH_V1", label: "Reference Milk", peakMeanHz: 14_000.0, tofMeanSeconds: 0.0014500)
        let lib = LiquidProfileLibrary(libraryID: "SLICE1_LIB", profiles: [p1, p2])
        let initialHash = lib.libraryHashSHA256
        let reading = try makeReading()

        let decision = LiquidLibraryComparator.evaluateSingleReading(reading: reading, library: lib, mode: .quickScan1)
        let assessment = BoundedReasoningEvaluator.evaluate(decision: decision, library: lib)

        XCTAssertEqual(assessment.evidenceState, .valid)
        XCTAssertEqual(assessment.interpretationState, .identified)
        XCTAssertEqual(assessment.supportTier, .highEvidenceSupport)
        XCTAssertNil(assessment.triggeredAbstentionRule)
        XCTAssertEqual(assessment.confidenceVector.integrity, .pass)
        XCTAssertEqual(assessment.confidenceVector.completeness, .complete)
        XCTAssertEqual(assessment.confidenceVector.classFit, .coreInDistribution)
        XCTAssertEqual(assessment.confidenceVector.separation, .clear)
        XCTAssertEqual(assessment.confidenceVector.contradiction, .none)

        // Verify JSON encoding exposes strictly the 5 axes and NO hidden scalar percentage
        let vecData = try JSONEncoder().encode(assessment.confidenceVector)
        let vecDict = try XCTJSONDecoderHelper.decodeObject(vecData)
        XCTAssertEqual(Set(vecDict.keys), ["integrity", "completeness", "class_fit", "separation", "contradiction"])

        // Verify 5-question receipt & acoustic-criteria restraint & non-learning status
        XCTAssertEqual(assessment.explanationReceipt.protocolParentSHA256, "e88e2259b278b98a53a17265e44d97e4e0781a5fd4efb6c264274eb381e693ef")
        XCTAssertEqual(assessment.explanationReceipt.learningStatus, "DISABLED_SLICE1_NON_LEARNING")
        XCTAssertFalse(assessment.explanationReceipt.q1WhatWasObserved.isEmpty)
        XCTAssertFalse(assessment.explanationReceipt.q2WhatDidItResemble.isEmpty)
        XCTAssertFalse(assessment.explanationReceipt.q3WhatContradictedMatch.isEmpty)
        XCTAssertFalse(assessment.explanationReceipt.q4AlternativesConsidered.isEmpty)
        XCTAssertFalse(assessment.explanationReceipt.q5WhyOutcome.isEmpty)
        XCTAssertTrue(assessment.explanationReceipt.permittedStatement.contains("validated acoustic reference criteria"))
        XCTAssertEqual(lib.libraryHashSHA256, initialHash, "Slice 1 evaluation must never mutate Store B.")
    }

    func testSlice1_SingleScanBoundaryDowngradesToResemblesUnderModerateSupport() throws {
        let p1 = makeProfile()
        let lib = LiquidProfileLibrary(libraryID: "SLICE1_RESEMBLES_LIB", profiles: [p1])
        let reading = try makeReading()
        let decision = LiquidLibraryComparator.evaluateSingleReading(reading: reading, library: lib, mode: .quickScan1)
        let ctx = DualChannelEvidenceContext(requiresMultiScanConfirmationForIdentification: true)

        let assessment = BoundedReasoningEvaluator.evaluate(decision: decision, library: lib, dualChannel: ctx)
        XCTAssertEqual(assessment.evidenceState, .valid)
        XCTAssertEqual(assessment.interpretationState, .resembles)
        XCTAssertEqual(assessment.supportTier, .moderateEvidenceSupport)
        XCTAssertTrue(assessment.explanationReceipt.permittedStatement.contains("resemble"))
    }

    func testSlice1_ContextUnresolvedAndContextChangeRemainStrictlyDistinct() throws {
        let curve = ThermalFeatureCurve(linearCoeffPerC: 2.0, quadraticCoeffPerC2: 0.5)
        let thermalModel = ThermalCompensationModel(
            isCalibrated: true,
            calibrationID: "CAL_SLICE1",
            calibrationAnchorID: "ANCHOR_SLICE1",
            anchorStable: true,
            referenceTemperatureC: 20.0,
            validatedMinTempC: 15.0,
            validatedMaxTempC: 30.0,
            calibrationSampleCount: 20,
            featureCurves: ["peak_frequency_hz": curve]
        )
        let p1 = makeProfile(thermalModel: thermalModel)
        let lib = LiquidProfileLibrary(libraryID: "SLICE1_CTX_LIB", profiles: [p1])

        // 1. Unstable calibration anchor -> CONTEXT_UNRESOLVED -> INSUFFICIENT EVIDENCE (Rule A3), NEVER CONTEXT CHANGE
        let unstableReading = try makeReading(tempC: 22.0, secondaryTempC: 22.0, anchorStable: false)
        let unstableDecision = LiquidLibraryComparator.evaluateSingleReading(reading: unstableReading, library: lib, mode: .quickScan1)
        let unstableAssess = BoundedReasoningEvaluator.evaluate(
            decision: unstableDecision,
            library: lib,
            dualChannel: DualChannelEvidenceContext(hasValidatedContextShiftEvidence: true)
        )
        XCTAssertEqual(unstableAssess.evidenceState, .contextUnresolved)
        XCTAssertEqual(unstableAssess.interpretationState, .insufficientEvidence)
        XCTAssertEqual(unstableAssess.triggeredAbstentionRule, .ruleA3ContextUnresolved)

        // 2. Validated thermal shift -> VALID + CONTEXT CHANGE (Rule A4)
        let compensatedReading = try makeReading(peakHz: 12_351.0, tempC: 22.0, secondaryTempC: 22.0, anchorStable: true)
        let compensatedDecision = LiquidLibraryComparator.evaluateSingleReading(reading: compensatedReading, library: lib, mode: .quickScan1)
        let contextAssess = BoundedReasoningEvaluator.evaluate(
            decision: compensatedDecision,
            library: lib,
            dualChannel: DualChannelEvidenceContext(
                hasValidatedContextShiftEvidence: true,
                contextShiftDescription: "validated 2.0 C thermal offset"
            )
        )
        XCTAssertEqual(contextAssess.evidenceState, .valid)
        XCTAssertEqual(contextAssess.interpretationState, .contextChange)
        XCTAssertEqual(contextAssess.triggeredAbstentionRule, .ruleA4ContextShiftDominance)
    }

    func testSlice1_OrderedAbstentions_DegradedMissingAmbiguousUnknownRepeatedUnknownAndConflicting() throws {
        let p1 = makeProfile()
        let p2 = makeProfile(id: "MILK_BENCH_V1", label: "Reference Milk", peakMeanHz: 12_400.0, tofMeanSeconds: 0.0012380)
        let lib = LiquidProfileLibrary(libraryID: "SLICE1_ABSTAIN_LIB", profiles: [p1, p2])

        // Rule A1: Handshake fail OR uncalibrated thermal requirement -> DEGRADED -> MEASUREMENT DEGRADED
        let validReading = try makeReading()
        let validDecision = LiquidLibraryComparator.evaluateSingleReading(reading: validReading, library: lib, mode: .quickScan1)
        let degAssess = BoundedReasoningEvaluator.evaluate(decision: validDecision, library: lib, txHandshakeVerified: false)
        XCTAssertEqual(degAssess.evidenceState, .degraded)
        XCTAssertEqual(degAssess.interpretationState, .measurementDegraded)
        XCTAssertEqual(degAssess.triggeredAbstentionRule, .ruleA1IntegrityFailure)

        let uncalModel = ThermalCompensationModel(isCalibrated: false, referenceTemperatureC: 20.0, validatedMinTempC: 15.0, validatedMaxTempC: 30.0, calibrationSampleCount: 0)
        let uncalLib = LiquidProfileLibrary(libraryID: "UNCAL_LIB", profiles: [makeProfile(thermalModel: uncalModel)])
        let uncalDec = LiquidLibraryComparator.evaluateSingleReading(reading: validReading, library: uncalLib, mode: .quickScan1)
        let uncalAssess = BoundedReasoningEvaluator.evaluate(decision: uncalDec, library: uncalLib)
        XCTAssertEqual(uncalAssess.evidenceState, .degraded)
        XCTAssertEqual(uncalAssess.interpretationState, .measurementDegraded)
        XCTAssertEqual(uncalAssess.triggeredAbstentionRule, .ruleA1IntegrityFailure)

        // Rule A2: Empty Store B -> MISSING -> INSUFFICIENT EVIDENCE
        let emptyLib = LiquidProfileLibrary(libraryID: "EMPTY_STORE_B", profiles: [])
        let emptyDecision = LiquidLibraryComparator.evaluateSingleReading(reading: validReading, library: emptyLib, mode: .quickScan1)
        let missingAssess = BoundedReasoningEvaluator.evaluate(decision: emptyDecision, library: emptyLib)
        XCTAssertEqual(missingAssess.evidenceState, .missing)
        XCTAssertEqual(missingAssess.interpretationState, .insufficientEvidence)
        XCTAssertEqual(missingAssess.triggeredAbstentionRule, .ruleA2EssentialAttributeMissing)

        // Rule A5: Conflicting attenuation/ToF despite Water-like peak (AT-001 style) -> CONTRADICTORY -> CONFLICTING EVIDENCE
        let singleLib = LiquidProfileLibrary(libraryID: "SINGLE_WATER", profiles: [p1])
        let conflictReading = try makeReading(normAmp: 0.12, tofSec: 0.0021000, shape: 0.30, specLosses: [14.0, 18.0, 24.0, 30.0])
        let conflictDecision = LiquidLibraryComparator.evaluateSingleReading(reading: conflictReading, library: singleLib, mode: .quickScan1)
        let conflictAssess = BoundedReasoningEvaluator.evaluate(decision: conflictDecision, library: singleLib)
        XCTAssertEqual(conflictAssess.evidenceState, .contradictory)
        XCTAssertEqual(conflictAssess.interpretationState, .conflictingEvidence)
        XCTAssertEqual(conflictAssess.triggeredAbstentionRule, .ruleA5CriticalContradiction)

        // Rule A6: Close overlapping profiles -> AMBIGUOUS
        let ambigDecision = LiquidLibraryComparator.evaluateSingleReading(reading: validReading, library: lib, mode: .quickScan1)
        let ambigAssess = BoundedReasoningEvaluator.evaluate(decision: ambigDecision, library: lib)
        XCTAssertEqual(ambigAssess.interpretationState, .ambiguous)
        XCTAssertEqual(ambigAssess.triggeredAbstentionRule, .ruleA6CompetitorOverlap)

        // Rule A7: Out-of-distribution -> UNKNOWN vs REPEATED UNKNOWN (read-only Store C descriptor)
        let oodReading = try makeReading(resHz: 5_000.0, peakHz: 5_000.0, normAmp: 0.10, lossDB: 22.0, tofSec: 0.0025000, shape: 0.20, thermalTau: 4.5, specLosses: [20.0, 22.0, 25.0, 28.0])
        let oodDecision = LiquidLibraryComparator.evaluateSingleReading(reading: oodReading, library: singleLib, mode: .quickScan1)
        let unkAssess = BoundedReasoningEvaluator.evaluate(decision: oodDecision, library: singleLib)
        XCTAssertEqual(unkAssess.interpretationState, .unknown)
        XCTAssertEqual(unkAssess.triggeredAbstentionRule, .ruleA7OutsideKnownPopulation)

        let repUnkAssess = BoundedReasoningEvaluator.evaluate(
            decision: oodDecision,
            library: singleLib,
            dualChannel: DualChannelEvidenceContext(storeCClusterMatchID: "UNKNOWN_CLUSTER_A", storeCClusterObservationCount: 3)
        )
        XCTAssertEqual(repUnkAssess.interpretationState, .repeatedUnknown)
        XCTAssertEqual(repUnkAssess.triggeredAbstentionRule, .ruleA7OutsideKnownPopulation)

        // Rule A8: Unvalidated Store B entry -> INSUFFICIENT EVIDENCE
        let unvalAssess = BoundedReasoningEvaluator.evaluate(
            decision: LiquidLibraryComparator.evaluateSingleReading(reading: validReading, library: singleLib, mode: .quickScan1),
            library: singleLib,
            dualChannel: DualChannelEvidenceContext(isCandidateStoreBEntryValidated: false)
        )
        XCTAssertEqual(unvalAssess.interpretationState, .insufficientEvidence)
        XCTAssertEqual(unvalAssess.triggeredAbstentionRule, .ruleA8UnvalidatedSourceBlock)
    }

    func testSlice1_DualChannelProvenanceRules_ChannelBConstraintsAndAmplitudeInvariant() throws {
        let p1 = makeProfile()
        let lib = LiquidProfileLibrary(libraryID: "SLICE1_CH_LIB", profiles: [p1])
        let reading = try makeReading()
        let decision = LiquidLibraryComparator.evaluateSingleReading(reading: reading, library: lib, mode: .quickScan1)

        // 1. Missing Channel B does NOT block qualified Channel A
        let chAOnly = DualChannelEvidenceContext(channelA: .defaultAirbornePresent(), channelB: nil, crossChannelAgreement: .singleChannelAOnly)
        let chAOnlyAssess = BoundedReasoningEvaluator.evaluate(decision: decision, library: lib, dualChannel: chAOnly)
        XCTAssertEqual(chAOnlyAssess.interpretationState, .identified)

        // 2. High Channel B raw amplitude with UNRESOLVED coupling MUST NOT elevate confidence
        let loudUnresolvedChB = ChannelEvidenceDescriptor(
            channel: .channelB_StructuralContact,
            isPresent: true,
            couplingQualityState: .unresolved,
            containerSpec: "GLASS_BOTTLE_250ML",
            couplingNote: "High raw coupling gain without baseline stability check.",
            isExperimentallyValidated: false,
            rawAmplitudeMagnitude: 0.99
        )
        let loudUnresolvedAssess = BoundedReasoningEvaluator.evaluate(
            decision: decision,
            library: lib,
            dualChannel: DualChannelEvidenceContext(
                channelA: .defaultAirbornePresent(),
                channelB: loudUnresolvedChB,
                crossChannelAgreement: .unresolved
            )
        )
        XCTAssertEqual(loudUnresolvedAssess.evidenceState, .contextUnresolved)
        XCTAssertEqual(loudUnresolvedAssess.interpretationState, .insufficientEvidence)
        XCTAssertEqual(loudUnresolvedAssess.supportTier, .insufficientEvidence)

        // 3. Cross-channel disagreement forces CONTRADICTORY -> CONFLICTING EVIDENCE
        let qualifiedChB = ChannelEvidenceDescriptor(
            channel: .channelB_StructuralContact,
            isPresent: true,
            couplingQualityState: .qualified,
            containerSpec: "GLASS_BOTTLE_250ML",
            isExperimentallyValidated: true
        )
        let disagreeAssess = BoundedReasoningEvaluator.evaluate(
            decision: decision,
            library: lib,
            dualChannel: DualChannelEvidenceContext(
                channelA: .defaultAirbornePresent(),
                channelB: qualifiedChB,
                crossChannelAgreement: .disagreeing
            )
        )
        XCTAssertEqual(disagreeAssess.evidenceState, .contradictory)
        XCTAssertEqual(disagreeAssess.interpretationState, .conflictingEvidence)
        XCTAssertEqual(disagreeAssess.triggeredAbstentionRule, .ruleA5CriticalContradiction)
    }
}

private enum XCTJSONDecoderHelper {
    static func decodeObject(_ data: Data) throws -> [String: Any] {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return obj
    }
}
