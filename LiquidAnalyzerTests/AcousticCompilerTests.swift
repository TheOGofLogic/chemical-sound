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

    // MARK: - U19: LA-MODAL-INDEX-001 Inserted Modal Peak Invariance & Validation

    func testU19ModalIndex001InsertedPeakDoesNotInflateDistanceOrBreakValidation() throws {
        var session = try enrollment.beginEnrollment(chemicalRecordID: "H2O_DIST", context: defaultContext())
        for i in 0..<12 {
            let jitter = Double(i - 6) * 0.4
            let vec = AcousticFeatureVector(
                dominantPeakHz: 2_628.8 + jitter,
                decaySlopeDBPerSecond: 673.7 + jitter * 4.0,
                spectralCentroidHz: 4_173.7 + jitter * 8.0,
                midToHighBandDB: 1.5 + jitter * 0.05,
                highFreqScatterDB: -5.22 + jitter * 0.05,
                subBandEnergy1: 0.03,
                subBandEnergy2: 4.66,
                subBandEnergy3: 5.21,
                subBandEnergy4: -0.04,
                subBandEnergy5: -4.40,
                subBandEnergy6: -5.45,
                modalPeak1Hz: 1_803.9 + jitter,
                modalPeak2Hz: 2_637.3 + jitter,
                modalPeak3Hz: 4_054.5 + jitter * 10.0,
                modalPeak4Hz: 4_335.1 + jitter
            )
            _ = try enrollment.addTrainingScan(features: vec, quality: goodQuality(), to: &session)
        }
        let waterSig = try enrollment.compileSignature(from: &session)

        // All 4 modal peak statistics remain recorded for CSV/UI telemetry.
        XCTAssertEqual(waterSig.statistics.featureWeights, AcousticFeatureVector.defaultFeatureWeights)
        XCTAssertEqual(waterSig.statistics.mean[11] ?? 0.0, 1_803.9, accuracy: 2.0)
        XCTAssertEqual(waterSig.statistics.mean[12] ?? 0.0, 2_637.3, accuracy: 2.0)
        XCTAssertEqual(waterSig.statistics.mean[13] ?? 0.0, 4_054.5, accuracy: 20.0)
        XCTAssertEqual(waterSig.statistics.mean[14] ?? 0.0, 4_335.1, accuracy: 2.0)

        // Held-out Water with an inserted 2,327 Hz peak shifting slots 2..4 (exact Dec 27 Water 8x pattern).
        let unshifted = AcousticFeatureVector(
            dominantPeakHz: 2_648.7,
            decaySlopeDBPerSecond: 790.0,
            spectralCentroidHz: 4_123.7,
            midToHighBandDB: 1.4,
            highFreqScatterDB: -4.92,
            subBandEnergy1: 1.80,
            subBandEnergy2: 3.92,
            subBandEnergy3: 4.01,
            subBandEnergy4: -0.13,
            subBandEnergy5: -3.48,
            subBandEnergy6: -6.04,
            modalPeak1Hz: 1_804.0,
            modalPeak2Hz: 2_637.0,
            modalPeak3Hz: 4_054.0,
            modalPeak4Hz: 4_335.0
        )
        let insertedShift = AcousticFeatureVector(
            dominantPeakHz: 2_648.7,
            decaySlopeDBPerSecond: 790.0,
            spectralCentroidHz: 4_123.7,
            midToHighBandDB: 1.4,
            highFreqScatterDB: -4.92,
            subBandEnergy1: 1.80,
            subBandEnergy2: 3.92,
            subBandEnergy3: 4.01,
            subBandEnergy4: -0.13,
            subBandEnergy5: -3.48,
            subBandEnergy6: -6.04,
            modalPeak1Hz: 1_835.4,
            modalPeak2Hz: 2_327.2,
            modalPeak3Hz: 2_653.9,
            modalPeak4Hz: 3_873.4
        )

        let resUnshifted = SignatureCompiler.distance(vector: unshifted, to: waterSig)
        let resInserted = SignatureCompiler.distance(vector: insertedShift, to: waterSig)
        XCTAssertEqual(resUnshifted.comparedDimensions, 11)
        XCTAssertEqual(resInserted.comparedDimensions, 11)
        XCTAssertEqual(resInserted.distance, resUnshifted.distance, accuracy: 1e-12)
        XCTAssertLessThan(resInserted.distance, CompilerValidationPolicy.frozen.acceptanceDistanceThreshold)

        let heldOutWater: [TrainingAcquisition] = (0..<6).map { i in
            let v = AcousticFeatureVector(
                dominantPeakHz: 2_648.7 + Double(i) * 0.5,
                decaySlopeDBPerSecond: 785.0 + Double(i) * 5.0,
                spectralCentroidHz: 4_123.7,
                midToHighBandDB: 1.4,
                highFreqScatterDB: -4.92,
                subBandEnergy1: 1.80,
                subBandEnergy2: 3.92,
                subBandEnergy3: 4.01,
                subBandEnergy4: -0.13,
                subBandEnergy5: -3.48,
                subBandEnergy6: -6.04,
                modalPeak1Hz: 1_835.4,
                modalPeak2Hz: 2_327.2,
                modalPeak3Hz: 2_653.9,
                modalPeak4Hz: 3_873.4
            )
            return TrainingAcquisition(
                rawRecordingID: UUID(),
                rawFeatures: v,
                chemicalRecordID: "H2O_DIST",
                context: defaultContext(),
                qualitySnapshot: goodQuality(),
                qualityDecision: .accepted,
                qualityReasons: [],
                operatorConfirmedIdentity: true
            )
        }
        let emptyNegatives: [TrainingAcquisition] = (0..<6).map { i in
            let v = AcousticFeatureVector(
                dominantPeakHz: 2_818.0 + Double(i),
                decaySlopeDBPerSecond: 1_062.0,
                spectralCentroidHz: 5_001.0,
                midToHighBandDB: -4.0,
                highFreqScatterDB: -0.34,
                subBandEnergy1: 2.64,
                subBandEnergy2: 0.26,
                subBandEnergy3: 3.18,
                subBandEnergy4: -2.97,
                subBandEnergy5: -0.79,
                subBandEnergy6: -2.32,
                modalPeak1Hz: 2_069.0,
                modalPeak2Hz: 2_294.0,
                modalPeak3Hz: 2_565.0,
                modalPeak4Hz: 2_804.0
            )
            return TrainingAcquisition(
                rawRecordingID: UUID(),
                rawFeatures: v,
                chemicalRecordID: "EMPTY_VESSEL_CTRL",
                context: defaultContext(),
                qualitySnapshot: goodQuality(),
                qualityDecision: .accepted,
                qualityReasons: [],
                operatorConfirmedIdentity: true
            )
        }

        let report = try enrollment.validateAndActivate(
            signatureID: waterSig.id,
            heldOutTargetScans: heldOutWater,
            negativeControlScans: emptyNegatives
        )
        XCTAssertTrue(report.targetAccepted)
        XCTAssertTrue(report.requiredControlsPassed)
        XCTAssertEqual(report.trueAcceptCount, 6)
        XCTAssertEqual(report.falseAcceptCount, 0)
        XCTAssertGreaterThanOrEqual(report.separationRatio, CompilerValidationPolicy.frozen.minimumSeparationRatio)
    }

    // MARK: - U20: LA-MODAL-INDEX-001 Missing, Reordered & Non-Finite Modal Peaks

    func testU20ModalIndex001MissingAndReorderedModalPeaksPreserveExactDistanceAndDimensionality() throws {
        let sig = try trainAndCompile(
            chemicalID: "H2O_DIST",
            peakBase: 2_628.0,
            decayBase: 675.0,
            centroidBase: 4_170.0,
            subBandBase: 1.0
        )

        func vecWithModals(_ m1: Double?, _ m2: Double?, _ m3: Double?, _ m4: Double?) -> AcousticFeatureVector {
            AcousticFeatureVector(
                dominantPeakHz: 2_632.0,
                decaySlopeDBPerSecond: 690.0,
                spectralCentroidHz: 4_150.0,
                midToHighBandDB: 2.4,
                highFreqScatterDB: -7.7,
                subBandEnergy1: 1.0,
                subBandEnergy2: 1.0,
                subBandEnergy3: 1.0,
                subBandEnergy4: 1.0,
                subBandEnergy5: 1.0,
                subBandEnergy6: 1.0,
                modalPeak1Hz: m1,
                modalPeak2Hz: m2,
                modalPeak3Hz: m3,
                modalPeak4Hz: m4
            )
        }

        let baseline = vecWithModals(1_804.0, 2_637.0, 4_054.0, 4_335.0)
        let missingSome = vecWithModals(1_804.0, nil, nil, nil)
        let missingAll = vecWithModals(nil, nil, nil, nil)
        let reordered = vecWithModals(4_335.0, 2_637.0, 1_804.0, 4_054.0)
        let nonFinite = vecWithModals(.nan, .infinity, -.infinity, 9_999.0)

        let baseDist = SignatureCompiler.distance(vector: baseline, to: sig)
        XCTAssertEqual(baseDist.comparedDimensions, 11)

        for variant in [missingSome, missingAll, reordered, nonFinite] {
            let res = SignatureCompiler.distance(vector: variant, to: sig)
            XCTAssertEqual(res.comparedDimensions, 11)
            XCTAssertEqual(res.distance, baseDist.distance, accuracy: 1e-12)

            let domains = AFVDomainPartition.evaluateDomains(vector: variant, signature: sig)
            let domainC = try XCTUnwrap(domains.first { $0.domain == .domainCResonance })
            XCTAssertEqual(domainC.comparedFeatureCount, 2)
        }
    }

    // MARK: - U21: LA-MODAL-INDEX-001 Zero-Weight Exclusion From Normalization & Dimensionality

    func testU21ModalIndex001ZeroWeightedDimensionsExcludedFromNormalizationAndDimensionality() throws {
        let sig = try trainAndCompile(
            chemicalID: "H2O_DIST",
            peakBase: 2_628.0,
            decayBase: 675.0,
            centroidBase: 4_170.0,
            subBandBase: 0.0
        )

        // Shift every one of the 11 active features by exactly +1.0 * denom;
        // perturb all 4 zero-weighted modal peaks by +5,000 Hz (~100 sigma).
        let stats = sig.statistics
        func shifted(_ index: Int) -> Double {
            let mu = stats.mean[index] ?? 0.0
            let rawSD = stats.standardDeviation[index] ?? 0.0
            let floor = stats.varianceFloors[index]
            return mu + max(rawSD, floor)
        }
        let unitShifted = AcousticFeatureVector(
            dominantPeakHz: shifted(0),
            decaySlopeDBPerSecond: shifted(1),
            spectralCentroidHz: shifted(2),
            midToHighBandDB: shifted(3),
            highFreqScatterDB: shifted(4),
            subBandEnergy1: shifted(5),
            subBandEnergy2: shifted(6),
            subBandEnergy3: shifted(7),
            subBandEnergy4: shifted(8),
            subBandEnergy5: shifted(9),
            subBandEnergy6: shifted(10),
            modalPeak1Hz: (stats.mean[11] ?? 1_800.0) + 5_000.0,
            modalPeak2Hz: (stats.mean[12] ?? 2_600.0) + 5_000.0,
            modalPeak3Hz: 9_500.0,
            modalPeak4Hz: 11_000.0
        )

        let res = SignatureCompiler.distance(vector: unitShifted, to: sig)
        // Must equal exactly 1.0 (sqrt(11 / 11)), proving zero-weight slots do not alter normalization or dimensionality.
        XCTAssertEqual(res.comparedDimensions, 11)
        XCTAssertEqual(res.distance, 1.0, accuracy: 1e-12)

        // Non-water profile remains cleanly rejected (> 2.50).
        let nonWater = AcousticFeatureVector(
            dominantPeakHz: 2_270.0,
            decaySlopeDBPerSecond: 934.0,
            spectralCentroidHz: 4_103.0,
            midToHighBandDB: 2.0,
            highFreqScatterDB: -4.43,
            subBandEnergy1: 1.32,
            subBandEnergy2: 2.48,
            subBandEnergy3: 4.97,
            subBandEnergy4: 3.47,
            subBandEnergy5: -4.20,
            subBandEnergy6: -8.36,
            modalPeak1Hz: 2_070.0,
            modalPeak2Hz: 2_270.0,
            modalPeak3Hz: 2_444.0,
            modalPeak4Hz: 5_230.0
        )
        let nonWaterDist = SignatureCompiler.distance(vector: nonWater, to: sig)
        XCTAssertEqual(nonWaterDist.comparedDimensions, 11)
        XCTAssertGreaterThan(nonWaterDist.distance, CompilerValidationPolicy.frozen.acceptanceDistanceThreshold)
    }

    // MARK: - U22: LA-MODAL-INDEX-001 Frozen Validation Policy Guard

    func testU22ModalIndex001FrozenValidationThresholdsRemainUnchanged() {
        let p = CompilerValidationPolicy.frozen
        XCTAssertEqual(p.maxClippedSamples, 8)
        XCTAssertEqual(p.minActiveSNRDB, 6.0, accuracy: 1e-12)
        XCTAssertEqual(p.minTailSNRDB, 2.2, accuracy: 1e-12)
        XCTAssertEqual(p.minPersistenceRatio, 0.05, accuracy: 1e-12)
        XCTAssertEqual(p.minimumAcceptedTrainingScans, 10)
        XCTAssertEqual(p.minimumPositiveValidationScans, 5)
        XCTAssertEqual(p.minimumNegativeValidationScans, 5)
        XCTAssertEqual(p.acceptanceDistanceThreshold, 2.50, accuracy: 1e-12)
        XCTAssertEqual(p.ambiguityMarginThreshold, 0.50, accuracy: 1e-12)
        XCTAssertEqual(p.ambiguityRunnerUpCeiling, 3.25, accuracy: 1e-12)
        XCTAssertEqual(p.minimumPositiveRecall, 0.80, accuracy: 1e-12)
        XCTAssertEqual(p.maxNegativeFalseAccepts, 0)
        XCTAssertEqual(p.minimumSeparationRatio, 1.50, accuracy: 1e-12)
    }

    // MARK: - U23: LA-MODAL-INDEX-001 Legacy Build 53 Signature Compatibility Guard

    func testU23ModalIndex001LegacySignaturePreservedAndFreshBuild54SignatureUsesCorrectedWeights() throws {
        // Persist a legacy Build 53 rejected signature whose 15 featureWeights are all 1.0.
        let legacyStats = FeatureStatistics(
            mean: [2_628.8, 673.7, 4_173.7, 1.5, -5.22, 0.03, 4.66, 5.21, -0.04, -4.40, -5.45, 1_803.9, 2_637.3, 4_054.5, 4_335.1],
            standardDeviation: [0.47, 13.2, 41.8, 0.2, 0.24, 0.14, 0.08, 0.19, 0.16, 0.27, 0.46, 0.66, 0.34, 57.9, 1.67],
            median: [2_628.8, 673.7, 4_173.7, 1.5, -5.22, 0.03, 4.66, 5.21, -0.04, -4.40, -5.45, 1_803.9, 2_637.3, 4_054.5, 4_335.1],
            minimum: [2_627.9, 654.6, 4_111.2, 1.0, -5.62, -0.20, 4.58, 4.94, -0.39, -4.80, -6.19, 1_802.5, 2_636.4, 3_895.2, 4_331.8],
            maximum: [2_629.6, 697.9, 4_246.4, 2.0, -4.81, 0.28, 4.90, 5.55, 0.20, -3.87, -4.74, 1_805.0, 2_637.8, 4_076.5, 4_337.2],
            validCounts: Array(repeating: 18, count: AcousticFeatureVector.dimensionCount),
            featureWeights: Array(repeating: 1.0, count: AcousticFeatureVector.dimensionCount),
            varianceFloors: AcousticFeatureVector.defaultVarianceFloors
        )
        let legacySig = AcousticSignature(
            chemicalRecordID: "H2O_DIST",
            displayLabel: "Municipal Tap Water (Build 53 Legacy)",
            statistics: legacyStats,
            supportedDeviceModels: ["iPhone"],
            supportedVesselTypes: ["Plastic Beaker 100mL"],
            supportedCouplingModes: ["AIRBORNE"],
            excitationProtocolID: "SIG_ESS_v1",
            trainingAcquisitionIDs: [UUID()],
            trainingSampleCount: 18,
            status: .rejected,
            isActive: false
        )
        try store.saveSignature(legacySig)

        // Reloading preserves the legacy Build 53 signature untouched (no silent weight rewrite or reactivation).
        let reloadedStore = AcousticCompilerStore(directoryURL: tempDir, preloadBundledSignatures: false)
        let reloadedLegacy = try XCTUnwrap(reloadedStore.signature(id: legacySig.id))
        XCTAssertEqual(reloadedLegacy.status, .rejected)
        XCTAssertFalse(reloadedLegacy.isActive)
        XCTAssertEqual(reloadedLegacy.statistics.featureWeights, Array(repeating: 1.0, count: 15))

        // Freshly compiling under Build 54 creates a distinct signature with corrected defaultFeatureWeights
        // without altering the archived legacy Build 53 signature.
        let freshEnrollment = SignatureEnrollmentService(store: reloadedStore, policy: .frozen)
        var session = try freshEnrollment.beginEnrollment(chemicalRecordID: "H2O_DIST", context: defaultContext())
        for i in 0..<12 {
            let jitter = Double(i - 6) * 0.5
            _ = try freshEnrollment.addTrainingScan(
                features: makeFeatureVector(
                    peakHz: 2_628.8 + jitter,
                    decay: 673.7 + jitter * 2.0,
                    centroid: 4_173.7 + jitter * 4.0,
                    subBand: 0.0
                ),
                quality: goodQuality(),
                to: &session
            )
        }
        let freshSig = try freshEnrollment.compileSignature(from: &session)
        XCTAssertNotEqual(freshSig.id, legacySig.id)
        XCTAssertEqual(freshSig.status, .validationPending)
        XCTAssertFalse(freshSig.isActive)
        XCTAssertEqual(freshSig.statistics.featureWeights, AcousticFeatureVector.defaultFeatureWeights)

        let shiftedTest = AcousticFeatureVector(
            dominantPeakHz: 2_630.0,
            decaySlopeDBPerSecond: 675.0,
            spectralCentroidHz: 4_175.0,
            midToHighBandDB: 2.0,
            highFreqScatterDB: -8.0,
            subBandEnergy1: 0.0,
            subBandEnergy2: 0.0,
            subBandEnergy3: 0.0,
            subBandEnergy4: 0.0,
            subBandEnergy5: 0.0,
            subBandEnergy6: 0.0,
            modalPeak1Hz: 1_835.4,
            modalPeak2Hz: 2_327.2,
            modalPeak3Hz: 2_653.9,
            modalPeak4Hz: 3_873.4
        )
        let freshDist = SignatureCompiler.distance(vector: shiftedTest, to: freshSig)
        XCTAssertEqual(freshDist.comparedDimensions, 11)
        XCTAssertLessThan(freshDist.distance, 0.50)

        // Legacy Build 53 rejected signature remains unchanged on disk.
        let legacyAfter = try XCTUnwrap(reloadedStore.signature(id: legacySig.id))
        XCTAssertEqual(legacyAfter.status, .rejected)
        XCTAssertFalse(legacyAfter.isActive)
        XCTAssertEqual(legacyAfter.statistics.featureWeights, Array(repeating: 1.0, count: 15))
    }

    // MARK: - LA-BIMODAL-001 Regression Tests (U24–U29)

    func testU24_CoherentUnimodalBatchAllowsNormalCompilation() throws {
        let (store, enrollment, _, tempDir) = try makeCleanEnvironment()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var session = try enrollment.beginEnrollment(chemicalRecordID: "H2O_DIST", context: defaultContext(vesselType: "CUP_01"))
        var vectors: [AcousticFeatureVector] = []
        for i in 0..<18 {
            let jitter = Double(i % 5 - 2) * 0.25
            let vec = makeFeatureVector(
                peakHz: 2_628.8 + jitter,
                decay: 673.7 + jitter * 4.0,
                centroid: 4_173.7 + jitter * 5.0,
                subBand: 0.0
            )
            vectors.append(vec)
            _ = try enrollment.addTrainingScan(features: vec, quality: goodQuality(), to: &session)
        }

        let report = TrainingBatchCoherenceEvaluator.evaluate(vectors: vectors)
        XCTAssertEqual(report.outcome, .coherent)
        XCTAssertEqual(report.usableScanCount, 18)
        XCTAssertEqual(report.reasonCodes, ["COHERENT_UNIMODAL_TRAINING"])
        XCTAssertLessThanOrEqual(try XCTUnwrap(report.dominantPeakSDHz), 67.5)
        XCTAssertLessThanOrEqual(try XCTUnwrap(report.largestSortedPeakGapHz), 100.0)
        XCTAssertFalse(report.operatorAcknowledged)
        XCTAssertNil(report.acknowledgedAt)

        // Compiles cleanly without requiring warning acknowledgment, stays Validation Pending (inactive).
        let sig = try enrollment.compileSignature(from: &session)
        XCTAssertEqual(sig.status, .validationPending)
        XCTAssertFalse(sig.isActive)
        XCTAssertNil(sig.lastValidationReport)
        XCTAssertEqual(sig.coherenceProvenanceState, "COHERENT")
        XCTAssertEqual(sig.trainingCoherenceReport?.outcome, .coherent)
        XCTAssertEqual(sig.trainingCoherenceReport?.operatorAcknowledged, false)
        XCTAssertEqual(store.loadAllSignatures().count, 1)
    }

    func testU25_MultimodalSplitBatchRequiresExplicitAcknowledgmentAndNeverAutoActivates() throws {
        let (store, enrollment, _, tempDir) = try makeCleanEnvironment()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Reproduce Run10 bimodal competing-resonance split (9 scans @ ~2,241 Hz + 9 scans @ ~2,505 Hz, coupled decay).
        var session = try enrollment.beginEnrollment(chemicalRecordID: "H2O_DIST", context: defaultContext(vesselType: "CUP_01"))
        var vectors: [AcousticFeatureVector] = []
        for i in 0..<18 {
            let isModeA = i < 9
            let jitter = Double(i % 3 - 1) * 1.2
            let vec = makeFeatureVector(
                peakHz: (isModeA ? 2_240.9 : 2_505.4) + jitter,
                decay: (isModeA ? 759.1 : 1_034.0) + jitter * 8.0,
                centroid: 4_286.0 + jitter * 10.0,
                subBand: 0.0
            )
            vectors.append(vec)
            _ = try enrollment.addTrainingScan(features: vec, quality: goodQuality(), to: &session)
        }

        let eval = TrainingBatchCoherenceEvaluator.evaluate(vectors: vectors)
        XCTAssertEqual(eval.outcome, .multimodalWarning)
        XCTAssertEqual(eval.usableScanCount, 18)
        XCTAssertGreaterThan(try XCTUnwrap(eval.dominantPeakSDHz), 67.5)
        XCTAssertGreaterThan(try XCTUnwrap(eval.largestSortedPeakGapHz), 100.0)
        XCTAssertGreaterThan(try XCTUnwrap(eval.decaySlopeSDDBPerS), 120.0)
        XCTAssertTrue(eval.reasonCodes.contains("PEAK_SD_EXCEEDS_COHERENCE_LIMIT"))
        XCTAssertTrue(eval.reasonCodes.contains("PEAK_CLUSTER_GAP_DETECTED"))
        XCTAssertTrue(eval.reasonCodes.contains("COUPLED_DECAY_VARIANCE_INFLATED"))

        // Without explicit acknowledgment, compilation MUST be blocked and NO signature persisted.
        var caughtReport: TrainingCoherenceReport?
        XCTAssertThrowsError(try enrollment.compileSignature(from: &session)) { err in
            if case CompilerEnrollmentError.multimodalWarningRequiresAcknowledgment(let rep) = err {
                caughtReport = rep
            } else {
                XCTFail("Expected multimodalWarningRequiresAcknowledgment, got \(err)")
            }
        }
        XCTAssertEqual(caughtReport?.outcome, .multimodalWarning)
        XCTAssertTrue(store.loadAllSignatures().isEmpty, "No signature may be persisted prior to explicit acknowledgment")
        XCTAssertEqual(store.loadAllAcquisitions().count, 18, "Raw training acquisitions must remain preserved")

        // After explicit acknowledgment, compilation succeeds ONLY to Validation Pending (never triggers validation or activation).
        let compiled = try enrollment.compileSignature(from: &session, acknowledgeMultimodalWarning: true)
        XCTAssertEqual(compiled.status, .validationPending)
        XCTAssertFalse(compiled.isActive)
        XCTAssertNil(compiled.lastValidationReport)
        XCTAssertTrue(compiled.validationAcquisitionIDs.isEmpty)
        XCTAssertEqual(compiled.coherenceProvenanceState, "MULTIMODAL_WARNING")
        XCTAssertEqual(compiled.coherenceProvenanceLabel, "Multimodal Warning (Reviewed)")
        XCTAssertEqual(compiled.trainingCoherenceReport?.operatorAcknowledged, true)
        XCTAssertNotNil(compiled.trainingCoherenceReport?.acknowledgedAt)

        // Verify auditable acknowledgment survives JSON persistence round-trip.
        let reloaded = try XCTUnwrap(AcousticCompilerStore(directoryURL: tempDir, preloadBundledSignatures: false).signature(id: compiled.id))
        XCTAssertEqual(reloaded.status, .validationPending)
        XCTAssertFalse(reloaded.isActive)
        XCTAssertEqual(reloaded.trainingCoherenceReport?.operatorAcknowledged, true)
        XCTAssertNotNil(reloaded.trainingCoherenceReport?.acknowledgedAt)
    }

    func testU26_SingleOutlierClusterGapTriggersMultimodalWarning() throws {
        // Run08B-like: 17 scans clustered near 2,270 Hz + 1 peak jump at 4,620 Hz.
        var vectors: [AcousticFeatureVector] = []
        for i in 0..<17 {
            vectors.append(
                makeFeatureVector(
                    peakHz: 2_269.6 + Double(i % 4) * 0.5,
                    decay: 640.0 + Double(i % 3) * 5.0,
                    centroid: 4_120.0,
                    subBand: 0.0
                )
            )
        }
        vectors.append(
            makeFeatureVector(
                peakHz: 4_622.8,
                decay: 1_247.8,
                centroid: 4_150.0,
                subBand: 0.0
            )
        )

        let report = TrainingBatchCoherenceEvaluator.evaluate(vectors: vectors)
        XCTAssertEqual(report.outcome, .multimodalWarning)
        XCTAssertEqual(report.usableScanCount, 18)
        XCTAssertGreaterThan(try XCTUnwrap(report.largestSortedPeakGapHz), 2_300.0)
        XCTAssertGreaterThan(try XCTUnwrap(report.dominantPeakSDHz), 500.0)
        XCTAssertTrue(report.reasonCodes.contains("PEAK_CLUSTER_GAP_DETECTED"))
        XCTAssertTrue(report.reasonCodes.contains("PEAK_SD_EXCEEDS_COHERENCE_LIMIT"))
    }

    func testU27_InsufficientDataAndNonFiniteSafetyPersistNoPartialSignature() throws {
        let (store, enrollment, _, tempDir) = try makeCleanEnvironment()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Case A: 9 finite scans (below minimum 10).
        let nineVectors = (0..<9).map { i in
            makeFeatureVector(peakHz: 2_600.0 + Double(i) * 0.5, decay: 650.0, centroid: 4_100.0, subBand: 0.0)
        }
        let report9 = TrainingBatchCoherenceEvaluator.evaluate(vectors: nineVectors)
        XCTAssertEqual(report9.outcome, .insufficientData)
        XCTAssertEqual(report9.usableScanCount, 9)
        XCTAssertEqual(report9.reasonCodes, ["INSUFFICIENT_USABLE_SCANS"])
        XCTAssertNil(report9.dominantPeakSDHz)
        XCTAssertNil(report9.largestSortedPeakGapHz)
        XCTAssertNil(report9.decaySlopeSDDBPerS)

        // Case B: 12 vectors where 3 contain NaN / +Inf / -Inf dominant peaks (leaving 9 usable).
        var mixedVectors = nineVectors
        mixedVectors.append(makeFeatureVector(peakHz: .nan, decay: .nan, centroid: 4_100.0, subBand: 0.0))
        mixedVectors.append(makeFeatureVector(peakHz: .infinity, decay: .infinity, centroid: 4_100.0, subBand: 0.0))
        mixedVectors.append(makeFeatureVector(peakHz: -.infinity, decay: -.infinity, centroid: 4_100.0, subBand: 0.0))

        let reportMixed = TrainingBatchCoherenceEvaluator.evaluate(vectors: mixedVectors)
        XCTAssertEqual(reportMixed.outcome, .insufficientData)
        XCTAssertEqual(reportMixed.usableScanCount, 9)
        XCTAssertEqual(reportMixed.totalInputScanCount, 12)
        XCTAssertNil(reportMixed.dominantPeakSDHz)
        XCTAssertNil(reportMixed.largestSortedPeakGapHz)
        XCTAssertNil(reportMixed.decaySlopeSDDBPerS)

        // Verify JSON encoding never fails on non-finite values.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let encodedData = try encoder.encode(reportMixed)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decodedReport = try decoder.decode(TrainingCoherenceReport.self, from: encodedData)
        XCTAssertEqual(decodedReport, reportMixed)

        // Verify enrollment rejects compilation and persists ZERO partial signatures while preserving all raw scans.
        var session = try enrollment.beginEnrollment(chemicalRecordID: "H2O_DIST", context: defaultContext(vesselType: "CUP_01"))
        for vec in nineVectors {
            _ = try enrollment.addTrainingScan(features: vec, quality: goodQuality(), to: &session)
        }
        // Add 3 unusable zero-peak acquisitions (finite for JSON storage, rejected by quality/coherence gates).
        for _ in 0..<3 {
            let unusable = makeFeatureVector(peakHz: 0.0, decay: 650.0, centroid: 4_100.0, subBand: 0.0)
            _ = try enrollment.addTrainingScan(features: unusable, quality: goodQuality(), to: &session)
        }
        XCTAssertThrowsError(try enrollment.compileSignature(from: &session)) { err in
            if case CompilerEnrollmentError.insufficientAcceptedTrainingData(let have, let req) = err {
                XCTAssertEqual(have, 9)
                XCTAssertEqual(req, 10)
            } else {
                XCTFail("Expected insufficientAcceptedTrainingData, got \(err)")
            }
        }
        XCTAssertTrue(store.loadAllSignatures().isEmpty, "No partial signature may be persisted after INSUFFICIENT_DATA rejection")
        XCTAssertEqual(store.loadAllAcquisitions().count, 12, "Original acquisition records must be preserved")
    }

    func testU28_UnimodalPeakWithIsolatedDecayNoiseRemainsCoherent() throws {
        // Run02A-like: dominantPeakHz tightly locked (SD ~ 0.9 Hz, max gap < 2 Hz), while decaySlope has isolated spread (SD > 120 dB/s).
        var vectors: [AcousticFeatureVector] = []
        for i in 0..<18 {
            let decayVal = (i == 17) ? 1_260.0 : (710.0 + Double(i % 4) * 6.0)
            vectors.append(
                makeFeatureVector(
                    peakHz: 3_520.0 + Double(i % 3) * 0.9,
                    decay: decayVal,
                    centroid: 4_350.0,
                    subBand: 0.0
                )
            )
        }

        let report = TrainingBatchCoherenceEvaluator.evaluate(vectors: vectors)
        XCTAssertEqual(report.outcome, .coherent, "Decay-slope telemetry alone must not trigger MULTIMODAL_WARNING when dominant peak is locked")
        XCTAssertEqual(report.reasonCodes, ["COHERENT_UNIMODAL_TRAINING"])
        XCTAssertLessThan(try XCTUnwrap(report.dominantPeakSDHz), 5.0)
        XCTAssertLessThan(try XCTUnwrap(report.largestSortedPeakGapHz), 5.0)
        XCTAssertGreaterThan(try XCTUnwrap(report.decaySlopeSDDBPerS), 120.0)
    }

    func testU29_LegacySignaturesDecodeAsNotEvaluatedLegacyAndPreserveFrozenInvariants() throws {
        // Build a legacy Build 53/54 JSON payload intentionally omitting `trainingCoherenceReport`.
        let trainVecs = (0..<12).map { i in
            makeFeatureVector(
                peakHz: 2_628.8 + Double(i - 6) * 0.5,
                decay: 673.7 + Double(i - 6) * 1.5,
                centroid: 4_173.7 + Double(i - 6) * 2.0,
                subBand: 0.0
            )
        }
        let stats = SignatureCompiler.calculateStatistics(vectors: trainVecs)
        let validationReport = ValidationReport(
            targetAccepted: true,
            requiredControlsPassed: true,
            positiveCount: 6,
            negativeCount: 6,
            trueAcceptCount: 6,
            falseRejectCount: 0,
            falseAcceptCount: 0,
            trueRejectCount: 6,
            medianPositiveDistance: 1.15,
            medianNegativeDistance: 4.80,
            separationRatio: 4.17,
            reasonCodes: ["PREREGISTERED_VALIDATION_PASSED"]
        )
        let original = AcousticSignature(
            chemicalRecordID: "H2O_DIST",
            displayLabel: "Municipal Tap Water",
            statistics: stats,
            supportedDeviceModels: ["iPhone"],
            supportedVesselTypes: ["CUP_01"],
            supportedCouplingModes: ["DIRECT_CONTACT"],
            excitationProtocolID: "R1_LINEAR_CHIRP_1200_12000HZ_V1",
            trainingAcquisitionIDs: [UUID()],
            validationAcquisitionIDs: [UUID()],
            trainingSampleCount: 18,
            validationSampleCount: 12,
            status: .validated,
            isActive: true,
            lastValidationReport: validationReport,
            trainingCoherenceReport: nil
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let rawData = try encoder.encode(original)
        var jsonObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: rawData) as? [String: Any])
        jsonObj.removeValue(forKey: "trainingCoherenceReport")
        let legacyData = try JSONSerialization.data(withJSONObject: jsonObj)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(AcousticSignature.self, from: legacyData)

        // Missing report MUST be interpreted as NOT_EVALUATED_LEGACY, never COHERENT.
        XCTAssertNil(decoded.trainingCoherenceReport)
        XCTAssertEqual(decoded.coherenceProvenanceState, "NOT_EVALUATED_LEGACY")
        XCTAssertEqual(decoded.coherenceProvenanceLabel, "Not Evaluated (Legacy)")
        XCTAssertNotEqual(decoded.coherenceProvenanceState, "COHERENT")

        // Validation status, activation flag, validation report, weights, and distance scoring remain bit-identical.
        XCTAssertEqual(decoded.status, .validated)
        XCTAssertTrue(decoded.isActive)
        XCTAssertEqual(decoded.lastValidationReport, validationReport)
        XCTAssertEqual(decoded.statistics.featureWeights, original.statistics.featureWeights)

        let probe = makeFeatureVector(peakHz: 2_635.0, decay: 690.0, centroid: 4_185.0, subBand: 0.25)
        let dBefore = SignatureCompiler.distance(vector: probe, to: original)
        let dAfter = SignatureCompiler.distance(vector: probe, to: decoded)
        XCTAssertEqual(dBefore.comparedDimensions, dAfter.comparedDimensions)
        XCTAssertEqual(dBefore.distance, dAfter.distance, accuracy: 1e-12)

        // Verify all 13 frozen validation constants, feature weights, and variance floors remain unchanged.
        let p = CompilerValidationPolicy.frozen
        XCTAssertEqual(p.maxClippedSamples, 8)
        XCTAssertEqual(p.minActiveSNRDB, 6.0, accuracy: 1e-12)
        XCTAssertEqual(p.minTailSNRDB, 2.2, accuracy: 1e-12)
        XCTAssertEqual(p.minPersistenceRatio, 0.05, accuracy: 1e-12)
        XCTAssertEqual(p.minimumAcceptedTrainingScans, 10)
        XCTAssertEqual(p.minimumPositiveValidationScans, 5)
        XCTAssertEqual(p.minimumNegativeValidationScans, 5)
        XCTAssertEqual(p.acceptanceDistanceThreshold, 2.50, accuracy: 1e-12)
        XCTAssertEqual(p.ambiguityMarginThreshold, 0.50, accuracy: 1e-12)
        XCTAssertEqual(p.ambiguityRunnerUpCeiling, 3.25, accuracy: 1e-12)
        XCTAssertEqual(p.minimumPositiveRecall, 0.80, accuracy: 1e-12)
        XCTAssertEqual(p.maxNegativeFalseAccepts, 0)
        XCTAssertEqual(p.minimumSeparationRatio, 1.50, accuracy: 1e-12)
        XCTAssertEqual(AcousticFeatureVector.defaultFeatureWeights, [1,1,1,1,1,1,1,1,1,1,1,0,0,0,0])
        XCTAssertEqual(AcousticFeatureVector.defaultVarianceFloors, [45,60,55,0.75,1,1,1,1,1,1,1,45,55,65,75])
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
