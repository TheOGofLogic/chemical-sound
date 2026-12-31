import Foundation
import XCTest
@testable import LiquidAnalyzer

// LA-IDENTITY-NOTE-LINK-001 | Required Automated Verification Suite (IN01–IN12)
// Verifies the independent Identity-Linked Acoustic Archive and read-only Existing Molecular
// Note Library integration, SHA-256 external WAV enforcement, versioned NoteLink retention,
// digital & loudspeaker-to-microphone acoustic replay, musical playback recognition with
// alternate instruments & collision detection, circular-evidence blocking, concurrency,
// regression-feature invariance, and full end-to-end audit with unchanged frozen classifier.
//
// Synthetic software verification only; does NOT assert real-world empirical accuracy targets.

private struct VersionedMockNoteLibrary: LAExistingNoteLibraryLookup, Sendable {
    let libraryVersion: String
    let map: [String: LAExistingNoteDescriptor]

    func lookupNote(forCompositionKey compositionKey: String) -> LAExistingNoteLookupResult {
        let key = LAExistingMolecularNoteLibraryAdapter.normalizeKey(compositionKey)
        guard let desc = map[key] else {
            return .unavailable(reason: "NOTE_UNAVAILABLE(\(compositionKey))")
        }
        return .found(desc)
    }

    func allKnownNotes() -> [LAExistingNoteDescriptor] {
        Array(map.values).sorted { $0.existingNoteID < $1.existingNoteID }
    }
}

final class LAIdentityNoteArchiveTests: XCTestCase {
    private let sr = 48_000.0
    private let setupID = "CUP_01_5MM_W1_48K"
    private let routeID = "iPhone Microphone|Speaker"

    // MARK: - Deterministic Synthetic Fixture Helpers

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LA_IdentityNoteArchive_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func synthAcousticWAV(
        lowAmp: Double,
        midAmp: Double,
        upperAmp: Double,
        decayRatePerSec: Double = 18.0,
        noiseAmp: Double = 0.0004,
        seed: UInt64 = 11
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
            var noise = 0.0
            if noiseAmp > 0 {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let u = Double((state >> 33) & 0x7FFF_FFFF) / Double(0x7FFF_FFFF) - 0.5
                noise = u * 2.0 * noiseAmp
            }
            samples[i] = Float(max(-0.95, min(0.95, env * sig + noise)))
        }
        return WaveAudioIngestion.encodePCM16WAV(samples: samples, sampleRate: Int(sr))
    }

    /// Simulates loudspeaker-to-microphone recapture distortions: room echo smear, gain scaling,
    /// low-pass attenuation of high frequencies, additive ambient room noise, and coarse quantization.
    private func simulateSpeakerToMicRecapture(
        originalWAV: Data,
        gain: Double,
        echoDelaySamples: Int,
        echoAttenuation: Double,
        highBandAttenuation: Double,
        noiseAmp: Double,
        seed: UInt64
    ) throws -> Data {
        guard case .success(let cap) = WaveAudioIngestion.ingestWAV(
            data: originalWAV,
            captureID: "recapture-src",
            setupID: setupID,
            routeID: routeID
        ) else {
            throw NSError(domain: "LAIdentityNoteTest", code: 100)
        }
        let src = cap.samples
        let n = src.count
        var filtered = [Double](repeating: 0.0, count: n)
        // Simple 1-pole low-pass simulating speaker/mic high-frequency roll-off.
        let alpha = max(0.05, min(1.0, 1.0 - highBandAttenuation))
        var prev = 0.0
        for i in 0..<n {
            let x = Double(src[i])
            prev = prev + alpha * (x - prev)
            filtered[i] = prev
        }
        var state = seed &+ 0x517C_C1B7_2722_0A95
        var out = [Float](repeating: 0.0, count: n)
        for i in 0..<n {
            let echo = i >= echoDelaySamples ? echoAttenuation * filtered[i - echoDelaySamples] : 0.0
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let u = Double((state >> 33) & 0x7FFF_FFFF) / Double(0x7FFF_FFFF) - 0.5
            let val = gain * (filtered[i] + echo) + u * 2.0 * noiseAmp
            // Coarse 8-bit codec-like quantization simulation
            let quantized = (val * 128.0).rounded() / 128.0
            out[i] = Float(max(-0.98, min(0.98, quantized)))
        }
        return WaveAudioIngestion.encodePCM16WAV(samples: out, sampleRate: Int(sr))
    }

    private func writeWAVFile(
        data: Data,
        in dir: URL,
        name: String
    ) throws -> (url: URL, sha256: String, extracted: ExtractedWaveFeatures) {
        let url = dir.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        let sha = WaveAudioIngestion.sha256Hex(data)
        guard case .success(let cap) = WaveAudioIngestion.ingestWAV(
            data: data,
            captureID: name,
            setupID: setupID,
            routeID: routeID
        ) else {
            throw NSError(domain: "LAIdentityNoteTest", code: 101)
        }
        let ext = PredictiveWaveFeatureExtractor.extract(from: cap)
        return (url, sha, ext)
    }

    private func buildLinearProfile(
        liquidID: String,
        baseLowAmp: Double,
        lowTempSlope: Double,
        baseUpperAmp: Double,
        decayBase: Double,
        decayTempSlope: Double,
        modelVersion: String
    ) throws -> LiquidWaveLinearProfile {
        let temps = [16.0, 18.0, 20.0, 22.0, 24.0, 26.0]
        var recs: [LabeledWaveTrainingRecord] = []
        for (idx, tempC) in temps.enumerated() {
            let dt = tempC - 20.0
            let wav = synthAcousticWAV(
                lowAmp: max(0.01, baseLowAmp + lowTempSlope * dt),
                midAmp: 0.40,
                upperAmp: baseUpperAmp,
                decayRatePerSec: max(4.0, decayBase + decayTempSlope * dt),
                seed: UInt64(idx + 300)
            )
            let capID = "TR_\(liquidID)_\(idx)"
            guard case .success(let cap) = WaveAudioIngestion.ingestWAV(
                data: wav, captureID: capID, setupID: setupID, routeID: routeID
            ) else {
                throw NSError(domain: "LAIdentityNoteTest", code: 102)
            }
            let ext = PredictiveWaveFeatureExtractor.extract(from: cap)
            let obs = WaveObservation(
                featureNames: ext.featureNames,
                values: ext.values,
                variances: ext.variances,
                validMask: ext.validMask,
                temperatureC: tempC,
                temperatureVarianceC2: 0.04,
                thermalProvenance: "qualifiedLiquidTemperature",
                setupID: setupID,
                captureID: capID
            )
            recs.append(LabeledWaveTrainingRecord(
                sampleID: "SAMPLE_\(liquidID)_\(idx)",
                sessionID: "SESSION_\(liquidID)",
                dayID: "DAY_1",
                liquidID: liquidID,
                setupID: setupID,
                observation: obs
            ))
        }
        return try WaveLinearModelTrainer.fitProfile(
            liquidID: liquidID,
            setupID: setupID,
            records: recs,
            ridgeLambda: 0.0,
            modelVersion: modelVersion,
            validated: true
        )
    }

    // MARK: - IN01: Same validated substance, three temperatures/waveforms, unchanged note ID

    func testIN01_SameValidatedSubstanceThreeTemperaturesAndWaveformsUnchangedNoteID() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try LAIdentityNoteArchiveStore(snapshotURL: dir.appendingPathComponent("archive.json"))
        let noteLibrary = LAExistingMolecularNoteLibraryAdapter()

        let water = LASubstanceRecord(
            id: "LA-SUB-0001",
            name: "Water",
            compositionKey: "H2O",
            formulaDisplay: "H₂O",
            identityStatus: .validated,
            provenance: "predictive_brain+reference_standard"
        )
        try await store.upsertSubstance(water, actor: "testIN01")

        let initialOutcome = try await store.linkAuthoritativeNote(
            forSubstanceID: water.id,
            using: noteLibrary,
            actor: "testIN01"
        )
        guard case .linked(let initialNoteLink) = initialOutcome else {
            return XCTFail("Expected initial authoritative note link for validated H2O")
        }

        // Append three distinct measured waveforms at 10°C, 22°C, and 45°C.
        let conditions: [(id: String, tempC: Double, low: Double, upper: Double, decay: Double)] = [
            ("WAV-H2O-10C", 10.0, 0.08, 0.11, 14.0),
            ("WAV-H2O-22C", 22.0, 0.11, 0.08, 18.0),
            ("WAV-H2O-45C", 45.0, 0.19, 0.05, 25.0)
        ]

        var invariantMatches = 0
        for (idx, c) in conditions.enumerated() {
            let wavData = synthAcousticWAV(
                lowAmp: c.low, midAmp: 0.40, upperAmp: c.upper,
                decayRatePerSec: c.decay, seed: UInt64(10 + idx)
            )
            let saved = try writeWAVFile(data: wavData, in: dir, name: "\(c.id).wav")
            let waveRec = LAAcousticWaveRecord(
                waveID: c.id,
                substanceID: water.id,
                originalWAVPath: saved.url.path,
                wavSHA256: saved.sha256,
                sampleRateHz: sr,
                featuresVersion: "PWB-FEAT-v1",
                featureNames: saved.extracted.featureNames,
                extractedFeatures: saved.extracted.values,
                temperatureC: c.tempC,
                temperatureUncertaintyC: 0.2,
                temperatureSource: "qualifiedLiquidTemperature",
                setupID: setupID
            )
            try await store.appendAcousticWave(waveRec, actor: "testIN01")

            let recheck = try await store.linkAuthoritativeNote(
                forSubstanceID: water.id,
                using: noteLibrary,
                actor: "testIN01"
            )
            if case .alreadyLinkedUnchanged(let currentLink) = recheck,
               currentLink.existingNoteID == initialNoteLink.existingNoteID,
               currentLink.authoritativeFrequenciesHz == initialNoteLink.authoritativeFrequenciesHz {
                invariantMatches += 1
            }
        }

        let storedWaves = await store.waves(forSubstanceID: water.id)
        XCTAssertEqual(storedWaves.count, 3, "All 3 variable temperature waveforms must be preserved under one Substance ID")
        XCTAssertEqual(Set(storedWaves.map(\.wavSHA256)).count, 3, "All 3 waveforms must have distinct WAV hashes")
        XCTAssertEqual(invariantMatches, 3, "Note mapping invariance across waveform/temperature changes must be 100% (3/3)")

        let history = await store.noteLinkHistory(forSubstanceID: water.id)
        XCTAssertEqual(history.count, 1, "Only one authoritative note link should exist for unchanged library version")
        XCTAssertEqual(history[0].existingNoteID, initialNoteLink.existingNoteID)
    }

    // MARK: - IN02: Provisional user label does not create authoritative note link

    func testIN02_ProvisionalUserLabelDoesNotCreateAuthoritativeNoteLink() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try LAIdentityNoteArchiveStore(snapshotURL: dir.appendingPathComponent("archive.json"))
        let noteLibrary = LAExistingMolecularNoteLibraryAdapter()

        let provisional = LASubstanceRecord(
            id: "LA-SUB-PROV-01",
            name: "Water (spoken user label)",
            compositionKey: "H2O",
            identityStatus: .provisional,
            provenance: "spokenUser_unvalidated"
        )
        try await store.upsertSubstance(provisional, actor: "testIN02")

        do {
            _ = try await store.linkAuthoritativeNote(
                forSubstanceID: provisional.id,
                using: noteLibrary,
                actor: "testIN02"
            )
            XCTFail("Provisional user label must NOT create an authoritative note link")
        } catch let err as LAArchiveError {
            XCTAssertEqual(err, .provisionalIdentityCannotLinkNote(substanceID: provisional.id, status: .provisional))
        }

        let unknown = LASubstanceRecord(
            id: "LA-SUB-UNK-01",
            name: "Unknown Liquid",
            compositionKey: "H2O",
            identityStatus: .unknown,
            provenance: "unresolved"
        )
        try await store.upsertSubstance(unknown, actor: "testIN02")

        do {
            _ = try await store.linkAuthoritativeNote(
                forSubstanceID: unknown.id,
                using: noteLibrary,
                actor: "testIN02"
            )
            XCTFail("Unknown substance must NOT create an authoritative note link")
        } catch let err as LAArchiveError {
            XCTAssertEqual(err, .provisionalIdentityCannotLinkNote(substanceID: unknown.id, status: .unknown))
        }

        let provLink = await store.activeNoteLink(forSubstanceID: provisional.id)
        let unkLink = await store.activeNoteLink(forSubstanceID: unknown.id)
        XCTAssertNil(provLink)
        XCTAssertNil(unkLink)
    }

    // MARK: - IN03: Unknown composition key produces note-unavailable, not a fabricated note

    func testIN03_UnknownCompositionKeyProducesNoteUnavailableNotFabricatedNote() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try LAIdentityNoteArchiveStore(snapshotURL: dir.appendingPathComponent("archive.json"))
        let noteLibrary = LAExistingMolecularNoteLibraryAdapter()

        // 1. Completely unknown formulation key must return .unavailable (no fabricated note).
        let unknownFormulation = LASubstanceRecord(
            id: "LA-SUB-EXOTIC-01",
            name: "Unregistered Buffer Mixture",
            compositionKey: "UNREGISTERED_BUFFER_X99_0.4M",
            identityStatus: .validated,
            provenance: "lab_formulation"
        )
        try await store.upsertSubstance(unknownFormulation, actor: "testIN03")

        let outcome1 = try await store.linkAuthoritativeNote(
            forSubstanceID: unknownFormulation.id,
            using: noteLibrary,
            actor: "testIN03"
        )
        if case .unavailable(let reason) = outcome1 {
            XCTAssertTrue(reason.contains("NOTE_UNAVAILABLE"))
        } else {
            XCTFail("Expected .unavailable for unknown composition key, got \(outcome1)")
        }
        let link1 = await store.activeNoteLink(forSubstanceID: unknownFormulation.id)
        XCTAssertNil(link1, "No fabricated note link may be persisted for unknown composition key")

        // 2. Section 1 rule: H2O2 is hydrogen peroxide, NOT "H + O2".
        let peroxideLookup = noteLibrary.lookupNote(forCompositionKey: "H2O2")
        guard case .found(let h2o2Desc) = peroxideLookup else {
            return XCTFail("Expected H2O2 to resolve in existing molecular note library")
        }
        let wrongMixtureLookup = noteLibrary.lookupNote(forCompositionKey: "H + O2")
        if case .unavailable = wrongMixtureLookup {
            // Expected
        } else {
            XCTFail("H + O2 must NOT resolve to H2O2 or a fabricated note; got \(wrongMixtureLookup)")
        }
        let waterLookup = noteLibrary.lookupNote(forCompositionKey: "H2O")
        guard case .found(let h2oDesc) = waterLookup else {
            return XCTFail("Expected H2O to resolve in existing molecular note library")
        }
        XCTAssertNotEqual(h2oDesc.existingNoteID, h2o2Desc.existingNoteID, "H2O and H2O2 must map to distinct authoritative notes")
    }

    // MARK: - IN04: WAV SHA-256 mismatch is rejected before storage

    func testIN04_WAVSHA256MismatchRejectedBeforeStorage() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try LAIdentityNoteArchiveStore(snapshotURL: dir.appendingPathComponent("archive.json"))
        let water = LASubstanceRecord(
            id: "LA-SUB-0001",
            name: "Water",
            compositionKey: "H2O",
            identityStatus: .validated,
            provenance: "lab_standard"
        )
        try await store.upsertSubstance(water, actor: "testIN04")

        let wavData = synthAcousticWAV(lowAmp: 0.10, midAmp: 0.40, upperAmp: 0.08, seed: 41)
        let saved = try writeWAVFile(data: wavData, in: dir, name: "water_tampered.wav")

        // Tamper 1 byte on disk after computing hash.
        var tampered = wavData
        tampered[tampered.count - 1] ^= 0xFF
        try tampered.write(to: saved.url, options: .atomic)
        let actualTamperedHash = WaveAudioIngestion.sha256Hex(tampered)

        let badWave = LAAcousticWaveRecord(
            waveID: "WAV-TAMPERED-01",
            substanceID: water.id,
            originalWAVPath: saved.url.path,
            wavSHA256: saved.sha256, // Does not match tampered file bytes!
            sampleRateHz: sr,
            featuresVersion: "PWB-FEAT-v1",
            featureNames: saved.extracted.featureNames,
            extractedFeatures: saved.extracted.values,
            temperatureC: 21.0,
            temperatureSource: "qualifiedLiquidTemperature",
            setupID: setupID
        )

        do {
            _ = try await store.appendAcousticWave(badWave, actor: "testIN04")
            XCTFail("Expected WAV SHA-256 mismatch to be rejected before storage")
        } catch let err as LAArchiveError {
            XCTAssertEqual(
                err,
                .wavSHA256Mismatch(waveID: "WAV-TAMPERED-01", expected: saved.sha256, actual: actualTamperedHash)
            )
        }

        let storedWaves = await store.waves(forSubstanceID: water.id)
        XCTAssertTrue(storedWaves.isEmpty, "Rejected WAV must never be stored in the archive")
    }

    // MARK: - IN05: Note library version change retains historical note link and records new version explicitly

    func testIN05_NoteLibraryVersionChangeRetainsHistoricalLinkAndRecordsNewVersionExplicitly() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try LAIdentityNoteArchiveStore(snapshotURL: dir.appendingPathComponent("archive.json"))
        let water = LASubstanceRecord(
            id: "LA-SUB-0001",
            name: "Water",
            compositionKey: "H2O",
            identityStatus: .validated,
            provenance: "lab_standard"
        )
        try await store.upsertSubstance(water, actor: "testIN05")

        let libV1 = VersionedMockNoteLibrary(
            libraryVersion: "MolNoteLib-v1.0",
            map: [
                "H2O": LAExistingNoteDescriptor(
                    existingNoteID: "NOTE-H2O-V1",
                    noteLibraryVersion: "MolNoteLib-v1.0",
                    compositionKey: "H2O",
                    displayNoteName: "G4-B4-D5 (v1)",
                    baseFrequenciesHz: [392.00, 493.88, 587.33]
                )
            ]
        )
        let libV2 = VersionedMockNoteLibrary(
            libraryVersion: "MolNoteLib-v2.0",
            map: [
                "H2O": LAExistingNoteDescriptor(
                    existingNoteID: "NOTE-H2O-V2",
                    noteLibraryVersion: "MolNoteLib-v2.0",
                    compositionKey: "H2O",
                    displayNoteName: "C4-E4-G4-C5 (v2)",
                    baseFrequenciesHz: [261.63, 329.63, 392.00, 523.25]
                )
            ]
        )

        let out1 = try await store.linkAuthoritativeNote(forSubstanceID: water.id, using: libV1, actor: "testIN05")
        guard case .linked(let v1Link) = out1 else {
            return XCTFail("Expected v1 link creation")
        }

        let out2 = try await store.linkAuthoritativeNote(forSubstanceID: water.id, using: libV2, actor: "testIN05")
        guard case .supersededAndLinked(let prev, let curr) = out2 else {
            return XCTFail("Expected version upgrade to supersede previous link and append new link")
        }

        XCTAssertEqual(prev.linkID, v1Link.linkID)
        XCTAssertEqual(prev.existingNoteID, "NOTE-H2O-V1")
        XCTAssertEqual(prev.noteLibraryVersion, "MolNoteLib-v1.0")
        XCTAssertFalse(prev.isActive)
        XCTAssertNotNil(prev.supersededAt)

        XCTAssertEqual(curr.existingNoteID, "NOTE-H2O-V2")
        XCTAssertEqual(curr.noteLibraryVersion, "MolNoteLib-v2.0")
        XCTAssertTrue(curr.isActive)
        XCTAssertNil(curr.supersededAt)

        let history = await store.noteLinkHistory(forSubstanceID: water.id)
        XCTAssertEqual(history.count, 2, "Historical v1 link MUST be retained alongside new v2 link")
        let audit = await store.auditEntries()
        XCTAssertTrue(audit.contains(where: { $0.action == "SUPERSEDE_NOTE_LINK" && ($0.notes?.contains("MolNoteLib-v2.0") ?? false) }))
    }

    // MARK: - IN06: Digital acoustic replay matches held-out waveform without leakage

    func testIN06_DigitalAcousticReplayMatchesHeldOutWaveformWithoutLeakage() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try LAIdentityNoteArchiveStore(snapshotURL: dir.appendingPathComponent("archive.json"))

        let water = LASubstanceRecord(id: "LA-SUB-WATER", name: "Water", compositionKey: "H2O", identityStatus: .validated, provenance: "lab")
        let oil = LASubstanceRecord(id: "LA-SUB-OIL", name: "Soybean Oil", compositionKey: "OIL_VEG", identityStatus: .validated, provenance: "lab")
        try await store.upsertSubstance(water, actor: "testIN06")
        try await store.upsertSubstance(oil, actor: "testIN06")

        // Archive training recordings (Session A)
        let waterTrainWAV = synthAcousticWAV(lowAmp: 0.10, midAmp: 0.40, upperAmp: 0.08, decayRatePerSec: 16.0, seed: 101)
        let oilTrainWAV = synthAcousticWAV(lowAmp: 0.36, midAmp: 0.40, upperAmp: 0.24, decayRatePerSec: 32.0, seed: 102)
        let wSaved = try writeWAVFile(data: waterTrainWAV, in: dir, name: "water_train.wav")
        let oSaved = try writeWAVFile(data: oilTrainWAV, in: dir, name: "oil_train.wav")

        try await store.appendAcousticWave(LAAcousticWaveRecord(
            waveID: "WAV-WATER-TRAIN-1", substanceID: water.id, originalWAVPath: wSaved.url.path,
            wavSHA256: wSaved.sha256, sampleRateHz: sr, featuresVersion: "PWB-FEAT-v1",
            featureNames: wSaved.extracted.featureNames, extractedFeatures: wSaved.extracted.values,
            temperatureC: 21.0, temperatureSource: "qualifiedLiquidTemperature", setupID: setupID
        ))
        try await store.appendAcousticWave(LAAcousticWaveRecord(
            waveID: "WAV-OIL-TRAIN-1", substanceID: oil.id, originalWAVPath: oSaved.url.path,
            wavSHA256: oSaved.sha256, sampleRateHz: sr, featuresVersion: "PWB-FEAT-v1",
            featureNames: oSaved.extracted.featureNames, extractedFeatures: oSaved.extracted.values,
            temperatureC: 21.0, temperatureSource: "qualifiedLiquidTemperature", setupID: setupID
        ))

        let archivedWaves = await store.allWaves()

        // 1. Verify leakage guard blocks exact-file replay when only that single exact training file exists.
        let singleWaveLeakCheck = LAAcousticReplayRecognizer.recognize(
            queryWAVData: waterTrainWAV,
            channel: .digitalReplay,
            archiveWaves: [archivedWaves.first(where: { $0.waveID == "WAV-WATER-TRAIN-1" })!]
        )
        XCTAssertEqual(singleWaveLeakCheck.decision, .abstained)
        XCTAssertEqual(singleWaveLeakCheck.decisionReason, "TRAINING_LEAKAGE_GUARD_ONLY_EXACT_RECORDING_PRESENT")

        // 2. Held-out recordings from a distinct session / slightly different noise & temp (ZERO file leakage).
        let waterHeldOutWAV = synthAcousticWAV(lowAmp: 0.105, midAmp: 0.40, upperAmp: 0.082, decayRatePerSec: 16.5, seed: 901)
        let oilHeldOutWAV = synthAcousticWAV(lowAmp: 0.355, midAmp: 0.40, upperAmp: 0.235, decayRatePerSec: 31.2, seed: 902)
        XCTAssertNotEqual(WaveAudioIngestion.sha256Hex(waterHeldOutWAV), wSaved.sha256)
        XCTAssertNotEqual(WaveAudioIngestion.sha256Hex(oilHeldOutWAV), oSaved.sha256)

        let waterEvent = LAAcousticReplayRecognizer.recognize(
            queryWAVData: waterHeldOutWAV,
            channel: .digitalReplay,
            archiveWaves: archivedWaves
        )
        let oilEvent = LAAcousticReplayRecognizer.recognize(
            queryWAVData: oilHeldOutWAV,
            channel: .digitalReplay,
            archiveWaves: archivedWaves
        )

        XCTAssertEqual(waterEvent.mode, .acousticWavReplay)
        XCTAssertEqual(waterEvent.channel, .digitalReplay)
        XCTAssertEqual(waterEvent.decision, .matched)
        XCTAssertEqual(waterEvent.matchedID, "WAV-WATER-TRAIN-1")
        XCTAssertEqual(waterEvent.matchedSubstanceID, water.id)
        XCTAssertFalse(waterEvent.establishesPhysicalPresence, "Replay must NEVER claim physical water is present")
        XCTAssertFalse(waterEvent.validAsIndependentChemicalEvidence)
        XCTAssertTrue(waterEvent.scores.allSatisfy { !$0.isCalibratedProbability })

        XCTAssertEqual(oilEvent.decision, .matched)
        XCTAssertEqual(oilEvent.matchedSubstanceID, oil.id)

        let report = LAReplayEvaluator.evaluate(
            queries: [
                LAReplayEvaluationQuery(queryID: "Q1", expectedSubstanceID: water.id, event: waterEvent),
                LAReplayEvaluationQuery(queryID: "Q2", expectedSubstanceID: oil.id, event: oilEvent)
            ],
            mode: .acousticWavReplay,
            channel: .digitalReplay,
            k: 2,
            librarySize: archivedWaves.count,
            integrityChecksPassed: 2,
            integrityChecksTotal: 2
        )
        XCTAssertEqual(report.top1IdentificationAccuracy, 1.0, accuracy: 1e-9)
        XCTAssertEqual(report.falseAcceptRate, 0.0, accuracy: 1e-9)
        XCTAssertEqual(report.calibrationLabel, "UNCALIBRATED_SIMILARITY_NOT_PROBABILITY")
    }

    // MARK: - IN07: Loudspeaker-to-microphone replay reports degradation/abstention and confusion matrix

    func testIN07_LoudspeakerToMicrophoneReplayReportsDegradationAbstentionAndConfusionMatrix() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try LAIdentityNoteArchiveStore(snapshotURL: dir.appendingPathComponent("archive.json"))
        let water = LASubstanceRecord(id: "LA-SUB-WATER", name: "Water", compositionKey: "H2O", identityStatus: .validated, provenance: "lab")
        let oil = LASubstanceRecord(id: "LA-SUB-OIL", name: "Oil", compositionKey: "OIL_VEG", identityStatus: .validated, provenance: "lab")
        try await store.upsertSubstance(water)
        try await store.upsertSubstance(oil)

        let waterClean = synthAcousticWAV(lowAmp: 0.10, midAmp: 0.40, upperAmp: 0.08, decayRatePerSec: 16.0, seed: 201)
        let oilClean = synthAcousticWAV(lowAmp: 0.36, midAmp: 0.40, upperAmp: 0.24, decayRatePerSec: 32.0, seed: 202)
        let wSaved = try writeWAVFile(data: waterClean, in: dir, name: "water_ref.wav")
        let oSaved = try writeWAVFile(data: oilClean, in: dir, name: "oil_ref.wav")

        try await store.appendAcousticWave(LAAcousticWaveRecord(
            waveID: "WAV-W-REF", substanceID: water.id, originalWAVPath: wSaved.url.path,
            wavSHA256: wSaved.sha256, sampleRateHz: sr, featuresVersion: "PWB-FEAT-v1",
            featureNames: wSaved.extracted.featureNames, extractedFeatures: wSaved.extracted.values,
            temperatureC: 21.0, temperatureSource: "qualifiedLiquidTemperature", setupID: setupID
        ))
        try await store.appendAcousticWave(LAAcousticWaveRecord(
            waveID: "WAV-O-REF", substanceID: oil.id, originalWAVPath: oSaved.url.path,
            wavSHA256: oSaved.sha256, sampleRateHz: sr, featuresVersion: "PWB-FEAT-v1",
            featureNames: oSaved.extracted.featureNames, extractedFeatures: oSaved.extracted.values,
            temperatureC: 21.0, temperatureSource: "qualifiedLiquidTemperature", setupID: setupID
        ))

        let waves = await store.allWaves()

        // 1. Mild speaker-to-mic recapture of Water (slight echo & low noise)
        let waterMildRecapture = try simulateSpeakerToMicRecapture(
            originalWAV: waterClean, gain: 0.72, echoDelaySamples: 48,
            echoAttenuation: 0.10, highBandAttenuation: 0.12, noiseAmp: 0.002, seed: 701
        )
        // 2. Severely degraded speaker-to-mic recapture (heavy room smear + heavy high-band roll-off + loud noise)
        let waterSevereDegraded = try simulateSpeakerToMicRecapture(
            originalWAV: waterClean, gain: 0.25, echoDelaySamples: 320,
            echoAttenuation: 0.65, highBandAttenuation: 0.88, noiseAmp: 0.28, seed: 702
        )
        // 3. Unseen / unrelated audio (out-of-library high-frequency whistle + white noise)
        let unseenAudio = synthAcousticWAV(lowAmp: 0.005, midAmp: 0.02, upperAmp: 0.55, decayRatePerSec: 3.0, noiseAmp: 0.08, seed: 703)

        let evMild = LAAcousticReplayRecognizer.recognize(
            queryWAVData: waterMildRecapture, channel: .loudspeakerToMicrophoneRecapture, archiveWaves: waves
        )
        let evSevere = LAAcousticReplayRecognizer.recognize(
            queryWAVData: waterSevereDegraded, channel: .loudspeakerToMicrophoneRecapture, archiveWaves: waves
        )
        let evUnseen = LAAcousticReplayRecognizer.recognize(
            queryWAVData: unseenAudio, channel: .loudspeakerToMicrophoneRecapture, archiveWaves: waves
        )

        XCTAssertEqual(evSevere.channel, .loudspeakerToMicrophoneRecapture)
        XCTAssertEqual(evSevere.decision, .abstained, "Severely degraded speaker-to-mic recapture must report abstention rather than false match")
        XCTAssertEqual(evUnseen.decision, .abstained, "Unseen/unrelated audio must not be falsely accepted")

        let report = LAReplayEvaluator.evaluate(
            queries: [
                LAReplayEvaluationQuery(queryID: "MIC-1", expectedSubstanceID: water.id, event: evMild),
                LAReplayEvaluationQuery(queryID: "MIC-2", expectedSubstanceID: water.id, event: evSevere),
                LAReplayEvaluationQuery(queryID: "MIC-3", expectedSubstanceID: nil, event: evUnseen)
            ],
            mode: .acousticWavReplay,
            channel: .loudspeakerToMicrophoneRecapture,
            k: 2,
            librarySize: waves.count,
            hardwareDescriptor: "simulated-speaker-mic-channel"
        )

        XCTAssertEqual(report.channel, .loudspeakerToMicrophoneRecapture)
        XCTAssertEqual(report.totalQueries, 3)
        XCTAssertEqual(report.falseAcceptRate, 0.0, accuracy: 1e-9)
        XCTAssertGreaterThan(report.abstentionRate, 0.0, "Abstention rate must be explicitly reported alongside error")
        XCTAssertNotNil(report.confusionMatrix[water.id], "Confusion matrix must include known substance row")
        XCTAssertEqual(report.confusionMatrix[water.id]?["ABSTAINED"], 1, "Confusion matrix must record severe-degradation abstention")
        XCTAssertEqual(report.confusionMatrix["UNKNOWN_OR_UNSEEN"]?["ABSTAINED"], 1, "Confusion matrix must record unseen-audio abstention")
    }

    // MARK: - IN08: Musical playback matches existing note ID; test collisions and alternate instruments

    func testIN08_MusicalPlaybackMatchesExistingNoteIDAndDetectsCollisionsAndAlternateInstruments() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try LAIdentityNoteArchiveStore(snapshotURL: dir.appendingPathComponent("archive.json"))
        let noteLibrary = LAExistingMolecularNoteLibraryAdapter()

        let water = LASubstanceRecord(id: "LA-SUB-WATER", name: "Water", compositionKey: "H2O", identityStatus: .validated, provenance: "lab")
        let peroxide = LASubstanceRecord(id: "LA-SUB-H2O2", name: "Hydrogen Peroxide 3%", compositionKey: "H2O2_3PCT_AQ", identityStatus: .validated, provenance: "lab")
        let milk = LASubstanceRecord(id: "LA-SUB-MILK", name: "Whole Milk", compositionKey: "MILK_WHOLE", identityStatus: .validated, provenance: "lab")
        try await store.upsertSubstance(water)
        try await store.upsertSubstance(peroxide)
        try await store.upsertSubstance(milk)

        guard case .linked(let waterLink) = try await store.linkAuthoritativeNote(forSubstanceID: water.id, using: noteLibrary),
              case .linked(let peroxideLink) = try await store.linkAuthoritativeNote(forSubstanceID: peroxide.id, using: noteLibrary),
              case .linked = try await store.linkAuthoritativeNote(forSubstanceID: milk.id, using: noteLibrary) else {
            return XCTFail("Expected all three authoritative note links to succeed")
        }

        let activeLinks = await store.allActiveNoteLinks()

        // 1. Test playback across 4 different instrument timbres (pure sine, warm bell, bowed string, reed organ).
        let timbres: [LAMusicalReplayRecognizer.InstrumentTimbre] = [.pureSine, .warmBell, .bowedString, .reedOrgan]
        for timbre in timbres {
            let wav = LAMusicalReplayRecognizer.synthesizeNotePlaybackWAV(
                frequenciesHz: waterLink.authoritativeFrequenciesHz,
                timbre: timbre
            )
            let ev = LAMusicalReplayRecognizer.recognize(
                queryWAVData: wav,
                channel: .digitalReplay,
                activeNoteLinks: activeLinks
            )
            XCTAssertEqual(ev.mode, .musicalNoteReplay)
            XCTAssertEqual(ev.decision, .matched, "Instrument timbre '\(timbre.rawValue)' must match Water's authoritative note")
            XCTAssertEqual(ev.matchedID, waterLink.existingNoteID)
            XCTAssertEqual(ev.matchedSubstanceID, water.id)
            XCTAssertFalse(ev.establishesPhysicalPresence)
            XCTAssertFalse(ev.validAsIndependentChemicalEvidence)
        }

        // Verify Peroxide matches its own distinct note ID.
        let peroxideWAV = LAMusicalReplayRecognizer.synthesizeNotePlaybackWAV(
            frequenciesHz: peroxideLink.authoritativeFrequenciesHz,
            timbre: .warmBell
        )
        let peroxideEvent = LAMusicalReplayRecognizer.recognize(
            queryWAVData: peroxideWAV,
            channel: .digitalReplay,
            activeNoteLinks: activeLinks
        )
        XCTAssertEqual(peroxideEvent.decision, .matched)
        XCTAssertEqual(peroxideEvent.matchedID, peroxideLink.existingNoteID)
        XCTAssertEqual(peroxideEvent.matchedSubstanceID, peroxide.id)

        // 2. Collision test: add a second distinct substance ID resolving to the exact same existing note ID.
        let tapWater = LASubstanceRecord(
            id: "LA-SUB-WATER-BATCH-B",
            name: "Water (Tap Formulation)",
            compositionKey: "H2O",
            identityStatus: .validated,
            provenance: "lab"
        )
        try await store.upsertSubstance(tapWater)
        _ = try await store.linkAuthoritativeNote(forSubstanceID: tapWater.id, using: noteLibrary)

        let linksWithCollision = await store.allActiveNoteLinks()
        let waterPlayback = LAMusicalReplayRecognizer.synthesizeNotePlaybackWAV(
            frequenciesHz: waterLink.authoritativeFrequenciesHz,
            timbre: .pureSine
        )
        let collisionEvent = LAMusicalReplayRecognizer.recognize(
            queryWAVData: waterPlayback,
            channel: .digitalReplay,
            activeNoteLinks: linksWithCollision
        )
        XCTAssertEqual(collisionEvent.decision, .ambiguousCollision, "Distinct substances sharing the same note must report collision")
        XCTAssertEqual(collisionEvent.matchedID, waterLink.existingNoteID)
        XCTAssertNil(collisionEvent.matchedSubstanceID)
        XCTAssertEqual(Set(collisionEvent.collidingSubstanceIDs), Set([water.id, tapWater.id]))
    }

    // MARK: - IN09: Same note never used as independent chemical evidence when generated from claimed identity

    func testIN09_SameNoteNeverUsedAsIndependentChemicalEvidenceWhenGeneratedFromClaimedIdentity() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try LAIdentityNoteArchiveStore(snapshotURL: dir.appendingPathComponent("archive.json"))
        let noteLibrary = LAExistingMolecularNoteLibraryAdapter()

        let water = LASubstanceRecord(
            id: "LA-SUB-WATER",
            name: "Water",
            compositionKey: "H2O",
            identityStatus: .validated,
            provenance: "claimed_identity"
        )
        try await store.upsertSubstance(water)

        guard case .linked(let link) = try await store.linkAuthoritativeNote(
            forSubstanceID: water.id,
            using: noteLibrary,
            generatedFromClaimedIdentity: true
        ) else {
            return XCTFail("Expected note link")
        }

        // Direct circular-evidence check MUST reject using this note as independent chemical evidence.
        let check = LAIdentityNoteArchiveStore.validateNoteAsIndependentChemicalEvidence(
            noteLink: link,
            claimedSubstanceID: water.id
        )
        if case .invalidCircularEvidence(let reason) = check {
            XCTAssertTrue(reason.contains("CIRCULAR_EVIDENCE_BLOCKED"))
        } else {
            XCTFail("Expected circular evidence to be explicitly blocked, got \(check)")
        }

        // Replaying the generated note back through LAMusicalReplayRecognizer must ALSO keep
        // validAsIndependentChemicalEvidence == false and establishesPhysicalPresence == false.
        let playbackWAV = LAMusicalReplayRecognizer.synthesizeNotePlaybackWAV(
            frequenciesHz: link.authoritativeFrequenciesHz,
            timbre: .pureSine
        )
        let replayEvent = LAMusicalReplayRecognizer.recognize(
            queryWAVData: playbackWAV,
            channel: .digitalReplay,
            activeNoteLinks: [link]
        )
        XCTAssertEqual(replayEvent.decision, .matched)
        XCTAssertFalse(replayEvent.validAsIndependentChemicalEvidence, "Replayed identity-generated note must NEVER count as independent chemical evidence")
        XCTAssertFalse(replayEvent.establishesPhysicalPresence, "Replayed musical note must NEVER establish physical presence")

        // Verify 3D research boundary guard (Section 7).
        XCTAssertTrue(LA3DResearchBoundary.enforced.noteIDIsLabelIndexOnly)
        XCTAssertFalse(LA3DResearchBoundary.enforced.singleWaveOrNoteEstablishes3DStructure)
    }

    // MARK: - IN10: Duplicate wave IDs and concurrent writes are handled deterministically

    func testIN10_DuplicateWaveIDsAndConcurrentWritesHandledDeterministically() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let snapshotURL = dir.appendingPathComponent("concurrent_archive.json")
        let store = try LAIdentityNoteArchiveStore(snapshotURL: snapshotURL)

        let water = LASubstanceRecord(id: "LA-SUB-WATER", name: "Water", compositionKey: "H2O", identityStatus: .validated, provenance: "lab")
        try await store.upsertSubstance(water)

        // Pre-create 8 external WAV files on disk.
        var prepared: [(waveID: String, url: URL, sha: String, ext: ExtractedWaveFeatures)] = []
        for i in 0..<8 {
            let wav = synthAcousticWAV(
                lowAmp: 0.10 + Double(i) * 0.005, midAmp: 0.40, upperAmp: 0.08,
                decayRatePerSec: 16.0 + Double(i), seed: UInt64(500 + i)
            )
            let saved = try writeWAVFile(data: wav, in: dir, name: "concurrent_\(i).wav")
            prepared.append(("WAV-CONC-\(i)", saved.url, saved.sha256, saved.extracted))
        }

        // Launch 8 unique writes + 8 duplicate writes concurrently using TaskGroup.
        let localSR = self.sr
        let localSetupID = self.setupID
        let (successCount, duplicateCount) = await withTaskGroup(of: Bool.self) { group in
            for item in prepared {
                for _ in 0..<2 { // Each waveID attempted twice concurrently!
                    group.addTask {
                        let rec = LAAcousticWaveRecord(
                            waveID: item.waveID,
                            substanceID: water.id,
                            originalWAVPath: item.url.path,
                            wavSHA256: item.sha,
                            sampleRateHz: localSR,
                            featuresVersion: "PWB-FEAT-v1",
                            featureNames: item.ext.featureNames,
                            extractedFeatures: item.ext.values,
                            temperatureC: 21.0,
                            temperatureSource: "qualifiedLiquidTemperature",
                            setupID: localSetupID
                        )
                        do {
                            try await store.appendAcousticWave(rec, actor: "concurrent-worker")
                            return true
                        } catch let err as LAArchiveError where err == .duplicateWaveID(item.waveID) {
                            return false
                        } catch {
                            XCTFail("Unexpected error during concurrent write: \(error)")
                            return false
                        }
                    }
                }
            }
            var ok = 0
            var dup = 0
            for await succeeded in group {
                if succeeded { ok += 1 } else { dup += 1 }
            }
            return (ok, dup)
        }

        XCTAssertEqual(successCount, 8, "Exactly 8 unique waveIDs must succeed")
        XCTAssertEqual(duplicateCount, 8, "Exactly 8 duplicate waveIDs must be rejected deterministically")

        // Reload fresh store from disk to verify atomic snapshot persistence.
        let reloaded = try LAIdentityNoteArchiveStore(snapshotURL: snapshotURL)
        let persistedWaves = await reloaded.waves(forSubstanceID: water.id)
        XCTAssertEqual(persistedWaves.count, 8)
        XCTAssertEqual(Set(persistedWaves.map(\.waveID)), Set(prepared.map(\.waveID)))
    }

    // MARK: - IN11: Regression features change but note ID remains unchanged

    func testIN11_RegressionFeaturesChangeButNoteIDRemainsUnchanged() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try LAIdentityNoteArchiveStore(snapshotURL: dir.appendingPathComponent("archive.json"))
        let noteLibrary = LAExistingMolecularNoteLibraryAdapter()

        let water = LASubstanceRecord(
            id: "LA-SUB-WATER",
            name: "Water",
            compositionKey: "H2O",
            identityStatus: .validated,
            provenance: "predictive_regression"
        )
        try await store.upsertSubstance(water)
        guard case .linked(let initialLink) = try await store.linkAuthoritativeNote(forSubstanceID: water.id, using: noteLibrary) else {
            return XCTFail("Expected initial note link")
        }

        // Fit two distinct regression model revisions (v1 vs v2) with noticeably different wave features/slopes.
        let profileV1 = try buildLinearProfile(
            liquidID: water.id, baseLowAmp: 0.10, lowTempSlope: 0.002,
            baseUpperAmp: 0.08, decayBase: 16.0, decayTempSlope: 0.30, modelVersion: "REG-v1.0"
        )
        let profileV2 = try buildLinearProfile(
            liquidID: water.id, baseLowAmp: 0.22, lowTempSlope: -0.004,
            baseUpperAmp: 0.15, decayBase: 28.0, decayTempSlope: -0.60, modelVersion: "REG-v2.0"
        )
        XCTAssertNotEqual(profileV1.intercepts, profileV2.intercepts, "Regression feature intercepts must genuinely differ")

        let wavV1 = synthAcousticWAV(lowAmp: 0.10, midAmp: 0.40, upperAmp: 0.08, decayRatePerSec: 16.0, seed: 601)
        let wavV2 = synthAcousticWAV(lowAmp: 0.22, midAmp: 0.40, upperAmp: 0.15, decayRatePerSec: 28.0, seed: 602)
        let saved1 = try writeWAVFile(data: wavV1, in: dir, name: "reg_v1.wav")
        let saved2 = try writeWAVFile(data: wavV2, in: dir, name: "reg_v2.wav")
        XCTAssertNotEqual(saved1.extracted.values, saved2.extracted.values, "Extracted acoustic features must change")

        try await store.appendAcousticWave(LAAcousticWaveRecord(
            waveID: "WAV-REG-V1", substanceID: water.id, originalWAVPath: saved1.url.path,
            wavSHA256: saved1.sha256, sampleRateHz: sr, featuresVersion: "PWB-FEAT-v1",
            featureNames: saved1.extracted.featureNames, extractedFeatures: saved1.extracted.values,
            temperatureC: 20.0, temperatureSource: "qualifiedLiquidTemperature",
            setupID: setupID, modelVersion: profileV1.modelVersion
        ))
        try await store.appendAcousticWave(LAAcousticWaveRecord(
            waveID: "WAV-REG-V2", substanceID: water.id, originalWAVPath: saved2.url.path,
            wavSHA256: saved2.sha256, sampleRateHz: sr, featuresVersion: "PWB-FEAT-v2",
            featureNames: saved2.extracted.featureNames, extractedFeatures: saved2.extracted.values,
            temperatureC: 35.0, temperatureSource: "qualifiedLiquidTemperature",
            setupID: setupID, modelVersion: profileV2.modelVersion
        ))

        let afterLink = await store.activeNoteLink(forSubstanceID: water.id)
        XCTAssertEqual(afterLink?.existingNoteID, initialLink.existingNoteID, "Changing regression models/features must NEVER alter Note ID")
        XCTAssertEqual(afterLink?.authoritativeFrequenciesHz, initialLink.authoritativeFrequenciesHz)
    }

    // MARK: - IN12: Full identity -> archive -> note lookup -> replay -> audit path with unchanged frozen classifier

    func testIN12_FullIdentityArchiveNoteLookupReplayAuditPathPassesWithUnchangedFrozenClassifier() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Snapshot frozen classifier policy & SHA-256 BEFORE full pipeline execution.
        let frozenPolicyBefore = CompilerValidationPolicy.frozen
        let frozenHashBefore = PredictiveWaveBrain.frozenPolicySHA256()

        // Step 1: Predictive Acoustic/Thermal Brain identifies validated Water vs Oil.
        let waterProfile = try buildLinearProfile(
            liquidID: "H2O_DIST", baseLowAmp: 0.10, lowTempSlope: 0.002,
            baseUpperAmp: 0.08, decayBase: 16.0, decayTempSlope: 0.30, modelVersion: "PWB-IN12-v1"
        )
        let oilProfile = try buildLinearProfile(
            liquidID: "OIL_VEG", baseLowAmp: 0.36, lowTempSlope: -0.003,
            baseUpperAmp: 0.24, decayBase: 32.0, decayTempSlope: -0.50, modelVersion: "PWB-IN12-v1"
        )

        let liveWaterWAV = synthAcousticWAV(lowAmp: 0.104, midAmp: 0.40, upperAmp: 0.08, decayRatePerSec: 16.6, seed: 801)
        let thermal = ThermalContextInput(
            taylorAirTemp: TemperatureObservation(valueC: 22.0, standardUncertaintyC: 0.3, source: "taylor_air"),
            wallAirTemp: nil,
            liquidTempC: 22.0,
            liquidTempVarianceC2: 0.04,
            liquidThermalProvenance: "qualifiedLiquidTemperature"
        )
        var quarantine = QuarantinedEvidenceQueue()
        let brainTrace = PredictiveWaveBrain.run(
            wavData: liveWaterWAV,
            captureID: "LIVE-IN12-01",
            setupID: setupID,
            routeID: routeID,
            thermalInput: thermal,
            profiles: [waterProfile, oilProfile],
            quarantineQueue: &quarantine
        )
        guard case .boundedCandidate(let winner) = brainTrace.decisionOutcome else {
            return XCTFail("Expected real PredictiveWaveBrain to identify synthetic water, got \(brainTrace.decisionOutcome)")
        }
        XCTAssertEqual(winner.liquidID, "H2O_DIST")

        // Step 2: Persist Substance + external SHA-256 verified WAV into Independent Acoustic Archive.
        let snapshotURL = dir.appendingPathComponent("e2e_archive.json")
        let store = try LAIdentityNoteArchiveStore(snapshotURL: snapshotURL)
        let substance = LASubstanceRecord(
            id: "LA-SUB-0001",
            name: "Water",
            compositionKey: winner.liquidID,
            formulaDisplay: "H₂O",
            identityStatus: .validated,
            provenance: "PredictiveWaveBrain:\(brainTrace.traceDigestSHA256)"
        )
        try await store.upsertSubstance(substance, actor: "IN12-pipeline")

        let savedLive = try writeWAVFile(data: liveWaterWAV, in: dir, name: "live_water_22c.wav")
        try await store.appendAcousticWave(LAAcousticWaveRecord(
            waveID: "WAV-IN12-LIVE-1",
            substanceID: substance.id,
            originalWAVPath: savedLive.url.path,
            wavSHA256: savedLive.sha256,
            sampleRateHz: sr,
            featuresVersion: "PWB-FEAT-v1",
            featureNames: savedLive.extracted.featureNames,
            extractedFeatures: savedLive.extracted.values,
            temperatureC: 22.0,
            temperatureUncertaintyC: 0.2,
            temperatureSource: "qualifiedLiquidTemperature",
            setupID: setupID,
            modelVersion: winner.modelVersion
        ), actor: "IN12-pipeline")

        // Also archive Oil so multi-class replay separation is exercised.
        let oilSubstance = LASubstanceRecord(
            id: "LA-SUB-0002", name: "Vegetable Oil", compositionKey: "OIL_VEG",
            formulaDisplay: "Triglyceride", identityStatus: .validated, provenance: "reference_standard"
        )
        try await store.upsertSubstance(oilSubstance, actor: "IN12-pipeline")
        let oilWAV = synthAcousticWAV(lowAmp: 0.36, midAmp: 0.40, upperAmp: 0.24, decayRatePerSec: 32.0, seed: 802)
        let savedOil = try writeWAVFile(data: oilWAV, in: dir, name: "oil_22c.wav")
        try await store.appendAcousticWave(LAAcousticWaveRecord(
            waveID: "WAV-IN12-OIL-1",
            substanceID: oilSubstance.id,
            originalWAVPath: savedOil.url.path,
            wavSHA256: savedOil.sha256,
            sampleRateHz: sr,
            featuresVersion: "PWB-FEAT-v1",
            featureNames: savedOil.extracted.featureNames,
            extractedFeatures: savedOil.extracted.values,
            temperatureC: 22.0,
            temperatureSource: "qualifiedLiquidTemperature",
            setupID: setupID,
            modelVersion: winner.modelVersion
        ), actor: "IN12-pipeline")

        // Step 3: Link read-only Existing Molecular Note Library via Composition Key only.
        let noteLibrary = LAExistingMolecularNoteLibraryAdapter()
        guard case .linked(let waterNoteLink) = try await store.linkAuthoritativeNote(
            forSubstanceID: substance.id, using: noteLibrary, actor: "IN12-pipeline"
        ) else {
            return XCTFail("Expected authoritative water note link")
        }
        guard case .linked = try await store.linkAuthoritativeNote(
            forSubstanceID: oilSubstance.id, using: noteLibrary, actor: "IN12-pipeline"
        ) else {
            return XCTFail("Expected authoritative oil note link")
        }

        // Step 4a: Digital Acoustic WAV Replay on a held-out Water recording.
        let heldOutWaterWAV = synthAcousticWAV(lowAmp: 0.106, midAmp: 0.40, upperAmp: 0.081, decayRatePerSec: 16.9, seed: 899)
        let acousticReplayEvent = LAAcousticReplayRecognizer.recognize(
            queryWAVData: heldOutWaterWAV,
            channel: .digitalReplay,
            archiveWaves: await store.allWaves()
        )
        XCTAssertEqual(acousticReplayEvent.decision, .matched)
        XCTAssertEqual(acousticReplayEvent.matchedSubstanceID, substance.id)
        XCTAssertFalse(acousticReplayEvent.establishesPhysicalPresence)
        try await store.recordRecognitionEvent(acousticReplayEvent, actor: "IN12-pipeline")

        // Step 4b: Musical-Note Playback Replay on Water's authoritative note (using alternate instrument timbre).
        let musicalPlaybackWAV = LAMusicalReplayRecognizer.synthesizeNotePlaybackWAV(
            frequenciesHz: waterNoteLink.authoritativeFrequenciesHz,
            timbre: .warmBell
        )
        let musicalReplayEvent = LAMusicalReplayRecognizer.recognize(
            queryWAVData: musicalPlaybackWAV,
            channel: .digitalReplay,
            activeNoteLinks: await store.allActiveNoteLinks()
        )
        XCTAssertEqual(musicalReplayEvent.decision, .matched)
        XCTAssertEqual(musicalReplayEvent.matchedID, waterNoteLink.existingNoteID)
        XCTAssertEqual(musicalReplayEvent.matchedSubstanceID, substance.id)
        XCTAssertFalse(musicalReplayEvent.establishesPhysicalPresence)
        try await store.recordRecognitionEvent(musicalReplayEvent, actor: "IN12-pipeline")

        // Step 5: Reload snapshot from disk and verify complete Audit log + unchanged frozen classifier!
        let reloaded = try LAIdentityNoteArchiveStore(snapshotURL: snapshotURL)
        let events = await reloaded.recognitionEvents()
        let audit = await reloaded.auditEntries()

        XCTAssertEqual(events.count, 2)
        XCTAssertTrue(events.contains(where: { $0.mode == .acousticWavReplay && $0.matchedSubstanceID == substance.id }))
        XCTAssertTrue(events.contains(where: { $0.mode == .musicalNoteReplay && $0.matchedID == waterNoteLink.existingNoteID }))
        XCTAssertGreaterThanOrEqual(audit.count, 8, "Every mutation and recognition event must be audited")
        XCTAssertTrue(audit.allSatisfy { $0.schemaVersion == LAIdentityNoteArchiveSchema.version && !$0.newRecordHash.isEmpty })

        // Verify frozen chemical validation policy & hash are 100% unchanged.
        XCTAssertEqual(CompilerValidationPolicy.frozen, frozenPolicyBefore)
        XCTAssertEqual(PredictiveWaveBrain.frozenPolicySHA256(), frozenHashBefore)
    }
}
