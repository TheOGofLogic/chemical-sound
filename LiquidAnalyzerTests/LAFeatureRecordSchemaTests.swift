import Foundation
import XCTest
@testable import LiquidAnalyzer

final class LAFeatureRecordSchemaTests: XCTestCase {

    func testUncalibratedVelocityCannotBeEncodedAsDirectlyMeasured() {
        let badVelocity = LAScalarFeature(
            name: "soundVelocityMPerSec",
            value: 1_482.3,
            unit: "m/s",
            status: .directlyMeasured,
            validity: .valid
        )
        let record = makeMinimalRecord(velocityFeature: badVelocity)

        XCTAssertThrowsError(try record.validatedJSONData()) { error in
            XCTAssertEqual(
                error as? LAFeatureSchemaViolation,
                .uncalibratedFieldMarkedDirectlyMeasured("propagation.soundVelocityMPerSec")
            )
        }
    }

    func testDerivedCalibratedFieldRequiresExplicitCalibrationID() {
        let missingCalID = LAScalarFeature(
            name: "soundVelocityMPerSec",
            value: 1_482.3,
            unit: "m/s",
            status: .derivedCalibrated,
            validity: .valid,
            calibrationID: nil
        )
        let record = makeMinimalRecord(velocityFeature: missingCalID)

        XCTAssertThrowsError(try record.validatedJSONData()) { error in
            XCTAssertEqual(
                error as? LAFeatureSchemaViolation,
                .derivedCalibratedMissingCalibrationID("propagation.soundVelocityMPerSec")
            )
        }
    }

    func testConsumerScanItemBuildsGateCompliantLAFeatureRecord() throws {
        let feat = ExtractedConsumerFeatures(
            activeSNRDB: 21.5,
            peakDBFS: -6.0,
            clippedSamples: 0,
            dominantPeakHz: 2_554.6,
            spectralCentroidHz: 2_820.0,
            midToHighBandDB: 5.4,
            decaySlopeDBPerSec: 621.0,
            highFreqBubbleScatterDB: -8.2,
            tailSNRDB: 14.0
        )
        let item = ConsumerScanItem(
            scanSequenceNumber: 1,
            status: .unmatchedSignature,
            title: "Acoustic Response",
            formulaDisplay: "",
            statusBadgeText: "Measured",
            confidencePercent: nil,
            scientificNote: "",
            constituents: [],
            tuneProfile: ChemicalTuneProfile(formulaDisplay: "", mappingSummary: "", baseFrequenciesHz: [440.0]),
            measuredPeakHz: feat.dominantPeakHz,
            measuredCentroidHz: feat.spectralCentroidHz,
            measuredDecayDBPerSec: feat.decaySlopeDBPerSec,
            measuredFeatures: feat
        )

        let waterRef = ReferencePhysicsCatalogLoader.referenceProperties(forChemicalRecordID: "H2O_DIST")
        let rec = LAFeatureRecord.from(
            scanItem: item,
            sessionID: "LA-MDMP-1-S01",
            placementID: "P1",
            classLabel: .water,
            groundTruthStatus: .labeledControl,
            temperatureC: 20.0,
            fillVolumeMl: 100.0,
            referencePhysics: waterRef
        )

        let jsonData = try rec.validatedJSONData()
        let decoded = try JSONDecoder().decode(LAFeatureRecord.self, from: jsonData)
        XCTAssertEqual(decoded.schemaVersion, "LA-FEATURES/1.0")
        XCTAssertEqual(decoded.featureDomains.propagation.soundVelocityMPerSec?.validity, .calibrationRequired)
        XCTAssertEqual(decoded.featureDomains.nonlinearity.nonlinearityBA?.validity, .calibrationRequired)
        XCTAssertEqual(decoded.featureDomains.surfaceAndInterface.surfaceTensionNPerM?.validity, .notMeasured)
        XCTAssertEqual(decoded.featureDomains.resonance.dominantDetectedPeakHz?.status, .directlyMeasured)
        XCTAssertTrue((decoded.referenceProperties ?? []).allSatisfy { $0.status == "REFERENCE_ONLY" && !$0.sourceCitation.isEmpty })
    }

    func testValidationRecordFreezesBlindPredictionBeforeGroundTruthReveal() throws {
        let acq = LAUnknownAcquisitionEntry(
            acquisition_id: "ACQ_0001",
            training_group_id: nil,
            run_number: 1,
            device_model: "iPhone",
            placement_id: "P5",
            setup_type: "direct_contact",
            temperature_f: 68.0,
            reference_status: "blind",
            measured_features: [
                LARawMeasuredFeature(feature_id: "dominantPeakHz", feature_value: 2_554.6, unit: "Hz")
            ]
        )

        let frozenAmbig = LAFrozenClassifierResult.freeze(
            predictedSampleID: nil,
            decision: .ambiguous,
            bestMatchScore: 0.72,
            secondBestSampleID: "OIL_VEG_SOY",
            secondBestScore: 0.69,
            confidenceMargin: 0.03
        )
        var record = LAValidationRecord(
            testIdentification: LAValidationTestIdentification(
                validation_test_id: "VAL_TEST_001",
                protocol_version: "LA-MDMP-1",
                library_version: "PASL-1.0",
                blind_test: true
            ),
            unknownAcquisition: LAUnknownAcquisitionBlock(test_sample_code: "BLIND_A1", acquisitions: [acq]),
            candidateComparisons: [],
            frozenClassifierResult: frozenAmbig
        )

        XCTAssertNil(record.ground_truth_reveal)
        try record.revealGroundTruth(trueSampleID: "H2O_DIST", notes: "Revealed post-freeze")
        XCTAssertEqual(record.ground_truth_reveal?.true_sample_id, "H2O_DIST")
        // AMBIGUOUS must NOT silently convert into FAIL
        XCTAssertEqual(record.ground_truth_reveal?.validation_status, .ambiguous)
        XCTAssertNil(record.ground_truth_reveal?.prediction_correct)
    }

    private func makeMinimalRecord(velocityFeature: LAScalarFeature) -> LAFeatureRecord {
        LAFeatureRecord(
            schemaVersion: LAFeatureRecord.canonicalSchemaVersion,
            recordID: UUID().uuidString.lowercased(),
            sessionID: "TEST_SESSION",
            placementID: "P1",
            sweepID: "SCAN_0001",
            classLabel: .unknown,
            groundTruthStatus: .unlabeled,
            acquisition: LAAcquisitionMetadata(
                timestamp: "2026-12-07T22:00:00Z",
                deviceModel: "iPhone",
                appBuild: "0.9.0-b43",
                sampleRateHz: 48_000.0,
                containerID: "BEAKER_1",
                geometryID: "DIRECT_CONTACT",
                temperatureC: 20.0,
                fillVolumeMl: 100.0
            ),
            quality: LAQualityBlock(
                attemptedBursts: 1,
                acceptedBursts: 1,
                clippedSamples: 0,
                activeSNRDb: 22.0,
                alignmentCorrelation: nil,
                acquisitionValidity: .valid
            ),
            featureDomains: LAFeatureDomains(
                attenuationAndDecay: LAAttenuationAndDecayDomain(
                    temporalDecayDbPerSec: nil,
                    tailEnergyRatio: nil,
                    spectralAttenuationSlopeDbPerKhz: nil,
                    lowMidEnergyRatioDb: nil,
                    highLowEnergyRatioDb: nil,
                    intrinsicAttenuationDbPerM: .calibrationRequired(name: "intrinsicAttenuationDbPerM", unit: "dB/m")
                ),
                propagation: LAPropagationDomain(
                    relativeDelayMs: nil,
                    fractionalDelaySamples: nil,
                    groupDelayMs: nil,
                    soundVelocityMPerSec: velocityFeature
                ),
                dispersion: LADispersionDomain(
                    groupDelaySlopeUsPerKhz: nil,
                    phaseSlopeRadPerKhz: nil,
                    dispersionCoefficient: .calibrationRequired(name: "dispersionCoefficient", unit: "m/(s*kHz)"),
                    frequencyDelayCurve: nil
                ),
                resonance: LAResonanceDomain(dominantDetectedPeakHz: nil, detectedPeaks: [], peakCount: 0),
                nonlinearity: LANonlinearityDomain(
                    secondHarmonicRatioDb: nil,
                    thirdHarmonicRatioDb: nil,
                    totalHarmonicDistortion: nil,
                    amplitudeDependenceSlope: nil,
                    nonlinearityBA: .calibrationRequired(name: "nonlinearityBA", unit: "dimensionless")
                ),
                impedanceAndReflection: LAImpedanceAndReflectionDomain(
                    normalizedEchoEnergy: nil,
                    reflectionAmplitudeRatio: nil,
                    reflectionLossDb: nil,
                    acousticImpedanceRayl: .calibrationRequired(name: "acousticImpedanceRayl", unit: "Pa*s/m")
                ),
                surfaceAndInterface: LASurfaceAndInterfaceDomain(
                    interfaceResponseProxy: nil,
                    meniscusSensitivityProxy: nil,
                    surfaceWaveVelocityMPerSec: .notMeasured(name: "surfaceWaveVelocityMPerSec", unit: "m/s"),
                    capillaryWavelengthMm: .notMeasured(name: "capillaryWavelengthMm", unit: "mm"),
                    surfaceTensionNPerM: .notMeasured(name: "surfaceTensionNPerM", unit: "N/m")
                ),
                spectralShape: LASpectralShapeDomain(
                    spectralCentroidHz: nil,
                    spectralFlatness: nil,
                    highFrequencyScatterDb: nil,
                    midToHighBandDb: nil,
                    spectralEnvelopeDb: nil,
                    subBandShapeDb: nil
                )
            ),
            referenceProperties: nil,
            processing: nil
        )
    }

    // MARK: - Strict Blind Validation Decision Engine & Semantic Validator Tests

    func testBlindDecisionHierarchyCoversAllFiveOutcomes() {
        let t = LABlindThresholds.strictV1

        let insuf = LABlindDecisionEngine.evaluate(
            usableFeatureCount: 5, featureCoverage: 0.625, matchRatio: 1.0,
            bestMatchScore: 0.95, confidenceMargin: 0.20,
            hardFeatureFailures: 0, criticalFeatureFailure: false, thresholds: t
        )
        XCTAssertEqual(insuf.decision, .insufficientData)

        let noMatch = LABlindDecisionEngine.evaluate(
            usableFeatureCount: 8, featureCoverage: 1.0, matchRatio: 0.60,
            bestMatchScore: 0.88, confidenceMargin: 0.20,
            hardFeatureFailures: 0, criticalFeatureFailure: false, thresholds: t
        )
        XCTAssertEqual(noMatch.decision, .noMatch)

        let amb = LABlindDecisionEngine.evaluate(
            usableFeatureCount: 8, featureCoverage: 1.0, matchRatio: 0.875,
            bestMatchScore: 0.91, confidenceMargin: 0.04,
            hardFeatureFailures: 0, criticalFeatureFailure: false, thresholds: t
        )
        XCTAssertEqual(amb.decision, .ambiguous)

        let match = LABlindDecisionEngine.evaluate(
            usableFeatureCount: 8, featureCoverage: 1.0, matchRatio: 0.875,
            bestMatchScore: 0.91, confidenceMargin: 0.12,
            hardFeatureFailures: 1, criticalFeatureFailure: false, thresholds: t
        )
        XCTAssertEqual(match.decision, .match)

        let possible = LABlindDecisionEngine.evaluate(
            usableFeatureCount: 8, featureCoverage: 1.0, matchRatio: 0.875,
            bestMatchScore: 0.82, confidenceMargin: 0.15,
            hardFeatureFailures: 0, criticalFeatureFailure: false, thresholds: t
        )
        XCTAssertEqual(possible.decision, .possibleMatch)
    }

    func testBlindValidationResultHandlesInLibraryAndOutOfLibraryOutcomes() {
        let oolFalse = LABlindDecisionEngine.deriveValidationResult(
            decision: .match, bestCandidateSampleID: "WATER",
            libraryMembership: .outOfLibrary, trueSampleID: nil
        )
        XCTAssertEqual(oolFalse.validationStatus, .failFalseMatch)
        XCTAssertTrue(oolFalse.countsAsFailure)
        XCTAssertFalse(oolFalse.countsAsSuccess)

        let oolPass = LABlindDecisionEngine.deriveValidationResult(
            decision: .noMatch, bestCandidateSampleID: nil,
            libraryMembership: .outOfLibrary, trueSampleID: nil
        )
        XCTAssertEqual(oolPass.validationStatus, .pass)
        XCTAssertTrue(oolPass.countsAsSuccess)

        let missed = LABlindDecisionEngine.deriveValidationResult(
            decision: .noMatch, bestCandidateSampleID: nil,
            libraryMembership: .inLibrary, trueSampleID: "WATER"
        )
        XCTAssertEqual(missed.validationStatus, .failMissedIdentification)
        XCTAssertTrue(missed.countsAsFailure)

        let amb = LABlindDecisionEngine.deriveValidationResult(
            decision: .ambiguous, bestCandidateSampleID: "WATER",
            libraryMembership: .inLibrary, trueSampleID: "WATER"
        )
        XCTAssertEqual(amb.validationStatus, .inconclusiveAmbiguous)
        XCTAssertNil(amb.predictionCorrect)
        XCTAssertFalse(amb.countsAsSuccess)
        XCTAssertFalse(amb.countsAsFailure)
    }

    func testBlindSemanticValidatorCatchesMathDriftAndPrematureReveal() {
        let validRecord = makeSampleBlindRecord(
            testID: "LA-VAL-SWIFT-001",
            bestScore: 0.91,
            secondScore: 0.75,
            marginOverride: nil,
            revealedAt: "2026-12-07T23:05:00Z"
        )
        let okReport = LABlindSemanticValidator.validate(validRecord)
        XCTAssertTrue(okReport.semanticPass, "Errors: \(okReport.errors)")
        XCTAssertTrue(okReport.scientificIdentificationPass)

        let badMargin = makeSampleBlindRecord(
            testID: "LA-VAL-SWIFT-002",
            bestScore: 0.91,
            secondScore: 0.75,
            marginOverride: 0.25,
            revealedAt: "2026-12-07T23:05:00Z"
        )
        let badMarginReport = LABlindSemanticValidator.validate(badMargin)
        XCTAssertFalse(badMarginReport.semanticPass)

        let badChronology = makeSampleBlindRecord(
            testID: "LA-VAL-SWIFT-003",
            bestScore: 0.91,
            secondScore: 0.75,
            marginOverride: nil,
            revealedAt: "2026-12-07T22:55:00Z"
        )
        let badTimeReport = LABlindSemanticValidator.validate(badChronology)
        XCTAssertFalse(badTimeReport.semanticPass)
    }

    func testBlindStudyAcceptanceEvaluatorEnforcesEightGates() {
        let waterRec = makeSampleBlindRecord(testID: "LA-VAL-ST-W1", bestID: "WATER", trueID: "WATER")
        let milkRec = makeSampleBlindRecord(testID: "LA-VAL-ST-M1", bestID: "WHOLE_MILK", trueID: "WHOLE_MILK")
        let passReport = LABlindStudyAcceptanceEvaluator.evaluate(
            records: [waterRec, milkRec],
            expectedLibrarySamples: ["WATER", "WHOLE_MILK"]
        )
        XCTAssertTrue(passReport.studyPass, "Failed gates: \(passReport.failedGates)")

        let leakReport = LABlindStudyAcceptanceEvaluator.evaluate(
            records: [waterRec, milkRec],
            expectedLibrarySamples: ["WATER", "WHOLE_MILK"],
            trainingAcquisitionIDs: ["LA-VAL-ST-W1_ACQ_1"]
        )
        XCTAssertFalse(leakReport.studyPass)
        XCTAssertTrue(leakReport.failedGates.contains("zero_train_test_acquisition_leakage"))
    }

    private func makeSampleBlindRecord(
        testID: String,
        bestID: String = "WATER",
        secondID: String = "WHOLE_MILK",
        trueID: String = "WATER",
        bestScore: Double = 0.91,
        secondScore: Double = 0.75,
        marginOverride: Double? = nil,
        revealedAt: String = "2026-12-07T23:05:00Z"
    ) -> LABlindValidationRecord {
        let feats: [LABlindFeatureComparison] = (1...8).map { i in
            let center = Double(100 + i * 10)
            let q = center + 0.5
            return LABlindFeatureComparison(
                featureID: "f\(i)",
                criticalFeature: i == 1,
                libraryCenter: center,
                libraryMin: center - 2.0,
                libraryMax: center + 2.0,
                queryValue: q,
                unit: "Hz",
                absoluteDifference: abs(q - center),
                normalizedDifference: 0.25,
                appliedTolerance: 2.0,
                withinTolerance: true,
                hardFailure: false,
                featureMatchScore: 0.95,
                featureWeight: 1.0
            )
        }
        let cand1 = LABlindCandidateResult(
            candidateSampleID: bestID,
            candidateRank: 1,
            totalExpectedFeatures: 8,
            usableFeatureCount: 8,
            featureCoverage: 1.0,
            matchedFeatureCount: 8,
            matchRatio: 1.0,
            hardFeatureFailures: 0,
            criticalFeatureFailure: false,
            overallMatchScore: bestScore,
            featureResults: feats
        )
        let cand2 = LABlindCandidateResult(
            candidateSampleID: secondID,
            candidateRank: 2,
            totalExpectedFeatures: 8,
            usableFeatureCount: 8,
            featureCoverage: 1.0,
            matchedFeatureCount: 8,
            matchRatio: 1.0,
            hardFeatureFailures: 0,
            criticalFeatureFailure: false,
            overallMatchScore: secondScore,
            featureResults: feats
        )
        let margin = marginOverride ?? (bestScore - secondScore)
        let (decision, checks) = LABlindDecisionEngine.evaluate(
            usableFeatureCount: 8, featureCoverage: 1.0, matchRatio: 1.0,
            bestMatchScore: bestScore, confidenceMargin: margin,
            hardFeatureFailures: 0, criticalFeatureFailure: false, thresholds: .strictV1
        )
        let vr = LABlindDecisionEngine.deriveValidationResult(
            decision: decision, bestCandidateSampleID: bestID,
            libraryMembership: .inLibrary, trueSampleID: trueID
        )
        return LABlindValidationRecord(
            validationTestID: testID,
            protocolVersion: "1.0.0",
            libraryVersion: "LSL-2.0",
            classifierVersion: "la-mdmp1-v1.0",
            blindTest: true,
            thresholds: .strictV1,
            unknownSample: LABlindUnknownSample(
                testSampleCode: "CODE_\(testID)",
                expectedLibraryMembership: .hidden,
                acquisitions: [
                    LABlindAcquisition(
                        acquisitionID: "\(testID)_ACQ_1",
                        runNumber: 1,
                        placementID: "P5",
                        setupType: .directContact,
                        temperatureF: 70.0,
                        features: (1...8).map { i in
                            LABlindMeasuredFeature(featureID: "f\(i)", featureValue: Double(100 + i * 10) + 0.5, unit: "Hz")
                        }
                    )
                ]
            ),
            candidateResults: [cand1, cand2],
            frozenPrediction: LABlindFrozenPrediction(
                decision: decision,
                bestCandidateSampleID: bestID,
                secondBestCandidateSampleID: secondID,
                bestMatchScore: bestScore,
                secondBestScore: secondScore,
                confidenceMargin: margin,
                usableFeatureCount: 8,
                featureCoverage: 1.0,
                matchRatio: 1.0,
                hardFeatureFailures: 0,
                criticalFeatureFailure: false,
                thresholdChecks: checks
            ),
            predictionFrozenAt: "2026-12-07T23:00:00Z",
            groundTruth: LABlindGroundTruth(
                revealedAfterPredictionFreeze: true,
                libraryMembership: .inLibrary,
                trueSampleID: trueID,
                revealedAt: revealedAt
            ),
            validationResult: vr
        )
    }
}
