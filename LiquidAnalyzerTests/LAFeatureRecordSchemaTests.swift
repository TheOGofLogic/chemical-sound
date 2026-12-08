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

    // MARK: - Named TC-SEM-01 .. TC-SEM-08 Verification Matrix (STRICT_V1)

    private func loadWaterBlind001RawData() throws -> Data {
        let fixtureURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("schemas")
            .appendingPathComponent("examples")
            .appendingPathComponent("WATER_BLIND_001.json")
        return try Data(contentsOf: fixtureURL)
    }

    private func validateMutatedWaterBlind001(
        _ mutate: (inout [String: Any]) -> Void
    ) throws -> LABlindSemanticValidationReport {
        let rawData = try loadWaterBlind001RawData()
        guard var copy = try JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
            throw NSError(domain: "LAFeatureRecordSchemaTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid JSON object"])
        }
        mutate(&copy)
        let data = try JSONSerialization.data(withJSONObject: copy)
        let decoded = try JSONDecoder().decode(LABlindValidationRecord.self, from: data)
        return LABlindSemanticValidator.validate(decoded)
    }

    func testTC_SEM_01_WaterBlind001FixtureGoldenArithmeticAndMetadataRoundTrip() throws {
        let rawData = try loadWaterBlind001RawData()
        let record = try JSONDecoder().decode(LABlindValidationRecord.self, from: rawData)

        let report = LABlindSemanticValidator.validate(record)
        XCTAssertTrue(report.semanticPass, "Semantic errors: \(report.errors)")
        XCTAssertTrue(report.scientificIdentificationPass)
        XCTAssertEqual(report.recalculatedDecision, .match)
        XCTAssertEqual(report.recalculatedValidationResult.validationStatus, .pass)
        XCTAssertEqual(report.recalculatedCandidateScores["SAMPLE_WATER_TAP"] ?? -1, 0.957200, accuracy: 1e-9)
        XCTAssertEqual(report.recalculatedCandidateScores["SAMPLE_OIL_VEG"] ?? -1, 0.105000, accuracy: 1e-9)
        XCTAssertEqual(report.recalculatedHardFailures["SAMPLE_OIL_VEG"], 3)
        XCTAssertEqual(report.recalculatedConfidenceMargin, 0.852200, accuracy: 1e-9)

        // Verify decode -> validate -> encode -> decode preserves all metadata without loss
        let reencoded = try JSONEncoder().encode(record)
        let roundTripped = try JSONDecoder().decode(LABlindValidationRecord.self, from: reencoded)
        XCTAssertEqual(roundTripped.validationTestID, "LA-VAL-WATER_BLIND_001")
        XCTAssertEqual(roundTripped.protocolVersion, "1.0.0")
        XCTAssertEqual(roundTripped.libraryVersion, "LSL-2.0-STRICT-V1")
        XCTAssertEqual(roundTripped.classifierVersion, "la-mdmp1-v1.0")
        XCTAssertTrue(roundTripped.blindTest)
        let acq = try XCTUnwrap(roundTripped.unknownSample.acquisitions.first)
        XCTAssertEqual(acq.acquisitionID, "ACQ_20261208_001")
        XCTAssertEqual(acq.runNumber, 1)
        XCTAssertEqual(acq.placementID, "P1")
        XCTAssertEqual(acq.setupType, .directContact)
        XCTAssertEqual(acq.temperatureF, 70.5, accuracy: 1e-9)
        XCTAssertEqual(acq.features.count, 6)
        XCTAssertEqual(acq.features[0].unit, "Hz")
        XCTAssertTrue(LABlindSemanticValidator.validate(roundTripped).semanticPass)
    }

    func testTC_SEM_02_AlteredOverallMatchScoreRejected() throws {
        let report = try validateMutatedWaterBlind001 { obj in
            var cands = obj["candidate_results"] as! [[String: Any]]
            cands[0]["overall_match_score"] = 0.9425
            obj["candidate_results"] = cands
        }
        XCTAssertFalse(report.semanticPass)
    }

    func testTC_SEM_03_ZeroAndNegativeAppliedToleranceRejected() throws {
        let zeroTol = try validateMutatedWaterBlind001 { obj in
            var cands = obj["candidate_results"] as! [[String: Any]]
            var feats = cands[0]["feature_results"] as! [[String: Any]]
            feats[0]["applied_tolerance"] = 0.0
            cands[0]["feature_results"] = feats
            obj["candidate_results"] = cands
        }
        XCTAssertFalse(zeroTol.semanticPass)

        let negTol = try validateMutatedWaterBlind001 { obj in
            var cands = obj["candidate_results"] as! [[String: Any]]
            var feats = cands[0]["feature_results"] as! [[String: Any]]
            feats[0]["applied_tolerance"] = -5.0
            cands[0]["feature_results"] = feats
            obj["candidate_results"] = cands
        }
        XCTAssertFalse(negTol.semanticPass)
    }

    func testTC_SEM_04_MutatedOilHardFeatureFailuresRejected() throws {
        let report = try validateMutatedWaterBlind001 { obj in
            var cands = obj["candidate_results"] as! [[String: Any]]
            cands[1]["hard_feature_failures"] = 2
            obj["candidate_results"] = cands
        }
        XCTAssertFalse(report.semanticPass)
    }

    func testTC_SEM_05_InvertedCandidateRanksRejected() throws {
        let report = try validateMutatedWaterBlind001 { obj in
            var cands = obj["candidate_results"] as! [[String: Any]]
            cands[0]["candidate_rank"] = 2
            cands[1]["candidate_rank"] = 1
            obj["candidate_results"] = cands
        }
        XCTAssertFalse(report.semanticPass)
    }

    func testTC_SEM_06_AmbiguousDecisionBelowHardRejectionRejected() {
        let hardRejectBase = makeSampleBlindRecord(
            testID: "LA-VAL-TCSEM06",
            bestScore: 0.60,
            secondScore: 0.58
        )
        XCTAssertEqual(hardRejectBase.frozenPrediction.decision, .noMatch)
        XCTAssertTrue(LABlindSemanticValidator.validate(hardRejectBase).semanticPass)

        let forgedAmbiguous = LABlindValidationRecord(
            validationTestID: hardRejectBase.validationTestID,
            protocolVersion: hardRejectBase.protocolVersion,
            libraryVersion: hardRejectBase.libraryVersion,
            classifierVersion: hardRejectBase.classifierVersion,
            blindTest: hardRejectBase.blindTest,
            thresholds: hardRejectBase.thresholds,
            unknownSample: hardRejectBase.unknownSample,
            candidateResults: hardRejectBase.candidateResults,
            frozenPrediction: LABlindFrozenPrediction(
                decision: .ambiguous,
                bestCandidateSampleID: hardRejectBase.frozenPrediction.bestCandidateSampleID,
                secondBestCandidateSampleID: hardRejectBase.frozenPrediction.secondBestCandidateSampleID,
                bestMatchScore: hardRejectBase.frozenPrediction.bestMatchScore,
                secondBestScore: hardRejectBase.frozenPrediction.secondBestScore,
                confidenceMargin: hardRejectBase.frozenPrediction.confidenceMargin,
                usableFeatureCount: hardRejectBase.frozenPrediction.usableFeatureCount,
                featureCoverage: hardRejectBase.frozenPrediction.featureCoverage,
                matchRatio: hardRejectBase.frozenPrediction.matchRatio,
                hardFeatureFailures: hardRejectBase.frozenPrediction.hardFeatureFailures,
                criticalFeatureFailure: hardRejectBase.frozenPrediction.criticalFeatureFailure,
                thresholdChecks: hardRejectBase.frozenPrediction.thresholdChecks
            ),
            predictionFrozenAt: hardRejectBase.predictionFrozenAt,
            groundTruth: hardRejectBase.groundTruth,
            validationResult: hardRejectBase.validationResult
        )
        XCTAssertFalse(LABlindSemanticValidator.validate(forgedAmbiguous).semanticPass)
    }

    func testTC_SEM_07_ConfidenceMarginDriftExceedingEpsilonRejected() throws {
        let drift0001 = try validateMutatedWaterBlind001 { obj in
            var fp = obj["frozen_prediction"] as! [String: Any]
            fp["confidence_margin"] = 0.8523
            obj["frozen_prediction"] = fp
        }
        XCTAssertFalse(drift0001.semanticPass)

        let driftMicro = try validateMutatedWaterBlind001 { obj in
            var fp = obj["frozen_prediction"] as! [String: Any]
            fp["confidence_margin"] = 0.8522011
            obj["frozen_prediction"] = fp
        }
        XCTAssertFalse(driftMicro.semanticPass)
    }

    func testTC_SEM_08_ExactEpsilonBoundaryAcceptedAndOverEpsilonRejected() throws {
        // Discrepancy == 1e-6 MUST be accepted (discrepancy <= EPSILON)
        let exactBoundary = try validateMutatedWaterBlind001 { obj in
            var cands = obj["candidate_results"] as! [[String: Any]]
            cands[0]["overall_match_score"] = 0.957201
            obj["candidate_results"] = cands
            var fp = obj["frozen_prediction"] as! [String: Any]
            fp["best_match_score"] = 0.957201
            fp["confidence_margin"] = 0.852201
            obj["frozen_prediction"] = fp
        }
        XCTAssertTrue(exactBoundary.semanticPass, "Exact 1e-6 boundary should pass; errors=\(exactBoundary.errors)")

        // Discrepancy > 1e-6 (1.000001e-6) MUST be rejected immediately
        let overBoundary = try validateMutatedWaterBlind001 { obj in
            var cands = obj["candidate_results"] as! [[String: Any]]
            cands[0]["overall_match_score"] = 0.957201000001
            obj["candidate_results"] = cands
        }
        XCTAssertFalse(overBoundary.semanticPass)
    }

    func testBlindSemanticValidatorDerivedMutationsAndInputGuardsRejected() throws {
        let mutAbs = try validateMutatedWaterBlind001 { obj in
            var cands = obj["candidate_results"] as! [[String: Any]]
            var feats = cands[0]["feature_results"] as! [[String: Any]]
            feats[0]["absolute_difference"] = 0.600002
            cands[0]["feature_results"] = feats
            obj["candidate_results"] = cands
        }
        XCTAssertFalse(mutAbs.semanticPass)

        let mutNorm = try validateMutatedWaterBlind001 { obj in
            var cands = obj["candidate_results"] as! [[String: Any]]
            var feats = cands[0]["feature_results"] as! [[String: Any]]
            feats[0]["normalized_difference"] = 0.024002
            cands[0]["feature_results"] = feats
            obj["candidate_results"] = cands
        }
        XCTAssertFalse(mutNorm.semanticPass)

        let mutScore = try validateMutatedWaterBlind001 { obj in
            var cands = obj["candidate_results"] as! [[String: Any]]
            var feats = cands[0]["feature_results"] as! [[String: Any]]
            feats[0]["feature_match_score"] = 0.976002
            cands[0]["feature_results"] = feats
            obj["candidate_results"] = cands
        }
        XCTAssertFalse(mutScore.semanticPass)

        let badBounds = try validateMutatedWaterBlind001 { obj in
            var cands = obj["candidate_results"] as! [[String: Any]]
            var feats = cands[0]["feature_results"] as! [[String: Any]]
            feats[0]["library_min"] = 2555.0
            cands[0]["feature_results"] = feats
            obj["candidate_results"] = cands
        }
        XCTAssertFalse(badBounds.semanticPass)

        let zeroWeight = try validateMutatedWaterBlind001 { obj in
            var cands = obj["candidate_results"] as! [[String: Any]]
            var feats = cands[0]["feature_results"] as! [[String: Any]]
            feats[0]["feature_weight"] = 0.0
            cands[0]["feature_results"] = feats
            obj["candidate_results"] = cands
        }
        XCTAssertFalse(zeroWeight.semanticPass)

        let dupFeature = try validateMutatedWaterBlind001 { obj in
            var cands = obj["candidate_results"] as! [[String: Any]]
            var feats = cands[0]["feature_results"] as! [[String: Any]]
            feats[1]["feature_id"] = feats[0]["feature_id"]
            cands[0]["feature_results"] = feats
            obj["candidate_results"] = cands
        }
        XCTAssertFalse(dupFeature.semanticPass)
    }

    func testBlindDecisionOverwriteRegressionKeepsHardRejectionAsNoMatch() {
        let t = LABlindThresholds.strictV1

        // Hard rejection (score 0.60 < 0.75) with tiny confidence margin (0.02 < 0.08) MUST stay .noMatch
        let hardReject = LABlindDecisionEngine.evaluate(
            usableFeatureCount: 8, featureCoverage: 1.0, matchRatio: 1.0,
            bestMatchScore: 0.60, confidenceMargin: 0.02,
            hardFeatureFailures: 0, criticalFeatureFailure: false, thresholds: t
        )
        XCTAssertEqual(hardReject.decision, .noMatch)

        // Insufficient data (usable 5 < 6) with tiny margin (0.01 < 0.08) MUST stay .insufficientData
        let insuf = LABlindDecisionEngine.evaluate(
            usableFeatureCount: 5, featureCoverage: 0.625, matchRatio: 1.0,
            bestMatchScore: 0.95, confidenceMargin: 0.01,
            hardFeatureFailures: 0, criticalFeatureFailure: false, thresholds: t
        )
        XCTAssertEqual(insuf.decision, .insufficientData)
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
        let waterRec = makeSampleBlindRecord(testID: "LA-VAL-ST-W1", bestID: "WATER", secondID: "WHOLE_MILK", trueID: "WATER")
        let milkRec = makeSampleBlindRecord(testID: "LA-VAL-ST-M1", bestID: "WHOLE_MILK", secondID: "WATER", trueID: "WHOLE_MILK")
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

    func testMalformedDuplicateCandidateIdFailsCleanlyWithoutTrapping() {
        // Deliberately construct duplicate candidate_sample_id ("WHOLE_MILK" twice)
        let duplicateRecord = makeSampleBlindRecord(
            testID: "LA-VAL-DUP-CID-01",
            bestID: "WHOLE_MILK",
            secondID: "WHOLE_MILK",
            trueID: "WHOLE_MILK"
        )
        let report = LABlindSemanticValidator.validate(duplicateRecord)
        XCTAssertFalse(report.semanticPass)
        XCTAssertFalse(report.scientificIdentificationPass)
        XCTAssertTrue(
            report.errors.contains { $0.contains("Duplicate candidate_sample_id") },
            "Expected duplicate candidate_sample_id error, got: \(report.errors)"
        )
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
        func buildComparisons(score: Double) -> [LABlindFeatureComparison] {
            let tol = 10.0
            let norm = max(0.0, 1.0 - score)
            let diff = norm * tol
            return (1...8).map { i in
                let center = Double(100 + i * 20)
                let q = center + diff
                let actualDiff = abs(q - center)
                let actualNorm = actualDiff / tol
                return LABlindFeatureComparison(
                    featureID: "f\(i)",
                    criticalFeature: i == 1,
                    libraryCenter: center,
                    libraryMin: center - tol,
                    libraryMax: center + tol,
                    queryValue: q,
                    unit: "Hz",
                    absoluteDifference: actualDiff,
                    normalizedDifference: actualNorm,
                    appliedTolerance: tol,
                    withinTolerance: actualNorm <= 1.0,
                    hardFailure: actualNorm > 2.0,
                    featureMatchScore: max(0.0, 1.0 - actualNorm),
                    featureWeight: 1.0
                )
            }
        }
        let feats1 = buildComparisons(score: bestScore)
        let feats2 = buildComparisons(score: secondScore)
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
            featureResults: feats1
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
            featureResults: feats2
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
                        features: feats1.map { fr in
                            LABlindMeasuredFeature(featureID: fr.featureID, featureValue: fr.queryValue, unit: fr.unit)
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
