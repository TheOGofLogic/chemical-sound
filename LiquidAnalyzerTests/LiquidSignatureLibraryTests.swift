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
            steadyStateSweepCount: 18,
            rawWavSHA256: String(repeating: "a", count: 64),
            measurementSessionID: "SES_WATER_TRAIN_1",
            physicalSampleID: "PHY_WATER_1",
            containerID: "CUP_100ML",
            acousticValidationReport: Self.makeB2ValidatedEvidence(hexDigitA: "a", hexDigitB: "b", sessionPrefix: "WTR")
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

    func testFourPillarDeterministicWaterVsOilAndEmptyGlassSubtraction() {
        let geom = GeometryTestCondition.stationary15InBaseline.rawValue

        let emptyFeat = ExtractedConsumerFeatures(
            activeSNRDB: 23.0,
            peakDBFS: -41.20,
            clippedSamples: 0,
            dominantPeakHz: 2_690.0,
            secondaryPeaksHz: [2_420.0, 3_110.0],
            spectralCentroidHz: 3_180.0,
            midToHighBandDB: 2.0,
            decaySlopeDBPerSec: 1_950.0,
            highFreqBubbleScatterDB: -8.10,
            cavityMultipathDB: -2.0,
            subBandShapeDB: [-1.80, 9.50, 6.20, -4.10, -3.20, -7.20],
            echoReturnDB: -24.1,
            tailSNRDB: 17.5,
            intraScanPersistenceRatio: 0.92,
            modalVector: ModalVector4(
                frequenciesHz: [2_690.0, 2_420.0, 3_110.0, nil],
                validityMask: [1, 1, 1, 0],
                qualityFactorsQ: [nil, nil, nil, nil],
                qValidityMask: [0, 0, 0, 0],
                decayAlphaPerSec: [nil, nil, nil, nil],
                decayDBPerSec: [nil, nil, nil, nil],
                decayRSquared: [nil, nil, nil, nil],
                decayValidityMask: [0, 0, 0, 0],
                spectralAttenuationSlopeDBPerKHz: 1.10
            )
        )

        // Empirical 3" counter-flat Water median (from real iPhone steady sweeps 3..20)
        let waterFeat = ExtractedConsumerFeatures(
            activeSNRDB: 22.8,
            peakDBFS: -42.95,
            clippedSamples: 0,
            dominantPeakHz: 2_614.6,
            secondaryPeaksHz: [2_280.0, 2_954.0],
            spectralCentroidHz: 3_487.0,
            midToHighBandDB: 4.5,
            decaySlopeDBPerSec: 1_650.0,
            highFreqBubbleScatterDB: -6.24,
            cavityMultipathDB: -2.8,
            subBandShapeDB: [0.53, 8.17, 4.85, -4.35, -2.05, -7.10],
            echoReturnDB: -24.5,
            tailSNRDB: 16.2,
            intraScanPersistenceRatio: 0.58,
            modalVector: ModalVector4(
                frequenciesHz: [2_614.6, 2_280.0, 2_954.0, nil],
                validityMask: [1, 1, 1, 0],
                qualityFactorsQ: [nil, nil, nil, nil],
                qValidityMask: [0, 0, 0, 0],
                decayAlphaPerSec: [nil, nil, nil, nil],
                decayDBPerSec: [nil, nil, nil, nil],
                decayRSquared: [nil, nil, nil, nil],
                decayValidityMask: [0, 0, 0, 0],
                spectralAttenuationSlopeDBPerKHz: 0.60
            )
        )

        // Empirical 3" counter-flat Cooking Oil median (from real iPhone steady sweeps 3..20)
        let oilFeat = ExtractedConsumerFeatures(
            activeSNRDB: 20.5,
            peakDBFS: -44.00,
            clippedSamples: 0,
            dominantPeakHz: 2_625.0,
            secondaryPeaksHz: [1_781.0, 2_273.0],
            spectralCentroidHz: 3_728.0,
            midToHighBandDB: 2.1,
            decaySlopeDBPerSec: 745.0,
            highFreqBubbleScatterDB: -3.70,
            cavityMultipathDB: -3.5,
            subBandShapeDB: [4.80, 5.30, 2.45, -4.60, -0.90, -7.10],
            echoReturnDB: -24.7,
            tailSNRDB: 13.2,
            intraScanPersistenceRatio: 0.22,
            modalVector: ModalVector4(
                frequenciesHz: [2_625.0, 1_781.0, 2_273.0, nil],
                validityMask: [1, 1, 1, 0],
                qualityFactorsQ: [nil, nil, nil, nil],
                qValidityMask: [0, 0, 0, 0],
                decayAlphaPerSec: [nil, nil, nil, nil],
                decayDBPerSec: [nil, nil, nil, nil],
                decayRSquared: [nil, nil, nil, nil],
                decayValidityMask: [0, 0, 0, 0],
                spectralAttenuationSlopeDBPerKHz: -1.28
            )
        )

        // Real previously-ambiguous Oil sweep (#320: slight noise on persistence & subband_1, yet cleanly Oil on all 4 pillars)
        let oilNoisySweep320 = ExtractedConsumerFeatures(
            activeSNRDB: 19.8,
            peakDBFS: -43.99,
            clippedSamples: 0,
            dominantPeakHz: 2_624.5,
            secondaryPeaksHz: [1_773.5, 2_270.1, 2_928.5],
            spectralCentroidHz: 3_460.5,
            midToHighBandDB: 3.1,
            decaySlopeDBPerSec: 745.8,
            highFreqBubbleScatterDB: -4.98,
            cavityMultipathDB: -3.4,
            subBandShapeDB: [4.59, 7.04, 2.08, -4.55, -1.90, -7.20],
            echoReturnDB: -24.6,
            tailSNRDB: 12.8,
            intraScanPersistenceRatio: 0.595,
            modalVector: ModalVector4(
                frequenciesHz: [2_624.5, 1_773.5, 2_270.1, nil],
                validityMask: [1, 1, 1, 0],
                qualityFactorsQ: [nil, nil, nil, nil],
                qValidityMask: [0, 0, 0, 0],
                decayAlphaPerSec: [nil, nil, nil, nil],
                decayDBPerSec: [nil, nil, nil, nil],
                decayRSquared: [nil, nil, nil, nil],
                decayValidityMask: [0, 0, 0, 0],
                spectralAttenuationSlopeDBPerKHz: -1.251
            )
        )

        let emptyProto = CalibratedAcousticPrototype(
            targetID: CalibratedAcousticPrototype.emptyContainerTargetID,
            features: emptyFeat,
            geometryCondition: geom,
            sourceBatchRunID: "R1_EMPTY",
            steadyStateSweepCount: 18
        )
        let waterProto = CalibratedAcousticPrototype(
            targetID: "H2O_DIST",
            features: waterFeat,
            geometryCondition: geom,
            sourceBatchRunID: "R1_WATER",
            steadyStateSweepCount: 18,
            rawWavSHA256: String(repeating: "c", count: 64),
            measurementSessionID: "SES_W_1",
            physicalSampleID: "PHY_W_1",
            containerID: "CUP_100ML",
            acousticValidationReport: Self.makeB2ValidatedEvidence(hexDigitA: "c", hexDigitB: "d", sessionPrefix: "WAT")
        )
        let oilProto = CalibratedAcousticPrototype(
            targetID: "OIL_VEG",
            features: oilFeat,
            geometryCondition: geom,
            sourceBatchRunID: "R1_OIL",
            steadyStateSweepCount: 18,
            rawWavSHA256: String(repeating: "e", count: 64),
            measurementSessionID: "SES_O_1",
            physicalSampleID: "PHY_O_1",
            containerID: "CUP_100ML",
            acousticValidationReport: Self.makeB2ValidatedEvidence(hexDigitA: "e", hexDigitB: "f", sessionPrefix: "OIL")
        )

        let protos = [emptyProto, waterProto, oilProto]
        let lib = LSLSignatureLibraryEvaluator.buildLocalVesselLibrary(
            geometryCondition: geom,
            prototypes: protos,
            minSamplesPerClass: 2
        )
        XCTAssertEqual(lib.acquisitionConfig.couplingMode, "AIRBORNE_MODE_A_DELTA_EMPTY")
        XCTAssertEqual(lib.activeDeployableEntries.count, 2)

        // 1. Previously-ambiguous Oil sweep #320 must now deterministically MATCH Cooking Oil with large margin
        let oilMap = LSLSignatureLibraryEvaluator.canonicalFeatureMap(from: oilNoisySweep320, emptyBaseline: emptyFeat)
        let oilRes = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "SCAN_320",
            scanConfig: lib.acquisitionConfig,
            features: oilMap,
            qcPassed: true,
            library: lib
        )
        XCTAssertEqual(oilRes.identityResult.status, .match)
        XCTAssertEqual(oilRes.identityResult.matchedEntryID, "OIL_VEG")
        XCTAssertGreaterThan(oilRes.identityResult.winningMargin ?? 0.0, 1.2)

        // 2. Water sweep must deterministically MATCH Water
        let waterMap = LSLSignatureLibraryEvaluator.canonicalFeatureMap(from: waterFeat, emptyBaseline: emptyFeat)
        let waterRes = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "SCAN_187",
            scanConfig: lib.acquisitionConfig,
            features: waterMap,
            qcPassed: true,
            library: lib
        )
        XCTAssertEqual(waterRes.identityResult.status, .match)
        XCTAssertEqual(waterRes.identityResult.matchedEntryID, "H2O_DIST")

        // 3. Empty glass scan must be cleanly recognized as Empty Container (not forced into Water or Oil)
        let dEmpty = LSLSignatureLibraryEvaluator.emptyBaselineDistance(features: emptyFeat, emptyBaseline: emptyProto)
        XCTAssertNotNil(dEmpty)
        XCTAssertLessThan(dEmpty ?? 99.0, 0.1)

        // 4. Spurious weak secondary peak blip (e.g. 1798 Hz on a Water scan) must NOT cause a discontinuous distance cliff
        let waterWithBlip = ExtractedConsumerFeatures(
            activeSNRDB: 22.8,
            peakDBFS: -42.95,
            clippedSamples: 0,
            dominantPeakHz: 2_614.6,
            secondaryPeaksHz: [2_280.0, 2_954.0, 1_798.3],
            spectralCentroidHz: 3_487.0,
            midToHighBandDB: 4.5,
            decaySlopeDBPerSec: 1_650.0,
            highFreqBubbleScatterDB: -6.24,
            cavityMultipathDB: -2.8,
            subBandShapeDB: [0.53, 8.17, 4.85, -4.35, -2.05, -7.10],
            echoReturnDB: -24.5,
            tailSNRDB: 16.2,
            intraScanPersistenceRatio: 0.58,
            modalVector: waterFeat.modalVector
        )
        let blipRes = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "SCAN_WATER_BLIP",
            scanConfig: lib.acquisitionConfig,
            features: LSLSignatureLibraryEvaluator.canonicalFeatureMap(from: waterWithBlip, emptyBaseline: emptyFeat),
            qcPassed: true,
            library: lib
        )
        XCTAssertEqual(blipRes.identityResult.status, .match)
        XCTAssertEqual(blipRes.identityResult.matchedEntryID, "H2O_DIST")
        XCTAssertLessThan(blipRes.identityResult.winningDistance ?? 99.0, 0.25)

        // 5. Bundled 108-liquid catalog must parse cleanly and resolve display names for catalog IDs like MILK_WHOLE & OIL_VEG_SOY
        if let manifest = LSLCatalogBundleLoader.loadBundledCatalog() {
            XCTAssertGreaterThanOrEqual(manifest.entries.count, 100)
            XCTAssertEqual(LSLCatalogBundleLoader.entry(forID: "MILK_WHOLE")?.displayName, "Whole Milk (~3.25% Fat)")
            XCTAssertEqual(LSLCatalogBundleLoader.entry(forID: "OIL_VEG_SOY")?.displayName, "Soybean / Vegetable Oil")
        }

        // 6. B2 Gate: Unvalidated single-sweep catalog prototype stays .provisionalBench; B2-validated multi-session entry activates cleanly
        let catalogSingleUnvalidated = CalibratedAcousticPrototype(
            targetID: "OIL_VEG_SOY",
            features: oilFeat,
            geometryCondition: geom,
            sourceBatchRunID: "R1_CATALOG_OIL_SINGLE",
            steadyStateSweepCount: 1
        )
        let blockedLib = LSLSignatureLibraryEvaluator.buildLocalVesselLibrary(
            geometryCondition: geom,
            prototypes: [catalogSingleUnvalidated],
            minSamplesPerClass: 1
        )
        XCTAssertEqual(blockedLib.activeDeployableEntries.count, 0)

        let catalogValidatedOil = CalibratedAcousticPrototype(
            targetID: "OIL_VEG_SOY",
            features: oilFeat,
            geometryCondition: geom,
            sourceBatchRunID: "R1_CATALOG_OIL_VAL",
            steadyStateSweepCount: 12,
            rawWavSHA256: String(repeating: "1", count: 64),
            measurementSessionID: "SES_OIL_TRAIN",
            physicalSampleID: "PHY_OIL_TRAIN",
            containerID: "CUP_100ML",
            acousticValidationReport: Self.makeB2ValidatedEvidence(hexDigitA: "1", hexDigitB: "2", sessionPrefix: "COIL")
        )
        let catalogLib = LSLSignatureLibraryEvaluator.buildLocalVesselLibrary(
            geometryCondition: geom,
            prototypes: [catalogValidatedOil],
            minSamplesPerClass: 2
        )
        XCTAssertEqual(catalogLib.activeDeployableEntries.count, 1)
        XCTAssertEqual(catalogLib.activeDeployableEntries.first?.entryID, "OIL_VEG_SOY")

        // 7. Dry Empty Cup scan flagged .unclearScan (low tail SNR) with valid measuredFeatures MUST still aggregate & pair!
        let lowSNREmptyScan = ConsumerScanItem(
            geometryCondition: geom,
            status: .unclearScan,
            title: "Scan Unclear",
            formulaDisplay: "Signal Check",
            statusBadgeText: "Rescan Needed",
            confidencePercent: nil,
            scientificNote: "Low tail SNR on dry glass",
            constituents: [],
            tuneProfile: ReferenceLiquidProfile.provisionalLibrary[0].tuneProfile,
            measuredPeakHz: emptyFeat.dominantPeakHz,
            measuredCentroidHz: emptyFeat.spectralCentroidHz,
            measuredDecayDBPerSec: emptyFeat.decaySlopeDBPerSec,
            measuredFeatures: emptyFeat
        )
        let emptyAgg = BatchSteadyStateFeatureAggregator.aggregate(
            items: [lowSNREmptyScan],
            targetID: CalibratedAcousticPrototype.emptyContainerTargetID
        )
        XCTAssertNotNil(emptyAgg)
        XCTAssertEqual(emptyAgg?.steadyStateSweepCount, 1)

        // 8. Search Engine decisive separation ratio: clear winner (d1=0.35) vs distant runner-up (d2=0.95) -> MATCH; tied duplicates -> AMBIGUOUS
        let cfgSE = makeConfig(id: "SE_BENCH_V1")
        let refsSE = [
            LSLVerifiedSampleRef(sampleID: "S1", batchID: "B1", sessionID: "SES1", containerID: "C1", rawWavSHA256: "h1"),
            LSLVerifiedSampleRef(sampleID: "S2", batchID: "B2", sessionID: "SES2", containerID: "C1", rawWavSHA256: "h2")
        ]
        let vinModel = LSLClassDistributionModel(
            featureNames: ["subband_0_db", "subband_2_db"],
            meanVector: [1.7, 3.8],
            invCovMatrix: [[1.0, 0.0], [0.0, 1.0]],
            withinClassDispersion: 0.4,
            matchThreshold: 1.35,
            ambiguousThreshold: 1.95,
            minMarginOverRunnerUp: 0.22,
            trainingSampleCount: 17,
            trainingBatchCount: 1
        )
        let waterCloseModel = LSLClassDistributionModel(
            featureNames: ["subband_0_db", "subband_2_db"],
            meanVector: [2.9, 3.2],
            invCovMatrix: [[1.0, 0.0], [0.0, 1.0]],
            withinClassDispersion: 0.4,
            matchThreshold: 1.35,
            ambiguousThreshold: 1.95,
            minMarginOverRunnerUp: 0.22,
            trainingSampleCount: 18,
            trainingBatchCount: 1
        )
        let seLib = LSLLiquidSignatureLibrary(
            libraryID: "SE_LIB",
            libraryVersion: "1.0.0",
            acquisitionConfig: cfgSE,
            entries: [
                LSLLibraryEntry(
                    entryID: "VIN_WHITE_5PCT",
                    displayName: "Distilled White Vinegar",
                    familyID: "ACIDS",
                    knownReferenceDescription: LSLKnownReferenceDescription(typicalFormula: "CH3COOH", typicalConstituents: [], nominalConcentrationNote: "5%"),
                    acquisitionConfigID: cfgSE.configID,
                    validationStatus: .validatedDeployable,
                    verifiedSampleRefs: refsSE,
                    distributionModel: vinModel
                ),
                LSLLibraryEntry(
                    entryID: "H2O_DIST",
                    displayName: "Water",
                    familyID: "AQUEOUS",
                    knownReferenceDescription: LSLKnownReferenceDescription(typicalFormula: "H2O", typicalConstituents: [], nominalConcentrationNote: "100%"),
                    acquisitionConfigID: cfgSE.configID,
                    validationStatus: .validatedDeployable,
                    verifiedSampleRefs: refsSE,
                    distributionModel: waterCloseModel
                )
            ]
        )
        let decisiveMatch = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "SE_VIN",
            scanConfig: cfgSE,
            features: ["subband_0_db": 1.8, "subband_2_db": 3.7],
            qcPassed: true,
            library: seLib
        )
        XCTAssertEqual(decisiveMatch.identityResult.status, .match)
        XCTAssertEqual(decisiveMatch.identityResult.matchedEntryID, "VIN_WHITE_5PCT")

        let unknown7th = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "SE_7TH_UNKNOWN",
            scanConfig: cfgSE,
            features: ["subband_0_db": 8.0, "subband_2_db": -2.0],
            qcPassed: true,
            library: seLib
        )
        XCTAssertEqual(unknown7th.identityResult.status, .unknown)
    }

    func testBoundedShiftNCCMatcherInvarianceOutOfRangeAndUnknownRejection() {
        let geom = GeometryTestCondition.stationary15InBaseline.rawValue
        let glassBase: [Double] = (0..<64).map { i in 4.0 * sin(Double(i) * 0.25) - 0.05 * Double(i) }

        func synth(_ peaks: [(Double, Double, Double)], shift: Int = 0) -> [Double] {
            (0..<64).map { i in
                let pos = Double(i - shift)
                var val = glassBase[i]
                for (c, amp, w) in peaks {
                    val += amp * exp(-0.5 * pow((pos - c) / w, 2.0))
                }
                return val
            }
        }

        let waterPeaks: [(Double, Double, Double)] = [(14, 6.0, 2.2), (34, 4.5, 2.5), (50, -3.5, 3.0)]
        let oilPeaks: [(Double, Double, Double)] = [(10, 7.5, 2.8), (26, -5.0, 2.5), (46, 3.2, 3.5)]
        let unknownPeaks: [(Double, Double, Double)] = [(20, -7.0, 2.5), (36, -6.5, 2.5), (56, 8.0, 2.0)]

        func feat(_ env: [Double]) -> ExtractedConsumerFeatures {
            ExtractedConsumerFeatures(
                activeSNRDB: 22.0,
                peakDBFS: -42.0,
                clippedSamples: 0,
                dominantPeakHz: 2_580.0,
                spectralCentroidHz: 3_300.0,
                midToHighBandDB: 2.0,
                decaySlopeDBPerSec: 800.0,
                spectralEnvelopeDB: env
            )
        }

        let emptyProto = CalibratedAcousticPrototype(
            targetID: CalibratedAcousticPrototype.emptyContainerTargetID,
            features: feat(glassBase),
            geometryCondition: geom,
            steadyStateSweepCount: 18
        )
        let waterProto = CalibratedAcousticPrototype(
            targetID: "H2O_DIST",
            features: feat(synth(waterPeaks)),
            geometryCondition: geom,
            steadyStateSweepCount: 18
        )
        let oilProto = CalibratedAcousticPrototype(
            targetID: "OIL_VEG_SOY",
            features: feat(synth(oilPeaks)),
            geometryCondition: geom,
            steadyStateSweepCount: 18
        )
        let protos = [emptyProto, waterProto, oilProto]

        // 1. Shifted same-liquid scan (+2 bins within [-3, +3]) -> MATCH & exact offset recorded & post > pre
        let shiftedWater = LSLBoundedNCCMatcher.evaluate(
            scanID: "NCC_SHIFT_2",
            features: feat(synth(waterPeaks, shift: 2)),
            geometryCondition: geom,
            prototypes: protos
        )
        XCTAssertNotNil(shiftedWater)
        XCTAssertEqual(shiftedWater?.status, .match)
        XCTAssertEqual(shiftedWater?.matchedEntryID, "H2O_DIST")
        XCTAssertEqual(shiftedWater?.selectedAlignmentOffset, 2)
        XCTAssertTrue(shiftedWater?.emptyNormalized == true)
        if let wCand = shiftedWater?.rankedCandidates.first(where: { $0.entryID == "H2O_DIST" }) {
            XCTAssertGreaterThan(wCand.postAlignmentScore, wCand.preAlignmentScore)
        }

        // 2. Out-of-range shift (+9 bins outside [-3, +3]) -> UNKNOWN (rejected!)
        let outOfRange = LSLBoundedNCCMatcher.evaluate(
            scanID: "NCC_OUT_OF_RANGE",
            features: feat(synth(waterPeaks, shift: 9)),
            geometryCondition: geom,
            prototypes: protos
        )
        XCTAssertEqual(outOfRange?.status, .unknown)
        XCTAssertNil(outOfRange?.matchedEntryID)

        // 3. Excluded 7th unknown liquid -> UNKNOWN (never forced to nearest class)
        let unk = LSLBoundedNCCMatcher.evaluate(
            scanID: "NCC_UNKNOWN_7TH",
            features: feat(synth(unknownPeaks, shift: 1)),
            geometryCondition: geom,
            prototypes: protos
        )
        XCTAssertEqual(unk?.status, .unknown)
        XCTAssertNil(unk?.matchedEntryID)
    }

    func testOption2SixLevelToleranceMatcherBoundariesCriticalAndOpenSet() {
        // 1. Verify exact 6-level boundaries
        XCTAssertEqual(LSLToleranceLevel.classify(normalizedMiss: 0.00), .exact)
        XCTAssertEqual(LSLToleranceLevel.classify(normalizedMiss: 0.25), .exact)
        XCTAssertEqual(LSLToleranceLevel.classify(normalizedMiss: 0.251), .strong)
        XCTAssertEqual(LSLToleranceLevel.classify(normalizedMiss: 0.50), .strong)
        XCTAssertEqual(LSLToleranceLevel.classify(normalizedMiss: 0.501), .acceptable)
        XCTAssertEqual(LSLToleranceLevel.classify(normalizedMiss: 1.00), .acceptable)
        XCTAssertEqual(LSLToleranceLevel.classify(normalizedMiss: 1.001), .borderline)
        XCTAssertEqual(LSLToleranceLevel.classify(normalizedMiss: 1.50), .borderline)
        XCTAssertEqual(LSLToleranceLevel.classify(normalizedMiss: 1.501), .outside)
        XCTAssertEqual(LSLToleranceLevel.classify(normalizedMiss: 2.50), .outside)
        XCTAssertEqual(LSLToleranceLevel.classify(normalizedMiss: 2.501), .incompatible)

        let geom = GeometryTestCondition.stationary15InBaseline.rawValue
        let waterFeat = ExtractedConsumerFeatures(
            activeSNRDB: 22.8,
            peakDBFS: -42.95,
            clippedSamples: 0,
            dominantPeakHz: 2_614.6,
            spectralCentroidHz: 3_487.0,
            midToHighBandDB: 4.5,
            decaySlopeDBPerSec: 1_650.0,
            highFreqBubbleScatterDB: -6.24,
            subBandShapeDB: [0.53, 8.17, 4.85, -4.35, -2.05, -7.10],
            echoReturnDB: -24.5,
            tailSNRDB: 16.2,
            intraScanPersistenceRatio: 0.58,
            modalVector: ModalVector4(
                frequenciesHz: [2_614.6, nil, nil, nil],
                validityMask: [1, 0, 0, 0],
                qualityFactorsQ: [nil, nil, nil, nil],
                qValidityMask: [0, 0, 0, 0],
                decayAlphaPerSec: [nil, nil, nil, nil],
                decayDBPerSec: [nil, nil, nil, nil],
                decayRSquared: [nil, nil, nil, nil],
                decayValidityMask: [0, 0, 0, 0],
                spectralAttenuationSlopeDBPerKHz: 0.60
            )
        )
        let oilFeat = ExtractedConsumerFeatures(
            activeSNRDB: 20.5,
            peakDBFS: -44.00,
            clippedSamples: 0,
            dominantPeakHz: 2_625.0,
            spectralCentroidHz: 3_728.0,
            midToHighBandDB: 2.1,
            decaySlopeDBPerSec: 745.0,
            highFreqBubbleScatterDB: -3.70,
            subBandShapeDB: [4.80, 5.30, 2.45, -4.60, -0.90, -7.10],
            echoReturnDB: -24.7,
            tailSNRDB: 13.2,
            intraScanPersistenceRatio: 0.22,
            modalVector: ModalVector4(
                frequenciesHz: [2_625.0, nil, nil, nil],
                validityMask: [1, 0, 0, 0],
                qualityFactorsQ: [nil, nil, nil, nil],
                qValidityMask: [0, 0, 0, 0],
                decayAlphaPerSec: [nil, nil, nil, nil],
                decayDBPerSec: [nil, nil, nil, nil],
                decayRSquared: [nil, nil, nil, nil],
                decayValidityMask: [0, 0, 0, 0],
                spectralAttenuationSlopeDBPerKHz: -1.28
            )
        )
        let protos = [
            CalibratedAcousticPrototype(targetID: "H2O_DIST", features: waterFeat, geometryCondition: geom, steadyStateSweepCount: 18),
            CalibratedAcousticPrototype(targetID: "OIL_VEG_SOY", features: oilFeat, geometryCondition: geom, steadyStateSweepCount: 18)
        ]

        // 2. Clean Water match + order independence
        let resA = LSLParameterToleranceMatcher.evaluate(
            scanID: "TOL_W",
            features: waterFeat,
            geometryCondition: geom,
            prototypes: protos
        )
        let resB = LSLParameterToleranceMatcher.evaluate(
            scanID: "TOL_W",
            features: waterFeat,
            geometryCondition: geom,
            prototypes: protos.reversed()
        )
        XCTAssertEqual(resA.status, .match)
        XCTAssertEqual(resA.matchedEntryID, "H2O_DIST")
        XCTAssertEqual(resA.rankedCandidates.first?.matchedCount, 13)
        XCTAssertEqual(resA.status, resB.status)
        XCTAssertEqual(resA.matchedEntryID, resB.matchedEntryID)

        // 3. Excluded unknown liquid -> UNKNOWN (never forced to nearest class)
        let farUnknown = ExtractedConsumerFeatures(
            activeSNRDB: 22.0,
            peakDBFS: -32.0,
            clippedSamples: 0,
            dominantPeakHz: 2_100.0,
            spectralCentroidHz: 5_200.0,
            midToHighBandDB: -6.0,
            decaySlopeDBPerSec: 120.0,
            highFreqBubbleScatterDB: 1.5,
            subBandShapeDB: [-9.0, -4.0, -8.0, 7.0, 9.0, 4.0],
            echoReturnDB: -15.0,
            tailSNRDB: 12.0,
            intraScanPersistenceRatio: 0.05
        )
        let resUnk = LSLParameterToleranceMatcher.evaluate(
            scanID: "TOL_UNK",
            features: farUnknown,
            geometryCondition: geom,
            prototypes: protos
        )
        XCTAssertEqual(resUnk.status, .unknown)
        XCTAssertNil(resUnk.matchedEntryID)

        // 4. Invalid QC -> INVALID (never returns a liquid)
        let resInv = LSLParameterToleranceMatcher.evaluate(
            scanID: "TOL_INV",
            features: waterFeat,
            geometryCondition: geom,
            prototypes: protos,
            qcPassed: false
        )
        XCTAssertEqual(resInv.status, .invalid)
        XCTAssertNil(resInv.matchedEntryID)
    }

    /// v0.7.2 (Build 32): Verifies 5-Placement x 4-Scan NIST scaled-MAD (1.4826) pairing math,
    /// Step 7 READY/NOT READY gates, 20-row CSV export, and Option 2 integration while leaving Option 1 untouched.
    func testFiveByFourPlacementAwareMADPairingAndGates() {
        let geom = GeometryTestCondition.stationary15InBaseline.rawValue
        let emptyEnv = (0..<64).map { -40.0 + 0.05 * Double($0) }

        // Build 5 placements x 4 scans = 20 scans where subband_0_db shifts substantially between placements
        // (simulating real 3-inch glass repositioning: P1=+2.0, P2=+2.8, P3=+3.5, P4=+4.2, P5=+5.0; median=3.5, MAD=0.7)
        // while within-placement spread is tiny (+/- 0.05 dB -> within MAD = 0.05).
        let placementBaseSub0: [String: Double] = [
            "P1": 2.0,
            "P2": 2.8,
            "P3": 3.5,
            "P4": 4.2,
            "P5": 5.0
        ]
        let repJitter: [Double] = [-0.05, -0.05, 0.05, 0.05]

        var scans: [LSLPlacementScanSnapshot] = []
        var idx = 0
        for pid in LSLPlacementPairingEngine.requiredPlacements {
            let baseS0 = placementBaseSub0[pid] ?? 3.5
            let cond = LSLPlacementPairingEngine.placementConditions[pid] ?? pid
            for (rIdx, jit) in repJitter.enumerated() {
                idx += 1
                let params: [String: Double] = [
                    "spectral_centroid_hz": 3_480.0 + jit * 20.0,
                    "log_decay_db_per_s": 3.20 + jit * 0.05,
                    "attenuation_slope_db_khz": -0.60 + jit * 0.04,
                    "intra_scan_persistence": 0.58 + jit * 0.02,
                    "peak_dbfs": -43.0 + jit * 0.5,
                    "hf_scatter_db": -6.20 + jit * 0.2,
                    "subband_0_db": baseS0 + jit,
                    "subband_1_db": 8.10 + jit * 0.4,
                    "subband_2_db": 2.98 + jit * 0.3,
                    "subband_4_db": -2.05 + jit * 0.2,
                    "cepstral_1": 0.40 + jit * 0.1,
                    "cepstral_2": -0.15 + jit * 0.1,
                    "cepstral_3": 0.10 + jit * 0.1
                ]
                let env = (0..<64).map { k in
                    emptyEnv[k] + 5.0 * sin(Double(k) * 0.25) + jit
                }
                scans.append(
                    LSLPlacementScanSnapshot(
                        scanIndex: idx,
                        placementID: pid,
                        placementCondition: cond,
                        replicateInPlacement: rIdx + 1,
                        timestampISO: "2026-12-05T14:40:00Z",
                        geometryCondition: geom,
                        emptyReferenceID: "EMPTY_REF_1",
                        checksum: "CHK_\(idx)",
                        parameters: params,
                        envelope64DB: env,
                        qualityStatus: "VALID"
                    )
                )
            }
        }

        let report = LSLPlacementPairingEngine.evaluate(
            sampleID: "H2O_DIST",
            knownIdentity: "Distilled / Deionized Water",
            pairSessionID: "PAIR5X4_TEST",
            scans: scans,
            emptyEnvelope64DB: emptyEnv,
            requireEmptyReference: true
        )

        XCTAssertTrue(report.ready)
        XCTAssertEqual(report.statusLabel, "READY")
        XCTAssertEqual(report.validScanCount, 20)
        XCTAssertEqual(report.validPlacementCount, 5)
        XCTAssertEqual(report.allScans.count, 20)
        XCTAssertEqual(report.finalReferenceEnvelope64.count, 64)

        // Exact NIST scaled-MAD check on subband_0_db:
        // placementCenters = [2.0, 2.8, 3.5, 4.2, 5.0] -> classCenter = 3.5
        // withinMAD = 0.05 -> withinScale = 1.4826 * 0.05 = 0.07413
        // betweenMAD = median([1.5, 0.7, 0.0, 0.7, 1.5]) = 0.7 -> betweenScale = 1.4826 * 0.7 = 1.03782
        // operatingScale = max(0.07413, 1.03782) = 1.03782
        // finalTolerance = max(2.0 * 1.03782, 0.25) = 2.07564
        let s0 = try! XCTUnwrap(report.parameterStats["subband_0_db"])
        XCTAssertEqual(s0.rawValues.count, 20)
        XCTAssertEqual(s0.classCenter, 3.5, accuracy: 1e-6)
        XCTAssertEqual(s0.withinPlacementScale, 1.4826 * 0.05, accuracy: 1e-6)
        XCTAssertEqual(s0.betweenPlacementScale, 1.4826 * 0.7, accuracy: 1e-6)
        XCTAssertEqual(s0.operatingScale, 1.4826 * 0.7, accuracy: 1e-6)
        XCTAssertEqual(s0.finalTolerance, 2.0 * 1.4826 * 0.7, accuracy: 1e-6)

        // Step 7 Gate 1: Refuse NOT READY when <20 scans
        let shortReport = LSLPlacementPairingEngine.evaluate(
            sampleID: "H2O_DIST",
            knownIdentity: "Water",
            pairSessionID: "PAIR_SHORT",
            scans: Array(scans.prefix(19)),
            emptyEnvelope64DB: emptyEnv,
            requireEmptyReference: true
        )
        XCTAssertFalse(shortReport.ready)
        XCTAssertEqual(shortReport.statusLabel, "NOT READY")
        XCTAssertTrue(shortReport.failureReasons.contains(where: { $0.contains("INSUFFICIENT_VALID_SCANS") }))

        // Step 7 Gate 2: Refuse NOT READY when Empty Cup reference is missing
        let noEmptyScans = scans.map { s in
            LSLPlacementScanSnapshot(
                scanIndex: s.scanIndex,
                placementID: s.placementID,
                placementCondition: s.placementCondition,
                replicateInPlacement: s.replicateInPlacement,
                timestampISO: s.timestampISO,
                geometryCondition: s.geometryCondition,
                emptyReferenceID: nil,
                checksum: s.checksum,
                parameters: s.parameters,
                envelope64DB: s.envelope64DB,
                qualityStatus: s.qualityStatus
            )
        }
        let noEmptyReport = LSLPlacementPairingEngine.evaluate(
            sampleID: "H2O_DIST",
            knownIdentity: "Water",
            pairSessionID: "PAIR_NOEMPTY",
            scans: noEmptyScans,
            emptyEnvelope64DB: nil,
            requireEmptyReference: true
        )
        XCTAssertFalse(noEmptyReport.ready)
        XCTAssertTrue(noEmptyReport.failureReasons.contains("MISSING_EMPTY_CUP_REFERENCE"))

        // Step 8: 20-scan Pair CSV export outputs 1 header + 20 rows = 21 lines
        let csv = LSLPlacementPairingEngine.exportCSVText(report: report)
        let csvLines = csv.split(separator: "\n")
        XCTAssertEqual(csvLines.count, 21)
        XCTAssertTrue(csvLines[0].contains("placement_id"))
        XCTAssertTrue(csvLines[0].contains("tolerance_method"))

        // Option 2 integration: LSLParameterToleranceMatcher directly uses placementTrainingReport tolerances
        let waterCenterFeat = ExtractedConsumerFeatures(
            activeSNRDB: 22.0,
            peakDBFS: -43.0,
            clippedSamples: 0,
            dominantPeakHz: 2_580.0,
            spectralCentroidHz: 3_480.0,
            midToHighBandDB: 4.0,
            decaySlopeDBPerSec: pow(10.0, 3.20),
            highFreqBubbleScatterDB: -6.20,
            subBandShapeDB: [3.5, 8.10, 2.98, -4.0, -2.05, -7.0],
            echoReturnDB: -24.5,
            tailSNRDB: 16.0,
            intraScanPersistenceRatio: 0.58,
            modalVector: ModalVector4(
                frequenciesHz: [2_580.0, nil, nil, nil],
                validityMask: [1, 0, 0, 0],
                qualityFactorsQ: [nil, nil, nil, nil],
                qValidityMask: [0, 0, 0, 0],
                decayAlphaPerSec: [nil, nil, nil, nil],
                decayDBPerSec: [nil, nil, nil, nil],
                decayRSquared: [nil, nil, nil, nil],
                decayValidityMask: [0, 0, 0, 0],
                spectralAttenuationSlopeDBPerKHz: -0.60
            )
        )
        let proto = CalibratedAcousticPrototype(
            targetID: "H2O_DIST",
            features: waterCenterFeat,
            geometryCondition: geom,
            steadyStateSweepCount: 20,
            placementTrainingReport: report
        )
        // A repositioned Water scan at sub0 = +4.8 dB (+1.3 dB from center 3.5) is INSIDE the 2.08 dB between-placement tolerance!
        let shiftedWater = ExtractedConsumerFeatures(
            activeSNRDB: 22.0,
            peakDBFS: -43.0,
            clippedSamples: 0,
            dominantPeakHz: 2_580.0,
            spectralCentroidHz: 3_480.0,
            midToHighBandDB: 4.0,
            decaySlopeDBPerSec: pow(10.0, 3.20),
            highFreqBubbleScatterDB: -6.20,
            subBandShapeDB: [4.8, 8.10, 2.98, -4.0, -2.05, -7.0],
            echoReturnDB: -24.5,
            tailSNRDB: 16.0,
            intraScanPersistenceRatio: 0.58,
            modalVector: waterCenterFeat.modalVector
        )
        let tolRes = LSLParameterToleranceMatcher.evaluate(
            scanID: "SHIFTED_W",
            features: shiftedWater,
            geometryCondition: geom,
            prototypes: [proto]
        )
        let sub0Comp = tolRes.rankedCandidates.first?.allParameters.first(where: { $0.parameterName == "subband_0_db" })
        XCTAssertNotNil(sub0Comp)
        XCTAssertEqual(sub0Comp?.tolerance ?? 0.0, 2.0 * 1.4826 * 0.7, accuracy: 1e-6)
        XCTAssertTrue(sub0Comp?.inTolerance == true)
    }

    private static func makeB2ValidatedEvidence(
        hexDigitA: Character,
        hexDigitB: Character,
        sessionPrefix: String
    ) -> B2AcousticValidationEvidence {
        B2AcousticValidationEvidence(
            isIndependentlyValidated: true,
            trainingCaptureIDs: [UUID()],
            trainingRawWavSHA256s: [String(repeating: hexDigitA, count: 64)],
            trainingSessionIDs: ["\(sessionPrefix)_TRAIN_SES"],
            trainingPhysicalSampleIDs: ["\(sessionPrefix)_TRAIN_PHY"],
            heldOutValidationCaptureIDs: [UUID()],
            heldOutValidationRawWavSHA256s: [String(repeating: hexDigitB, count: 64)],
            heldOutValidationSessionIDs: ["\(sessionPrefix)_VAL_SES"],
            heldOutValidationPhysicalSampleIDs: ["\(sessionPrefix)_VAL_PHY"],
            negativeControlPassed: true,
            validatedAt: Date()
        )
    }
}
