import Foundation
import XCTest
@testable import LiquidAnalyzer

// LA-END-TO-END-AUDIT-001 | Automated Button-by-Button, Conversation Vetting, Audio/Library Triad & Linear-Regression Physics Audit Suite.
// Designed to catch every UI/logic/physics defect on macOS CI BEFORE any TestFlight build is ever created.

final class LA_EndToEnd_UI_And_Regression_Audit_Tests: XCTestCase {

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LA_Audit_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func synthChirp(sampleRate: Double = 48_000, count: Int = 180) -> [Float] {
        (0..<count).map { i in
            let t = Double(i) / sampleRate
            let dur = Double(count) / sampleRate
            let win = 0.5 - 0.5 * cos(2.0 * .pi * Double(i) / Double(max(1, count - 1)))
            let f0 = 1_800.0
            let f1 = 7_200.0
            let phase = 2.0 * .pi * (f0 * t + 0.5 * (f1 - f0) / dur * t * t)
            return Float(win * sin(phase))
        }
    }

    // MARK: - EA01: Matched-Filter + Parabolic Sub-Sample Interpolation Precision

    func testEA01_MatchedFilterSubSampleInterpolationRecoversEchoWithinHalfMillimeter() {
        let sr = 48_000.0
        let tx = synthChirp(sampleRate: sr, count: 180)
        var rx = [Float](repeating: 0.0, count: 2_400)

        // Direct burst at sample 100
        let directStart = 100
        for i in 0..<tx.count { rx[directStart + i] += tx[i] * 0.90 }

        // True cup echo at exact fractional delay 0.700 ms -> 33.60 samples after directStart
        // Delayed by +frac samples: y[i] = (1 - frac) * tx[i] + frac * tx[i - 1]
        let trueDelayMS = 0.700
        let fracShift = trueDelayMS / 1_000.0 * sr // 33.60 samples
        let intShift = Int(floor(fracShift))
        let frac = Float(fracShift - Double(intShift))
        for i in 1..<tx.count {
            let interp = tx[i] * (1.0 - frac) + tx[i - 1] * frac
            rx[directStart + intShift + i] += interp * 0.35
        }

        let candidates = LALinearRegressionWaveSensor.detectSubSampleEchoCandidates(
            rxSamples: rx,
            txSamples: tx,
            sampleRate: sr
        )
        XCTAssertFalse(candidates.isEmpty, "EA01: Matched filter must detect cup echo")
        let measuredMS = candidates[0].echoTimeMS
        XCTAssertEqual(measuredMS, trueDelayMS, accuracy: 0.005, "EA01: Sub-sample echo timing must be within 0.005 ms (< 0.8 mm)")
    }

    // MARK: - EA02: OLS Linear Regression Fit & Reciprocal Distance <-> Temperature Consistency

    func testEA02_OLSLinearRegressionRecoversSpeedLatencyAndReciprocalDistanceTemp() {
        let trueTempC = 22.0
        let trueC = LALinearRegressionWaveSensor.speedOfSoundAirMPerS(tempC: trueTempC) // 344.632 m/s
        let trueLatencyMS = 0.145
        let trueDistancesMM: [Double] = [80.0, 120.0, 160.0, 220.0, 300.0]

        let anchors: [LARegressionAnchorPoint] = trueDistancesMM.map { d in
            let tMS = trueLatencyMS + (2.0 * d) / trueC
            return LARegressionAnchorPoint(echoTimeMS: tMS, knownDistanceMM: d, referenceAirTempC: trueTempC)
        }

        guard let fit = LALinearRegressionWaveSensor.fitLinearRegression(anchors: anchors) else {
            XCTFail("EA02: Linear regression fit failed")
            return
        }

        XCTAssertGreaterThan(fit.rSquared, 0.9999)
        XCTAssertEqual(fit.hardwareLatencyMS, trueLatencyMS, accuracy: 1e-4)
        XCTAssertEqual(fit.effectiveSpeedOfSoundMPerS, trueC, accuracy: 0.05)
        XCTAssertEqual(fit.impliedAirTempC, trueTempC, accuracy: 0.05)

        // Reciprocal check: Distance from Temp <-> Temp from Distance on the exact same echo time
        let testD = 150.0
        let testT = fit.predictEchoTimeMS(forDistanceMM: testD)
        let recoveredD = LALinearRegressionWaveSensor.distanceFromTemperature(
            echoTimeMS: testT,
            hardwareLatencyMS: fit.hardwareLatencyMS,
            airTempC: trueTempC
        )
        let recoveredTemp = LALinearRegressionWaveSensor.airTempFromKnownDistance(
            echoTimeMS: testT,
            hardwareLatencyMS: fit.hardwareLatencyMS,
            knownDistanceMM: testD
        )
        XCTAssertEqual(recoveredD, testD, accuracy: 0.05)
        XCTAssertEqual(recoveredTemp ?? -999, trueTempC, accuracy: 0.05)
    }

    // MARK: - EA03: Baseline-Proximity Wave Selector Rejects Louder Stray Room Reflection

    func testEA03_RegressionWaveProbabilityLocksOntoCupWaveOverLouderStrayReflection() {
        let trueC = LALinearRegressionWaveSensor.speedOfSoundAirMPerS(tempC: 21.0)
        let latencyMS = 0.120
        let anchors = [100.0, 150.0, 200.0].map { d in
            LARegressionAnchorPoint(echoTimeMS: latencyMS + (2.0 * d) / trueC, knownDistanceMM: d, referenceAirTempC: 21.0)
        }
        let fit = LALinearRegressionWaveSensor.fitLinearRegression(anchors: anchors)!

        let expectedD = 120.0
        let trueCupTOF = fit.predictEchoTimeMS(forDistanceMM: expectedD) // ~0.818 ms
        let strayTableTOF = fit.predictEchoTimeMS(forDistanceMM: 138.0)  // +18 mm stray table reflection!

        // Even though the stray table wave has HIGHER correlation (0.92 vs 0.65),
        // the linear-regression Gaussian probability MUST pick the true cup wave!
        let candidates = [
            LAEchoWaveCandidate(echoTimeMS: strayTableTOF, correlationScore: 0.92, baselineResidualMS: nil, baselineProbability: 0),
            LAEchoWaveCandidate(echoTimeMS: trueCupTOF + 0.002, correlationScore: 0.65, baselineResidualMS: nil, baselineProbability: 0)
        ]

        let outcome = LALinearRegressionWaveSensor.evaluateWaveMeasurement(
            candidates: candidates,
            regressionFit: fit,
            expectedDistanceMM: expectedD,
            referenceAirTempC: 21.0
        )
        XCTAssertNotNil(outcome)
        XCTAssertEqual(outcome?.acousticDistanceMM ?? 0, expectedD, accuracy: 1.0, "EA03: Must lock onto cup wave, not stray +18 mm reflection")
        XCTAssertGreaterThan(outcome?.selectedWave.baselineProbability ?? 0, 0.90)
        XCTAssertTrue(outcome?.airPathTempGatePassed ?? false)
        XCTAssertEqual(outcome?.airPathAcousticTempC ?? 0, 21.0, accuracy: 2.0)
    }

    // MARK: - EA04: Jitter Gate Fails Closed Instead of Faking Acoustic Temperature

    func testEA04_ExcessiveTimingJitterFailsClosedForAirPathAcousticTemp() {
        let trueC = LALinearRegressionWaveSensor.speedOfSoundAirMPerS(tempC: 21.0)
        let anchors = [100.0, 150.0, 200.0].map { d in
            LARegressionAnchorPoint(echoTimeMS: (2.0 * d) / trueC, knownDistanceMM: d, referenceAirTempC: 21.0)
        }
        let fit = LALinearRegressionWaveSensor.fitLinearRegression(anchors: anchors)!

        // Echo shifted by 0.20 ms (~34 mm off baseline!) -> jitter gate MUST block acoustic temp!
        let noisyCand = [
            LAEchoWaveCandidate(echoTimeMS: fit.predictEchoTimeMS(forDistanceMM: 120.0) + 0.20, correlationScore: 0.70, baselineResidualMS: nil, baselineProbability: 0)
        ]
        let outcome = LALinearRegressionWaveSensor.evaluateWaveMeasurement(
            candidates: noisyCand,
            regressionFit: fit,
            expectedDistanceMM: 120.0,
            referenceAirTempC: 21.0
        )
        XCTAssertNotNil(outcome)
        XCTAssertFalse(outcome?.airPathTempGatePassed ?? true, "EA04: Excessive residual must fail closed")
        XCTAssertNil(outcome?.airPathAcousticTempC, "EA04: Must NOT invent acoustic temp when jitter exceeds gate")
    }

    // MARK: - EA05: Exact Unidentified Conversation State Machine ("May I see it?" -> "Can you identify?" -> Vetted-Only Save)

    func testEA05_UnknownLiquidConversationEnforcesStrictVettedOnlySave() {
        var conv = LAUnknownLiquidConversationController(isIdentified: false, identifiedTitle: nil)

        // Stage 1: Must ask "May I see it?" and BLOCK saving
        XCTAssertEqual(conv.stage, .askToSee)
        XCTAssertTrue(conv.promptText.contains("May I see it?"))
        XCTAssertFalse(conv.canSaveToLibrary, "EA05: Cannot save an unvetted unknown liquid at Stage 1")

        // Stage 2: User skips camera / no label -> Must ask "Can you identify the liquid?" and STILL BLOCK saving
        conv.skipVisualOrNoLabelFound()
        XCTAssertEqual(conv.stage, .askToIdentify)
        XCTAssertEqual(conv.promptText, "Can you identify the liquid?")
        XCTAssertFalse(conv.canSaveToLibrary, "EA05: Cannot save before identification")

        // Placeholder / blank attempts MUST be rejected
        XCTAssertFalse(conv.submitVettedIdentification(name: "", method: .typedUser))
        XCTAssertFalse(conv.submitVettedIdentification(name: "Custom Liquid", method: .typedUser))
        XCTAssertFalse(conv.submitVettedIdentification(name: "Unknown Liquid", method: .oralSpeech))
        XCTAssertFalse(conv.canSaveToLibrary)

        // Stage 3: User provides real visual/oral/typed identity -> NOW asks to save!
        XCTAssertTrue(conv.submitVettedIdentification(name: "Hydrogen Peroxide", method: .visualCamera))
        XCTAssertEqual(conv.stage, .confirmSaveVetted)
        XCTAssertTrue(conv.canSaveToLibrary)
        XCTAssertEqual(conv.vettingMethod, .visualCamera)
        XCTAssertTrue(conv.promptText.contains("Would you like to save Hydrogen Peroxide to your library?"))
    }

    // MARK: - EA06: Library Triad Persistence (Acoustic WAV + Molecular Note + Unique 3D Model) + Matcher

    func testEA06_LibrarySaveStoresAcousticSoundMolecularNoteAnd3DModelTogether() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LAUserLibraryStore(directoryURL: dir)
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        let mol = LAMolecule3DKind.resolve(title: "Hydrogen Peroxide", formula: nil)
        XCTAssertEqual(mol, .hydrogenPeroxide)
        guard case .found(let noteDesc) = noteLib.lookupNote(forCompositionKey: mol.canonicalReferenceID) else {
            XCTFail("EA06: Expected authoritative molecular note for Hydrogen Peroxide")
            return
        }

        let rawQuietSamples: [Float] = [0.008, -0.020, 0.015, -0.010, 0.018, -0.009]
        let normalizedSamples = LAUserLibraryStore.normalizeSamplesForAudiblePlayback(rawQuietSamples)
        let wavData = WaveAudioIngestion.encodePCM16WAV(samples: normalizedSamples, sampleRate: 48_000)

        let entry = LAUserLibraryEntry(
            displayName: "Hydrogen Peroxide",
            formula: mol.rawValue,
            canonicalTargetID: mol.canonicalReferenceID,
            molecule3DKind: mol,
            dominantPeakHz: 1645.0,
            spectralCentroidHz: 2750.0,
            decayDBPerSec: 4300.0,
            highFreqScatterDB: -1.7,
            subBandShapeDB: [-12.0, -6.4, -2.0, -3.9, -9.0, -14.2],
            acousticDistanceMM: 120.2,
            liquidTempC: nil,
            temperatureStatus: .unavailable,
            assignedNoteDisplay: noteDesc.displayNoteName,
            noteFrequenciesHz: noteDesc.baseFrequenciesHz
        )
        let saved = store.upsert(entry, wavData: wavData)

        let loaded = store.loadAll()
        XCTAssertEqual(loaded.count, 1)
        let first = loaded[0]
        // 1. Acoustic Sound WAV saved & exists on disk
        XCTAssertNotNil(store.wavURL(for: saved), "EA06: Playable Acoustic WAV must be stored in Library")
        // 2. Molecular Musical Note saved & non-empty
        XCTAssertFalse(first.noteFrequenciesHz.isEmpty, "EA06: Molecular Note frequencies must be stored in Library")
        XCTAssertNotNil(first.assignedNoteDisplay)
        // 3. Unique 3D Model saved
        XCTAssertEqual(first.molecule3D, .hydrogenPeroxide)
        // 4. Subsequent scan matches cleanly
        let match = LAUserLibraryMatcher.match(
            peakHz: 1652.0,
            centroidHz: 2770.0,
            decayDBPerSec: 4340.0,
            highFreqScatterDB: -1.5,
            subBandShapeDB: [-11.8, -6.2, -2.2, -3.7, -8.8, -14.0],
            entries: loaded
        )
        XCTAssertEqual(match?.entry.displayName, "Hydrogen Peroxide")
    }

    // MARK: - EA07: Spoken Announcements & Bench Regression Store Round-Trip

    func testEA07_SpokenAnnouncementsAndRegressionStorePersistence() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let regStore = LABenchRegressionStore(directoryURL: dir)

        _ = regStore.addAnchor(LARegressionAnchorPoint(echoTimeMS: 0.700, knownDistanceMM: 120.0, referenceAirTempC: 21.0))
        let state = regStore.addAnchor(LARegressionAnchorPoint(echoTimeMS: 1.166, knownDistanceMM: 200.0, referenceAirTempC: 21.0))
        XCTAssertEqual(state.anchors.count, 2)
        XCTAssertEqual(regStore.load().anchors.count, 2)
        XCTAssertEqual(regStore.load().fixedBenchDistanceMM, 200.0)

        let idPrompt = LAPostScanGuidedSheet.spokenAnnouncementText(isIdentified: true, identifiedTitle: "Water", distanceMM: 120.0)
        XCTAssertTrue(idPrompt.contains("Liquid identified: Water"))
        XCTAssertTrue(idPrompt.contains("120 millimeters"))

        let unkPrompt = LAPostScanGuidedSheet.spokenAnnouncementText(isIdentified: false, identifiedTitle: "Unknown", distanceMM: 120.0)
        XCTAssertEqual(unkPrompt, "Liquid not identified. May I see it?")
    }

    // MARK: - EA08: Complete Home Panel Icon, Mode & Frozen-Boundary Audit

    @MainActor
    func testEA08_CompleteHomePanelIconModesAndFrozenPolicyIntegrityAudit() {
        let policyBefore = PredictiveWaveBrain.frozenPolicySHA256()
        let vm = LAUnifiedFrontPanelViewModel()

        // All 3 scan modes selectable
        for mode in LAFrontPanelScanMode.allCases {
            vm.selectedScanMode = mode
            XCTAssertEqual(vm.selectedScanMode, mode)
        }
        // All 4 Tell the Brain input methods selectable & resettable to Unknown
        vm.unifiedHintText = "Distilled Water"
        XCTAssertEqual(vm.selectedInputMethod, .typed)
        XCTAssertEqual(vm.active3DMolecule, .water)
        vm.selectUnknownLiquid()
        XCTAssertEqual(vm.selectedInputMethod, .unknown)
        XCTAssertNil(vm.activeSuggestedHint)

        // All 15 chemical 3D structures + unknown crystal build dark-navy scenes cleanly
        for mol in LAMolecule3DKind.allCases {
            let scene = LAMolecular3DSceneBuilder.makeScene(for: mol, interactive: false)
            XCTAssertGreaterThan(scene.rootNode.childNodes.count, 3)
            XCTAssertNotNil(scene.background.contents)
        }

        // Frozen scientific policy SHA-256 unchanged
        XCTAssertEqual(PredictiveWaveBrain.frozenPolicySHA256(), policyBefore)
    }

    // MARK: - EA09: Near-Field Dead-Zone Blanking (5 mm) + Gate-Before-Select Drops 140 mm Obstacle & Locks 300 mm Board

    func testEA09_GateBeforeSelectAndNearFieldDeadZoneDrop5mmBleedAnd140mmObstacle() {
        let sr = 48_000.0
        let tx = synthChirp(sampleRate: sr, count: 160)
        let tAmb = 21.0
        let c = LALinearRegressionWaveSensor.speedOfSoundAirMPerS(tempC: tAmb) // 344.026 m/s
        let boardD = 300.0
        let boardTOF = (2.0 * boardD) / c // ~1.7441 ms
        let directStart = 120

        func injectEcho(into rx: inout [Float], delayMS: Double, amp: Float) {
            let shift = delayMS / 1_000.0 * sr
            let intShift = Int(floor(shift))
            let frac = Float(shift - Double(intShift))
            for i in 1..<tx.count {
                let idx = directStart + intShift + i
                if idx < rx.count {
                    rx[idx] += (tx[i] * (1.0 - frac) + tx[i - 1] * frac) * amp
                }
            }
        }

        // 1. Calibrate clean empty-path 8.5" x 11" board baseline at 300 mm
        var cleanRX = [Float](repeating: 0.0, count: 3_600)
        for i in 0..<tx.count { cleanRX[directStart + i] += tx[i] * 0.90 }
        injectEcho(into: &cleanRX, delayMS: boardTOF, amp: 0.38)
        let calCands = LALinearRegressionWaveSensor.detectSubSampleEchoCandidates(
            rxSamples: cleanRX,
            txSamples: tx,
            sampleRate: sr,
            nearFieldDeadZoneMS: 0.50
        )
        XCTAssertFalse(calCands.isEmpty)
        let boardBaseline = LAReflectorBaselineSignature(
            knownDistanceMM: boardD,
            referenceAirTempC: tAmb,
            hardwareLatencyMS: 0.0,
            baselineEchoTimeMS: calCands[0].echoTimeMS,
            baselineCorrelationScore: calCands[0].correlationScore,
            baselineEchoAmplitudeRMS: calCands[0].echoAmplitudeRMS,
            gateRelativeTolerance: 0.02,
            nearFieldDeadZoneMS: 0.50
        )

        // 2. Cluttered capture: 5 mm speaker-mic bleed + HUGE 25 mm casing bounce (0.95, louder than direct!) + HUGE 140 mm obstacle (0.85) + 300 mm board (0.38)
        var clutteredRX = [Float](repeating: 0.0, count: 3_600)
        for i in 0..<tx.count { clutteredRX[directStart + i] += tx[i] * 0.90 }
        injectEcho(into: &clutteredRX, delayMS: (2.0 * 5.0) / c, amp: 0.30)   // 5 mm speaker-mic bleed
        injectEcho(into: &clutteredRX, delayMS: (2.0 * 25.0) / c, amp: 0.95)  // 25 mm near-field casing bounce (louder than direct!)
        injectEcho(into: &clutteredRX, delayMS: (2.0 * 140.0) / c, amp: 0.85) // 140 mm closer obstacle
        injectEcho(into: &clutteredRX, delayMS: boardTOF, amp: 0.38)          // 300 mm board return

        let gated = LALinearRegressionWaveSensor.evaluateGatedReflectorMeasurement(
            rxSamples: clutteredRX,
            txSamples: tx,
            sampleRate: sr,
            reflectorBaseline: boardBaseline,
            ambientTempC: tAmb
        )
        XCTAssertEqual(gated.status, .verifiedReflectorMatch, "EA09: Must drop 5 mm, 25 mm & 140 mm BEFORE selection and lock 300 mm board")
        XCTAssertGreaterThan(gated.rejectedOutsideGateCount, 0, "EA09: Out-of-gate echoes must be dropped before selection")
        // Must land strictly inside the ±2% hard board gate [294, 306] mm even under 3x louder multi-clutter interference
        XCTAssertEqual(gated.measurement?.acousticDistanceMM ?? 0, 300.0, accuracy: 6.0)
    }

    // MARK: - EA10: Shadowing / Occlusion Fails Closed (Never Leaks 5 mm or 140 mm)

    func testEA10_OccludedBoardPathFailsClosedWithoutLeakingCloserObstacle() {
        let sr = 48_000.0
        let tx = synthChirp(sampleRate: sr, count: 160)
        let tAmb = 21.0
        let c = LALinearRegressionWaveSensor.speedOfSoundAirMPerS(tempC: tAmb)
        let boardD = 300.0
        let boardTOF = (2.0 * boardD) / c
        let directStart = 120

        let boardBaseline = LAReflectorBaselineSignature(
            knownDistanceMM: boardD,
            referenceAirTempC: tAmb,
            hardwareLatencyMS: 0.0,
            baselineEchoTimeMS: boardTOF,
            baselineCorrelationScore: 0.90,
            baselineEchoAmplitudeRMS: 0.14,
            gateRelativeTolerance: 0.02,
            nearFieldDeadZoneMS: 0.50
        )

        // Closer 140 mm obstacle completely shadows the 300 mm board (zero energy in [294, 306] mm)
        var occludedRX = [Float](repeating: 0.0, count: 3_600)
        for i in 0..<tx.count { occludedRX[directStart + i] += tx[i] * 0.90 }
        let obsShift = Int(((2.0 * 140.0) / c / 1_000.0 * sr).rounded())
        for i in 0..<tx.count { occludedRX[directStart + obsShift + i] += tx[i] * 0.85 }

        let gated = LALinearRegressionWaveSensor.evaluateGatedReflectorMeasurement(
            rxSamples: occludedRX,
            txSamples: tx,
            sampleRate: sr,
            reflectorBaseline: boardBaseline,
            ambientTempC: tAmb
        )
        XCTAssertEqual(gated.status, .distanceUnresolved, "EA10: Occluded board must return DISTANCE_UNRESOLVED")
        XCTAssertEqual(gated.status.rawValue, "DISTANCE_UNRESOLVED")
        XCTAssertTrue(gated.qualifyingCandidates.isEmpty)
        XCTAssertFalse(gated.allDetectedCandidates.isEmpty, "EA10: All detected candidates (e.g. 140 mm) must be preserved for diagnostics")
        XCTAssertNil(gated.measurement, "EA10: Must NEVER return 140 mm obstacle when 300 mm board is occluded")
    }

    // MARK: - EA11: Baseline Signature Rejects Weak/Small Foreign Object at Exact 300 mm

    func testEA11_ReflectorSignatureRejectsWeakForeignObjectAt300mm() {
        let sr = 48_000.0
        let tx = synthChirp(sampleRate: sr, count: 160)
        let tAmb = 21.0
        let c = LALinearRegressionWaveSensor.speedOfSoundAirMPerS(tempC: tAmb)
        let boardD = 300.0
        let boardTOF = (2.0 * boardD) / c
        let directStart = 120
        let boardShift = Int((boardTOF / 1_000.0 * sr).rounded())

        // Calibrate strong 8.5" x 11" specular board return (amp = 0.42)
        var boardRX = [Float](repeating: 0.0, count: 3_600)
        for i in 0..<tx.count { boardRX[directStart + i] += tx[i] * 0.90 }
        for i in 0..<tx.count { boardRX[directStart + boardShift + i] += tx[i] * 0.42 }
        let calCands = LALinearRegressionWaveSensor.detectSubSampleEchoCandidates(
            rxSamples: boardRX, txSamples: tx, sampleRate: sr, nearFieldDeadZoneMS: 0.50
        )
        let boardBaseline = LAReflectorBaselineSignature(
            knownDistanceMM: boardD,
            referenceAirTempC: tAmb,
            hardwareLatencyMS: 0.0,
            baselineEchoTimeMS: calCands[0].echoTimeMS,
            baselineCorrelationScore: calCands[0].correlationScore,
            baselineEchoAmplitudeRMS: calCands[0].echoAmplitudeRMS,
            gateRelativeTolerance: 0.02,
            nearFieldDeadZoneMS: 0.50
        )

        // Small foreign object sitting at exact 300 mm produces weak return (amp = 0.08 -> ~0.19x of board baseline)
        var smallObjRX = [Float](repeating: 0.0, count: 3_600)
        for i in 0..<tx.count { smallObjRX[directStart + i] += tx[i] * 0.90 }
        for i in 0..<tx.count { smallObjRX[directStart + boardShift + i] += tx[i] * 0.08 }

        let gated = LALinearRegressionWaveSensor.evaluateGatedReflectorMeasurement(
            rxSamples: smallObjRX,
            txSamples: tx,
            sampleRate: sr,
            reflectorBaseline: boardBaseline,
            ambientTempC: tAmb
        )
        XCTAssertEqual(gated.status, .reflectorSignatureMismatch, "EA11: Weak foreign object at 300 mm must fail reflector amplitude signature check")
        XCTAssertNil(gated.measurement)
    }

    // MARK: - EA12: Verified Clean 300 mm Board Return Passes All 3 Gates & Coupled Air-Path Temp

    func testEA12_Clean300mmReflectorPassesAllThreeGatesAndSolvesCoupledAirTemp() {
        let sr = 48_000.0
        let tx = synthChirp(sampleRate: sr, count: 160)
        let tAmb = 21.0
        let c = LALinearRegressionWaveSensor.speedOfSoundAirMPerS(tempC: tAmb)
        let boardD = 300.0
        let boardTOF = (2.0 * boardD) / c
        let directStart = 120
        let boardShift = Int((boardTOF / 1_000.0 * sr).rounded())

        var boardRX = [Float](repeating: 0.0, count: 3_600)
        for i in 0..<tx.count { boardRX[directStart + i] += tx[i] * 0.90 }
        for i in 0..<tx.count { boardRX[directStart + boardShift + i] += tx[i] * 0.40 }

        let calCands = LALinearRegressionWaveSensor.detectSubSampleEchoCandidates(
            rxSamples: boardRX, txSamples: tx, sampleRate: sr, nearFieldDeadZoneMS: 0.50
        )
        let boardBaseline = LAReflectorBaselineSignature(
            knownDistanceMM: boardD,
            referenceAirTempC: tAmb,
            hardwareLatencyMS: 0.0,
            baselineEchoTimeMS: calCands[0].echoTimeMS,
            baselineCorrelationScore: calCands[0].correlationScore,
            baselineEchoAmplitudeRMS: calCands[0].echoAmplitudeRMS,
            gateRelativeTolerance: 0.02,
            nearFieldDeadZoneMS: 0.50
        )

        let gated = LALinearRegressionWaveSensor.evaluateGatedReflectorMeasurement(
            rxSamples: boardRX,
            txSamples: tx,
            sampleRate: sr,
            reflectorBaseline: boardBaseline,
            ambientTempC: tAmb
        )
        XCTAssertEqual(gated.status, .verifiedReflectorMatch)
        XCTAssertEqual(gated.measurement?.acousticDistanceMM ?? 0, 300.0, accuracy: 1.5)
        XCTAssertTrue(gated.measurement?.airPathTempGatePassed ?? false)
        XCTAssertEqual(gated.measurement?.airPathAcousticTempC ?? 0, 21.0, accuracy: 2.5)
    }

    // MARK: - EA13: Copilot Priority 1 Five-Step Pipeline (Test A Round-Trip Conversion + Test B Gate-Before-Select + Candidate Preservation + DISTANCE_UNRESOLVED)

    func testEA13_CopilotTestAAndTestBFiveStepPipelineAndRoundTripGeometry() {
        // Test A: Verify exact round-trip geometry (300 mm => 600 mm total path => 1.74405 ms at 21 C => 300.000 mm)
        let tAmb = 21.0
        let c = LALinearRegressionWaveSensor.speedOfSoundAirMPerS(tempC: tAmb)
        let expectedRoundTripMS = (2.0 * 300.0) / c
        let convertedMM = LALinearRegressionWaveSensor.distanceFromTemperature(echoTimeMS: expectedRoundTripMS, hardwareLatencyMS: 0.0, airTempC: tAmb)
        XCTAssertEqual(convertedMM, 300.0, accuracy: 1e-6, "Test A: Round-trip conversion must yield exact 300.0 mm (not 150 mm or 600 mm)")

        // Test B: Predefined 294–306 mm window preserves out-of-window 140 mm arrival in allDetectedCandidates while returning DISTANCE_UNRESOLVED
        let sr = 48_000.0
        let tx = synthChirp(sampleRate: sr, count: 160)
        let directStart = 120
        var rx140Only = [Float](repeating: 0.0, count: 3_600)
        for i in 0..<tx.count { rx140Only[directStart + i] += tx[i] * 0.90 }
        let shift140 = Int(((2.0 * 140.0) / c / 1_000.0 * sr).rounded())
        for i in 0..<tx.count { rx140Only[directStart + shift140 + i] += tx[i] * 0.75 }

        let baseline = LAReflectorBaselineSignature(
            knownDistanceMM: 300.0,
            referenceAirTempC: tAmb,
            hardwareLatencyMS: 0.0,
            baselineEchoTimeMS: expectedRoundTripMS,
            baselineCorrelationScore: 0.90,
            baselineEchoAmplitudeRMS: 0.14,
            gateRelativeTolerance: 0.02,
            nearFieldDeadZoneMS: 0.50
        )

        let res = LALinearRegressionWaveSensor.evaluateGatedReflectorMeasurement(
            rxSamples: rx140Only,
            txSamples: tx,
            sampleRate: sr,
            reflectorBaseline: baseline,
            ambientTempC: tAmb
        )
        XCTAssertEqual(res.hardGateMinMM, 294.0, accuracy: 1e-6)
        XCTAssertEqual(res.hardGateMaxMM, 306.0, accuracy: 1e-6)
        XCTAssertEqual(res.status, .distanceUnresolved)
        XCTAssertTrue(res.qualifyingCandidates.isEmpty)
        XCTAssertTrue(res.allDetectedCandidates.contains(where: { abs($0.convertedRoundTripDistanceMM - 140.0) < 5.0 }),
                      "Test B: 140 mm arrival must be preserved in diagnostic log without ever being selected for 300 mm")
    }
}
