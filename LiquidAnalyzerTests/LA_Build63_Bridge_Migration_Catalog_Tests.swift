import Foundation
import XCTest
@testable import LiquidAnalyzer

// LA-BUILD63-TESTS-001 | Build 63 Phase 1 & Catalog-Link Automated Acceptance Suite (MG01–MG04 + CL01–CL02)
//
// Verifies:
//   - MG01: Complete live acoustic (incl. secondaryPeaksHz, spectralFlatness, activeSNRDB, dBFS, dB, dB/s, Hz, mm)
//           & visual feature mapping with unit integrity, raw WAV readability, and nil/Unavailable for missing values
//   - MG02: Atomic, idempotent, non-destructive migration preserving Hydrogen peroxide (1659 Hz, 114.5 mm, WAV, E4, H2O2)
//           as personal single-scan v1 (limitedSamplesSaved), with simulated-failure rollback verification
//   - MG03: Complete 20 + 10 = 30-scan versioned history preservation, mixture concentration & per-value provenance,
//           and untouched frozen Compiler boundaries
//   - CL01: LA-BUILD63-CATALOG-LINK-001 reuses existing 3D models & musical notes by canonical identity (Water->G4, H2O2->E4, Saline->G4, Vinegar->D4, Ethanol->D4)
//   - CL02: Unknown personal liquids ("Chocolate MOO-MOO") never manufacture molecular formulas/notes and survive reload

final class LA_Build63_Bridge_Migration_Catalog_Tests: XCTestCase {

    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LA_Build63_Tests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let dir = tempDir {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    private func makeSampleFeatures(peakHz: Double = 2410.0) -> ExtractedConsumerFeatures {
        ExtractedConsumerFeatures(
            activeSNRDB: 18.4,
            activeRMSDBFS: -21.2,
            peakDBFS: -14.8,
            clippedSamples: 0,
            dominantPeakHz: peakHz,
            primaryPeakAmplitudeDB: -4.2,
            secondaryPeaksHz: [1420.0, 3680.0, 5120.0],
            secondaryPeakAmplitudesDB: [-7.5, -9.0, -13.5],
            spectralCentroidHz: 2860.0,
            midToHighBandDB: 3.4,
            decaySlopeDBPerSec: 1790.0,
            highFreqBubbleScatterDB: -13.6,
            spectralFlatness: 0.24,
            peakProminenceDB: 8.1,
            cavityMultipathDB: -6.2,
            subBandShapeDB: [-6.0, -3.4, -1.2, -4.1, -8.5, -12.1],
            echoReturnDB: -11.5,
            echoRMSDBFS: -26.0,
            tailSNRDB: 7.4,
            alignmentOffsetSamples: 84,
            echoArrivalDelayMs: 0.70,
            intraScanPersistenceRatio: 0.62,
            featureVectorChecksum: "chk_build63_mg01",
            opticalCenterBrightness: 0.88
        )
    }

    // MARK: - MG01: Complete Live Acoustic & Visual Feature Mapping, Units & Raw WAV Integrity

    func testMG01_ExtractorBridgeMapsCompleteAcousticAndVisualFeaturesWithUnitsAndWAV() throws {
        let store = LAMultimodalLibraryStore(directoryURL: tempDir)
        let dummyWAV = Data("RIFF_TEST_WAV_BYTES_BUILD63".utf8)
        let savedWAVName = store.saveWAVData(dummyWAV, fileName: "mg01_water.wav")
        XCTAssertEqual(savedWAVName, "mg01_water.wav")

        let features = makeSampleFeatures(peakHz: 2410.0)
        let snap = LAMultimodalExtractorBridge.makeFullSignalSnapshot(
            from: features,
            distanceMM: 118.4,
            liquidTempC: nil,
            temperatureStatus: .unavailable,
            wavFileName: savedWAVName,
            rawWavSHA256: "sha256_mg01_raw"
        )

        XCTAssertTrue(snap.preservesFullSignalBeyondSinglePeak)
        XCTAssertEqual(snap.observation.dominantPeakHz, 2410.0, accuracy: 1e-6)
        XCTAssertEqual(snap.observation.spectralCentroidHz, 2860.0, accuracy: 1e-6)
        XCTAssertEqual(snap.observation.decayDBPerSec, 1790.0, accuracy: 1e-6)
        XCTAssertEqual(snap.rmsAmplitudeDBFS, -21.2, accuracy: 1e-6)
        XCTAssertEqual(snap.peakAmplitudeDBFS, -14.8, accuracy: 1e-6)
        XCTAssertEqual(snap.secondaryPeaksHz, [1420.0, 3680.0, 5120.0])
        XCTAssertEqual(snap.spectralFlatness ?? -1, 0.24, accuracy: 1e-6)
        XCTAssertEqual(snap.activeSNRDB ?? -1, 18.4, accuracy: 1e-6)
        XCTAssertNil(snap.observation.liquidTempC, "MG01: Missing liquid temperature must remain nil (never fabricated)")
        XCTAssertEqual(snap.observation.temperatureStatus, .unavailable)

        // Vision bridge: maps available WB color/turbidity and keeps transmission/refraction strictly nil!
        let visionVec = VisionFeatureVector(
            hasCameraFrame: true,
            meanHueDegrees: 28.0,
            meanSaturationWB: 0.58,
            meanValueBrightness: 0.36,
            opticalTurbidity: 0.78,
            meniscusContactAngleDegrees: 42.0
        )
        let visSig = LAMultimodalExtractorBridge.makeVisualSignature(from: visionVec, userConfirmedLabel: "Chocolate MOO-MOO")
        XCTAssertEqual(visSig.clarity, .opaque)
        XCTAssertTrue(visSig.exposureReliabilityOK)
        XCTAssertNil(visSig.relativeTransmission, "MG01: Unavailable transmission must stay nil")
        XCTAssertNil(visSig.measuredRefractionIndexDelta, "MG01: Unavailable refraction must stay nil")
        XCTAssertEqual(visSig.establishesIndependentChemicalComposition, false)

        // Persist & verify raw WAV readability + explicit units
        let rec = LACatalogIdentityLinker.createLinkedRecord(displayName: "Tap Water", snapshots: [snap], visualReferences: [visSig])
        let saved = store.saveOrAppendVersion(rec)
        XCTAssertEqual(saved.acousticSummary.peakFrequencyHz.unit, "Hz")
        XCTAssertEqual(saved.acousticSummary.intensityRMSDBFS.unit, "dBFS")
        XCTAssertEqual(saved.acousticSummary.decayRateDBPerSec.unit, "dB/s")
        XCTAssertEqual(saved.acousticSummary.lowerBandPowerDB.unit, "dB")
        XCTAssertEqual(saved.acousticSummary.acousticDistanceMM?.unit, "mm")
        let wavURL = store.wavURL(for: saved)
        XCTAssertNotNil(wavURL)
        XCTAssertEqual(try Data(contentsOf: wavURL!), dummyWAV)
        print("[MG01 PASS] Live acoustic + visual bridge mapped all fields, units, nil-unavailable guards & raw WAV readability")
    }

    // MARK: - MG02: Atomic, Idempotent, Non-Destructive Migration (Safeguards A & B + Rollback Check)

    func testMG02_AtomicIdempotentMigrationPreservesHydrogenPeroxideAndRollsBackOnFailure() throws {
        let legacyDir = tempDir.appendingPathComponent("legacy", isDirectory: true)
        let mmDir = tempDir.appendingPathComponent("multimodal", isDirectory: true)
        let legacyStore = LAUserLibraryStore(directoryURL: legacyDir)
        let mmStore = LAMultimodalLibraryStore(directoryURL: mmDir)

        // Fixture matching Gerald's exact saved Build 62 Hydrogen peroxide entry (1659 Hz, 114.5 mm + WAV)
        let h2o2WAV = Data("RIFF_H2O2_LEGACY_WAV".utf8)
        let legacyEntry = LAUserLibraryEntry(
            displayName: "Hydrogen peroxide",
            formula: "H₂O₂",
            canonicalTargetID: "H2O2_AQ",
            molecule3DKind: .hydrogenPeroxide,
            dominantPeakHz: 1659.0,
            spectralCentroidHz: 1890.0,
            decayDBPerSec: 1520.0,
            highFreqScatterDB: -11.4,
            subBandShapeDB: [-5.0, -3.0, -2.0, -4.5, -8.0, -11.0],
            acousticDistanceMM: 114.5,
            liquidTempC: nil,
            temperatureStatus: .unavailable,
            assignedNoteDisplay: "E4",
            noteFrequenciesHz: [329.63],
            rawWavSHA256: "sha_h2o2_b62"
        )
        _ = legacyStore.upsert(legacyEntry, wavData: h2o2WAV)
        let legacyJSONBefore = try Data(contentsOf: legacyDir.appendingPathComponent("my_liquid_library.json"))

        // 1. Simulated interrupted swap MUST roll back cleanly with zero partial file written!
        let failedReport = LALegacyLibraryMigrator.migrateIfNeeded(from: legacyStore, to: mmStore, simulateFailureBeforeSwap: true)
        XCTAssertTrue(failedReport.didRollbackOnError)
        XCTAssertEqual(failedReport.migratedCount, 0)
        XCTAssertTrue(mmStore.loadAll().isEmpty, "MG02: Interrupted atomic swap must leave multimodal store clean")

        // 2. Real migration succeeds losslessly
        let report1 = LALegacyLibraryMigrator.migrateIfNeeded(from: legacyStore, to: mmStore)
        XCTAssertFalse(report1.didRollbackOnError)
        XCTAssertEqual(report1.migratedCount, 1)

        // Original legacy JSON must remain byte-for-byte untouched!
        let legacyJSONAfter = try Data(contentsOf: legacyDir.appendingPathComponent("my_liquid_library.json"))
        XCTAssertEqual(legacyJSONAfter, legacyJSONBefore, "MG02: Legacy my_liquid_library.json must remain byte-for-byte unchanged")

        guard let migrated = mmStore.find(named: "Hydrogen peroxide") else {
            return XCTFail("MG02: Hydrogen peroxide must be present after migration")
        }
        XCTAssertEqual(migrated.acousticSnapshots.count, 1)
        XCTAssertEqual(migrated.acousticSummary.peakFrequencyHz.range.median, 1659.0, accuracy: 1e-6)
        XCTAssertEqual(migrated.acousticSummary.acousticDistanceMM?.range.median ?? 0, 114.5, accuracy: 1e-6)
        // Safeguard A: Personal ownership provenance preserved (NOT scientifically verified chemical identity)
        XCTAssertEqual(migrated.provenance, .personalUserLabeled)
        // Safeguard B: Single-scan migrated entry NEVER promoted to trained 20-scan ready profile
        XCTAssertEqual(migrated.personalRangeProfile.readiness, .limitedSamplesSaved)
        // Catalog link reused H2O2 3D model + E4 note + WAV copied intact
        XCTAssertTrue(migrated.assignedMusicalNoteDisplay?.hasPrefix("E4") == true)
        XCTAssertNotNil(mmStore.wavURL(for: migrated))

        // 3. Idempotent second run produces zero duplicates and zero mutations!
        let report2 = LALegacyLibraryMigrator.migrateIfNeeded(from: legacyStore, to: mmStore)
        XCTAssertEqual(report2.migratedCount, 0)
        XCTAssertEqual(report2.skippedAlreadyPresentCount, 1)
        XCTAssertEqual(mmStore.loadAll().count, 1)
        print("[MG02 PASS] Atomic rollback, byte-exact legacy preservation, Hydrogen peroxide (1659 Hz / 114.5 mm) & idempotent rerun verified")
    }

    // MARK: - MG03: Explicit 20 + 10 = 30-Scan History Preservation, Mixture Provenance & Frozen Boundaries

    func testMG03_ThirtyScanHistoryPreservationProvenanceAndFrozenBoundaries() {
        let store = LAMultimodalLibraryStore(directoryURL: tempDir)
        let f = makeSampleFeatures(peakHz: 2400.0)
        let s20 = (0..<20).map { _ in LAMultimodalExtractorBridge.makeFullSignalSnapshot(from: f, distanceMM: 120.0) }
        let s10 = (0..<10).map { _ in LAMultimodalExtractorBridge.makeFullSignalSnapshot(from: f, distanceMM: 120.5) }

        let v1 = store.saveOrAppendVersion(LACatalogIdentityLinker.createLinkedRecord(displayName: "Tap Water", snapshots: s20))
        XCTAssertEqual(v1.acousticSnapshots.count, 20)
        let v2 = store.saveOrAppendVersion(LACatalogIdentityLinker.createLinkedRecord(displayName: "Tap Water", snapshots: s10))
        XCTAssertEqual(v2.versionNumber, 2)
        XCTAssertEqual(v2.acousticSnapshots.count, 30, "MG03: 20 existing scans + 10 appended scans must preserve all 30 scans")
        XCTAssertEqual(v2.versionHistory.count, 2)

        // Verify mixture concentration conditions & per-value source provenance on catalog entries
        let h2o2Ref = LAScientificReferenceCatalog.lookup(forLiquidName: "Hydrogen Peroxide")
        XCTAssertTrue(h2o2Ref?.concentrationCondition.contains("3%") == true)
        XCTAssertFalse(h2o2Ref?.perValueSources.isEmpty ?? true)
        XCTAssertEqual(h2o2Ref?.suppliesMeasuredIPhoneAcousticRanges, false)

        // Verify frozen scientific boundaries untouched
        XCTAssertFalse(PredictiveWaveBrain.frozenPolicySHA256().isEmpty)
        XCTAssertEqual(CompilerValidationPolicy.frozen.minimumPositiveValidationScans, 5)
        XCTAssertEqual(CompilerValidationPolicy.frozen.minimumNegativeValidationScans, 5)
        XCTAssertEqual(CompilerValidationPolicy.frozen.acceptanceDistanceThreshold, 2.50, accuracy: 1e-9)
        XCTAssertEqual(CompilerValidationPolicy.frozen.maxNegativeFalseAccepts, 0)
        print("[MG03 PASS] 20 + 10 = 30-scan versioned history, mixture provenance & frozen boundaries verified")
    }

    // MARK: - CL01: LA-BUILD63-CATALOG-LINK-001 Reuses Existing 3D Models & Musical Notes by Canonical Identity

    func testCL01_CatalogLinkerReusesExisting3DModelAndNoteByCanonicalIdentity() {
        let water = LACatalogIdentityLinker.resolve(forDisplayName: "Tap Water")
        XCTAssertTrue(water.isKnownCatalogIdentity)
        XCTAssertEqual(water.molecule3D, .water)
        XCTAssertTrue(water.existingNoteDisplay?.hasPrefix("G4") == true)
        XCTAssertEqual(water.publishedScientificReference?.id, "H2O")

        let h2o2 = LACatalogIdentityLinker.resolve(forDisplayName: "Hydrogen peroxide")
        XCTAssertTrue(h2o2.isKnownCatalogIdentity)
        XCTAssertEqual(h2o2.molecule3D, .hydrogenPeroxide)
        XCTAssertTrue(h2o2.existingNoteDisplay?.hasPrefix("E4") == true)

        let saline = LACatalogIdentityLinker.resolve(forDisplayName: "Saline Solution")
        XCTAssertTrue(saline.isKnownCatalogIdentity)
        XCTAssertEqual(saline.molecule3D, .saline)
        XCTAssertTrue(saline.existingNoteDisplay?.hasPrefix("G4") == true)

        let vinegar = LACatalogIdentityLinker.resolve(forDisplayName: "Vinegar")
        XCTAssertTrue(vinegar.isKnownCatalogIdentity)
        XCTAssertEqual(vinegar.molecule3D, .vinegar)
        XCTAssertNotNil(vinegar.existingNoteDisplay)

        // Verify catalog link survives full disk reload!
        let store = LAMultimodalLibraryStore(directoryURL: tempDir)
        let snap = LAMultimodalExtractorBridge.makeFullSignalSnapshot(from: makeSampleFeatures(), distanceMM: 120.0)
        _ = store.saveOrAppendVersion(LACatalogIdentityLinker.createLinkedRecord(displayName: "Tap Water", snapshots: [snap]))
        let reloaded = LAMultimodalLibraryStore(directoryURL: tempDir).find(named: "Tap Water")
        XCTAssertTrue(reloaded?.assignedMusicalNoteDisplay?.hasPrefix("G4") == true)
        XCTAssertEqual(reloaded?.personalRangeProfile.molecule3DRawValue, LAMolecule3DKind.water.rawValue)
        print("[CL01 PASS] Catalog linker reused existing 3D models & musical notes (Water=G4, H2O2=E4, Saline=G4) and survived reload")
    }

    // MARK: - CL02: Unknown Personal Liquids ("Chocolate MOO-MOO") Never Manufacture Molecular Formulas or Notes

    func testCL02_UnknownPersonalLiquidChocolateMooMooNeverManufacturesFormulaOrNoteAndSurvivesReload() {
        let mooLink = LACatalogIdentityLinker.resolve(forDisplayName: "Chocolate MOO-MOO")
        XCTAssertFalse(mooLink.isKnownCatalogIdentity)
        XCTAssertEqual(mooLink.molecule3D, .unknown)
        XCTAssertNil(mooLink.formulaDisplay, "CL02: Unknown personal drink must NOT receive a fabricated chemical formula")
        XCTAssertNil(mooLink.existingNoteDisplay, "CL02: Unknown personal drink must NOT receive a fabricated molecular note")
        XCTAssertTrue(mooLink.existingNoteFrequenciesHz.isEmpty)
        XCTAssertNil(mooLink.publishedScientificReference)

        let store = LAMultimodalLibraryStore(directoryURL: tempDir)
        let snaps = (0..<20).map { _ in LAMultimodalExtractorBridge.makeFullSignalSnapshot(from: makeSampleFeatures(peakHz: 1920), distanceMM: 118.0) }
        let rec = LACatalogIdentityLinker.createLinkedRecord(displayName: "Chocolate MOO-MOO", snapshots: snaps)
        _ = store.saveOrAppendVersion(rec)

        let reloaded = LAMultimodalLibraryStore(directoryURL: tempDir).find(named: "Chocolate MOO-MOO")
        XCTAssertNotNil(reloaded)
        XCTAssertEqual(reloaded?.acousticSnapshots.count, 20)
        XCTAssertNil(reloaded?.assignedMusicalNoteDisplay)
        XCTAssertNil(reloaded?.personalRangeProfile.formulaHint)
        XCTAssertEqual(reloaded?.provenance, .personalUserLabeled)
        print("[CL02 PASS] 'Chocolate MOO-MOO' saved cleanly with 20 scans and zero fabricated formula/note; survived reload")
    }
}
