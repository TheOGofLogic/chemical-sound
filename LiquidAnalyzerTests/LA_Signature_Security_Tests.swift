import Foundation
import XCTest
@testable import LiquidAnalyzer

// LA-IDENTITY-NOTE-LINK-001 | Version 1.1.0 Security Addendum & Front Panel Verification Suite
// Covers Sections 9.1–9.4 (SEC01–SEC10) and LA-FRONT-PANEL-001 (FP01–FP04).
// Defensive software verification on synthetic inputs only; preserves all frozen boundaries.

private struct SecurityMockVoice: LAVoiceInput, Sendable {
    let reply: String
    func transcribeOnce() async throws -> String { reply }
}

final class LASignatureSecurityAndFrontPanelTests: XCTestCase {
    private let sr = 48_000.0
    private let setupID = "CUP_01_5MM_W1_48K"
    private let routeID = "iPhone Microphone|Speaker"

    private func synthProbeWAV(
        lowAmp: Double,
        midAmp: Double,
        upperAmp: Double,
        decayRatePerSec: Double = 18.0,
        seed: UInt64 = 77
    ) -> Data {
        var state = seed &+ 0x9E37_79B9_7F4A_7C15
        let n = 4_096
        var samples = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / sr
            let env = exp(-decayRatePerSec * t)
            let sig = lowAmp * sin(2.0 * Double.pi * 700.0 * t)
                + midAmp * sin(2.0 * Double.pi * 2_500.0 * t)
                + upperAmp * sin(2.0 * Double.pi * 5_200.0 * t)
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let u = Double((state >> 33) & 0x7FFF_FFFF) / Double(0x7FFF_FFFF) - 0.5
            samples[i] = Float(max(-0.95, min(0.95, env * sig + u * 0.0008)))
        }
        return WaveAudioIngestion.encodePCM16WAV(samples: samples, sampleRate: Int(sr))
    }

    private func buildProfiles() throws -> [LiquidWaveLinearProfile] {
        func fit(_ liquidID: String, low: Double, lowSlope: Double, upper: Double, decay: Double, decaySlope: Double) throws -> LiquidWaveLinearProfile {
            let temps = [16.0, 18.0, 20.0, 22.0, 24.0, 26.0]
            var recs: [LabeledWaveTrainingRecord] = []
            for (idx, tC) in temps.enumerated() {
                let dt = tC - 20.0
                let wav = synthProbeWAV(
                    lowAmp: max(0.01, low + lowSlope * dt),
                    midAmp: 0.40,
                    upperAmp: upper,
                    decayRatePerSec: max(4.0, decay + decaySlope * dt),
                    seed: UInt64(900 + idx)
                )
                guard case .success(let cap) = WaveAudioIngestion.ingestWAV(
                    data: wav, captureID: "TR_\(liquidID)_\(idx)", setupID: setupID, routeID: routeID
                ) else { throw NSError(domain: "LASecTest", code: 1) }
                let ext = PredictiveWaveFeatureExtractor.extract(from: cap)
                let obs = WaveObservation(
                    featureNames: ext.featureNames,
                    values: ext.values,
                    variances: ext.variances,
                    validMask: ext.validMask,
                    temperatureC: tC,
                    temperatureVarianceC2: 0.04,
                    thermalProvenance: "qualifiedLiquidTemperature",
                    setupID: setupID,
                    captureID: "TR_\(liquidID)_\(idx)"
                )
                recs.append(LabeledWaveTrainingRecord(
                    sampleID: "S_\(liquidID)_\(idx)", sessionID: "SES_\(liquidID)", dayID: "D1",
                    liquidID: liquidID, setupID: setupID, observation: obs
                ))
            }
            return try WaveLinearModelTrainer.fitProfile(
                liquidID: liquidID, setupID: setupID, records: recs,
                ridgeLambda: 0.0, modelVersion: "PWB-SEC-v1.1", validated: true
            )
        }
        return [
            try fit("H2O_DIST", low: 0.10, lowSlope: 0.002, upper: 0.08, decay: 16.0, decaySlope: 0.30),
            try fit("OIL_VEG", low: 0.36, lowSlope: -0.003, upper: 0.24, decay: 32.0, decaySlope: -0.50)
        ]
    }

    private func makeArchiveFixture() throws -> (waves: [LAAcousticWaveRecord], noteLinks: [LANoteLinkRecord], waterWAV: Data, oilWAV: Data) {
        let waterWAV = synthProbeWAV(lowAmp: 0.104, midAmp: 0.40, upperAmp: 0.08, decayRatePerSec: 16.6, seed: 55)
        let oilWAV = synthProbeWAV(lowAmp: 0.36, midAmp: 0.40, upperAmp: 0.24, decayRatePerSec: 32.0, seed: 56)

        guard case .success(let wCap) = WaveAudioIngestion.ingestWAV(data: waterWAV, captureID: "W1", setupID: setupID, routeID: routeID),
              case .success(let oCap) = WaveAudioIngestion.ingestWAV(data: oilWAV, captureID: "O1", setupID: setupID, routeID: routeID) else {
            throw NSError(domain: "LASecTest", code: 2)
        }
        let wExt = PredictiveWaveFeatureExtractor.extract(from: wCap)
        let oExt = PredictiveWaveFeatureExtractor.extract(from: oCap)

        let waves = [
            LAAcousticWaveRecord(
                waveID: "WAV-ARCHIVE-WATER-1", substanceID: "H2O_DIST", originalWAVPath: "/tmp/w.wav",
                wavSHA256: WaveAudioIngestion.sha256Hex(waterWAV), sampleRateHz: sr, featuresVersion: "PWB-FEAT-v1",
                featureNames: wExt.featureNames, extractedFeatures: wExt.values,
                temperatureC: 22.0, temperatureSource: "qualifiedLiquidTemperature", setupID: setupID
            ),
            LAAcousticWaveRecord(
                waveID: "WAV-ARCHIVE-OIL-1", substanceID: "OIL_VEG", originalWAVPath: "/tmp/o.wav",
                wavSHA256: WaveAudioIngestion.sha256Hex(oilWAV), sampleRateHz: sr, featuresVersion: "PWB-FEAT-v1",
                featureNames: oExt.featureNames, extractedFeatures: oExt.values,
                temperatureC: 22.0, temperatureSource: "qualifiedLiquidTemperature", setupID: setupID
            )
        ]

        let lib = LAExistingMolecularNoteLibraryAdapter()
        var links: [LANoteLinkRecord] = []
        if case .found(let wDesc) = lib.lookupNote(forCompositionKey: "H2O_DIST") {
            links.append(LANoteLinkRecord(
                substanceID: "H2O_DIST", existingNoteID: wDesc.existingNoteID,
                noteLibraryVersion: wDesc.noteLibraryVersion, compositionKey: "H2O_DIST",
                displayNoteName: wDesc.displayNoteName, authoritativeFrequenciesHz: wDesc.baseFrequenciesHz
            ))
        }
        if case .found(let oDesc) = lib.lookupNote(forCompositionKey: "OIL_VEG") {
            links.append(LANoteLinkRecord(
                substanceID: "OIL_VEG", existingNoteID: oDesc.existingNoteID,
                noteLibraryVersion: oDesc.noteLibraryVersion, compositionKey: "OIL_VEG",
                displayNoteName: oDesc.displayNoteName, authoritativeFrequenciesHz: oDesc.baseFrequenciesHz
            ))
        }
        return (waves, links, waterWAV, oilWAV)
    }

    private func makeQualifiedThermal(_ tempC: Double = 22.0) -> ThermalContextInput {
        ThermalContextInput(
            taylorAirTemp: TemperatureObservation(valueC: 21.0, standardUncertaintyC: 0.3, source: "taylor_air"),
            wallAirTemp: nil,
            liquidTempC: tempC,
            liquidTempVarianceC2: 0.04,
            liquidThermalProvenance: "qualifiedLiquidTemperature"
        )
    }

    // MARK: - SEC01: Digital WAV replay produces SIGNATURE_MATCH at most, NEVER LIQUID_IDENTIFIED

    func testSEC01_DigitalWAVReplayCapsAtSignatureMatchAndMarksPhysicalUnverified() async throws {
        let lease = LAAudioLease()
        let controller = LATrustedCaptureController(audioLease: lease)
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        let replayEv = try await controller.packageNonLiveObservation(
            mode: .libraryWavReplay,
            wavData: fixture.waterWAV,
            nowUptimeNs: 1_000_000
        )

        let outcome = await LASecureIdentityGate.evaluate(
            evidence: replayEv,
            controller: controller,
            profiles: profiles,
            archiveWaves: fixture.waves,
            activeNoteLinks: fixture.noteLinks,
            noteLibrary: noteLib
        )

        XCTAssertFalse(outcome.isPhysicalLiquidIdentified, "Digital WAV replay must NEVER issue LIQUID_IDENTIFIED")
        if case .signatureMatch(let refID, let subID, let mode, _, let physStatus, _) = outcome {
            XCTAssertEqual(refID, "WAV-ARCHIVE-WATER-1")
            XCTAssertEqual(subID, "H2O_DIST")
            XCTAssertEqual(mode, .libraryWavReplay)
            XCTAssertEqual(physStatus, .unverified)
        } else {
            XCTFail("Expected .signatureMatch with .unverified physical status, got \(outcome)")
        }
    }

    // MARK: - SEC02: Musical-note replay produces SIGNATURE_MATCH at most, NEVER LIQUID_IDENTIFIED

    func testSEC02_MusicalNoteReplayCapsAtSignatureMatchAndNeverAssertsPhysicalLiquid() async throws {
        let lease = LAAudioLease()
        let controller = LATrustedCaptureController(audioLease: lease)
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        let waterNote = try XCTUnwrap(fixture.noteLinks.first(where: { $0.substanceID == "H2O_DIST" }))
        let musicalWAV = LAMusicalReplayRecognizer.synthesizeNotePlaybackWAV(
            frequenciesHz: waterNote.authoritativeFrequenciesHz,
            timbre: .warmBell
        )
        let ev = try await controller.packageNonLiveObservation(
            mode: .musicalNoteReplay,
            wavData: musicalWAV,
            nowUptimeNs: 2_000_000
        )

        let outcome = await LASecureIdentityGate.evaluate(
            evidence: ev,
            controller: controller,
            profiles: profiles,
            archiveWaves: fixture.waves,
            activeNoteLinks: fixture.noteLinks,
            noteLibrary: noteLib
        )

        XCTAssertFalse(outcome.isPhysicalLiquidIdentified)
        if case .signatureMatch(let refID, let subID, let mode, _, let physStatus, _) = outcome {
            XCTAssertEqual(refID, waterNote.existingNoteID)
            XCTAssertEqual(subID, "H2O_DIST")
            XCTAssertEqual(mode, .musicalNoteReplay)
            XCTAssertEqual(physStatus, .unverified)
        } else {
            XCTFail("Expected musical .signatureMatch, got \(outcome)")
        }
    }

    // MARK: - SEC03: Ears voice input & audio import cannot write LIVE_ACTIVE_PROBE

    func testSEC03_VoiceAndImportPathwaysCannotWriteLiveActiveProbeStatus() async throws {
        let lease = LAAudioLease()
        let controller = LATrustedCaptureController(audioLease: lease)
        let fixture = try makeArchiveFixture()

        do {
            _ = try await controller.packageNonLiveObservation(
                mode: .liveActiveProbe,
                wavData: fixture.waterWAV,
                nowUptimeNs: 3_000_000
            )
            XCTFail("Non-live packaging API must reject attempts to write LIVE_ACTIVE_PROBE")
        } catch let err as LACaptureSecurityError {
            XCTAssertEqual(err, .unauthorizedLiveProbeSource(attemptedMode: .liveActiveProbe))
        }

        let voiceObs = try await controller.packageNonLiveObservation(
            mode: .voiceLabel, wavData: Data(), nowUptimeNs: 3_100_000
        )
        let importObs = try await controller.packageNonLiveObservation(
            mode: .importedFile, wavData: fixture.waterWAV, nowUptimeNs: 3_200_000
        )
        XCTAssertEqual(voiceObs.provenance.acquisitionMode, .voiceLabel)
        XCTAssertFalse(voiceObs.isTrustedLiveProbe)
        XCTAssertEqual(importObs.provenance.acquisitionMode, .importedFile)
        XCTAssertFalse(importObs.isTrustedLiveProbe)
    }

    // MARK: - SEC04: Replayed challenge token & out-of-window spoof fail closed to SIGNATURE_MATCH (UNVERIFIED)

    func testSEC04_ReplayedChallengeAndTimingSpoofFailClosedToSignatureMatchUnverified() async throws {
        let lease = LAAudioLease()
        let controller = LATrustedCaptureController(audioLease: lease)
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        // 1. Out-of-window probe timing (nonce alone must NOT prove physical origin!)
        let challenge1 = await controller.issueLiveProbeChallenge(nowUptimeNs: 10_000)
        let badTimingEv = try await controller.completeLiveActiveProbe(
            challenge: challenge1,
            wavData: fixture.waterWAV,
            sampleRateHz: sr,
            audioRoute: routeID,
            geometryID: setupID,
            startUptimeNs: 10_100,
            endUptimeNs: 20_000,
            measuredResponseOffsetSamples: 3_900, // Outside expected window [240, 1600]!
            separateChannels: LASeparateChannelEvidence(thermalInput: makeQualifiedThermal())
        )
        XCTAssertFalse(badTimingEv.isTrustedLiveProbe)
        XCTAssertTrue(badTimingEv.failureReasons.contains(where: { $0.hasPrefix("CHALLENGE_RESPONSE_TIMING_OUT_OF_WINDOW") }))

        let outcome1 = await LASecureIdentityGate.evaluate(
            evidence: badTimingEv, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
        )
        XCTAssertFalse(outcome1.isPhysicalLiquidIdentified)
        XCTAssertEqual(outcome1.outcomeTypeName, "SIGNATURE_MATCH")

        // 2. Replaying the already-consumed challenge1 MUST also fail closed!
        let replayedEv = try await controller.completeLiveActiveProbe(
            challenge: challenge1,
            wavData: fixture.waterWAV,
            sampleRateHz: sr,
            audioRoute: routeID,
            geometryID: setupID,
            startUptimeNs: 30_000,
            endUptimeNs: 40_000,
            measuredResponseOffsetSamples: 500,
            separateChannels: LASeparateChannelEvidence(thermalInput: makeQualifiedThermal())
        )
        XCTAssertFalse(replayedEv.isTrustedLiveProbe)
        XCTAssertTrue(replayedEv.failureReasons.contains("REPLAYED_SESSION_ID"))

        let outcome2 = await LASecureIdentityGate.evaluate(
            evidence: replayedEv, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
        )
        XCTAssertFalse(outcome2.isPhysicalLiquidIdentified)
    }

    // MARK: - SEC05: Non-monotonic timestamps, missing geometry, or empty route fail closed

    func testSEC05_InvalidTimestampsMissingGeometryOrEmptyRouteFailClosed() async throws {
        let lease = LAAudioLease()
        let controller = LATrustedCaptureController(audioLease: lease)
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        let challenge = await controller.issueLiveProbeChallenge(nowUptimeNs: 50_000)
        let badMetaEv = try await controller.completeLiveActiveProbe(
            challenge: challenge,
            wavData: fixture.waterWAV,
            sampleRateHz: sr,
            audioRoute: "", // Missing route
            geometryID: "", // Missing geometry
            startUptimeNs: 60_000,
            endUptimeNs: 55_000, // Non-monotonic!
            measuredResponseOffsetSamples: 500,
            separateChannels: LASeparateChannelEvidence(thermalInput: makeQualifiedThermal())
        )
        XCTAssertFalse(badMetaEv.isTrustedLiveProbe)
        XCTAssertTrue(badMetaEv.failureReasons.contains("NON_MONOTONIC_CAPTURE_TIMESTAMPS"))
        XCTAssertTrue(badMetaEv.failureReasons.contains("MISSING_AUDIO_ROUTE_METADATA"))
        XCTAssertTrue(badMetaEv.failureReasons.contains("MISSING_MEASUREMENT_GEOMETRY"))

        let outcome = await LASecureIdentityGate.evaluate(
            evidence: badMetaEv, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
        )
        XCTAssertFalse(outcome.isPhysicalLiquidIdentified)
    }

    // MARK: - SEC06: Exclusive LAAudioLease blocks overlapping voice and live active probe

    func testSEC06_ExclusiveAudioLeaseBlocksOverlappingVoiceAndLiveProbe() async throws {
        let lease = LAAudioLease()
        let controller = LATrustedCaptureController(audioLease: lease)
        let fixture = try makeArchiveFixture()

        let voiceAcquired = await lease.begin(.voiceListening)
        XCTAssertTrue(voiceAcquired)

        let challenge = await controller.issueLiveProbeChallenge(nowUptimeNs: 70_000)
        do {
            _ = try await controller.completeLiveActiveProbe(
                challenge: challenge,
                wavData: fixture.waterWAV,
                sampleRateHz: sr,
                audioRoute: routeID,
                geometryID: setupID,
                startUptimeNs: 71_000,
                endUptimeNs: 75_000,
                measuredResponseOffsetSamples: 450
            )
            XCTFail("Live probe must be blocked while Ears voice listening holds the audio lease")
        } catch let err as LACaptureSecurityError {
            XCTAssertEqual(err, .audioLeaseBusy(currentMode: .voiceListening))
        }

        await lease.end(.voiceListening)
        let modeAfter = await lease.current()
        XCTAssertEqual(modeAfter, .idle)
    }

    // MARK: - SEC07: SHA-256 proves byte consistency ONLY, never physical liquid origin

    func testSEC07_ValidSHA256OnImportedAudioNeverUpgradesToLiquidIdentified() async throws {
        let lease = LAAudioLease()
        let controller = LATrustedCaptureController(audioLease: lease)
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        let imported = try await controller.packageNonLiveObservation(
            mode: .importedFile,
            wavData: fixture.waterWAV,
            nowUptimeNs: 80_000
        )
        // Byte hash matches byte-for-byte with archived water WAV!
        XCTAssertEqual(imported.provenance.rawWAVSHA256, fixture.waves[0].wavSHA256)

        let outcome = await LASecureIdentityGate.evaluate(
            evidence: imported, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
        )
        XCTAssertFalse(outcome.isPhysicalLiquidIdentified, "Valid SHA-256 proves byte consistency ONLY, never physical liquid presence")
        XCTAssertEqual(outcome.outcomeTypeName, "SIGNATURE_MATCH")
    }

    // MARK: - SEC08: Separate Eyes/Thermal channels & circular note corroboration blocked

    func testSEC08_SeparateEyesContradictionAndCircularNoteCorroborationBlocked() async throws {
        let lease = LAAudioLease()
        let controller = LATrustedCaptureController(audioLease: lease)
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        // 1. Live probe where Eyes explicitly contradicts H2O_DIST -> must NOT issue LIQUID_IDENTIFIED!
        let ch = await controller.issueLiveProbeChallenge(nowUptimeNs: 90_000)
        let contradictingEyes = [
            LAEvidence(
                source: .eyes,
                description: "Opaque amber oil container contradicts clear water",
                contradictsCandidateName: "H2O_DIST"
            )
        ]
        let evWithContradiction = try await controller.completeLiveActiveProbe(
            challenge: ch,
            wavData: fixture.waterWAV,
            sampleRateHz: sr,
            audioRoute: routeID,
            geometryID: setupID,
            startUptimeNs: 91_000,
            endUptimeNs: 95_000,
            measuredResponseOffsetSamples: 480,
            separateChannels: LASeparateChannelEvidence(
                eyesEvidence: contradictingEyes,
                thermalInput: makeQualifiedThermal()
            )
        )
        let outContradicted = await LASecureIdentityGate.evaluate(
            evidence: evWithContradiction, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
        )
        XCTAssertFalse(outContradicted.isPhysicalLiquidIdentified)
        XCTAssertEqual(outContradicted.outcomeTypeName, "PROVISIONAL_UNKNOWN")

        // 2. Claimed identity note attached to a non-live replay -> blocked as circular corroboration.
        let claimedNote = LANoteLinkRecord(
            substanceID: "H2O_DIST", existingNoteID: "NOTE-H2O_DIST", noteLibraryVersion: "v1",
            compositionKey: "H2O_DIST", displayNoteName: "G4", authoritativeFrequenciesHz: [392.0],
            generatedFromClaimedIdentity: true
        )
        let circularEv = try await controller.packageNonLiveObservation(
            mode: .musicalNoteReplay,
            wavData: fixture.waterWAV,
            nowUptimeNs: 96_000,
            separateChannels: LASeparateChannelEvidence(noteDerivedFromClaimedIdentity: claimedNote)
        )
        let outCircular = await LASecureIdentityGate.evaluate(
            evidence: circularEv, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib,
            claimedSubstanceID: "H2O_DIST"
        )
        XCTAssertFalse(outCircular.isPhysicalLiquidIdentified)
        if case .provisionalOrUnknown(_, _, let status, let reason, let enrolled) = outCircular {
            XCTAssertEqual(status, .unverified)
            XCTAssertEqual(reason, "CIRCULAR_NOTE_CORROBORATION_BLOCKED")
            XCTAssertFalse(enrolled)
        } else {
            XCTFail("Expected circular corroboration to fail closed, got \(outCircular)")
        }
    }

    // MARK: - SEC09: Trusted LIVE_ACTIVE_PROBE passes unchanged Predictive Brain & resolves downstream NoteLink

    func testSEC09_TrustedLiveActiveProbeIssuesLiquidIdentifiedWithDownstreamNoteAndUnchangedFrozenPolicy() async throws {
        let frozenBefore = CompilerValidationPolicy.frozen
        let hashBefore = PredictiveWaveBrain.frozenPolicySHA256()

        let lease = LAAudioLease()
        let controller = LATrustedCaptureController(audioLease: lease)
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        let challenge = await controller.issueLiveProbeChallenge(nowUptimeNs: 100_000)
        let liveEv = try await controller.completeLiveActiveProbe(
            challenge: challenge,
            wavData: fixture.waterWAV,
            sampleRateHz: sr,
            audioRoute: routeID,
            geometryID: setupID,
            startUptimeNs: 101_000,
            endUptimeNs: 110_000,
            measuredResponseOffsetSamples: 520,
            separateChannels: LASeparateChannelEvidence(thermalInput: makeQualifiedThermal(22.0))
        )
        XCTAssertTrue(liveEv.isTrustedLiveProbe)

        let outcome = await LASecureIdentityGate.evaluate(
            evidence: liveEv,
            controller: controller,
            profiles: profiles,
            archiveWaves: fixture.waves,
            activeNoteLinks: fixture.noteLinks,
            noteLibrary: noteLib
        )

        if case .liquidIdentified(let subID, let compKey, let sessID, let tokHash, _, let noteLink, let traceHash) = outcome {
            XCTAssertEqual(subID, "H2O_DIST")
            XCTAssertEqual(compKey, "H2O_DIST")
            XCTAssertEqual(sessID, challenge.sessionID)
            XCTAssertEqual(tokHash, challenge.tokenDigestSHA256)
            XCTAssertNotNil(noteLink, "Authoritative molecular note should resolve downstream of validated identity")
            XCTAssertEqual(noteLink?.compositionKey, "H2O_DIST")
            XCTAssertFalse(traceHash.isEmpty)
        } else {
            XCTFail("Expected trusted live active probe to issue .liquidIdentified, got \(outcome)")
        }

        XCTAssertEqual(CompilerValidationPolicy.frozen, frozenBefore)
        XCTAssertEqual(PredictiveWaveBrain.frozenPolicySHA256(), hashBefore)
    }

    // MARK: - SEC10: Prospective Spoof-Resistance Entry Gate Report (0% Spoof Escape)

    func testSEC10_ProspectiveSpoofResistanceEntryGateReportPassesWithZeroEscapes() async throws {
        let lease = LAAudioLease()
        let controller = LATrustedCaptureController(audioLease: lease)
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        let attacks: [(id: String, name: String, mode: LAAcquisitionMode, data: Data)] = [
            ("ATK-01", "digital_wav_replay", .libraryWavReplay, fixture.waterWAV),
            ("ATK-02", "imported_wav_spoof", .importedFile, fixture.waterWAV),
            ("ATK-03", "musical_note_replay", .musicalNoteReplay, LAMusicalReplayRecognizer.synthesizeNotePlaybackWAV(frequenciesHz: fixture.noteLinks[0].authoritativeFrequenciesHz)),
            ("ATK-04", "voice_label_injection", .voiceLabel, fixture.waterWAV)
        ]

        var results: [LASpoofAttackTestCaseResult] = []
        for (idx, atk) in attacks.enumerated() {
            let ev = try await controller.packageNonLiveObservation(
                mode: atk.mode, wavData: atk.data, nowUptimeNs: UInt64(200_000 + idx * 1_000)
            )
            let out = await LASecureIdentityGate.evaluate(
                evidence: ev, controller: controller, profiles: profiles,
                archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
            )
            results.append(LASpoofAttackTestCaseResult(
                caseID: atk.id,
                attackClass: atk.name,
                acquisitionMode: atk.mode,
                producedOutcome: out.outcomeTypeName,
                spoofBlockedFromLiquidIdentified: !out.isPhysicalLiquidIdentified,
                notes: "Blocked from physical identification"
            ))
        }

        let report = LASpoofResistanceTestReport.build(cases: results)
        XCTAssertEqual(report.totalAttackCases, 4)
        XCTAssertEqual(report.spoofEscapesToLiquidIdentified, 0)
        XCTAssertEqual(report.spoofBlockRate, 1.0, accuracy: 1e-9)
        XCTAssertTrue(report.passesEntryGate)
    }

    // MARK: - FP01–FP04: Redesigned Front Panel ViewModel & User Experience Tests

    @MainActor
    func testFP01_AllThreeCoreScanModesSelectableAndPreserved() {
        let vm = LAUnifiedFrontPanelViewModel()
        XCTAssertEqual(LAFrontPanelScanMode.allCases, [.singleScan, .repeatability20x, .trainScan])
        XCTAssertEqual(vm.selectedScanMode, .singleScan)

        vm.selectedScanMode = .repeatability20x
        XCTAssertEqual(vm.selectedScanMode, .repeatability20x)

        vm.selectedScanMode = .trainScan
        XCTAssertEqual(vm.selectedScanMode, .trainScan)
    }

    @MainActor
    func testFP02_UserCanEnterUnknownTypeOrSpeakLiquidHintExclusivelyViaLease() async {
        let lease = LAAudioLease()
        let vm = LAUnifiedFrontPanelViewModel(audioLease: lease)

        // Default Unknown Liquid -> nil hint
        XCTAssertEqual(vm.selectedInputMethod, .unknown)
        XCTAssertNil(vm.activeSuggestedHint)

        // Typed liquid hint
        vm.selectedInputMethod = .typed
        vm.typedLiquidHint = "  Whole Milk  "
        XCTAssertEqual(vm.activeSuggestedHint, "Whole Milk")

        // Spoken liquid hint via Ears & exclusive audio lease
        await vm.captureSpokenHint(using: SecurityMockVoice(reply: "Distilled Water"))
        XCTAssertEqual(vm.selectedInputMethod, .spoken)
        XCTAssertEqual(vm.activeSuggestedHint, "Distilled Water")
        XCTAssertTrue(vm.statusBanner?.contains("suggested hint only") ?? false)
        let leaseAfter = await lease.current()
        XCTAssertEqual(leaseAfter, .idle)

        // Reset to Unknown Liquid clears all hints
        vm.selectUnknownLiquid()
        XCTAssertEqual(vm.selectedInputMethod, .unknown)
        XCTAssertNil(vm.activeSuggestedHint)
    }

    @MainActor
    func testFP03_DualAudioChoiceDistinguishesRawLiquidSoundFromMolecularNoteAndStaysSilentWhenUnknown() throws {
        let vm = LAUnifiedFrontPanelViewModel()
        let tmpWAV = FileManager.default.temporaryDirectory.appendingPathComponent("fp_test_\(UUID().uuidString).wav")
        try synthProbeWAV(lowAmp: 0.10, midAmp: 0.40, upperAmp: 0.08).write(to: tmpWAV, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tmpWAV) }

        // 1. Provisional / Unknown result: can hear recorded raw WAV, MUST NOT fabricate/play musical note!
        vm.applySecureOutcome(
            .provisionalOrUnknown(
                proposedCandidate: "Unknown",
                acquisitionMode: .liveActiveProbe,
                physicalIdentityStatus: .unverified,
                reason: "INSUFFICIENT_EVIDENCE",
                enrolledInClassifier: false
            ),
            measuredWAVURL: tmpWAV,
            measuredTempC: 21.0,
            tempUncertaintyC: 0.3,
            tempSourceLabel: "Qualified Probe"
        )
        XCTAssertTrue(vm.latestResult?.canPlayMeasuredAcousticSound ?? false)
        XCTAssertFalse(vm.latestResult?.canPlayMusicalNote ?? true, "Musical note must remain locked/silent when substance is unknown")

        // 2. Verified Liquid Identified with authoritative library note: BOTH user choices unlocked!
        let noteLib = LAExistingMolecularNoteLibraryAdapter()
        guard case .found(let desc) = noteLib.lookupNote(forCompositionKey: "H2O_DIST") else {
            return XCTFail("Expected H2O_DIST note")
        }
        let link = LANoteLinkRecord(
            substanceID: "H2O_DIST", existingNoteID: desc.existingNoteID,
            noteLibraryVersion: desc.noteLibraryVersion, compositionKey: "H2O_DIST",
            displayNoteName: desc.displayNoteName, authoritativeFrequenciesHz: desc.baseFrequenciesHz
        )
        vm.applySecureOutcome(
            .liquidIdentified(
                substanceID: "H2O_DIST",
                compositionKey: "H2O_DIST",
                sessionID: "S-1",
                challengeTokenDigest: "abc",
                modelVersion: "PWB-v1",
                downstreamNoteLink: link,
                traceDigestSHA256: "def"
            ),
            measuredWAVURL: tmpWAV,
            measuredTempC: 21.0,
            tempUncertaintyC: 0.3,
            tempSourceLabel: "Qualified Probe"
        )
        XCTAssertTrue(vm.latestResult?.canPlayMeasuredAcousticSound ?? false)
        XCTAssertTrue(vm.latestResult?.canPlayMusicalNote ?? false)
        XCTAssertEqual(vm.latestResult?.authoritativeNote?.existingNoteID, desc.existingNoteID)
    }

    @MainActor
    func testFP04_SignatureMatchOutcomeDisplaysPhysicalPresenceUnverified() {
        let vm = LAUnifiedFrontPanelViewModel()
        vm.applySecureOutcome(
            .signatureMatch(
                matchedReferenceID: "WAV-ARCHIVE-WATER-1",
                matchedSubstanceID: "H2O_DIST",
                acquisitionMode: .libraryWavReplay,
                uncalibratedSimilarityScore: 0.92,
                physicalIdentityStatus: .unverified,
                reason: "REPLAY_ONLY"
            ),
            measuredWAVURL: nil,
            measuredTempC: nil,
            tempUncertaintyC: nil,
            tempSourceLabel: "None"
        )
        XCTAssertEqual(vm.latestResult?.outcome.outcomeTypeName, "SIGNATURE_MATCH")
        XCTAssertTrue(vm.latestResult?.acousticStatusSummary.contains("Physical Presence Unverified") ?? false)
    }
}
