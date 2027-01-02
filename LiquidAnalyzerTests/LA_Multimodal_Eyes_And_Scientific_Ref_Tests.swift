import Foundation
import XCTest
@testable import LiquidAnalyzer

// LA-MULTIMODAL-EYES-TESTS-001 | Automated Acceptance Verification Suite (TG10–TG15 + SR01–SR03)
//
// Verifies LA-TRAIN-GUIDED-001 Amendment B (Multimodal Liquid Library & Conditional Eyes)
// and LA-SCIENTIFIC-REFERENCE-001 (NIST / AIST / PubChem separation & full-signal storage)
// strictly in isolation without touching Build 62 UI or frozen Compiler baselines.

final class LA_Multimodal_Eyes_And_Scientific_Ref_Tests: XCTestCase {

    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LA_Multimodal_Tests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let dir = tempDir {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    private func makeFullSnapshots(
        count: Int,
        basePeak: Double = 2400,
        baseCentroid: Double = 2850,
        baseDecay: Double = 1800,
        baseRMSDBFS: Double = -22.5,
        baseBands: [Double] = [-6.0, -3.5, -1.0, -4.0, -8.5, -12.0]
    ) -> [LAFullSignalAcousticSnapshot] {
        var out: [LAFullSignalAcousticSnapshot] = []
        for i in 0..<count {
            let jitter = Double((i % 5) - 2) * 0.008
            let obs = LAAcousticFeatureObservation(
                dominantPeakHz: basePeak * (1.0 + jitter),
                spectralCentroidHz: baseCentroid * (1.0 + jitter),
                decayDBPerSec: baseDecay * (1.0 + jitter),
                highFreqScatterDB: -14.0 + Double((i % 3) - 1) * 0.4,
                subBandShapeDB: baseBands.map { $0 + Double((i % 3) - 1) * 0.3 },
                acousticDistanceMM: 120.0 + Double((i % 3) - 1) * 0.3,
                liquidTempC: nil,
                temperatureStatus: .unavailable,
                rawWavSHA256: "wav_sha_\(i)"
            )
            out.append(
                LAFullSignalAcousticSnapshot(
                    observation: obs,
                    peakAmplitudeDBFS: baseRMSDBFS + 6.0,
                    rmsAmplitudeDBFS: baseRMSDBFS + Double((i % 3) - 1) * 0.5,
                    lowerBandPowerDB: -8.5,
                    midBandPowerDB: -2.0,
                    upperBandPowerDB: -11.5,
                    wavFileName: "scan_\(i).wav",
                    rawWavSHA256: "wav_sha_\(i)"
                )
            )
        }
        return out
    }

    // MARK: - TG10: Multimodal Reference Storage Preserves Explicit Units, Provenance & Full Signal

    func testTG10_MultimodalReferenceStoragePreservesUnitsProvenanceAndFullSignal() {
        let store = LAMultimodalLibraryStore(directoryURL: tempDir)
        let snaps = makeFullSnapshots(count: 20)
        let visual = LAVisualSignatureRecord(
            rgbColor: LARGBColorStats(r: 0.94, g: 0.95, b: 0.96, stdSpread: 0.02),
            clarity: .clear,
            relativeTransmission: nil, // Unavailable without controlled transmission setup
            measuredRefractionIndexDelta: nil, // Unavailable without refraction grid
            referenceImageFileName: "water_v1.jpg",
            referenceImageSHA256: "img_sha_water_1",
            userConfirmedLabel: "Tap Water"
        )
        let record = LAMultimodalLiquidRecord.create(
            displayName: "Tap Water",
            snapshots: snaps,
            visualReferences: [visual],
            assignedMusicalNoteDisplay: "G4",
            assignedMusicalNoteMappingProvenance: "Read-only Molecular Note Library (H2O)"
        )
        _ = store.saveOrAppendVersion(record)

        // Reload from fresh store instance to verify JSON round-trip persistence
        let reloaded = LAMultimodalLibraryStore(directoryURL: tempDir).find(named: "Tap Water")
        XCTAssertNotNil(reloaded)
        XCTAssertEqual(reloaded?.acousticSnapshots.count, 20)
        XCTAssertEqual(reloaded?.visualReferences.count, 1)

        // Verify explicit non-conflated units: Hz vs dBFS vs dB vs dB/s vs mm
        XCTAssertEqual(reloaded?.acousticSummary.peakFrequencyHz.unit, "Hz")
        XCTAssertEqual(reloaded?.acousticSummary.intensityRMSDBFS.unit, "dBFS")
        XCTAssertEqual(reloaded?.acousticSummary.lowerBandPowerDB.unit, "dB")
        XCTAssertEqual(reloaded?.acousticSummary.decayRateDBPerSec.unit, "dB/s")
        XCTAssertEqual(reloaded?.acousticSummary.acousticDistanceMM?.unit, "mm")

        // Verify 3D model is NOT misrepresented as acoustic 3D imaging
        XCTAssertEqual(reloaded?.is3DReconstructedFromAcousticSignal, false)
        // Verify unavailable optical measurements stay nil (never fabricated!)
        XCTAssertNil(reloaded?.visualReferences.first?.relativeTransmission)
        XCTAssertNil(reloaded?.visualReferences.first?.measuredRefractionIndexDelta)
        XCTAssertEqual(reloaded?.assignedMusicalNoteDisplay, "G4")
        print("[TG10 PASS] Multimodal record persisted with explicit units (Hz/dBFS/dB/dB/s/mm), visual ref, note & non-acoustic 3D safeguard")
    }

    // MARK: - TG11: Conditional Eyes Only Offers Visual Comparison When Reference Exists & Is Discriminative

    func testTG11_ConditionalEyesOnlyOffersVisualComparisonWhenReferenceExistsAndIsDiscriminative() {
        // Case 1: Candidate has ZERO visual reference -> Eyes MUST NOT offer visual verification!
        let waterNoVisual = LAMultimodalLiquidRecord.create(
            displayName: "Tap Water",
            snapshots: makeFullSnapshots(count: 10),
            visualReferences: []
        )
        let acousticEval = LARangeBasedAcousticMatcher.evaluate(
            observation: waterNoVisual.acousticSnapshots[0].observation,
            profiles: [waterNoVisual.personalRangeProfile]
        )
        let offerNoRef = LAConditionalEyesCoordinator.evaluateVisualEscalation(
            acousticResult: acousticEval,
            candidateRecords: [waterNoVisual]
        )
        XCTAssertFalse(offerNoRef.shouldOfferVisualComparison, "TG11: Must NOT offer visual verification when candidate has zero stored visual reference")
        XCTAssertTrue(offerNoRef.promptMessage.contains("no stored visual reference"))

        // Case 2: Competing candidates are BOTH clear & colorless (Water vs 3% H2O2) -> Adaptive Selector suppresses RGB comparison!
        let clearRGB = LARGBColorStats(r: 0.94, g: 0.95, b: 0.95, stdSpread: 0.02)
        let waterWithClearVis = LAMultimodalLiquidRecord.create(
            displayName: "Tap Water",
            snapshots: makeFullSnapshots(count: 10),
            visualReferences: [LAVisualSignatureRecord(rgbColor: clearRGB, clarity: .clear)]
        )
        let h2o2WithClearVis = LAMultimodalLiquidRecord.create(
            displayName: "Hydrogen Peroxide 3%",
            snapshots: makeFullSnapshots(count: 10, basePeak: 2430, baseCentroid: 2860),
            visualReferences: [LAVisualSignatureRecord(rgbColor: clearRGB, clarity: .clear)]
        )
        let offerClearTie = LAConditionalEyesCoordinator.evaluateVisualEscalation(
            acousticResult: acousticEval,
            candidateRecords: [waterWithClearVis, h2o2WithClearVis],
            competingCandidateIDs: [waterWithClearVis.id, h2o2WithClearVis.id]
        )
        XCTAssertFalse(offerClearTie.shouldOfferVisualComparison, "TG11: Adaptive selector must recognize RGB cannot separate clear Water vs clear H2O2")
        XCTAssertTrue(offerClearTie.promptMessage.contains("inconclusive"))

        // Case 3: Competing candidates ARE visually distinct (Clear Tap Water vs Brown Opaque Chocolate MOO-MOO) -> Eyes offers comparison!
        let mooBrownOpaque = LAMultimodalLiquidRecord.create(
            displayName: "Chocolate MOO-MOO",
            snapshots: makeFullSnapshots(count: 10, basePeak: 2380, baseCentroid: 2830),
            visualReferences: [LAVisualSignatureRecord(rgbColor: LARGBColorStats(r: 0.36, g: 0.22, b: 0.14), clarity: .opaque)]
        )
        let offerDistinct = LAConditionalEyesCoordinator.evaluateVisualEscalation(
            acousticResult: acousticEval,
            candidateRecords: [waterWithClearVis, mooBrownOpaque],
            competingCandidateIDs: [waterWithClearVis.id, mooBrownOpaque.id]
        )
        XCTAssertTrue(offerDistinct.shouldOfferVisualComparison, "TG11: Must offer visual comparison when candidate has usable visual ref and separates competitors")
        XCTAssertTrue(offerDistinct.promptMessage.contains("Would you like me to compare them?"))
        print("[TG11 PASS] Conditional Eyes suppressed missing-ref & clear-vs-clear ties; offered comparison for Clear Water vs Opaque Chocolate MOO-MOO")
    }

    // MARK: - TG12: Job B Visual Learning After Training (Zero Scientific Gate Required)

    func testTG12_VisualLearningAfterTrainingAttachesVisualIdentityWithoutScientificGate() {
        let store = LAMultimodalLibraryStore(directoryURL: tempDir)
        let moo = LAMultimodalLiquidRecord.create(
            displayName: "Chocolate MOO-MOO",
            snapshots: makeFullSnapshots(count: 20, basePeak: 1920, baseCentroid: 2200),
            visualReferences: []
        )
        _ = store.saveOrAppendVersion(moo)

        let prompt = LAConditionalEyesCoordinator.postTrainingVisualLearningPrompt(for: "Chocolate MOO-MOO")
        XCTAssertEqual(prompt, "I've saved the acoustic measurements for Chocolate MOO-MOO. Would you like to add a visual identity?")

        let mooVisual = LAVisualSignatureRecord(
            rgbColor: LARGBColorStats(r: 0.35, g: 0.21, b: 0.13),
            clarity: .opaque,
            referenceImageFileName: "moo_ref_1.jpg",
            referenceImageSHA256: "sha_moo_img_1",
            userConfirmedLabel: "Chocolate MOO-MOO"
        )
        let updated = store.attachVisualIdentity(toLiquidNamed: "Chocolate MOO-MOO", visual: mooVisual)
        XCTAssertNotNil(updated)
        XCTAssertEqual(updated?.visualReferences.count, 1)
        XCTAssertEqual(updated?.versionNumber, 2)
        XCTAssertEqual(updated?.provenance, .personalUserLabeled)
        XCTAssertEqual(updated?.visualReferences.first?.establishesIndependentChemicalComposition, false)
        print("[TG12 PASS] Post-training visual identity attached to Chocolate MOO-MOO as version 2 without scientific gate")
    }

    // MARK: - TG13: Independent Evidence Handling Excludes User Labels, 3D Models, Label-Derived Notes & Literature

    func testTG13_IndependentEvidenceHandlingExcludesUserLabel3DModelNoteAndPublishedMetadata() {
        let labelDerivedOnly: [LAEvidenceOriginKind] = [
            .userEnteredLabel,
            .molecular3DIllustrationFromLabel,
            .musicalNoteDerivedFromLabel,
            .publishedLiteratureMetadata
        ]
        XCTAssertEqual(LAIndependentEvidenceAuditor.countIndependentEvidence(labelDerivedOnly), 0,
                       "TG13: Label, 3D model, label-derived note, and published literature must count as 0 independent physical evidence")

        let physicalMeasurements: [LAEvidenceOriginKind] = [
            .liveAcousticProbeMeasurement,
            .controlledOpticalLiquidObservation,
            .qualifiedLiquidTemperatureProbe
        ]
        XCTAssertEqual(LAIndependentEvidenceAuditor.countIndependentEvidence(physicalMeasurements), 3)
        print("[TG13 PASS] Label/3D/note/literature counted as 0 independent evidence; physical channels counted cleanly")
    }

    // MARK: - TG14: Explainable Recognition Presents Acoustic First, Then Visual Support / Contradiction / Inconclusive

    func testTG14_ExplainableRecognitionReportsAcousticFirstThenVisualAgreementContradictionOrInconclusive() {
        let brownOpaque = LAVisualSignatureRecord(rgbColor: LARGBColorStats(r: 0.36, g: 0.22, b: 0.14), clarity: .opaque)
        let clearColorless = LAVisualSignatureRecord(rgbColor: LARGBColorStats(r: 0.94, g: 0.95, b: 0.96), clarity: .clear)

        let mooRec = LAMultimodalLiquidRecord.create(
            displayName: "Chocolate MOO-MOO",
            snapshots: makeFullSnapshots(count: 10, basePeak: 1920, baseCentroid: 2200),
            visualReferences: [brownOpaque]
        )
        let acousticEval = LARangeBasedAcousticMatcher.evaluate(
            observation: mooRec.acousticSnapshots[0].observation,
            profiles: [mooRec.personalRangeProfile]
        )

        // 1. Visual SUPPORTS Chocolate MOO-MOO (brown/opaque matches brown/opaque)
        let supportRep = LAConditionalEyesCoordinator.buildExplainableReport(
            acousticResult: acousticEval, records: [mooRec], optionalLiveVisual: brownOpaque
        )
        XCTAssertEqual(supportRep.visualReport?.verdict, .supportsCandidate)
        XCTAssertEqual(supportRep.visualReport?.establishesChemicalIdentity, false)
        XCTAssertTrue(supportRep.finalPlainEnglishSummary.hasPrefix("Acoustic:"))

        // 2. Visual CONTRADICTS Chocolate MOO-MOO (live clear liquid vs saved brown opaque!)
        let contradictRep = LAConditionalEyesCoordinator.buildExplainableReport(
            acousticResult: acousticEval, records: [mooRec], optionalLiveVisual: clearColorless
        )
        XCTAssertEqual(contradictRep.visualReport?.verdict, .contradictsCandidate)
        XCTAssertTrue(contradictRep.visualReport?.plainEnglishExplanation.contains("contradicts") == true)

        // 3. Visual INCONCLUSIVE (clear Water vs competing clear 3% Hydrogen Peroxide)
        let waterRec = LAMultimodalLiquidRecord.create(
            displayName: "Tap Water",
            snapshots: makeFullSnapshots(count: 10, basePeak: 2400, baseCentroid: 2850),
            visualReferences: [clearColorless]
        )
        let h2o2Rec = LAMultimodalLiquidRecord.create(
            displayName: "Hydrogen Peroxide 3%",
            snapshots: makeFullSnapshots(count: 10, basePeak: 2500, baseCentroid: 2950),
            visualReferences: [clearColorless]
        )
        let waterAcoustic = LARangeBasedAcousticMatcher.evaluate(
            observation: waterRec.acousticSnapshots[0].observation,
            profiles: [waterRec.personalRangeProfile, h2o2Rec.personalRangeProfile]
        )
        let inconcRep = LAConditionalEyesCoordinator.buildExplainableReport(
            acousticResult: waterAcoustic, records: [waterRec, h2o2Rec], optionalLiveVisual: clearColorless
        )
        XCTAssertEqual(inconcRep.visualReport?.verdict, .inconclusive)
        XCTAssertTrue(inconcRep.visualReport?.plainEnglishExplanation.contains("cannot be reliably distinguished") == true)
        print("[TG14 PASS] Explainable acoustic-first reports verified for SUPPORTS, CONTRADICTS, and clear-liquid INCONCLUSIVE")
    }

    // MARK: - TG15: Versioned Reference Preservation Never Silently Replaces Earlier Scans or Images

    func testTG15_VersionedReferencePreservationNeverSilentlyReplacesEarlierScansOrImages() {
        let store = LAMultimodalLibraryStore(directoryURL: tempDir)
        let v1Snaps = makeFullSnapshots(count: 10)
        let v1Img = LAVisualSignatureRecord(rgbColor: LARGBColorStats(r: 0.36, g: 0.22, b: 0.14), clarity: .opaque, referenceImageFileName: "moo_v1.jpg")
        let rec1 = LAMultimodalLiquidRecord.create(displayName: "Chocolate MOO-MOO", snapshots: v1Snaps, visualReferences: [v1Img])
        let saved1 = store.saveOrAppendVersion(rec1)
        XCTAssertEqual(saved1.versionNumber, 1)

        // Append second session with 10 more scans and a second reference photo -> MUST preserve v1 scans & v1 photo!
        let v2Snaps = makeFullSnapshots(count: 10, basePeak: 2420)
        let v2Img = LAVisualSignatureRecord(rgbColor: LARGBColorStats(r: 0.38, g: 0.23, b: 0.15), clarity: .opaque, referenceImageFileName: "moo_v2.jpg")
        let rec2 = LAMultimodalLiquidRecord.create(displayName: "Chocolate MOO-MOO", snapshots: v2Snaps, visualReferences: [v2Img])
        let saved2 = store.saveOrAppendVersion(rec2)

        XCTAssertEqual(saved2.versionNumber, 2)
        XCTAssertEqual(saved2.acousticSnapshots.count, 20, "TG15: Earlier 10 acoustic scans must be preserved alongside new 10 scans")
        XCTAssertEqual(saved2.visualReferences.count, 2, "TG15: Earlier visual reference image must be preserved alongside new image")
        XCTAssertEqual(saved2.visualReferences.map(\.referenceImageFileName), ["moo_v1.jpg", "moo_v2.jpg"])
        XCTAssertEqual(saved2.versionHistory.count, 2)
        print("[TG15 PASS] Versioned storage preserved all 20 snapshots, both images, and 2 version history entries")
    }

    // MARK: - SR01: Scientific Reference Catalog Separates Published NIST/PubChem/AIST From Measured iPhone Data

    func testSR01_ScientificReferenceCatalogSeparatesPublishedNISTPubChemAISTFromMeasuredIPhoneData() {
        let waterRef = LAScientificReferenceCatalog.lookup(forLiquidName: "Tap Water")
        let h2o2Ref = LAScientificReferenceCatalog.lookup(forLiquidName: "Hydrogen Peroxide")
        let mooRef = LAScientificReferenceCatalog.lookup(forLiquidName: "Chocolate MOO-MOO")

        XCTAssertNotNil(waterRef)
        XCTAssertEqual(waterRef?.pubChemCID, 962)
        XCTAssertEqual(waterRef?.suppliesMeasuredIPhoneAcousticRanges, false, "SR01: Published literature must NEVER fabricate iPhone acoustic ranges")
        XCTAssertTrue(waterRef?.opticalReferences.allSatisfy { !$0.isPhoneAcousticEquivalent } == true,
                      "SR01: Published IR/Raman bands must never be conflated with iPhone acoustic peaks")
        XCTAssertTrue(waterRef?.sources.contains(.nistChemistryWebBook) == true)
        XCTAssertTrue(waterRef?.sources.contains(.pubChem) == true)

        XCTAssertNotNil(h2o2Ref)
        XCTAssertEqual(h2o2Ref?.pubChemCID, 784)
        XCTAssertTrue(h2o2Ref?.opticalReferences.first?.summaryBands.contains("877") == true)

        // Personal custom drink has nil published reference — and still lives seamlessly in Personal Library!
        XCTAssertNil(mooRef)
        print("[SR01 PASS] NIST/PubChem/AIST scientific catalog strictly separated from iPhone measured acoustic data")
    }

    // MARK: - SR02: Visual Information Filter Separates KEEP, CORRECT, and IGNORE_FOR_IDENTIFICATION

    func testSR02_VisualInformationFilterSeparatesKeepCorrectAndIgnoreCategories() {
        XCTAssertEqual(LAVisualInformationFilter.category(for: .liquidRGBColor), .keep)
        XCTAssertEqual(LAVisualInformationFilter.category(for: .liquidClarityOpacity), .keep)
        XCTAssertEqual(LAVisualInformationFilter.category(for: .bubblesFoamSediment), .keep)

        XCTAssertEqual(LAVisualInformationFilter.category(for: .ambientLightingWhiteBalance), .correct)
        XCTAssertEqual(LAVisualInformationFilter.category(for: .cameraExposureGain), .correct)
        XCTAssertEqual(LAVisualInformationFilter.category(for: .containerGeometryDistance), .correct)

        XCTAssertEqual(LAVisualInformationFilter.category(for: .backgroundObjects), .ignoreForIdentification)
        XCTAssertEqual(LAVisualInformationFilter.category(for: .containerLabelsLogos), .ignoreForIdentification)
        XCTAssertEqual(LAVisualInformationFilter.category(for: .specularGlareReflections), .ignoreForIdentification)
        XCTAssertEqual(LAVisualInformationFilter.category(for: .handCameraMotion), .ignoreForIdentification)
        XCTAssertEqual(LAVisualInformationFilter.category(for: .sensorCompressionNoise), .ignoreForIdentification)
        print("[SR02 PASS] Visual Information Filter verified across all KEEP / CORRECT / IGNORE categories")
    }

    // MARK: - SR03: Full-Signal Storage Rejects Single-Peak Reduction & Preserves Frozen Boundaries

    func testSR03_FullSignalStorageRejectsSinglePeakReductionAndPreservesFrozenBoundaries() {
        let fullSnap = makeFullSnapshots(count: 1).first!
        XCTAssertTrue(fullSnap.preservesFullSignalBeyondSinglePeak)

        let peakOnlyObs = LAAcousticFeatureObservation(dominantPeakHz: 2400, spectralCentroidHz: 0, decayDBPerSec: 0, subBandShapeDB: [])
        let peakOnlySnap = LAFullSignalAcousticSnapshot(
            observation: peakOnlyObs,
            peakAmplitudeDBFS: -18.0,
            rmsAmplitudeDBFS: -24.0,
            lowerBandPowerDB: 0,
            midBandPowerDB: 0,
            upperBandPowerDB: 0
        )
        XCTAssertFalse(peakOnlySnap.preservesFullSignalBeyondSinglePeak, "SR03: Peak-only record must fail full-signal check")

        // Verify frozen scientific boundaries untouched
        XCTAssertFalse(PredictiveWaveBrain.frozenPolicySHA256().isEmpty)
        XCTAssertEqual(CompilerValidationPolicy.frozen.acceptanceDistanceThreshold, 2.50, accuracy: 1e-9)
        XCTAssertEqual(CompilerValidationPolicy.frozen.maxNegativeFalseAccepts, 0)
        print("[SR03 PASS] Full-signal enforcement rejects single-peak-only storage; frozen boundaries verified untouched")
    }
}
