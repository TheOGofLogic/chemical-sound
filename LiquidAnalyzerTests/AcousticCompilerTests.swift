import Foundation
import XCTest
@testable import LiquidAnalyzer

final class AcousticCompilerTests: XCTestCase {

    private var tempDir: URL!
    private var store: AcousticCompilerStore!
    private var enrollment: SignatureEnrollmentService!
    private var compiler: AcousticChemicalCompiler!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AcousticCompilerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        store = AcousticCompilerStore(directoryURL: tempDir, preloadBundledSignatures: false)
        enrollment = SignatureEnrollmentService(store: store, policy: .frozen)
        compiler = AcousticChemicalCompiler(store: store, policy: .frozen)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    // MARK: - U1: Empty Reservoir

    func testU1EmptyCompilerReservoirReturnsNoValidatedModels() {
        let res = compiler.classify(
            features: makeFeatureVector(peakHz: 2_250.0, decay: 320.0, centroid: 2_350.0),
            quality: goodQuality(),
            context: defaultContext()
        )
        XCTAssertEqual(res.status, .noValidatedModels)
        XCTAssertNil(res.acceptedChemicalRecordID)
        XCTAssertEqual(res.reasonCodes, ["NO_VALIDATED_MODELS_IN_ACTIVE_LIBRARY"])
    }

    // MARK: - U2: Quality Gate Preserves Rejected Scans

    func testU2QualityGateRejectsClippedAndLowSNRScansWhilePreservingEvidence() throws {
        var session = try enrollment.beginEnrollment(chemicalRecordID: "H2O_DIST", context: defaultContext())

        let clipped = try enrollment.addTrainingScan(
            features: makeFeatureVector(peakHz: 2_250.0, decay: 320.0, centroid: 2_350.0),
            quality: AcquisitionQualitySnapshot(activeSNRDB: 22.0, tailSNRDB: 12.0, clippedSamples: 25),
            to: &session
        )
        let lowSNR = try enrollment.addTrainingScan(
            features: makeFeatureVector(peakHz: 2_250.0, decay: 320.0, centroid: 2_350.0),
            quality: AcquisitionQualitySnapshot(activeSNRDB: 3.2, tailSNRDB: 10.0, clippedSamples: 0),
            to: &session
        )
        let warmup = try enrollment.addTrainingScan(
            features: makeFeatureVector(peakHz: 2_250.0, decay: 320.0, centroid: 2_350.0),
            quality: AcquisitionQualitySnapshot(activeSNRDB: 22.0, tailSNRDB: 12.0, clippedSamples: 0, isConditioningCycle: true),
            to: &session
        )

        XCTAssertEqual(clipped.qualityDecision, .rejected)
        XCTAssertTrue(clipped.qualityReasons.contains("QUALITY_CLIPPED_SAMPLES"))
        XCTAssertEqual(lowSNR.qualityDecision, .rejected)
        XCTAssertTrue(lowSNR.qualityReasons.contains("QUALITY_LOW_ACTIVE_SNR"))
        XCTAssertEqual(warmup.qualityDecision, .rejected)
        XCTAssertTrue(warmup.qualityReasons.contains("QUALITY_WARMUP_PURGE"))

        // Preserved on disk rather than silently deleted
        XCTAssertEqual(store.loadAllAcquisitions().count, 3)
    }

    // MARK: - U3: Insufficient Training Scans

    func testU3CompileRejectsFewerThanMinimumAcceptedScans() throws {
        var session = try enrollment.beginEnrollment(chemicalRecordID: "H2O_DIST", context: defaultContext())
        for i in 0..<6 {
            _ = try enrollment.addTrainingScan(
                features: makeFeatureVector(peakHz: 2_250.0 + Double(i), decay: 320.0, centroid: 2_350.0),
                quality: goodQuality(),
                to: &session
            )
        }
        XCTAssertThrowsError(try enrollment.compileSignature(from: &session)) { error in
            XCTAssertEqual(
                error as? CompilerEnrollmentError,
                .insufficientAcceptedTrainingData(have: 6, required: 10)
            )
        }
    }

    // MARK: - U4: Compiled Signature Starts ValidationPending & Inactive

    func testU4CompiledSignatureStartsValidationPendingAndInactive() throws {
        let candidate = try trainAndCompile(
            chemicalID: "H2O_DIST",
            peakBase: 2_250.0,
            decayBase: 320.0,
            centroidBase: 2_350.0,
            subBandBase: 0.0
        )

        XCTAssertEqual(candidate.status, .validationPending)
        XCTAssertFalse(candidate.isActive)
        XCTAssertEqual(candidate.trainingSampleCount, 12)
    }

    // MARK: - U5: Pending Signature Never Leaks Into Live Classification

    func testU5ValidationPendingSignatureNeverLeaksIntoLiveClassifier() throws {
        _ = try trainAndCompile(
            chemicalID: "H2O_DIST",
            peakBase: 2_250.0,
            decayBase: 320.0,
            centroidBase: 2_350.0,
            subBandBase: 0.0
        )

        let res = compiler.classify(
            features: makeFeatureVector(peakHz: 2_250.0, decay: 320.0, centroid: 2_350.0),
            quality: goodQuality(),
            context: defaultContext()
        )
        XCTAssertEqual(res.status, .noValidatedModels)
        XCTAssertNil(res.acceptedChemicalRecordID)
    }

    // MARK: - U6: Clean Separation Passes Validation & Activates

    func testU6SeparatedWaterVsOilAndEmptyPassesValidationAndActivates() throws {
        let candidate = try trainAndCompile(
            chemicalID: "H2O_DIST",
            peakBase: 2_250.0,
            decayBase: 320.0,
            centroidBase: 2_350.0,
            subBandBase: 0.0
        )

        let heldOutPos = makeAcquisitions(
            count: 6,
            chemicalID: "H2O_DIST",
            peakBase: 2_255.0,
            decayBase: 325.0,
            centroidBase: 2_355.0,
            subBandBase: 0.1
        )
        let negControls = makeAcquisitions(
            count: 6,
            chemicalID: "EMPTY_VESSEL_CTRL",
            peakBase: 2_720.0,
            decayBase: 860.0,
            centroidBase: 2_900.0,
            subBandBase: 5.5
        )

        let report = try enrollment.validateAndActivate(
            signatureID: candidate.id,
            heldOutTargetScans: heldOutPos,
            negativeControlScans: negControls
        )

        XCTAssertTrue(report.targetAccepted)
        XCTAssertTrue(report.requiredControlsPassed)
        XCTAssertEqual(report.falseAcceptCount, 0)
        XCTAssertEqual(report.trueAcceptCount, 6)

        let updated = try XCTUnwrap(store.signature(id: candidate.id))
        XCTAssertEqual(updated.status, .validated)
        XCTAssertTrue(updated.isActive)
        XCTAssertEqual(updated.validationSampleCount, 12)
    }

    // MARK: - U7: Overlapping Oil Fails Validation Honestly (Not Activated)

    func testU7OverlappingOilFailsValidationAndRemainsRejectedInactive() throws {
        let oilCandidate = try trainAndCompile(
            chemicalID: "OIL_VEG_SOY",
            peakBase: 2_260.0,
            decayBase: 330.0,
            centroidBase: 2_360.0,
            subBandBase: 0.2
        )

        let oilHeldOut = makeAcquisitions(
            count: 6,
            chemicalID: "OIL_VEG_SOY",
            peakBase: 2_262.0,
            decayBase: 332.0,
            centroidBase: 2_362.0,
            subBandBase: 0.2
        )
        // Overlapping Water negative controls (simulating physical coupling overlap)
        let overlappingWaterNeg = makeAcquisitions(
            count: 6,
            chemicalID: "H2O_DIST",
            peakBase: 2_258.0,
            decayBase: 328.0,
            centroidBase: 2_358.0,
            subBandBase: 0.15
        )

        let report = try enrollment.validateAndActivate(
            signatureID: oilCandidate.id,
            heldOutTargetScans: oilHeldOut,
            negativeControlScans: overlappingWaterNeg
        )

        XCTAssertFalse(report.requiredControlsPassed)
        XCTAssertGreaterThan(report.falseAcceptCount, 0)
        XCTAssertTrue(report.reasonCodes.contains("NEGATIVE_CONTROL_FALSE_ACCEPT"))

        let updated = try XCTUnwrap(store.signature(id: oilCandidate.id))
        XCTAssertEqual(updated.status, .rejected)
        XCTAssertFalse(updated.isActive)
    }

    // MARK: - U8: Data Leakage Prevention

    func testU8ValidationBlocksReuseOfTrainingAcquisitions() throws {
        let candidate = try trainAndCompile(
            chemicalID: "H2O_DIST",
            peakBase: 2_250.0,
            decayBase: 320.0,
            centroidBase: 2_350.0,
            subBandBase: 0.0
        )
        let leakedTrain = Array(store.fetchAcquisitions(ids: candidate.trainingAcquisitionIDs).prefix(6))
        let negControls = makeAcquisitions(
            count: 6,
            chemicalID: "EMPTY_VESSEL_CTRL",
            peakBase: 2_720.0,
            decayBase: 860.0,
            centroidBase: 2_900.0,
            subBandBase: 5.5
        )

        XCTAssertThrowsError(
            try enrollment.validateAndActivate(
                signatureID: candidate.id,
                heldOutTargetScans: leakedTrain,
                negativeControlScans: negControls
            )
        ) { error in
            XCTAssertEqual(error as? CompilerEnrollmentError, .validationLeakageDetected(6))
        }
    }

    // MARK: - U9: Recognize Validated Water & Fetch Chemical Record

    func testU9UnlabeledScanMatchesValidatedWaterAndRetrievesChemicalRecord() throws {
        let candidate = try trainAndCompile(
            chemicalID: "H2O_DIST",
            peakBase: 2_250.0,
            decayBase: 320.0,
            centroidBase: 2_350.0,
            subBandBase: 0.0
        )
        _ = try enrollment.validateAndActivate(
            signatureID: candidate.id,
            heldOutTargetScans: makeAcquisitions(count: 6, chemicalID: "H2O_DIST", peakBase: 2_252.0, decayBase: 322.0, centroidBase: 2_352.0, subBandBase: 0.05),
            negativeControlScans: makeAcquisitions(count: 6, chemicalID: "EMPTY_VESSEL_CTRL", peakBase: 2_750.0, decayBase: 900.0, centroidBase: 2_950.0, subBandBase: 6.0)
        )

        let res = compiler.classify(
            features: makeFeatureVector(peakHz: 2_248.0, decay: 318.0, centroid: 2_348.0, subBand: 0.02),
            quality: goodQuality(),
            context: defaultContext()
        )
        XCTAssertEqual(res.status, .recognized)
        XCTAssertEqual(res.acceptedChemicalRecordID, "H2O_DIST")
        let record = try XCTUnwrap(store.chemicalRecord(id: res.acceptedChemicalRecordID ?? ""))
        XCTAssertEqual(record.id, "H2O_DIST")
    }

    // MARK: - U10: Ambiguous Between Two Validated Signatures

    func testU10AmbiguousWhenTwoValidatedSignaturesFallWithinMargin() throws {
        let waterSig = try trainAndCompile(
            chemicalID: "H2O_DIST",
            peakBase: 2_200.0,
            decayBase: 300.0,
            centroidBase: 2_300.0,
            subBandBase: 0.0
        )
        _ = try enrollment.validateAndActivate(
            signatureID: waterSig.id,
            heldOutTargetScans: makeAcquisitions(count: 6, chemicalID: "H2O_DIST", peakBase: 2_202.0, decayBase: 302.0, centroidBase: 2_302.0, subBandBase: 0.0),
            negativeControlScans: makeAcquisitions(count: 6, chemicalID: "EMPTY_VESSEL_CTRL", peakBase: 3_000.0, decayBase: 950.0, centroidBase: 3_100.0, subBandBase: 8.0)
        )

        let salineSig = try trainAndCompile(
            chemicalID: "NACL_AQ_BRINE_MED",
            peakBase: 2_340.0,
            decayBase: 480.0,
            centroidBase: 2_460.0,
            subBandBase: 2.4
        )
        _ = try enrollment.validateAndActivate(
            signatureID: salineSig.id,
            heldOutTargetScans: makeAcquisitions(count: 6, chemicalID: "NACL_AQ_BRINE_MED", peakBase: 2_342.0, decayBase: 482.0, centroidBase: 2_462.0, subBandBase: 2.4),
            negativeControlScans: makeAcquisitions(count: 6, chemicalID: "EMPTY_VESSEL_CTRL", peakBase: 3_000.0, decayBase: 950.0, centroidBase: 3_100.0, subBandBase: 8.0)
        )

        // Midpoint vector close to both validated clusters
        let midpoint = makeFeatureVector(peakHz: 2_270.0, decay: 390.0, centroid: 2_380.0, subBand: 1.2)
        let res = compiler.classify(features: midpoint, quality: goodQuality(), context: defaultContext())
        XCTAssertEqual(res.status, .ambiguous)
        XCTAssertNil(res.acceptedChemicalRecordID)
    }

    // MARK: - U11: Out-of-Distribution Unknown

    func testU11FarUnknownScanReturnsUnknown() throws {
        let waterSig = try trainAndCompile(
            chemicalID: "H2O_DIST",
            peakBase: 2_250.0,
            decayBase: 320.0,
            centroidBase: 2_350.0,
            subBandBase: 0.0
        )
        _ = try enrollment.validateAndActivate(
            signatureID: waterSig.id,
            heldOutTargetScans: makeAcquisitions(count: 6, chemicalID: "H2O_DIST", peakBase: 2_252.0, decayBase: 322.0, centroidBase: 2_352.0, subBandBase: 0.0),
            negativeControlScans: makeAcquisitions(count: 6, chemicalID: "EMPTY_VESSEL_CTRL", peakBase: 2_850.0, decayBase: 920.0, centroidBase: 2_950.0, subBandBase: 6.0)
        )

        let unknown = makeFeatureVector(peakHz: 3_900.0, decay: 1_200.0, centroid: 4_100.0, subBand: 12.0)
        let res = compiler.classify(features: unknown, quality: goodQuality(), context: defaultContext())
        XCTAssertEqual(res.status, .unknown)
        XCTAssertNil(res.acceptedChemicalRecordID)
    }

    // MARK: - U12: Out of Operating Domain (Different Vessel)

    func testU12MismatchedVesselTypeReturnsOutOfOperatingDomain() throws {
        let waterSig = try trainAndCompile(
            chemicalID: "H2O_DIST",
            peakBase: 2_250.0,
            decayBase: 320.0,
            centroidBase: 2_350.0,
            subBandBase: 0.0,
            vesselType: "Plastic Beaker 100mL"
        )
        _ = try enrollment.validateAndActivate(
            signatureID: waterSig.id,
            heldOutTargetScans: makeAcquisitions(count: 6, chemicalID: "H2O_DIST", peakBase: 2_252.0, decayBase: 322.0, centroidBase: 2_352.0, subBandBase: 0.0),
            negativeControlScans: makeAcquisitions(count: 6, chemicalID: "EMPTY_VESSEL_CTRL", peakBase: 2_850.0, decayBase: 920.0, centroidBase: 2_950.0, subBandBase: 6.0)
        )

        let differentVesselCtx = AcquisitionContext(vesselType: "Tall Glass Tumbler")
        let res = compiler.classify(
            features: makeFeatureVector(peakHz: 2_250.0, decay: 320.0, centroid: 2_350.0, subBand: 0.0),
            quality: goodQuality(),
            context: differentVesselCtx
        )
        XCTAssertEqual(res.status, .outOfOperatingDomain)
        XCTAssertNil(res.acceptedChemicalRecordID)
    }

    // MARK: - U13: Startup Loads Bundled baseline_signatures.json & Respects Rejected Governance

    func testU13StartupLoadsBundledBaselineSignaturesAndRespectsGovernance() throws {
        let launchDir = tempDir.appendingPathComponent("launch_bootstrap", isDirectory: true)
        let launchStore = AcousticCompilerStore(directoryURL: launchDir, preloadBundledSignatures: true)
        let loaded = launchStore.loadAllSignatures()

        // Bundled Assets/baseline_signatures.json contains 3 compiled Rev 3 signatures (all honestly rejected on P4)
        if !AcousticCompilerStore.loadBundledBaselineSignatures().isEmpty {
            XCTAssertEqual(loaded.count, 3)
            XCTAssertTrue(loaded.allSatisfy { $0.status == .rejected && !$0.isActive })
            XCTAssertEqual(launchStore.fetchActiveValidatedSignatures().count, 0)
        }
    }

    // MARK: - U14: Validated Signatures Persist Across Simulated App Termination & Relaunch

    func testU14ValidatedSignaturesPersistAcrossSimulatedRelaunch() throws {
        let persistDir = tempDir.appendingPathComponent("relaunch_test", isDirectory: true)
        let session1Store = AcousticCompilerStore(directoryURL: persistDir, preloadBundledSignatures: false)
        let session1Enroll = SignatureEnrollmentService(store: session1Store, policy: .frozen)

        var enrollSession = try session1Enroll.beginEnrollment(
            chemicalRecordID: "H2O_DIST",
            context: defaultContext()
        )
        for i in 0..<12 {
            let jitter = Double(i - 6) * 1.5
            _ = try session1Enroll.addTrainingScan(
                features: makeFeatureVector(peakHz: 2_250.0 + jitter, decay: 320.0 + jitter, centroid: 2_350.0 + jitter),
                quality: goodQuality(),
                to: &enrollSession
            )
        }
        let compiled = try session1Enroll.compileSignature(from: &enrollSession)
        let report = try session1Enroll.validateAndActivate(
            signatureID: compiled.id,
            heldOutTargetScans: makeAcquisitions(count: 6, chemicalID: "H2O_DIST", peakBase: 2_252.0, decayBase: 322.0, centroidBase: 2_352.0, subBandBase: 0.0),
            negativeControlScans: makeAcquisitions(count: 6, chemicalID: "EMPTY_VESSEL_CTRL", peakBase: 2_850.0, decayBase: 920.0, centroidBase: 2_950.0, subBandBase: 6.0)
        )
        XCTAssertTrue(report.targetAccepted && report.requiredControlsPassed)

        // Simulate app termination and fresh relaunch on the exact same storage directory
        let relaunchedStore = AcousticCompilerStore(directoryURL: persistDir, preloadBundledSignatures: true)
        let activeAfterRelaunch = relaunchedStore.fetchActiveValidatedSignatures()
        XCTAssertGreaterThan(activeAfterRelaunch.count, 0)
        XCTAssertEqual(activeAfterRelaunch.first?.id, compiled.id)
        XCTAssertEqual(activeAfterRelaunch.first?.chemicalRecordID, "H2O_DIST")

        let relaunchedCompiler = AcousticChemicalCompiler(store: relaunchedStore, policy: .frozen)
        let recognition = relaunchedCompiler.classify(
            features: makeFeatureVector(peakHz: 2_250.0, decay: 320.0, centroid: 2_350.0),
            quality: goodQuality(),
            context: defaultContext()
        )
        XCTAssertEqual(recognition.status, .recognized)
        XCTAssertEqual(recognition.acceptedChemicalRecordID, "H2O_DIST")
    }

    // MARK: - U15: Pre-Flight Quality Gate Rejects Low-Persistence Incomplete Chirp

    func testU15PreFlightQualityGateRejectsLowPersistenceIncompleteChirp() {
        let lowPersist = AcquisitionQualitySnapshot(
            activeSNRDB: 22.0,
            tailSNRDB: 12.0,
            clippedSamples: 0,
            intraScanPersistenceRatio: 0.01,
            isConditioningCycle: false
        )
        let eval = AcquisitionQualityGate.evaluate(
            features: makeFeatureVector(peakHz: 2_250.0, decay: 320.0, centroid: 2_350.0),
            quality: lowPersist,
            policy: .frozen
        )
        XCTAssertEqual(eval.decision, .rejected)
        XCTAssertTrue(eval.reasonCodes.contains("QUALITY_LOW_PERSISTENCE"))
    }

    // MARK: - U16: Domain F Reference SI Properties Loader

    func testU16ReferencePhysicsCatalogLoadsSIPropertiesForWaterOilAndEmpty() throws {
        let water = try XCTUnwrap(store.chemicalRecord(id: "H2O_DIST")?.referencePhysics)
        XCTAssertEqual(water.referenceTemperatureC, 20.0, accuracy: 1e-6)
        XCTAssertEqual(water.soundSpeedMPerS ?? 0.0, 1_482.3, accuracy: 0.5)
        XCTAssertEqual(water.acousticImpedanceMRayl ?? 0.0, 1.480, accuracy: 0.01)
        // LA-MDMP-1 Citation Audit: uncited B/A, surface tension, and thermal slopes MUST remain nil
        XCTAssertNil(water.nonlinearParameterBOverA)
        XCTAssertNil(water.surfaceTensionMNPerM)
        XCTAssertNil(water.thermalVelocitySlopeMPerSK)

        let oil = try XCTUnwrap(store.chemicalRecord(id: "OIL_VEG_SOY")?.referencePhysics)
        XCTAssertEqual(oil.soundSpeedMPerS ?? 0.0, 1_460.0, accuracy: 1.0)
        XCTAssertNil(oil.nonlinearParameterBOverA)

        let empty = try XCTUnwrap(store.chemicalRecord(id: "EMPTY_VESSEL_CTRL")?.referencePhysics)
        XCTAssertEqual(empty.soundSpeedMPerS ?? 0.0, 343.2, accuracy: 0.5)
        XCTAssertNil(empty.surfaceTensionMNPerM)
    }

    // MARK: - U17: Per-Domain Match Breakdown & Honest Unvalidated Domains

    func testU17CandidateMatchCarriesPerDomainBreakdownWithHonestUnvalidatedDomains() throws {
        let waterSig = try trainAndCompile(
            chemicalID: "H2O_DIST",
            peakBase: 2_250.0,
            decayBase: 320.0,
            centroidBase: 2_350.0,
            subBandBase: 0.0
        )
        _ = try enrollment.validateAndActivate(
            signatureID: waterSig.id,
            heldOutTargetScans: makeAcquisitions(count: 6, chemicalID: "H2O_DIST", peakBase: 2_252.0, decayBase: 322.0, centroidBase: 2_352.0, subBandBase: 0.0),
            negativeControlScans: makeAcquisitions(count: 6, chemicalID: "EMPTY_VESSEL_CTRL", peakBase: 2_850.0, decayBase: 920.0, centroidBase: 2_950.0, subBandBase: 6.0)
        )

        let res = compiler.classify(
            features: makeFeatureVector(peakHz: 2_250.0, decay: 320.0, centroid: 2_350.0, subBand: 0.0),
            quality: goodQuality(),
            context: defaultContext()
        )
        let best = try XCTUnwrap(res.candidates.first)
        XCTAssertEqual(best.domainBreakdown.count, 5)

        let byDomain = Dictionary(uniqueKeysWithValues: best.domainBreakdown.map { ($0.domain, $0) })
        XCTAssertEqual(byDomain[.domainAPropagation]?.provenance, .unvalidated)
        XCTAssertNil(byDomain[.domainAPropagation]?.agreementScore)
        XCTAssertEqual(byDomain[.domainDNonlinear]?.provenance, .unvalidated)
        XCTAssertNil(byDomain[.domainDNonlinear]?.agreementScore)
        XCTAssertEqual(byDomain[.domainBAttenuation]?.provenance, .measured)
        XCTAssertGreaterThan(byDomain[.domainBAttenuation]?.agreementScore ?? 0.0, 0.90)
        XCTAssertEqual(byDomain[.domainCResonance]?.provenance, .measured)
        XCTAssertGreaterThan(byDomain[.domainCResonance]?.agreementScore ?? 0.0, 0.90)
        XCTAssertEqual(byDomain[.domainEInterface]?.provenance, .derivedExperimental)
        XCTAssertNotNil(byDomain[.domainEInterface]?.agreementScore)
    }

    // MARK: - U18: Multi-Domain Disagreement Exposed When Attenuation Matches But Resonance Differs

    func testU18PerDomainBreakdownExposesResonanceDisagreementDespiteAttenuationMatch() throws {
        let waterSig = try trainAndCompile(
            chemicalID: "H2O_DIST",
            peakBase: 2_250.0,
            decayBase: 320.0,
            centroidBase: 2_350.0,
            subBandBase: 0.0
        )
        _ = try enrollment.validateAndActivate(
            signatureID: waterSig.id,
            heldOutTargetScans: makeAcquisitions(count: 6, chemicalID: "H2O_DIST", peakBase: 2_252.0, decayBase: 322.0, centroidBase: 2_352.0, subBandBase: 0.0),
            negativeControlScans: makeAcquisitions(count: 6, chemicalID: "EMPTY_VESSEL_CTRL", peakBase: 2_850.0, decayBase: 920.0, centroidBase: 2_950.0, subBandBase: 6.0)
        )

        // Same attenuation/sub-bands as Water, but shifted resonant peaks (+700 Hz)
        let shiftedResonance = makeFeatureVector(peakHz: 2_950.0, decay: 320.0, centroid: 3_050.0, subBand: 0.0)
        let res = compiler.classify(features: shiftedResonance, quality: goodQuality(), context: defaultContext())
        let top = try XCTUnwrap(res.candidates.first)
        let byDomain = Dictionary(uniqueKeysWithValues: top.domainBreakdown.map { ($0.domain, $0) })

        let attAgree = try XCTUnwrap(byDomain[.domainBAttenuation]?.agreementScore)
        let resAgree = try XCTUnwrap(byDomain[.domainCResonance]?.agreementScore)
        XCTAssertGreaterThan(attAgree, 0.90)
        XCTAssertLessThan(resAgree, 0.20)
    }

    // MARK: - Helpers

    private func defaultContext(vesselType: String = "Plastic Beaker 100mL") -> AcquisitionContext {
        AcquisitionContext(
            deviceModel: "iPhone",
            vesselType: vesselType,
            fillVolumeML: 100.0,
            temperatureC: 20.0,
            placementID: "P1"
        )
    }

    private func goodQuality() -> AcquisitionQualitySnapshot {
        AcquisitionQualitySnapshot(activeSNRDB: 24.0, tailSNRDB: 12.0, clippedSamples: 0, isConditioningCycle: false)
    }

    private func makeFeatureVector(
        peakHz: Double,
        decay: Double,
        centroid: Double,
        subBand: Double = 0.0
    ) -> AcousticFeatureVector {
        AcousticFeatureVector(
            dominantPeakHz: peakHz,
            decaySlopeDBPerSecond: decay,
            spectralCentroidHz: centroid,
            midToHighBandDB: 2.0 + subBand * 0.4,
            highFreqScatterDB: -8.0 + subBand * 0.3,
            subBandEnergy1: subBand,
            subBandEnergy2: subBand,
            subBandEnergy3: subBand,
            subBandEnergy4: subBand,
            subBandEnergy5: subBand,
            subBandEnergy6: subBand,
            modalPeak1Hz: peakHz * 0.72,
            modalPeak2Hz: peakHz,
            modalPeak3Hz: nil,
            modalPeak4Hz: nil
        )
    }

    private func trainAndCompile(
        chemicalID: String,
        peakBase: Double,
        decayBase: Double,
        centroidBase: Double,
        subBandBase: Double,
        vesselType: String = "Plastic Beaker 100mL"
    ) throws -> AcousticSignature {
        var session = try enrollment.beginEnrollment(
            chemicalRecordID: chemicalID,
            context: defaultContext(vesselType: vesselType)
        )
        for i in 0..<12 {
            let jitter = Double(i - 6) * 1.5
            _ = try enrollment.addTrainingScan(
                features: makeFeatureVector(
                    peakHz: peakBase + jitter,
                    decay: decayBase + jitter * 2.0,
                    centroid: centroidBase + jitter,
                    subBand: subBandBase
                ),
                quality: goodQuality(),
                to: &session
            )
        }
        return try enrollment.compileSignature(from: &session)
    }

    private func makeAcquisitions(
        count: Int,
        chemicalID: String,
        peakBase: Double,
        decayBase: Double,
        centroidBase: Double,
        subBandBase: Double
    ) -> [TrainingAcquisition] {
        (0..<count).map { i in
            let jitter = Double(i - count / 2) * 1.2
            return TrainingAcquisition(
                rawRecordingID: UUID(),
                rawFeatures: makeFeatureVector(
                    peakHz: peakBase + jitter,
                    decay: decayBase + jitter * 2.0,
                    centroid: centroidBase + jitter,
                    subBand: subBandBase
                ),
                chemicalRecordID: chemicalID,
                context: defaultContext(),
                qualitySnapshot: goodQuality(),
                qualityDecision: .accepted,
                qualityReasons: [],
                operatorConfirmedIdentity: true
            )
        }
    }
}
