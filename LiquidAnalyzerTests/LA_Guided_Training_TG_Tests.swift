import Foundation
import XCTest
@testable import LiquidAnalyzer

// LA-TRAIN-GUIDED-TESTS-001 | Automated Acceptance Verification Suite (TG01–TG09)
//
// Verifies LA-TRAIN-GUIDED-001 + Amendment A (Personal Library Sovereignty) + Clarifications A & B
// strictly in isolation without modifying Build 62 UI or frozen CompilerValidationPolicy.

final class LA_Guided_Training_TG_Tests: XCTestCase {

    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LA_TG_Tests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let dir = tempDir {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    private func makeConsistentObservations(
        count: Int,
        basePeak: Double = 2400,
        baseCentroid: Double = 2850,
        baseDecay: Double = 1800,
        baseScatter: Double = -14.0,
        baseBands: [Double] = [-6.0, -3.5, -1.0, -4.0, -8.5, -12.0],
        distanceMM: Double = 120.0
    ) -> [LAAcousticFeatureObservation] {
        var out: [LAAcousticFeatureObservation] = []
        for i in 0..<count {
            let jitter = Double((i % 5) - 2) * 0.008 // small realistic ±1.6% spread
            let bands = baseBands.enumerated().map { idx, val in
                val + Double(((i + idx) % 3) - 1) * 0.4
            }
            out.append(
                LAAcousticFeatureObservation(
                    dominantPeakHz: basePeak * (1.0 + jitter * 1.5),
                    spectralCentroidHz: baseCentroid * (1.0 + jitter),
                    decayDBPerSec: baseDecay * (1.0 + jitter * 1.8),
                    highFreqScatterDB: baseScatter + Double((i % 3) - 1) * 0.5,
                    subBandShapeDB: bands,
                    acousticDistanceMM: distanceMM + Double((i % 3) - 1) * 0.4,
                    liquidTempC: nil,
                    temperatureStatus: .unavailable,
                    rawWavSHA256: "sha_\(i)"
                )
            )
        }
        return out
    }

    private func makeHighlyVariableObservations(count: Int) -> [LAAcousticFeatureObservation] {
        var out: [LAAcousticFeatureObservation] = []
        for i in 0..<count {
            let swing = (i % 2 == 0) ? 1.0 : -1.0
            out.append(
                LAAcousticFeatureObservation(
                    dominantPeakHz: 2400.0 + swing * 1100.0,
                    spectralCentroidHz: 2800.0 + swing * 950.0,
                    decayDBPerSec: 1900.0 + swing * 850.0,
                    highFreqScatterDB: -12.0 + swing * 8.0,
                    subBandShapeDB: [
                        -6.0 + swing * 6.5,
                        -3.0 - swing * 5.5,
                        -2.0 + swing * 6.0,
                        -5.0 - swing * 5.0,
                        -9.0 + swing * 6.0,
                        -11.0 - swing * 5.0
                    ],
                    acousticDistanceMM: 120.0,
                    liquidTempC: nil,
                    temperatureStatus: .unavailable
                )
            )
        }
        return out
    }

    // MARK: - TG01: Guided Single-Entry Assistant State Machine & Zero Silent Transitions

    func testTG01_GuidedTrainFlowProgressionAndNoSilentTransitions() {
        let store = LAPersonalLibraryStore(directoryURL: tempDir)
        var ctrl = LAGuidedTrainAssistantController(isVoiceGuidanceEnabled: true, targetScanCount: 20)

        XCTAssertEqual(ctrl.stage, .askLiquidName)
        XCTAssertTrue(ctrl.screenPrompt.contains("What would you like to call this liquid?"))

        // Empty name is rejected cleanly
        XCTAssertFalse(ctrl.selectLiquidName("   "))
        XCTAssertEqual(ctrl.stage, .askLiquidName)

        // Select name -> explicit confirmStart
        XCTAssertTrue(ctrl.selectLiquidName("Tap Water"))
        XCTAssertEqual(ctrl.stage, .confirmStart(liquidName: "Tap Water"))
        XCTAssertTrue(ctrl.screenPrompt.contains("You selected Tap Water"))

        // Begin 20 scans -> collects 1..20 -> stops at explicit user choice (never auto-saves or auto-validates!)
        ctrl.confirmBeginTraining()
        XCTAssertEqual(ctrl.stage, .collectingScans(liquidName: "Tap Water", completed: 0, total: 20))

        let obs = makeConsistentObservations(count: 20)
        for i in 0..<19 {
            ctrl.recordScanObservation(obs[i])
            XCTAssertEqual(ctrl.stage, .collectingScans(liquidName: "Tap Water", completed: i + 1, total: 20))
        }
        ctrl.recordScanObservation(obs[19])
        XCTAssertEqual(ctrl.stage, .awaitingUserChoice(liquidName: "Tap Water", scanCount: 20, readiness: .readyForRecognition))
        XCTAssertTrue(store.loadAll().isEmpty, "TG01: Completing 20 scans must wait for explicit user choice before saving")

        let saveOutcome = ctrl.saveToPersonalLibrary(store: store)
        if case .saved(let saved) = saveOutcome {
            XCTAssertEqual(saved.displayName, "Tap Water")
            XCTAssertEqual(saved.observations.count, 20)
        } else {
            XCTFail("TG01: Explicit save must succeed")
        }
        XCTAssertTrue(ctrl.screenPrompt.contains("ready for future recognition"))
        print("[TG01 PASS] Guided flow verified: ask -> confirm -> 20 scans -> explicit choice -> saved")
    }

    // MARK: - TG02: Personal Library Sovereignty (Amendment A — "Chocolate MOO-MOO")

    func testTG02_PersonalLibrarySovereigntyAllowsChocolateMooMooWithoutScientificValidation() {
        let store = LAPersonalLibraryStore(directoryURL: tempDir)
        var ctrl = LAGuidedTrainAssistantController(isVoiceGuidanceEnabled: true, targetScanCount: 20)

        XCTAssertTrue(ctrl.selectLiquidName("Chocolate MOO-MOO"))
        ctrl.confirmBeginTraining()
        for o in makeConsistentObservations(count: 20, basePeak: 1920, baseCentroid: 2210, baseDecay: 1450) {
            ctrl.recordScanObservation(o)
        }

        // Save directly without running scientific validation (Amendment A!)
        let outcome = ctrl.saveToPersonalLibrary(store: store)
        guard case .saved(let profile) = outcome else {
            return XCTFail("TG02: Personal library save must succeed without scientific validation")
        }
        XCTAssertEqual(profile.displayName, "Chocolate MOO-MOO")
        XCTAssertEqual(profile.provenance, .personalUserLabeled)
        XCTAssertNil(profile.scientificValidation)
        XCTAssertTrue(profile.isPrivateToUser)
        XCTAssertEqual(profile.observations.count, 20)
        print("[TG02 PASS] Personal sovereignty verified: 'Chocolate MOO-MOO' saved with 20 scans, zero scientific gate")
    }

    // MARK: - TG03: Optional Scientific Validation (PASS / FAIL / INCONCLUSIVE) Never Blocks Personal Save

    func testTG03_OptionalScientificValidationReturnsTypedPassFailInconclusiveAndNeverBlocksPersonalSave() {
        let store = LAPersonalLibraryStore(directoryURL: tempDir)
        let trainObs = makeConsistentObservations(count: 20, basePeak: 2400, baseCentroid: 2850, baseDecay: 1800)

        // 1. INCONCLUSIVE (insufficient held-out scans < 5)
        var ctrlInc = LAGuidedTrainAssistantController(isVoiceGuidanceEnabled: false, targetScanCount: 20)
        XCTAssertTrue(ctrlInc.selectLiquidName("Tap Water"))
        ctrlInc.confirmBeginTraining()
        for o in trainObs { ctrlInc.recordScanObservation(o) }
        ctrlInc.runOptionalScientificValidation(heldOutPositives: Array(trainObs.prefix(2)), negativeControls: [])
        XCTAssertEqual(ctrlInc.latestScientificValidation?.outcome, .inconclusive)
        XCTAssertEqual(ctrlInc.latestScientificValidation?.establishesIndependentChemicalIdentity, false)

        // 2. FAIL (overlapping negative controls -> separation < 1.5x) — MUST STILL ALLOW PERSONAL SAVE!
        var ctrlFail = LAGuidedTrainAssistantController(isVoiceGuidanceEnabled: false, targetScanCount: 20)
        XCTAssertTrue(ctrlFail.selectLiquidName("Chocolate MOO-MOO"))
        ctrlFail.confirmBeginTraining()
        for o in trainObs { ctrlFail.recordScanObservation(o) }
        let heldOutPos = makeConsistentObservations(count: 6, basePeak: 2410, baseCentroid: 2860, baseDecay: 1810)
        let overlappingNeg = makeConsistentObservations(count: 6, basePeak: 2420, baseCentroid: 2870, baseDecay: 1820)
        ctrlFail.runOptionalScientificValidation(heldOutPositives: heldOutPos, negativeControls: overlappingNeg)
        XCTAssertEqual(ctrlFail.latestScientificValidation?.outcome, .fail)

        // Amendment A: Failed scientific validation NEVER prevents personal library storage!
        let failSave = ctrlFail.saveToPersonalLibrary(store: store)
        guard case .saved(let savedFailed) = failSave else {
            return XCTFail("TG03: Failed scientific validation must NOT block saving to Personal Library")
        }
        XCTAssertEqual(savedFailed.displayName, "Chocolate MOO-MOO")
        XCTAssertEqual(savedFailed.provenance, .personalUserLabeled)
        XCTAssertEqual(savedFailed.scientificValidation?.outcome, .fail)

        // 3. PASS (well-separated held-out positives & negative controls) -> Validated Acoustic Classification (Clarification B)
        var ctrlPass = LAGuidedTrainAssistantController(isVoiceGuidanceEnabled: false, targetScanCount: 20)
        XCTAssertTrue(ctrlPass.selectLiquidName("Tap Water"))
        ctrlPass.confirmBeginTraining()
        for o in trainObs { ctrlPass.recordScanObservation(o) }
        let distantNeg = makeConsistentObservations(
            count: 6,
            basePeak: 4800,
            baseCentroid: 5400,
            baseDecay: 3900,
            baseScatter: -2.0,
            baseBands: [-18.0, -15.0, -12.0, -6.0, -2.0, -1.0]
        )
        ctrlPass.runOptionalScientificValidation(heldOutPositives: heldOutPos, negativeControls: distantNeg)
        XCTAssertEqual(ctrlPass.latestScientificValidation?.outcome, .pass)
        XCTAssertEqual(ctrlPass.latestScientificValidation?.establishesIndependentChemicalIdentity, false, "Clarification B: Compiler PASS is acoustic classification, not independent chemical confirmation")

        let passSave = ctrlPass.saveToPersonalLibrary(store: store)
        guard case .saved(let savedPassed) = passSave else {
            return XCTFail("TG03: Validated save must succeed")
        }
        XCTAssertEqual(savedPassed.provenance, .validatedAcousticClassification)
        print("[TG03 PASS] Typed PASS/FAIL/INCONCLUSIVE verified; failed scientific validation never blocked personal save")
    }

    // MARK: - TG04: Range-Based Multi-Scan Learning Resists Single-Peak Jump & Blocks Single-Scan Overwrite

    func testTG04_RangeBasedMultiScanLearningResistsSinglePeakJumpAndBlocksSingleScanOverwrite() {
        let store = LAPersonalLibraryStore(directoryURL: tempDir)
        let waterObs = makeConsistentObservations(count: 20, basePeak: 2400, baseCentroid: 2850, baseDecay: 1800)
        let profile = LAPersonalRangeProfile.build(displayName: "Tap Water", observations: waterObs)
        _ = store.save(profile: profile)

        // Live water scan whose single dominant peak jumps +45% (harmonic hop) while centroid, decay, scatter & sub-bands match!
        let harmonicHopScan = LAAcousticFeatureObservation(
            dominantPeakHz: 3480.0, // +45% jump!
            spectralCentroidHz: 2875.0,
            decayDBPerSec: 1830.0,
            highFreqScatterDB: -13.8,
            subBandShapeDB: [-5.9, -3.4, -1.1, -3.9, -8.4, -11.9],
            acousticDistanceMM: 120.2
        )
        let eval = LARangeBasedAcousticMatcher.evaluate(observation: harmonicHopScan, profiles: store.loadAll())
        XCTAssertEqual(eval.status, .personalSignatureMatch, "TG04: Learned multi-band range must not collapse on one volatile peak jump")
        XCTAssertEqual(eval.matchedProfileName, "Tap Water")

        // Attempting to overwrite the 20-scan Tap Water reference with a single scan MUST be blocked!
        let singleScanProfile = LAPersonalRangeProfile.build(displayName: "Tap Water", observations: [harmonicHopScan])
        let blocked = store.save(profile: singleScanProfile, conflictPolicy: .failIfExists)
        XCTAssertEqual(blocked, .blockedSingleScanOverwriteOfMultiScan(existingName: "Tap Water", existingScanCount: 20))
        XCTAssertEqual(store.find(named: "Tap Water")?.observations.count, 20)
        print("[TG04 PASS] Range-based matching resisted +45% single-peak jump (d=\(String(format: "%.2f", eval.normalizedRangeDistance ?? 0))); single-scan overwrite blocked")
    }

    // MARK: - TG05: Provenance Separation (Personal Signature Match vs Validated Acoustic Classification — Clarification B)

    func testTG05_ProvenanceSeparationPersonalMatchVsValidatedAcousticClassification() {
        let mooObs = makeConsistentObservations(count: 20, basePeak: 1900, baseCentroid: 2150, baseDecay: 1400, baseBands: [-4.0, -2.0, -5.0, -9.0, -13.0, -16.0])
        let waterObs = makeConsistentObservations(count: 20, basePeak: 3100, baseCentroid: 3500, baseDecay: 2400, baseBands: [-11.0, -8.0, -3.0, -1.5, -4.0, -7.0])

        let mooProfile = LAPersonalRangeProfile.build(displayName: "Chocolate MOO-MOO", observations: mooObs, provenance: .personalUserLabeled)
        let passVal = LAScientificValidationSummary(outcome: .pass, plainEnglishReason: "Passed frozen acoustic validation gate.")
        let waterProfile = LAPersonalRangeProfile.build(displayName: "Tap Water", observations: waterObs, provenance: .validatedAcousticClassification, scientificValidation: passVal)

        let mooEval = LARangeBasedAcousticMatcher.evaluate(observation: mooObs[0], profiles: [mooProfile, waterProfile])
        XCTAssertEqual(mooEval.status, .personalSignatureMatch)
        XCTAssertEqual(mooEval.screenHeadline, "This sounds like your Chocolate MOO-MOO!")
        XCTAssertEqual(mooEval.spokenAnnouncement, "This sounds like your Chocolate MOO-MOO!")
        XCTAssertFalse(mooEval.claimsIndependentChemicalConfirmation)

        let waterEval = LARangeBasedAcousticMatcher.evaluate(observation: waterObs[0], profiles: [mooProfile, waterProfile])
        XCTAssertEqual(waterEval.status, .validatedAcousticClassification)
        XCTAssertTrue(waterEval.provenanceBadge.contains("Not Independent Chemical Confirmation"))
        XCTAssertFalse(waterEval.claimsIndependentChemicalConfirmation)
        print("[TG05 PASS] Personal match ('This sounds like your Chocolate MOO-MOO!') cleanly separated from Validated Acoustic Classification")
    }

    // MARK: - TG06: Voice Guidance Toggle Silences Speech While Keeping Written Prompts

    func testTG06_VoiceGuidanceToggleSilencesSpeechWhilePreservingWrittenInstructions() {
        var silentCtrl = LAGuidedTrainAssistantController(isVoiceGuidanceEnabled: false, targetScanCount: 3)
        XCTAssertTrue(silentCtrl.emittedVoicePrompts.isEmpty)
        XCTAssertNil(silentCtrl.spokenPrompt)
        XCTAssertFalse(silentCtrl.screenPrompt.isEmpty)

        XCTAssertTrue(silentCtrl.selectLiquidName("Tap Water"))
        silentCtrl.confirmBeginTraining()
        for o in makeConsistentObservations(count: 3) { silentCtrl.recordScanObservation(o) }

        XCTAssertTrue(silentCtrl.emittedVoicePrompts.isEmpty, "TG06: Voice OFF must emit zero spoken prompts")
        XCTAssertTrue(silentCtrl.screenPrompt.contains("I've recorded Tap Water (3 scans)"))

        // Turning voice ON resumes spoken prompts
        silentCtrl.isVoiceGuidanceEnabled = true
        XCTAssertNotNil(silentCtrl.spokenPrompt)
        print("[TG06 PASS] Voice toggle silences speech completely while preserving identical written instructions")
    }

    // MARK: - TG07: User-Controlled Storage Blocks Unauthorized Delete / Rename / Overwrite & Preserves Existing Entries

    func testTG07_UserControlledStorageBlocksUnauthorizedDeleteRenameOverwriteAndPreservesExistingEntries() {
        let store = LAPersonalLibraryStore(directoryURL: tempDir)
        let h2o2Obs = makeConsistentObservations(count: 5, basePeak: 1659, baseCentroid: 1900, baseDecay: 1500)
        let h2o2 = LAPersonalRangeProfile.build(displayName: "Hydrogen peroxide", observations: h2o2Obs)
        guard case .saved(let savedH2O2) = store.save(profile: h2o2) else {
            return XCTFail("TG07: Initial H2O2 save failed")
        }

        // Unauthorized delete, rename, privacy change, and silent overwrite MUST all fail closed
        XCTAssertFalse(store.delete(id: savedH2O2.id, userAuthorized: false))
        XCTAssertFalse(store.rename(id: savedH2O2.id, newName: "Something Else", userAuthorized: false))
        XCTAssertFalse(store.setPrivacy(id: savedH2O2.id, isPrivate: false, userAuthorized: false))
        let dupOutcome = store.save(profile: h2o2, conflictPolicy: .failIfExists)
        XCTAssertEqual(dupOutcome, .requiresUserConfirmationToOverwrite(existingName: "Hydrogen peroxide", existingScanCount: 5))
        XCTAssertEqual(store.find(named: "Hydrogen peroxide")?.id, savedH2O2.id)

        // Authorized rename & privacy toggle succeed cleanly
        XCTAssertTrue(store.rename(id: savedH2O2.id, newName: "Hydrogen Peroxide 3%", userAuthorized: true))
        XCTAssertTrue(store.setPrivacy(id: savedH2O2.id, isPrivate: false, userAuthorized: true))
        XCTAssertEqual(store.find(named: "Hydrogen Peroxide 3%")?.isPrivateToUser, false)

        // Authorized delete succeeds
        XCTAssertTrue(store.delete(id: savedH2O2.id, userAuthorized: true))
        XCTAssertTrue(store.loadAll().isEmpty)
        print("[TG07 PASS] Unauthorized delete/rename/overwrite blocked; authorized operations succeeded cleanly")
    }

    // MARK: - TG08: Frozen Compiler Policy & Baseline Boundaries Remain Untouched

    func testTG08_FrozenCompilerPolicyAndBaselineBoundariesRemainUntouched() {
        let policy = CompilerValidationPolicy.frozen
        XCTAssertFalse(PredictiveWaveBrain.frozenPolicySHA256().isEmpty)
        XCTAssertEqual(policy.minimumPositiveValidationScans, 5)
        XCTAssertEqual(policy.minimumNegativeValidationScans, 5)
        XCTAssertEqual(policy.acceptanceDistanceThreshold, 2.50, accuracy: 1e-9)
        XCTAssertEqual(policy.minimumPositiveRecall, 0.80, accuracy: 1e-9)
        XCTAssertEqual(policy.maxNegativeFalseAccepts, 0)
        XCTAssertEqual(policy.minimumSeparationRatio, 1.50, accuracy: 1e-9)
        print("[TG08 PASS] Frozen CompilerValidationPolicy & PredictiveWaveBrain boundaries untouched")
    }

    // MARK: - TG09: Training-to-Recognition Continuity, Clarification A Variable-Profile Notice, & Plain-English Rejection

    func testTG09_TrainingToRecognitionContinuityAndPlainEnglishFailureDiagnostics() {
        let store = LAPersonalLibraryStore(directoryURL: tempDir)

        // Part A: Consistent 20-scan training -> persist -> reload from fresh store -> live recognition succeeds!
        var ctrl = LAGuidedTrainAssistantController(isVoiceGuidanceEnabled: true, targetScanCount: 20)
        XCTAssertTrue(ctrl.selectLiquidName("Chocolate MOO-MOO"))
        ctrl.confirmBeginTraining()
        let mooTrain = makeConsistentObservations(
            count: 20, basePeak: 1950, baseCentroid: 2200, baseDecay: 1480,
            baseScatter: -15.0, baseBands: [-5.0, -2.5, -1.5, -6.0, -10.0, -14.0]
        )
        for o in mooTrain { ctrl.recordScanObservation(o) }
        guard case .saved(let savedMoo) = ctrl.saveToPersonalLibrary(store: store) else {
            return XCTFail("TG09: Saving Chocolate MOO-MOO failed")
        }
        XCTAssertEqual(savedMoo.readiness, .readyForRecognition)

        // Reload from disk via a brand-new store instance to prove real persistence continuity
        let reloadedStore = LAPersonalLibraryStore(directoryURL: tempDir)
        let loaded = reloadedStore.loadAll()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.displayName, "Chocolate MOO-MOO")
        XCTAssertEqual(loaded.first?.observations.count, 20)

        // Qualified live scan matches cleanly
        let liveMoo = LAAcousticFeatureObservation(
            dominantPeakHz: 1980, spectralCentroidHz: 2215, decayDBPerSec: 1500,
            highFreqScatterDB: -14.8, subBandShapeDB: [-5.1, -2.4, -1.6, -5.9, -9.9, -13.8]
        )
        let matchEval = LARangeBasedAcousticMatcher.evaluate(observation: liveMoo, profiles: loaded)
        XCTAssertEqual(matchEval.status, .personalSignatureMatch)
        XCTAssertEqual(matchEval.spokenAnnouncement, "This sounds like your Chocolate MOO-MOO!")

        // Mismatched scan fails closed WITH exact plain-English reason naming nearest candidate & diverging feature!
        let oilScan = LAAcousticFeatureObservation(
            dominantPeakHz: 4900, spectralCentroidHz: 5200, decayDBPerSec: 4100,
            highFreqScatterDB: -1.5, subBandShapeDB: [-19.0, -16.0, -12.0, -5.0, -1.0, -0.5]
        )
        let missEval = LARangeBasedAcousticMatcher.evaluate(observation: oilScan, profiles: loaded)
        XCTAssertEqual(missEval.status, .notIdentified)
        XCTAssertEqual(missEval.nearestCandidateName, "Chocolate MOO-MOO")
        XCTAssertTrue(missEval.plainEnglishReason.contains("Chocolate MOO-MOO"))
        XCTAssertTrue(missEval.plainEnglishReason.contains("Main difference:"))

        // Part B: Clarification A — Highly variable 20-scan training STILL SAVES (never blocks!) with exact honest notice!
        var varCtrl = LAGuidedTrainAssistantController(isVoiceGuidanceEnabled: true, targetScanCount: 20)
        XCTAssertTrue(varCtrl.selectLiquidName("Noisy Soda"))
        varCtrl.confirmBeginTraining()
        for o in makeHighlyVariableObservations(count: 20) { varCtrl.recordScanObservation(o) }
        guard case .saved(let savedVar) = varCtrl.saveToPersonalLibrary(store: reloadedStore) else {
            return XCTFail("TG09 Clarification A: Variable personal profile must still be allowed to save")
        }
        XCTAssertEqual(savedVar.readiness, .variableProfileSaved)
        XCTAssertEqual(
            savedVar.readinessMessage,
            "Noisy Soda has been saved. Its acoustic measurements vary too much for reliable recognition. You can improve its profile later."
        )
        print("[TG09 PASS] End-to-end persistence, recognition continuity, plain-English rejection reason & Clarification A verified")
    }
}
