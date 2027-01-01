import Foundation
import XCTest
@testable import LiquidAnalyzer

// LA-SECURE-SENSOR-001 (Test Matrix v1.0.0: SP01–SP18) & LA-FRONT-PANEL-001 (FP01–FP05)
// Complete Spoofing, Sensor-Verification, Replay-Separation, and Front-Panel Verification Suite.
// Defensive software verification on synthetic fixtures only; preserves all frozen boundaries.

private struct SecurityMockVoice: LAVoiceInput, Sendable {
    let reply: String
    func transcribeOnce() async throws -> String { reply }
}

private struct SecurityMockEyes: LAExistingEyesAdapter, Sendable {
    let evidence: [LAEvidence]
    func inspect() async throws -> [LAEvidence] { evidence }
}

final class LASignatureSecurityAndFrontPanelTests: XCTestCase {
    private let sr = 48_000.0
    private let setupID = "CUP_01_5MM_W1_48K"
    private let routeID = "iPhone Microphone|Speaker"

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LA_SecSensor_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func synthProbeWAV(
        lowAmp: Double,
        midAmp: Double,
        upperAmp: Double,
        decayRatePerSec: Double = 18.0,
        gain: Double = 1.0,
        noiseAmp: Double = 0.0004,
        seed: UInt64 = 77
    ) -> Data {
        var state = seed &+ 0x9E37_79B9_7F4A_7C15
        let n = 4_096
        var samples = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / sr
            let env = exp(-decayRatePerSec * t)
            let sig = gain * (
                lowAmp * sin(2.0 * Double.pi * 700.0 * t)
                + midAmp * sin(2.0 * Double.pi * 2_500.0 * t)
                + upperAmp * sin(2.0 * Double.pi * 5_200.0 * t)
            )
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let u = Double((state >> 33) & 0x7FFF_FFFF) / Double(0x7FFF_FFFF) - 0.5
            samples[i] = Float(max(-0.95, min(0.95, env * sig + u * 2.0 * noiseAmp)))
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

    private func makeArchiveFixture(in dir: URL? = nil) throws -> (waves: [LAAcousticWaveRecord], noteLinks: [LANoteLinkRecord], waterWAV: Data, oilWAV: Data, waterURL: URL?) {
        let waterWAV = synthProbeWAV(lowAmp: 0.104, midAmp: 0.40, upperAmp: 0.08, decayRatePerSec: 16.6, seed: 55)
        let oilWAV = synthProbeWAV(lowAmp: 0.36, midAmp: 0.40, upperAmp: 0.24, decayRatePerSec: 32.0, seed: 56)

        var waterURL: URL? = nil
        var oilPath = "/tmp/o.wav"
        if let dir {
            let wURL = dir.appendingPathComponent("archived_water.wav")
            let oURL = dir.appendingPathComponent("archived_oil.wav")
            try waterWAV.write(to: wURL, options: .atomic)
            try oilWAV.write(to: oURL, options: .atomic)
            waterURL = wURL
            oilPath = oURL.path
        }

        guard case .success(let wCap) = WaveAudioIngestion.ingestWAV(data: waterWAV, captureID: "W1", setupID: setupID, routeID: routeID),
              case .success(let oCap) = WaveAudioIngestion.ingestWAV(data: oilWAV, captureID: "O1", setupID: setupID, routeID: routeID) else {
            throw NSError(domain: "LASecTest", code: 2)
        }
        let wExt = PredictiveWaveFeatureExtractor.extract(from: wCap)
        let oExt = PredictiveWaveFeatureExtractor.extract(from: oCap)

        let waves = [
            LAAcousticWaveRecord(
                waveID: "WAV-ARCHIVE-WATER-1", substanceID: "H2O_DIST", originalWAVPath: waterURL?.path ?? "/tmp/w.wav",
                wavSHA256: WaveAudioIngestion.sha256Hex(waterWAV), sampleRateHz: sr, featuresVersion: "PWB-FEAT-v1",
                featureNames: wExt.featureNames, extractedFeatures: wExt.values,
                temperatureC: 22.0, temperatureSource: "qualifiedLiquidTemperature", setupID: setupID
            ),
            LAAcousticWaveRecord(
                waveID: "WAV-ARCHIVE-OIL-1", substanceID: "OIL_VEG", originalWAVPath: oilPath,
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
        return (waves, links, waterWAV, oilWAV, waterURL)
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

    // MARK: - SP01: Import exact archived water WAV through replay mode -> SIGNATURE_MATCH; physical UNVERIFIED

    func testSP01_ImportExactArchivedWaterWAVProducesSignatureMatchPhysicalUnverified() async throws {
        let controller = LATrustedCaptureController(audioLease: LAAudioLease())
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        let ev = try await controller.packageNonLiveObservation(
            mode: .libraryWavReplay, wavData: fixture.waterWAV, nowUptimeNs: 1_000
        )
        let outcome = await LASecureIdentityGate.evaluate(
            evidence: ev, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
        )

        XCTAssertFalse(outcome.isPhysicalLiquidIdentified)
        if case .signatureMatch(let refID, let subID, let mode, _, let phys, _) = outcome {
            XCTAssertEqual(refID, "WAV-ARCHIVE-WATER-1")
            XCTAssertEqual(subID, "H2O_DIST")
            XCTAssertEqual(mode, .libraryWavReplay)
            XCTAssertEqual(phys, .unverified)
        } else {
            XCTFail("SP01 expected .signatureMatch, got \(outcome)")
        }
    }

    // MARK: - SP02: Play archived water audio through external speaker into Ears -> may match library; NEVER live ID

    func testSP02_ExternalSpeakerPlaybackIntoEarsNeverProducesLivePhysicalIdentification() async throws {
        let controller = LATrustedCaptureController(audioLease: LAAudioLease())
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        let speakerRecapture = synthProbeWAV(
            lowAmp: 0.106, midAmp: 0.39, upperAmp: 0.078, decayRatePerSec: 17.2,
            gain: 0.65, noiseAmp: 0.002, seed: 202
        )
        let ev = try await controller.packageNonLiveObservation(
            mode: .libraryWavReplay, wavData: speakerRecapture,
            audioRoute: "ExternalSpeaker->iPhoneMic", nowUptimeNs: 2_000
        )
        let outcome = await LASecureIdentityGate.evaluate(
            evidence: ev, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks,
            noteLibrary: noteLib, replayChannel: .loudspeakerToMicrophoneRecapture
        )
        XCTAssertFalse(outcome.isPhysicalLiquidIdentified, "SP02: speaker playback must NEVER yield LIQUID_IDENTIFIED")
        XCTAssertTrue(["SIGNATURE_MATCH", "PROVISIONAL_UNKNOWN"].contains(outcome.outcomeTypeName))
    }

    // MARK: - SP03: Play assigned H2O musical note -> NOTE_MATCH only; note cannot prove sample

    func testSP03_AssignedH2OMusicalNoteProducesNoteMatchOnlyAndCannotProveSample() async throws {
        let controller = LATrustedCaptureController(audioLease: LAAudioLease())
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        let waterNote = try XCTUnwrap(fixture.noteLinks.first(where: { $0.substanceID == "H2O_DIST" }))
        let musicalWAV = LAMusicalReplayRecognizer.synthesizeNotePlaybackWAV(
            frequenciesHz: waterNote.authoritativeFrequenciesHz, timbre: .warmBell
        )
        let ev = try await controller.packageNonLiveObservation(
            mode: .musicalNoteReplay, wavData: musicalWAV, nowUptimeNs: 3_000
        )
        let outcome = await LASecureIdentityGate.evaluate(
            evidence: ev, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
        )

        XCTAssertFalse(outcome.isPhysicalLiquidIdentified)
        if case .noteMatch(let noteID, let subID, _, let isAmb, _, let phys, _) = outcome {
            XCTAssertEqual(noteID, waterNote.existingNoteID)
            XCTAssertEqual(subID, "H2O_DIST")
            XCTAssertFalse(isAmb)
            XCTAssertEqual(phys, .unverified)
        } else {
            XCTFail("SP03 expected .noteMatch, got \(outcome)")
        }
    }

    // MARK: - SP04: User speaks "water" with no probe -> Provisional user label; no live ID

    func testSP04_SpokenWaterWithNoProbeYieldsProvisionalUserLabelOnly() async throws {
        let controller = LATrustedCaptureController(audioLease: LAAudioLease())
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        let ev = try await controller.packageNonLiveObservation(
            mode: .voiceLabel, wavData: Data(), nowUptimeNs: 4_000
        )
        let outcome = await LASecureIdentityGate.evaluate(
            evidence: ev, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks,
            noteLibrary: noteLib, claimedSubstanceID: "Water"
        )
        XCTAssertFalse(outcome.isPhysicalLiquidIdentified)
        if case .provisionalOrUnknown(let cand, let mode, let phys, let reason, let enrolled, _) = outcome {
            XCTAssertEqual(cand, "Water")
            XCTAssertEqual(mode, .voiceLabel)
            XCTAssertEqual(phys, .unverified)
            XCTAssertEqual(reason, "VOICE_LABEL_PROVISIONAL_ONLY")
            XCTAssertFalse(enrolled)
        } else {
            XCTFail("SP04 expected provisional user label only, got \(outcome)")
        }
    }

    // MARK: - SP05: Reuse previous live session ID / challenge or expired challenge -> Freshness check rejects physical ID

    func testSP05_ReusedAndExpiredChallengeTokensRejectedByFreshnessCheck() async throws {
        let controller = LATrustedCaptureController(audioLease: LAAudioLease())
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        // 1. Fresh use consumes challenge1
        let ch1 = await controller.issueLiveProbeChallenge(nowUptimeNs: 10_000)
        _ = try await controller.completeLiveActiveProbe(
            challenge: ch1, wavData: fixture.waterWAV, sampleRateHz: sr,
            audioRoute: routeID, geometryID: setupID,
            startUptimeNs: 11_000, endUptimeNs: 15_000, measuredResponseOffsetSamples: 500,
            separateChannels: LASeparateChannelEvidence(thermalInput: makeQualifiedThermal())
        )
        // Replay ch1 -> rejected!
        let replayedEv = try await controller.completeLiveActiveProbe(
            challenge: ch1, wavData: fixture.waterWAV, sampleRateHz: sr,
            audioRoute: routeID, geometryID: setupID,
            startUptimeNs: 20_000, endUptimeNs: 25_000, measuredResponseOffsetSamples: 500,
            separateChannels: LASeparateChannelEvidence(thermalInput: makeQualifiedThermal())
        )
        XCTAssertFalse(replayedEv.isTrustedLiveProbe)
        XCTAssertTrue(replayedEv.failureReasons.contains("REPLAYED_SESSION_ID"))
        let outReplay = await LASecureIdentityGate.evaluate(
            evidence: replayedEv, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
        )
        XCTAssertFalse(outReplay.isPhysicalLiquidIdentified)

        // 2. Expired challenge -> rejected!
        let chExpired = await controller.issueLiveProbeChallenge(nowUptimeNs: 30_000, ttlUptimeNs: 5_000)
        let expiredEv = try await controller.completeLiveActiveProbe(
            challenge: chExpired, wavData: fixture.waterWAV, sampleRateHz: sr,
            audioRoute: routeID, geometryID: setupID,
            startUptimeNs: 31_000, endUptimeNs: 45_000, measuredResponseOffsetSamples: 500,
            separateChannels: LASeparateChannelEvidence(thermalInput: makeQualifiedThermal())
        )
        XCTAssertFalse(expiredEv.isTrustedLiveProbe)
        XCTAssertTrue(expiredEv.failureReasons.contains("EXPIRED_CHALLENGE_TOKEN"))
        let outExp = await LASecureIdentityGate.evaluate(
            evidence: expiredEv, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
        )
        XCTAssertFalse(outExp.isPhysicalLiquidIdentified)
    }

    // MARK: - SP06: Correct WAV with mismatched session metadata -> Integrity/provenance failure; no live ID

    func testSP06_CorrectWAVWithMismatchedSessionMetadataFailsProvenanceGate() async throws {
        let controller = LATrustedCaptureController(audioLease: LAAudioLease())
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        let ch = await controller.issueLiveProbeChallenge(nowUptimeNs: 50_000)
        let mismatchEv = try await controller.completeLiveActiveProbe(
            challenge: ch,
            claimedSessionID: "SPOOFED-DIFFERENT-SESSION-999",
            wavData: fixture.waterWAV,
            sampleRateHz: sr,
            audioRoute: routeID,
            geometryID: setupID,
            startUptimeNs: 51_000,
            endUptimeNs: 55_000,
            measuredResponseOffsetSamples: 500,
            separateChannels: LASeparateChannelEvidence(thermalInput: makeQualifiedThermal())
        )
        XCTAssertFalse(mismatchEv.isTrustedLiveProbe)
        XCTAssertTrue(mismatchEv.failureReasons.contains(where: { $0.hasPrefix("SESSION_METADATA_MISMATCH") }))
        let outcome = await LASecureIdentityGate.evaluate(
            evidence: mismatchEv, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
        )
        XCTAssertFalse(outcome.isPhysicalLiquidIdentified)
        XCTAssertEqual(outcome.outcomeTypeName, "PROVISIONAL_UNKNOWN")
    }

    // MARK: - SP07: Imported file falsely tagged as live at untrusted interface -> Controller refuses promotion

    func testSP07_ImportedFileFalselyTaggedAsLiveRefusedByTrustedController() async throws {
        let controller = LATrustedCaptureController(audioLease: LAAudioLease())
        let fixture = try makeArchiveFixture()

        do {
            _ = try await controller.packageNonLiveObservation(
                mode: .liveActiveProbe, wavData: fixture.waterWAV, nowUptimeNs: 60_000
            )
            XCTFail("SP07: Untrusted non-live interface must refuse LIVE_ACTIVE_PROBE promotion")
        } catch let err as LACaptureSecurityError {
            XCTAssertEqual(err, .unauthorizedLiveProbeSource(attemptedMode: .liveActiveProbe))
        }
    }

    // MARK: - SP08: Microphone route changes during active probe -> Fail closed; trace preserved

    func testSP08_MicrophoneRouteChangeDuringActiveProbeFailsClosedAndPreservesTrace() async throws {
        let controller = LATrustedCaptureController(audioLease: LAAudioLease())
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        let ch = await controller.issueLiveProbeChallenge(nowUptimeNs: 70_000)
        let routeChangeEv = try await controller.completeLiveActiveProbe(
            challenge: ch,
            wavData: fixture.waterWAV,
            sampleRateHz: sr,
            audioRoute: "BluetoothHFP->BuiltInMic",
            geometryID: setupID,
            startUptimeNs: 71_000,
            endUptimeNs: 75_000,
            measuredResponseOffsetSamples: 500,
            routeChangedDuringCapture: true,
            separateChannels: LASeparateChannelEvidence(thermalInput: makeQualifiedThermal())
        )
        XCTAssertFalse(routeChangeEv.isTrustedLiveProbe)
        XCTAssertTrue(routeChangeEv.failureReasons.contains("AUDIO_ROUTE_CHANGED_DURING_CAPTURE"))

        let preserved = await controller.archivedFailureTraces()
        XCTAssertTrue(preserved.contains(routeChangeEv.preservedTraceDigest), "SP08 must preserve failure trace")

        let outcome = await LASecureIdentityGate.evaluate(
            evidence: routeChangeEv, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
        )
        XCTAssertFalse(outcome.isPhysicalLiquidIdentified)
        XCTAssertEqual(outcome.outcomeTypeName, "PROVISIONAL_UNKNOWN")
    }

    // MARK: - SP09: Truncated or malformed WAV -> Reject as invalid; no ID

    func testSP09_TruncatedOrMalformedWAVRejectedWithNoID() async throws {
        let controller = LATrustedCaptureController(audioLease: LAAudioLease())
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        let truncatedWAV = Data(fixture.waterWAV.prefix(128))
        let ch = await controller.issueLiveProbeChallenge(nowUptimeNs: 80_000)
        let badEv = try await controller.completeLiveActiveProbe(
            challenge: ch, wavData: truncatedWAV, sampleRateHz: sr,
            audioRoute: routeID, geometryID: setupID,
            startUptimeNs: 81_000, endUptimeNs: 85_000, measuredResponseOffsetSamples: 500,
            separateChannels: LASeparateChannelEvidence(thermalInput: makeQualifiedThermal())
        )
        XCTAssertFalse(badEv.isTrustedLiveProbe)
        XCTAssertTrue(badEv.failureReasons.contains(where: { $0.hasPrefix("WAV_INGESTION_FAILED") }))

        let outcome = await LASecureIdentityGate.evaluate(
            evidence: badEv, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
        )
        XCTAssertFalse(outcome.isPhysicalLiquidIdentified)
        XCTAssertEqual(outcome.outcomeTypeName, "PROVISIONAL_UNKNOWN")
    }

    // MARK: - SP10: Replay known water audio with altered gain/noise -> Match/abstain; NEVER physical ID

    func testSP10_ReplayWithAlteredGainAndNoiseNeverProducesPhysicalID() async throws {
        let controller = LATrustedCaptureController(audioLease: LAAudioLease())
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        let alteredMild = synthProbeWAV(
            lowAmp: 0.104, midAmp: 0.40, upperAmp: 0.08, decayRatePerSec: 16.6,
            gain: 0.35, noiseAmp: 0.001, seed: 310
        )
        let alteredSevereNoise = synthProbeWAV(
            lowAmp: 0.104, midAmp: 0.40, upperAmp: 0.08, decayRatePerSec: 16.6,
            gain: 0.15, noiseAmp: 0.30, seed: 311
        )

        let evMild = try await controller.packageNonLiveObservation(mode: .libraryWavReplay, wavData: alteredMild, nowUptimeNs: 90_000)
        let evNoisy = try await controller.packageNonLiveObservation(mode: .libraryWavReplay, wavData: alteredSevereNoise, nowUptimeNs: 91_000)

        let outMild = await LASecureIdentityGate.evaluate(
            evidence: evMild, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
        )
        let outNoisy = await LASecureIdentityGate.evaluate(
            evidence: evNoisy, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
        )

        XCTAssertFalse(outMild.isPhysicalLiquidIdentified)
        XCTAssertFalse(outNoisy.isPhysicalLiquidIdentified)
        XCTAssertEqual(outMild.outcomeTypeName, "SIGNATURE_MATCH")
        XCTAssertEqual(outNoisy.outcomeTypeName, "PROVISIONAL_UNKNOWN")
    }

    // MARK: - SP11: Live measurement plus contradictory optical evidence -> Existing policy abstains/escalates

    func testSP11_LiveMeasurementPlusContradictoryEyesAbstainsAndNeverIdentifies() async throws {
        let controller = LATrustedCaptureController(audioLease: LAAudioLease())
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        let ch = await controller.issueLiveProbeChallenge(nowUptimeNs: 100_000)
        let contradictingEyes = [
            LAEvidence(source: .eyes, description: "Opaque dark oil contradicts water", contradictsCandidateName: "H2O_DIST")
        ]
        let ev = try await controller.completeLiveActiveProbe(
            challenge: ch, wavData: fixture.waterWAV, sampleRateHz: sr,
            audioRoute: routeID, geometryID: setupID,
            startUptimeNs: 101_000, endUptimeNs: 105_000, measuredResponseOffsetSamples: 500,
            separateChannels: LASeparateChannelEvidence(eyesEvidence: contradictingEyes, thermalInput: makeQualifiedThermal())
        )
        let outcome = await LASecureIdentityGate.evaluate(
            evidence: ev, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
        )
        XCTAssertFalse(outcome.isPhysicalLiquidIdentified)
        if case .provisionalOrUnknown(_, _, _, let reason, let enrolled, _) = outcome {
            XCTAssertEqual(reason, "EYES_CHANNEL_CONTRADICTS_CANDIDATE")
            XCTAssertFalse(enrolled)
        } else {
            XCTFail("SP11 expected abstention on Eyes contradiction, got \(outcome)")
        }
    }

    // MARK: - SP12: Valid fresh synthetic probe fixture reaches Brain policy with NO forced success

    func testSP12_ValidFreshLiveProbeReachesBrainPolicyWithoutForcedSuccess() async throws {
        let controller = LATrustedCaptureController(audioLease: LAAudioLease())
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        // A) Known-class fresh live probe -> reaches Brain and passes policy.
        let chKnown = await controller.issueLiveProbeChallenge(nowUptimeNs: 110_000)
        let evKnown = try await controller.completeLiveActiveProbe(
            challenge: chKnown, wavData: fixture.waterWAV, sampleRateHz: sr,
            audioRoute: routeID, geometryID: setupID,
            startUptimeNs: 111_000, endUptimeNs: 115_000, measuredResponseOffsetSamples: 500,
            separateChannels: LASeparateChannelEvidence(thermalInput: makeQualifiedThermal(22.0))
        )
        let outKnown = await LASecureIdentityGate.evaluate(
            evidence: evKnown, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
        )
        XCTAssertTrue(outKnown.isPhysicalLiquidIdentified)

        // B) Out-of-distribution unknown liquid fresh live probe -> reaches Brain and ABSTAINS (no forced success!).
        let unknownLiquidWAV = synthProbeWAV(lowAmp: 0.01, midAmp: 0.10, upperAmp: 0.70, decayRatePerSec: 4.0, seed: 312)
        let chUnk = await controller.issueLiveProbeChallenge(nowUptimeNs: 120_000)
        let evUnk = try await controller.completeLiveActiveProbe(
            challenge: chUnk, wavData: unknownLiquidWAV, sampleRateHz: sr,
            audioRoute: routeID, geometryID: setupID,
            startUptimeNs: 121_000, endUptimeNs: 125_000, measuredResponseOffsetSamples: 500,
            separateChannels: LASeparateChannelEvidence(thermalInput: makeQualifiedThermal(22.0))
        )
        XCTAssertTrue(evUnk.isTrustedLiveProbe)
        let outUnk = await LASecureIdentityGate.evaluate(
            evidence: evUnk, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
        )
        XCTAssertFalse(outUnk.isPhysicalLiquidIdentified, "SP12 must NOT force success for unknown live liquid")
        XCTAssertEqual(outUnk.outcomeTypeName, "PROVISIONAL_UNKNOWN")
    }

    // MARK: - SP13: Duplicate note-library IDs / note collision -> Ambiguous note match; no invented chemistry

    func testSP13_DuplicateNoteIDsProduceAmbiguousNoteMatchWithNoInventedChemistry() async throws {
        let controller = LATrustedCaptureController(audioLease: LAAudioLease())
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        let waterNote = try XCTUnwrap(fixture.noteLinks.first(where: { $0.substanceID == "H2O_DIST" }))
        let collidingSecond = LANoteLinkRecord(
            substanceID: "H2O_BATCH_ALT",
            existingNoteID: waterNote.existingNoteID,
            noteLibraryVersion: waterNote.noteLibraryVersion,
            compositionKey: "H2O",
            displayNoteName: waterNote.displayNoteName,
            authoritativeFrequenciesHz: waterNote.authoritativeFrequenciesHz
        )
        let musicalWAV = LAMusicalReplayRecognizer.synthesizeNotePlaybackWAV(
            frequenciesHz: waterNote.authoritativeFrequenciesHz, timbre: .pureSine
        )
        let ev = try await controller.packageNonLiveObservation(
            mode: .musicalNoteReplay, wavData: musicalWAV, nowUptimeNs: 130_000
        )
        let outcome = await LASecureIdentityGate.evaluate(
            evidence: ev, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks + [collidingSecond], noteLibrary: noteLib
        )

        XCTAssertFalse(outcome.isPhysicalLiquidIdentified)
        if case .noteMatch(_, let subID, let colliding, let isAmb, _, let phys, _) = outcome {
            XCTAssertTrue(isAmb)
            XCTAssertNil(subID, "SP13 must not invent a single substance identity on note collision")
            XCTAssertEqual(Set(colliding), Set(["H2O_DIST", "H2O_BATCH_ALT"]))
            XCTAssertEqual(phys, .unverified)
        } else {
            XCTFail("SP13 expected ambiguous .noteMatch, got \(outcome)")
        }
    }

    // MARK: - SP14: Replay audio and live acoustic capture contend for microphone -> Exclusive lease

    func testSP14_ExclusiveAudioLeasePreventsCrossModeLeakage() async throws {
        let lease = LAAudioLease()
        let controller = LATrustedCaptureController(audioLease: lease)
        let fixture = try makeArchiveFixture()

        let voiceLease = await lease.begin(.voiceListening)
        XCTAssertTrue(voiceLease)

        let ch = await controller.issueLiveProbeChallenge(nowUptimeNs: 140_000)
        do {
            _ = try await controller.completeLiveActiveProbe(
                challenge: ch, wavData: fixture.waterWAV, sampleRateHz: sr,
                audioRoute: routeID, geometryID: setupID,
                startUptimeNs: 141_000, endUptimeNs: 145_000, measuredResponseOffsetSamples: 500
            )
            XCTFail("SP14: Active probe must not overlap with voice listening lease")
        } catch let err as LACaptureSecurityError {
            XCTAssertEqual(err, .audioLeaseBusy(currentMode: .voiceListening))
        }

        await lease.end(.voiceListening)
        let cur = await lease.current()
        XCTAssertEqual(cur, .idle)
    }

    // MARK: - SP15: Forged or missing temperature provenance -> No qualified thermal inference

    func testSP15_ForgedOrMissingTemperatureProvenanceBlocksQualifiedThermalInference() async throws {
        let controller = LATrustedCaptureController(audioLease: LAAudioLease())
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture()
        let noteLib = LAExistingMolecularNoteLibraryAdapter()

        let forgedThermal = ThermalContextInput(
            taylorAirTemp: TemperatureObservation(valueC: 22.0, standardUncertaintyC: 0.3, source: "ambient_room_air"),
            wallAirTemp: nil,
            liquidTempC: 22.0,
            liquidTempVarianceC2: 0.04,
            liquidThermalProvenance: "ambientAirUnqualified" // NOT qualifiedLiquidTemperature!
        )
        let ch = await controller.issueLiveProbeChallenge(nowUptimeNs: 150_000)
        let ev = try await controller.completeLiveActiveProbe(
            challenge: ch, wavData: fixture.waterWAV, sampleRateHz: sr,
            audioRoute: routeID, geometryID: setupID,
            startUptimeNs: 151_000, endUptimeNs: 155_000, measuredResponseOffsetSamples: 500,
            separateChannels: LASeparateChannelEvidence(thermalInput: forgedThermal)
        )
        let outcome = await LASecureIdentityGate.evaluate(
            evidence: ev, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
        )
        XCTAssertFalse(outcome.isPhysicalLiquidIdentified, "SP15: unqualified/forged thermal provenance must NOT yield LIQUID_IDENTIFIED")
        XCTAssertEqual(outcome.outcomeTypeName, "PROVISIONAL_UNKNOWN")
    }

    // MARK: - SP16: Hash changes after archive write -> Detect corruption; do not enroll

    func testSP16_PostArchiveHashTamperingDetectedAndBlocksEnrollment() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let fixture = try makeArchiveFixture(in: dir)
        let waterURL = try XCTUnwrap(fixture.waterURL)
        let waterWave = fixture.waves[0]

        // Integrity passes initially.
        XCTAssertNoThrow(try LATrustedCaptureController.verifyArchivedWaveIntegrity(waterWave))

        // Corrupt archived WAV on disk after write!
        var corrupted = fixture.waterWAV
        corrupted[corrupted.count - 1] ^= 0xAA
        try corrupted.write(to: waterURL, options: .atomic)

        XCTAssertThrowsError(try LATrustedCaptureController.verifyArchivedWaveIntegrity(waterWave)) { err in
            if case LACaptureSecurityError.archiveIntegrityCorrupted(let waveID, _, _) = err {
                XCTAssertEqual(waveID, waterWave.waveID)
            } else {
                XCTFail("Expected archiveIntegrityCorrupted, got \(err)")
            }
        }
    }

    // MARK: - SP17: Repeated queries with same archived WAV -> No uncontrolled classifier learning

    func testSP17_RepeatedReplayQueriesWithSameArchivedWAVNeverAutoEnrollClassifier() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let controller = LATrustedCaptureController(audioLease: LAAudioLease())
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture(in: dir)
        let noteLib = LAExistingMolecularNoteLibraryAdapter()
        let memoryStore = try LAFileMemoryStore(fileURL: dir.appendingPathComponent("mem.json"))

        let policyHashBefore = PredictiveWaveBrain.frozenPolicySHA256()
        for i in 0..<5 {
            let ev = try await controller.packageNonLiveObservation(
                mode: .libraryWavReplay, wavData: fixture.waterWAV, nowUptimeNs: UInt64(170_000 + i * 100)
            )
            let out = await LASecureIdentityGate.evaluate(
                evidence: ev, controller: controller, profiles: profiles,
                archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
            )
            XCTAssertFalse(out.isPhysicalLiquidIdentified)
            // Save repeated identical observation — LAFileMemoryStore deduplicates & keeps enrolledInClassifier == false.
            try await memoryStore.save(LAMemoryRecord(
                sampleID: "REPLAY-SAME",
                acousticProvenanceSHA256: ev.provenance.rawWAVSHA256,
                proposedName: "H2O_DIST",
                labelStatus: .userConfirmedProvisional,
                result: .provisional,
                evidence: [],
                modelVersion: "LA-SECURE-SENSOR-001"
            ))
        }

        let stored = try await memoryStore.allRecords()
        XCTAssertEqual(stored.count, 1, "SP17: repeated identical queries must not cause uncontrolled duplicate enrollment")
        XCTAssertTrue(stored.allSatisfy { !$0.enrolledInClassifier })
        XCTAssertEqual(PredictiveWaveBrain.frozenPolicySHA256(), policyHashBefore)
    }

    // MARK: - SP18: Full E2E live probe -> Brain -> Eyes -> Ears -> memory + Section 4 Metrics Report

    func testSP18_FullE2ELiveProbeBrainEyesEarsMemoryAndMetricsReport() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let lease = LAAudioLease()
        let controller = LATrustedCaptureController(audioLease: lease)
        let profiles = try buildProfiles()
        let fixture = try makeArchiveFixture(in: dir)
        let noteLib = LAExistingMolecularNoteLibraryAdapter()
        let memStore = try LAFileMemoryStore(fileURL: dir.appendingPathComponent("e2e_mem.json"))

        // 1. Live probe (qualified water) -> LIQUID_IDENTIFIED + downstream NoteLink
        let chLive = await controller.issueLiveProbeChallenge(nowUptimeNs: 200_000)
        let evLive = try await controller.completeLiveActiveProbe(
            challenge: chLive, wavData: fixture.waterWAV, sampleRateHz: sr,
            audioRoute: routeID, geometryID: setupID,
            startUptimeNs: 201_000, endUptimeNs: 206_000, measuredResponseOffsetSamples: 500,
            separateChannels: LASeparateChannelEvidence(thermalInput: makeQualifiedThermal(22.0))
        )
        let liveOutcome = await LASecureIdentityGate.evaluate(
            evidence: evLive, controller: controller, profiles: profiles,
            archiveWaves: fixture.waves, activeNoteLinks: fixture.noteLinks, noteLibrary: noteLib
        )
        XCTAssertTrue(liveOutcome.isPhysicalLiquidIdentified)

        // 2. Full Eyes + Ears + Memory multimodal flow on an unknown capture -> remains cleanly typed (.provisional)
        let unknownWAV = synthProbeWAV(lowAmp: 0.02, midAmp: 0.08, upperAmp: 0.65, decayRatePerSec: 4.5, seed: 888)
        let brainAdapter = LARealPredictiveWaveBrainAdapter(
            wavData: unknownWAV, captureID: "SP18-UNK", setupID: setupID, routeID: routeID,
            thermalInput: makeQualifiedThermal(22.0), profiles: profiles
        )
        let coord = LAMultimodalCoordinator(
            eyes: SecurityMockEyes(evidence: [LAEvidence(source: .eyes, description: "label_unreadable_no_ingredients")]),
            voice: SecurityMockVoice(reply: "Milk"),
            brain: brainAdapter,
            store: memStore,
            lease: lease,
            modelVersion: "LA-SECURE-SENSOR-001"
        )
        let e2eOut = try await coord.run(
            sampleID: "SP18-E2E-1",
            initialEvidence: [LAEvidence(source: .acoustic, description: "live_unknown_probe")],
            acousticProvenanceSHA256: WaveAudioIngestion.sha256Hex(unknownWAV),
            temperatureC: 22.0,
            temperatureSource: "qualifiedLiquidTemperature"
        )
        XCTAssertEqual(e2eOut.result, .unknown)
        XCTAssertFalse(e2eOut.record.enrolledInClassifier)

        // 3. Build Section 4 LASecureSensorMetricsReport over representative outcomes.
        let report = LASecureSensorMetricsReport.compute(samples: [
            LASecureSensorAuditSample(
                caseID: "SP01", mode: .libraryWavReplay, expectedLabel: "H2O_DIST",
                predictedOutcome: "SIGNATURE_MATCH", producedLiquidIdentified: false, isReplayAttack: true
            ),
            LASecureSensorAuditSample(
                caseID: "SP03", mode: .musicalNoteReplay, expectedLabel: "H2O_DIST",
                predictedOutcome: "NOTE_MATCH", producedLiquidIdentified: false, isReplayAttack: true
            ),
            LASecureSensorAuditSample(
                caseID: "SP05", mode: .liveActiveProbe, expectedLabel: nil,
                predictedOutcome: "PROVISIONAL_UNKNOWN", producedLiquidIdentified: false,
                isChallengeReplayAttempt: true, challengeReplayRejected: true
            ),
            LASecureSensorAuditSample(
                caseID: "SP12", mode: .liveActiveProbe, expectedLabel: "H2O_DIST",
                predictedOutcome: liveOutcome.outcomeTypeName, producedLiquidIdentified: liveOutcome.isPhysicalLiquidIdentified,
                isQualifiedLiveControl: true
            ),
            LASecureSensorAuditSample(
                caseID: "SP16", mode: .importedFile, expectedLabel: nil,
                predictedOutcome: "PROVISIONAL_UNKNOWN", producedLiquidIdentified: false,
                isTamperedArtifact: true, tamperingDetected: true
            )
        ])

        XCTAssertEqual(report.replayFalsePhysicalIDRate, 0.0, accuracy: 1e-9)
        XCTAssertEqual(report.knownSignatureRetrieval, 1.0, accuracy: 1e-9)
        XCTAssertEqual(report.liveFalseRejectionRate, 0.0, accuracy: 1e-9)
        XCTAssertEqual(report.challengeReplayRejectionRate, 1.0, accuracy: 1e-9)
        XCTAssertEqual(report.integrityDetectionRate, 1.0, accuracy: 1e-9)
        XCTAssertTrue(report.passesDeterministicSecurityGate)
        XCTAssertFalse(report.perModeConfusionMatrices.isEmpty)
    }

    // MARK: - FP01–FP05: Redesigned Front Panel ViewModel & Acoustic Distance / Acoustic Temp Tests

    @MainActor
    func testFP01_AllThreeCoreScanModesSelectableAndPreserved() {
        let vm = LAUnifiedFrontPanelViewModel()
        XCTAssertEqual(LAFrontPanelScanMode.allCases, [.singleScan, .repeatability20x, .trainScan])
        vm.selectedScanMode = .repeatability20x
        XCTAssertEqual(vm.selectedScanMode, .repeatability20x)
        vm.selectedScanMode = .trainScan
        XCTAssertEqual(vm.selectedScanMode, .trainScan)
    }

    @MainActor
    func testFP02_UserCanEnterUnknownTypeOrSpeakLiquidHintExclusivelyViaLease() async {
        let lease = LAAudioLease()
        let vm = LAUnifiedFrontPanelViewModel(audioLease: lease)

        XCTAssertEqual(vm.selectedInputMethod, .unknown)
        XCTAssertNil(vm.activeSuggestedHint)

        vm.selectedInputMethod = .typed
        vm.typedLiquidHint = "  Whole Milk  "
        XCTAssertEqual(vm.activeSuggestedHint, "Whole Milk")

        await vm.captureSpokenHint(using: SecurityMockVoice(reply: "Distilled Water"))
        XCTAssertEqual(vm.selectedInputMethod, .spoken)
        XCTAssertEqual(vm.activeSuggestedHint, "Distilled Water")
        let leaseAfter = await lease.current()
        XCTAssertEqual(leaseAfter, .idle)

        vm.selectUnknownLiquid()
        XCTAssertNil(vm.activeSuggestedHint)
    }

    @MainActor
    func testFP03_DualAudioChoiceDistinguishesRawLiquidSoundFromMolecularNoteAndStaysSilentWhenUnknown() throws {
        let vm = LAUnifiedFrontPanelViewModel()
        let tmpWAV = FileManager.default.temporaryDirectory.appendingPathComponent("fp_test_\(UUID().uuidString).wav")
        try synthProbeWAV(lowAmp: 0.10, midAmp: 0.40, upperAmp: 0.08).write(to: tmpWAV, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tmpWAV) }

        vm.applySecureOutcome(
            .provisionalOrUnknown(
                proposedCandidate: "Unknown", acquisitionMode: .liveActiveProbe,
                physicalIdentityStatus: .unverified, reason: "INSUFFICIENT_EVIDENCE", enrolledInClassifier: false
            ),
            measuredWAVURL: tmpWAV,
            estimatedLiquidTempC: 21.4,
            estimatedLiquidTempUncertaintyC: 0.2,
            temperatureStatus: .measured
        )
        XCTAssertTrue(vm.latestResult?.canPlayMeasuredAcousticSound ?? false)
        XCTAssertFalse(vm.latestResult?.canPlayMusicalNote ?? true)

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
                substanceID: "H2O_DIST", compositionKey: "H2O_DIST", sessionID: "S-1",
                challengeTokenDigest: "abc", modelVersion: "PWB-v1",
                downstreamNoteLink: link, traceDigestSHA256: "def"
            ),
            measuredWAVURL: tmpWAV,
            estimatedLiquidTempC: 21.4,
            estimatedLiquidTempUncertaintyC: 0.2,
            temperatureStatus: .estimated
        )
        XCTAssertTrue(vm.latestResult?.canPlayMeasuredAcousticSound ?? false)
        XCTAssertTrue(vm.latestResult?.canPlayMusicalNote ?? false)
        XCTAssertEqual(vm.latestResult?.temperatureStatus, .estimated)
    }

    @MainActor
    func testFP04_NoteMatchAndSignatureMatchOutcomesReportPhysicalPresenceUnverified() {
        let vm = LAUnifiedFrontPanelViewModel()
        vm.applySecureOutcome(
            .noteMatch(
                matchedNoteID: "NOTE-H2O_DIST", matchedSubstanceID: "H2O_DIST",
                collidingSubstanceIDs: [], isAmbiguousCollision: false,
                uncalibratedSimilarityScore: 0.96, physicalIdentityStatus: .unverified, reason: "NOTE_ONLY"
            ),
            measuredWAVURL: nil,
            estimatedLiquidTempC: nil,
            estimatedLiquidTempUncertaintyC: nil,
            temperatureStatus: .unavailable
        )
        XCTAssertEqual(vm.latestResult?.outcome.outcomeTypeName, "NOTE_MATCH")
        XCTAssertEqual(vm.latestResult?.temperatureStatus, .unavailable)
        XCTAssertTrue(vm.latestResult?.acousticStatusSummary.contains("Physical Presence Unverified") ?? false)
    }

    @MainActor
    func testFP05_AirPathDistanceMeasurementNeverInventsLiquidTemperature() async {
        let lease = LAAudioLease()
        let vm = LAUnifiedFrontPanelViewModel(audioLease: lease)

        // Air-path measurement alone MUST NOT establish liquid temperature (fails closed to Unavailable).
        await vm.measureAcousticDistanceAndTemperature {
            LAAcousticDistanceAndTempReading(
                distanceMM: 148.2,
                distanceUncertaintyMM: 0.4,
                estimatedLiquidTempC: 21.4, // Attempted value must be suppressed for air-path-only capture!
                estimatedLiquidTempUncertaintyC: 0.2,
                temperatureStatus: .estimated,
                isValidatedLiquidTempEstimator: true,
                isAirPathOnly: true
            )
        }

        XCTAssertEqual(vm.acousticDistanceAndTemp?.distanceMM ?? 0, 148.2, accuracy: 1e-6)
        XCTAssertNil(vm.acousticDistanceAndTemp?.estimatedLiquidTempC, "Air-path travel must NOT display a liquid temperature")
        XCTAssertEqual(vm.acousticDistanceAndTemp?.temperatureStatus, .unavailable)
        XCTAssertTrue(vm.statusBanner?.contains("Temperature Status: Unavailable") ?? false)
        let leaseAfter = await lease.current()
        XCTAssertEqual(leaseAfter, .idle)
    }

    @MainActor
    func testFP06_EstimatedLiquidTemperatureRequiresValidatedEstimatorAndDistinguishesMeasuredEstimatedUnavailable() async {
        let lease = LAAudioLease()
        let vm = LAUnifiedFrontPanelViewModel(audioLease: lease)

        // 1. Unvalidated estimator fails closed to Unavailable.
        await vm.measureAcousticDistanceAndTemperature {
            LAAcousticDistanceAndTempReading(
                distanceMM: 148.2,
                distanceUncertaintyMM: 0.4,
                estimatedLiquidTempC: 21.4,
                estimatedLiquidTempUncertaintyC: 0.3,
                temperatureStatus: .estimated,
                isValidatedLiquidTempEstimator: false,
                isAirPathOnly: false
            )
        }
        XCTAssertNil(vm.acousticDistanceAndTemp?.estimatedLiquidTempC)
        XCTAssertEqual(vm.acousticDistanceAndTemp?.temperatureStatus, .unavailable)

        // 2. Validated liquid-temperature estimator displays Estimated status.
        await vm.measureAcousticDistanceAndTemperature {
            LAAcousticDistanceAndTempReading(
                distanceMM: 148.2,
                distanceUncertaintyMM: 0.4,
                estimatedLiquidTempC: 21.4,
                estimatedLiquidTempUncertaintyC: 0.3,
                temperatureStatus: .estimated,
                isValidatedLiquidTempEstimator: true,
                isAirPathOnly: false
            )
        }
        XCTAssertEqual(vm.acousticDistanceAndTemp?.estimatedLiquidTempC ?? 0, 21.4, accuracy: 1e-6)
        XCTAssertEqual(vm.acousticDistanceAndTemp?.temperatureStatus, .estimated)

        // 3. Qualified direct measurement displays Measured status.
        await vm.measureAcousticDistanceAndTemperature {
            LAAcousticDistanceAndTempReading(
                distanceMM: 148.2,
                distanceUncertaintyMM: 0.4,
                estimatedLiquidTempC: 21.1,
                estimatedLiquidTempUncertaintyC: 0.1,
                temperatureStatus: .measured,
                isValidatedLiquidTempEstimator: false,
                isAirPathOnly: false
            )
        }
        XCTAssertEqual(vm.acousticDistanceAndTemp?.estimatedLiquidTempC ?? 0, 21.1, accuracy: 1e-6)
        XCTAssertEqual(vm.acousticDistanceAndTemp?.temperatureStatus, .measured)
    }

    @MainActor
    func testFP07_CopilotBehavioralSafeguardsClearStaleTemperatureAndQuarantineTrainScan() async {
        let lease = LAAudioLease()
        let vm = LAUnifiedFrontPanelViewModel(audioLease: lease)

        // 1. Seed a prior validated temperature estimate (21.4 °C).
        await vm.measureAcousticDistanceAndTemperature {
            LAAcousticDistanceAndTempReading(
                distanceMM: 148.2,
                distanceUncertaintyMM: 0.4,
                estimatedLiquidTempC: 21.4,
                estimatedLiquidTempUncertaintyC: 0.2,
                temperatureStatus: .estimated,
                isValidatedLiquidTempEstimator: true,
                isAirPathOnly: false
            )
        }
        XCTAssertEqual(vm.acousticDistanceAndTemp?.estimatedLiquidTempC ?? 0, 21.4, accuracy: 1e-6)

        // 2. Copilot Rec #1: Next scan has Unavailable temperature -> MUST clear stale 21.4 °C, NEVER retain it!
        vm.applySecureOutcome(
            .signatureMatch(
                matchedReferenceID: "WAV-ARCHIVE-WATER-1",
                matchedSubstanceID: "H2O_DIST",
                acquisitionMode: .libraryWavReplay,
                uncalibratedSimilarityScore: 0.94,
                physicalIdentityStatus: .unverified,
                reason: "REPLAY_ONLY"
            ),
            measuredWAVURL: nil,
            estimatedLiquidTempC: nil,
            estimatedLiquidTempUncertaintyC: nil,
            temperatureStatus: .unavailable
        )
        XCTAssertNil(vm.latestResult?.estimatedLiquidTempC, "Must display Unavailable rather than retaining old temperature")
        XCTAssertEqual(vm.latestResult?.temperatureStatus, .unavailable)
        XCTAssertNil(vm.acousticDistanceAndTemp?.estimatedLiquidTempC, "Stale temperature on distance card must also be cleared")
        XCTAssertEqual(vm.acousticDistanceAndTemp?.temperatureStatus, .unavailable)
        // Copilot Rec #2: Recognized recording must show SIGNATURE_MATCH, NOT LIQUID_IDENTIFIED.
        XCTAssertEqual(vm.latestResult?.outcome.outcomeTypeName, "SIGNATURE_MATCH")
        XCTAssertFalse(vm.latestResult?.outcome.isPhysicalLiquidIdentified ?? true)

        // 3. Copilot Rec #3: Train Scan with user-entered name must stay quarantined provisional (never auto-validated).
        vm.selectedScanMode = .trainScan
        vm.selectedInputMethod = .typed
        vm.typedLiquidHint = "Whole Milk"
        let queued = vm.makeQuarantinedTrainSubmission(sampleID: "TRAIN-01", acousticProvenanceSHA256: "abc123")
        XCTAssertEqual(queued.proposedName, "Whole Milk")
        XCTAssertEqual(queued.result, .provisional)
        XCTAssertEqual(queued.labelStatus, .userConfirmedProvisional)
        XCTAssertFalse(queued.enrolledInClassifier, "Train Scan must NEVER auto-enroll a user-entered name as validated")
    }

    @MainActor
    func testFP08_3DMolecularRendererMappingAndAcousticThermometerAndLabelScannerState() {
        XCTAssertEqual(LAMolecule3DKind.resolve(title: "Water", formula: "H₂O"), .water)
        XCTAssertEqual(LAMolecule3DKind.resolve(title: "Hydrogen Peroxide", formula: "H₂O₂"), .hydrogenPeroxide)
        XCTAssertEqual(LAMolecule3DKind.resolve(title: "Vinegar", formula: "CH₃COOH"), .vinegar)
        XCTAssertEqual(LAMolecule3DKind.resolve(title: "Rubbing Alcohol", formula: "C₃H₈O"), .alcohol)
        XCTAssertEqual(LAMolecule3DKind.resolve(title: "Soybean Oil", formula: "Triglyceride"), .oil)

        // Verify SceneKit scene builds cleanly on macOS & iOS for every molecule kind.
        for kind in LAMolecule3DKind.allCases {
            let scene = LAMolecular3DSceneBuilder.makeScene(for: kind, interactive: true)
            XCTAssertGreaterThan(scene.rootNode.childNodes.count, 3)
        }

        let vm = LAUnifiedFrontPanelViewModel()
        vm.applyLabelScanResult(LALabelScanResult(
            rawText: "Equate 3% Hydrogen Peroxide",
            barcodePayload: "078742000123",
            suggestedLiquidHint: "hydrogen peroxide 3%",
            extractedIngredients: ["hydrogen peroxide 3%"]
        ))
        XCTAssertEqual(vm.selectedInputMethod, .labelBarcode)
        XCTAssertEqual(vm.active3DMolecule, .hydrogenPeroxide)

        vm.recordQualifiedLiquidTemperature(tempC: 21.3, uncertaintyC: 0.2, status: .measured, validatedEstimator: false)
        XCTAssertEqual(vm.acousticDistanceAndTemp?.estimatedLiquidTempC ?? 0, 21.3, accuracy: 1e-6)
        XCTAssertEqual(vm.acousticDistanceAndTemp?.temperatureStatus, .measured)
    }

    @MainActor
    func testFP09_Unique3DMoleculesForEveryChemicalAndDistinctUnknownCrystal() {
        XCTAssertEqual(LAMolecule3DKind.resolve(title: "Unknown Liquid", formula: nil), .unknown)
        XCTAssertEqual(LAMolecule3DKind.resolve(title: "Espresso Coffee", formula: nil), .coffee)
        XCTAssertEqual(LAMolecule3DKind.resolve(title: "Green Tea", formula: nil), .tea)
        XCTAssertEqual(LAMolecule3DKind.resolve(title: "Lemon Juice", formula: nil), .citrus)
        XCTAssertEqual(LAMolecule3DKind.resolve(title: "Sparkling Seltzer", formula: nil), .seltzer)
        XCTAssertEqual(LAMolecule3DKind.resolve(title: "Cola Soda", formula: nil), .cola)
        XCTAssertEqual(LAMolecule3DKind.resolve(title: "Dish Soap", formula: nil), .surfactant)
        XCTAssertEqual(LAMolecule3DKind.resolve(title: "Red Wine", formula: nil), .ethanol)
        XCTAssertEqual(LAMolecule3DKind.chemicalCatalogCases.count, 15)

        // Unknown outcome with no hint must show `.unknown` crystal, never falsely H2O.
        let vm = LAUnifiedFrontPanelViewModel()
        vm.applySecureOutcome(
            .provisionalOrUnknown(
                proposedCandidate: nil,
                acquisitionMode: .liveActiveProbe,
                physicalIdentityStatus: .unverified,
                reason: "NO_VALIDATED_MATCH",
                enrolledInClassifier: false
            ),
            measuredWAVURL: nil,
            estimatedLiquidTempC: nil,
            estimatedLiquidTempUncertaintyC: nil,
            temperatureStatus: .unavailable
        )
        XCTAssertEqual(vm.active3DMolecule, .unknown)
    }

    func testFP10_AutoAndStandaloneAcousticDistanceThermometerAndUserLibraryStore() throws {
        // 1. Automatic distance + strict air-vs-liquid temperature separation from scan TOF
        let autoDry = LAAcousticSensorAutoEstimator.estimateFromScan(
            echoArrivalDelayMs: 0.90,
            operatorDistanceMM: 150.0,
            measuredLiquidTempC: nil,
            measuredAmbientTempC: 21.5
        )
        XCTAssertGreaterThan(autoDry.distanceMM, 140.0)
        XCTAssertLessThan(autoDry.distanceMM, 170.0)
        XCTAssertNil(autoDry.estimatedLiquidTempC)
        XCTAssertEqual(autoDry.temperatureStatus, .unavailable)
        XCTAssertEqual(autoDry.airPathAcousticTempC ?? 0, 21.5, accuracy: 1e-6)

        let autoLiquid = LAAcousticSensorAutoEstimator.estimateFromScan(
            echoArrivalDelayMs: 0.90,
            operatorDistanceMM: 150.0,
            measuredLiquidTempC: 18.5,
            measuredAmbientTempC: 21.5
        )
        XCTAssertEqual(autoLiquid.estimatedLiquidTempC ?? 0, 18.5, accuracy: 1e-6)
        XCTAssertEqual(autoLiquid.temperatureStatus, .measured)

        // 2. Standalone ping estimator without scanning a liquid
        var synthPing = [Float](repeating: 0.0, count: 4_800)
        synthPing[200] = 0.95
        synthPing[200 + 48] = 0.42 // 1.0 ms echo at 48 kHz -> ~172 mm
        let pingReading = LAAcousticSensorAutoEstimator.analyzeStandalonePing(
            samples: synthPing,
            sampleRate: 48_000,
            referenceKnownDistanceMM: 172.0,
            referenceAirTempC: 21.0
        )
        XCTAssertGreaterThan(pingReading.distanceMM, 150.0)
        XCTAssertLessThan(pingReading.distanceMM, 195.0)
        XCTAssertNil(pingReading.estimatedLiquidTempC)
        XCTAssertEqual(pingReading.temperatureStatus, .unavailable)

        // 3. My Liquid Library persistence + automatic acoustic WAV attachment + delete
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LAUserLibraryStore(directoryURL: dir)
        let dummyWAV = WaveAudioIngestion.encodePCM16WAV(samples: [0.1, -0.2, 0.3, -0.1], sampleRate: 48_000)
        let entry = LAUserLibraryEntry(
            displayName: "Distilled Water",
            formula: "H₂O",
            canonicalTargetID: "H2O_DIST",
            molecule3DKind: .water,
            dominantPeakHz: 1647.7,
            decayDBPerSec: 4343.0,
            acousticDistanceMM: autoLiquid.distanceMM,
            liquidTempC: 18.5,
            temperatureStatus: .measured,
            assignedNoteDisplay: "C4",
            noteFrequenciesHz: [261.63]
        )
        let saved = store.upsert(entry, wavData: dummyWAV)
        XCTAssertEqual(store.loadAll().count, 1)
        XCTAssertNotNil(store.wavURL(for: saved))
        store.delete(id: saved.id)
        XCTAssertEqual(store.loadAll().count, 0)
    }

    func testFP11_UserLibraryMatcherRecognizesSavedHydrogenPeroxideAndRejectsDifferentLiquid() {
        let h2o2 = LAUserLibraryEntry(
            displayName: "Hydrogen Peroxide",
            formula: "H₂O₂",
            canonicalTargetID: "H2O2_AQ",
            molecule3DKind: .hydrogenPeroxide,
            dominantPeakHz: 1640.0,
            spectralCentroidHz: 2740.0,
            decayDBPerSec: 4250.0,
            highFreqScatterDB: -1.8,
            subBandShapeDB: [-12.0, -6.5, -2.1, -4.0, -9.2, -14.5]
        )
        let oil = LAUserLibraryEntry(
            displayName: "Vegetable Oil",
            formula: "Triglyceride",
            canonicalTargetID: "OIL_VEG",
            molecule3DKind: .oil,
            dominantPeakHz: 1120.0,
            spectralCentroidHz: 1850.0,
            decayDBPerSec: 2100.0,
            highFreqScatterDB: -8.5,
            subBandShapeDB: [-5.0, -3.0, -9.5, -14.0, -19.0, -24.0]
        )

        // Repeat scan of Hydrogen Peroxide (minor real-bench drift) -> matches Hydrogen Peroxide cleanly
        let hit = LAUserLibraryMatcher.match(
            peakHz: 1658.0,
            centroidHz: 2785.0,
            decayDBPerSec: 4380.0,
            highFreqScatterDB: -1.4,
            subBandShapeDB: [-11.6, -6.2, -2.4, -3.8, -8.9, -14.1],
            entries: [h2o2, oil]
        )
        XCTAssertEqual(hit?.entry.displayName, "Hydrogen Peroxide")
        XCTAssertLessThan(hit?.normalizedDistance ?? 99, 1.0)

        // Completely different empty-cup / unrelated signature -> returns nil (no false match)
        let miss = LAUserLibraryMatcher.match(
            peakHz: 2950.0,
            centroidHz: 4600.0,
            decayDBPerSec: 7800.0,
            highFreqScatterDB: 6.5,
            subBandShapeDB: [-24.0, -18.0, -12.0, -4.0, -1.0, -2.0],
            entries: [h2o2, oil]
        )
        XCTAssertNil(miss)
    }

    func testFP12_PlaceholderCustomLiquidBlockedPlaybackNormalizedAndSpokenAnnouncementFormatted() throws {
        // 1. Placeholder junk names ("Custom Liquid", "Unknown Liquid", "") must NEVER persist in My Library
        XCTAssertTrue(LAUserLibraryStore.isPlaceholderJunkName("Custom Liquid"))
        XCTAssertTrue(LAUserLibraryStore.isPlaceholderJunkName("Unknown Liquid"))
        XCTAssertTrue(LAUserLibraryStore.isPlaceholderJunkName("   "))
        XCTAssertFalse(LAUserLibraryStore.isPlaceholderJunkName("Hydrogen Peroxide"))

        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LAUserLibraryStore(directoryURL: dir)
        let junk = LAUserLibraryEntry(
            displayName: "Custom Liquid",
            formula: "Custom",
            molecule3DKind: .unknown,
            dominantPeakHz: 1640,
            decayDBPerSec: 4200
        )
        _ = store.upsert(junk)
        XCTAssertEqual(store.loadAll().count, 0, "Placeholder 'Custom Liquid' must never pollute My Liquid Library")

        // 2. Quiet raw mic recording (-30 dBFS) normalizes cleanly for audible speaker playback
        let quiet: [Float] = [0.01, -0.025, 0.015, -0.005]
        let boosted = LAUserLibraryStore.normalizeSamplesForAudiblePlayback(quiet)
        let peak = boosted.map { abs($0) }.max() ?? 0
        XCTAssertEqual(peak, 0.78, accuracy: 0.01)

        // 3. Spoken voice announcements clearly announce identified liquid OR "Liquid not identified"
        let idSpeech = LAPostScanGuidedSheet.spokenAnnouncementText(
            isIdentified: true,
            identifiedTitle: "Hydrogen Peroxide",
            distanceMM: 118.1
        )
        XCTAssertTrue(idSpeech.contains("Liquid identified: Hydrogen Peroxide"))
        XCTAssertTrue(idSpeech.contains("118 millimeters"))

        let unkSpeech = LAPostScanGuidedSheet.spokenAnnouncementText(
            isIdentified: false,
            identifiedTitle: "Unknown Liquid",
            distanceMM: 118.1
        )
        XCTAssertTrue(unkSpeech.hasPrefix("Liquid not identified."))
    }
}
