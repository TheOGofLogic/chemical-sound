import XCTest
@testable import LiquidAnalyzer

final class LiquidSignatureLibraryTests: XCTestCase {
    private func makeConfig(id: String = "CONTACT_BENCH_25C_V1") -> LSLAcquisitionConfig {
        LSLAcquisitionConfig(
            configID: id,
            hardwareDomain: "EXTERNAL_TRANSDUCER_BENCH",
            couplingMode: "DIRECT_CONTACT_MODE_B",
            sampleRateHz: 48_000,
            excitationWaveformID: "SIG_ESS_v1",
            excitationSHA256: "abc123",
            containerSpec: "BOROSILICATE_15ML",
            geometryBounds: "FIXED_JIG_0MM"
        )
    }

    func testUnmeasuredCatalogNeverReturnsMatch() {
        let cfg = makeConfig()
        let unmeasured = LSLLibraryEntry(
            entryID: "ETOH_PURE",
            displayName: "Anhydrous Ethanol",
            familyID: "ALCOHOLS_AND_MIXTURES",
            knownReferenceDescription: LSLKnownReferenceDescription(
                typicalFormula: "C2H5OH",
                typicalConstituents: [["name": "Ethanol", "role": "Reference"]],
                nominalConcentrationNote: "99%+"
            ),
            validationStatus: .unmeasuredCatalogOnly
        )
        let lib = LSLLiquidSignatureLibrary(
            libraryID: "LSL_EMPTY",
            libraryVersion: "1.0.0",
            acquisitionConfig: cfg,
            entries: [unmeasured]
        )

        let res = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "S1",
            scanConfig: cfg,
            features: ["sound_speed_m_s": 1160.0],
            qcPassed: true,
            library: lib
        )
        XCTAssertEqual(res.identityResult.status, .unknown)
        XCTAssertNil(res.identityResult.matchedEntryID)
        XCTAssertNil(res.knownReferenceDescription)
        XCTAssertNil(res.measuredCompositionEstimate)
    }

    func testFourStateDecisionMatchAmbiguousUnknownInvalidAndPostAnalysisSonification() {
        let cfg = makeConfig()
        let waterModel = LSLClassDistributionModel(
            featureNames: ["sound_speed_m_s", "attenuation_np_m"],
            meanVector: [1496.0, 2.2],
            invCovMatrix: [[1.0 / 64.0, 0.0], [0.0, 1.0 / 0.25]],
            withinClassDispersion: 0.6,
            matchThreshold: 1.35,
            ambiguousThreshold: 2.0,
            minMarginOverRunnerUp: 0.25,
            trainingSampleCount: 6,
            trainingBatchCount: 2
        )
        let ethanolModel = LSLClassDistributionModel(
            featureNames: ["sound_speed_m_s", "attenuation_np_m"],
            meanVector: [1160.0, 5.5],
            invCovMatrix: [[1.0 / 64.0, 0.0], [0.0, 1.0 / 0.25]],
            withinClassDispersion: 0.6,
            matchThreshold: 1.35,
            ambiguousThreshold: 2.0,
            minMarginOverRunnerUp: 0.25,
            trainingSampleCount: 6,
            trainingBatchCount: 2
        )
        let refs = [
            LSLVerifiedSampleRef(sampleID: "S1", batchID: "B1", sessionID: "SES1", containerID: "C1", rawWavSHA256: "h1"),
            LSLVerifiedSampleRef(sampleID: "S2", batchID: "B2", sessionID: "SES2", containerID: "C2", rawWavSHA256: "h2")
        ]

        let lib = LSLLiquidSignatureLibrary(
            libraryID: "LSL_BENCH_V1",
            libraryVersion: "1.0.0",
            acquisitionConfig: cfg,
            entries: [
                LSLLibraryEntry(
                    entryID: "H2O_DIST",
                    displayName: "Distilled Water",
                    familyID: "AQUEOUS_WATER",
                    knownReferenceDescription: LSLKnownReferenceDescription(
                        typicalFormula: "H2O",
                        typicalConstituents: [["name": "Water", "role": "Reference"]],
                        nominalConcentrationNote: "99.9%+ H2O"
                    ),
                    acquisitionConfigID: cfg.configID,
                    validationStatus: .validatedDeployable,
                    verifiedSampleRefs: refs,
                    distributionModel: waterModel
                ),
                LSLLibraryEntry(
                    entryID: "ETOH_PURE",
                    displayName: "Anhydrous Ethanol",
                    familyID: "ALCOHOLS_AND_MIXTURES",
                    knownReferenceDescription: LSLKnownReferenceDescription(
                        typicalFormula: "C2H5OH",
                        typicalConstituents: [["name": "Ethanol", "role": "Reference"]],
                        nominalConcentrationNote: "99%+ C2H5OH"
                    ),
                    acquisitionConfigID: cfg.configID,
                    validationStatus: .validatedDeployable,
                    verifiedSampleRefs: refs,
                    distributionModel: ethanolModel
                )
            ]
        )

        // 1. MATCH
        let matchRes = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "SCAN_ETOH",
            scanConfig: cfg,
            features: ["sound_speed_m_s": 1162.0, "attenuation_np_m": 5.4],
            qcPassed: true,
            library: lib
        )
        XCTAssertEqual(matchRes.identityResult.status, .match)
        XCTAssertEqual(matchRes.identityResult.matchedEntryID, "ETOH_PURE")
        XCTAssertNotNil(matchRes.knownReferenceDescription)
        XCTAssertNil(matchRes.measuredCompositionEstimate)

        // 2. UNKNOWN (far outside boundaries — never forced to nearest class)
        let unkRes = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "SCAN_GLYCEROL",
            scanConfig: cfg,
            features: ["sound_speed_m_s": 1910.0, "attenuation_np_m": 25.0],
            qcPassed: true,
            library: lib
        )
        XCTAssertEqual(unkRes.identityResult.status, .unknown)
        XCTAssertNil(unkRes.identityResult.matchedEntryID)
        XCTAssertNil(unkRes.knownReferenceDescription)

        // 3. INVALID (mismatched AcquisitionConfig)
        let wrongCfg = makeConfig(id: "PHONE_FREE_AIR_V1")
        let invRes = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "SCAN_MISMATCH",
            scanConfig: wrongCfg,
            features: ["sound_speed_m_s": 1496.0, "attenuation_np_m": 2.2],
            qcPassed: true,
            library: lib
        )
        XCTAssertEqual(invRes.identityResult.status, .invalid)

        // 4. Stage 3 Post-Analysis Sonification
        let matchTune = LSLPostAnalysisSonifier.buildTuneProfile(from: matchRes)
        let unkTune = LSLPostAnalysisSonifier.buildTuneProfile(from: unkRes)
        XCTAssertFalse(matchTune.baseFrequenciesHz.isEmpty)
        XCTAssertFalse(unkTune.baseFrequenciesHz.isEmpty)
        XCTAssertTrue(unkTune.formulaDisplay.contains("UNKNOWN"))
    }

    func testStrictModeInClassifierNeverGuessesWithoutEnrolledLibrary() {
        let sr = 48_000.0
        var samples = [Float](repeating: 0.0, count: 24_000)
        for i in 7_200..<16_800 {
            let dt = Double(i - 7_200) / sr
            samples[i] = Float(0.22 * exp(-4.5 * dt) * sin(2.0 * Double.pi * 2_548.0 * dt))
        }
        let classifier = OnDeviceAcousticClassifier(inferenceMode: .signatureLibraryStrict)
        let item = classifier.classifySamples(samples: samples, inverseFilter: nil)
        XCTAssertEqual(item.status, .unmatchedSignature)
        XCTAssertEqual(item.gateDecision, "LSL_UNKNOWN")
        XCTAssertEqual(item.title, "Unknown / Not in Active Library")
        XCTAssertTrue(item.constituents.isEmpty)
    }

    func testCounterFlatSteadyStateBatchEnrollsAndMatchesWithoutCameraBlocking() {
        let geom = GeometryTestCondition.stationary15InBaseline.rawValue
        let waterFeatures = ExtractedConsumerFeatures(
            activeSNRDB: 24.0,
            peakDBFS: -42.2,
            clippedSamples: 0,
            dominantPeakHz: 2_558.9,
            spectralCentroidHz: 3_082.5,
            midToHighBandDB: 3.1,
            decaySlopeDBPerSec: 1_228.0,
            highFreqBubbleScatterDB: -8.5,
            cavityMultipathDB: -2.7,
            subBandShapeDB: [2.17, 10.25, 4.74, -5.70, -3.64, -7.83],
            echoReturnDB: -24.3,
            tailSNRDB: 16.9
        )
        let savedBatch = CalibratedAcousticPrototype(
            targetID: "H2O_DIST",
            features: waterFeatures,
            geometryCondition: geom,
            sourceBatchRunID: "R1_20X_20261205_074827",
            steadyStateSweepCount: 18
        )

        let lib = LSLSignatureLibraryEvaluator.buildLocalVesselLibrary(
            geometryCondition: geom,
            prototypes: [savedBatch],
            minSamplesPerClass: 2
        )
        XCTAssertEqual(lib.activeDeployableEntries.count, 1)
        XCTAssertEqual(lib.activeDeployableEntries.first?.entryID, "H2O_DIST")

        // Matching scan in the same counter-flat setup -> MATCH
        let matched = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "SCAN_WATER_TEST",
            scanConfig: lib.acquisitionConfig,
            features: LSLSignatureLibraryEvaluator.canonicalFeatureMap(from: waterFeatures),
            qcPassed: true,
            library: lib
        )
        XCTAssertEqual(matched.identityResult.status, .match)
        XCTAssertEqual(matched.identityResult.matchedEntryID, "H2O_DIST")

        // Substantially shifted un-enrolled liquid -> UNKNOWN (never forced to Water)
        let oilFeatures = ExtractedConsumerFeatures(
            activeSNRDB: 24.0,
            peakDBFS: -42.0,
            clippedSamples: 0,
            dominantPeakHz: 2_210.0,
            spectralCentroidHz: 2_610.0,
            midToHighBandDB: 7.2,
            decaySlopeDBPerSec: 420.0,
            highFreqBubbleScatterDB: -12.4,
            cavityMultipathDB: -7.5,
            subBandShapeDB: [6.0, 5.0, 1.0, -9.0, -8.0, -12.0],
            echoReturnDB: -29.0,
            tailSNRDB: 15.2
        )
        let unknown = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "SCAN_OIL_UNENROLLED",
            scanConfig: lib.acquisitionConfig,
            features: LSLSignatureLibraryEvaluator.canonicalFeatureMap(from: oilFeatures),
            qcPassed: true,
            library: lib
        )
        XCTAssertEqual(unknown.identityResult.status, .unknown)
        XCTAssertNil(unknown.identityResult.matchedEntryID)
    }
}
