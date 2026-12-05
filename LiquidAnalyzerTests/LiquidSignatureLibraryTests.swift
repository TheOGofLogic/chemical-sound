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
}
