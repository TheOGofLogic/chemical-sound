import Foundation
import XCTest
@testable import LiquidAnalyzer

// LA-BRAIN-EYES-EARS-001 / LA-BRAIN-EARS-001 / LA-BRAIN-DECISION-001
// Comprehensive Automated Integration & End-to-End Multimodal Verification Suite:
// - EE01–EE20: Eyes (thin wrapper around existing VisualLiquidContextAnalyzer),
//   Ears (Speech + Yes/No confirmation + Keyboard fallback), shared LAAudioLease,
//   persistent LAFileMemoryStore, Intelligent Stopping Rule, and Frozen Policy Protection.
// - E2E-EYES-EARS-001 (Scenarios A–E): Full integrated runs wired to real PredictiveWaveBrain.
// Synthetic software verification only; does NOT establish real-world liquid chemical accuracy.

private actor ScriptedVoiceMock: LAVoiceInput {
    private var replies: [Result<String, Error>]
    private(set) var callCount = 0

    init(_ replies: [Result<String, Error>]) {
        self.replies = replies
    }

    init(strings: [String]) {
        self.replies = strings.map { .success($0) }
    }

    func transcribeOnce() async throws -> String {
        callCount += 1
        if replies.isEmpty {
            return ""
        }
        let next = replies.removeFirst()
        return try next.get()
    }
}

private struct ScriptedKeyboardFallbackMock: LAKeyboardFallbackInput, Sendable {
    let typedValue: String?
    func requestTypedIdentity() async throws -> String? { typedValue }
}

private actor InMemoryTestStore: LAMemoryStore {
    private var items: [LAMemoryRecord] = []
    func save(_ record: LAMemoryRecord) async throws { items.append(record) }
    func allRecords() async throws -> [LAMemoryRecord] { items }
}

final class LAEyesEarsIntegrationTests: XCTestCase {
    private let sr = 48_000.0
    private let setupID = "CUP_01_5MM_W1_48K"
    private let routeID = "iPhone Microphone|Speaker"
    private let modelVer = "LA-BRAIN-EYES-EARS-001-PRE-B57"

    // MARK: - Synthetic Real-Brain Fixture Helpers (Deterministic, Zero External I/O)

    private func synthWAV(
        lowAmp: Double,
        midAmp: Double,
        upperAmp: Double,
        decayRatePerSec: Double = 18.0,
        noiseAmp: Double = 0.0004,
        seed: UInt64 = 7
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
            samples[i] = Float(env * sig + noise)
        }
        return WaveAudioIngestion.encodePCM16WAV(samples: samples, sampleRate: Int(sr))
    }

    private func buildProfile(
        liquidID: String,
        baseLowAmp: Double,
        lowTempSlope: Double,
        baseUpperAmp: Double,
        decayBase: Double,
        decayTempSlope: Double
    ) throws -> LiquidWaveLinearProfile {
        let temps = [16.0, 18.0, 20.0, 22.0, 24.0, 26.0]
        var recs: [LabeledWaveTrainingRecord] = []
        for (idx, tempC) in temps.enumerated() {
            let dt = tempC - 20.0
            let wav = synthWAV(
                lowAmp: max(0.01, baseLowAmp + lowTempSlope * dt),
                midAmp: 0.40,
                upperAmp: baseUpperAmp,
                decayRatePerSec: max(4.0, decayBase + decayTempSlope * dt),
                seed: UInt64(idx + 50)
            )
            let capID = "TRAIN_\(liquidID)_\(idx)"
            guard case .success(let cap) = WaveAudioIngestion.ingestWAV(
                data: wav, captureID: capID, setupID: setupID, routeID: routeID
            ) else {
                throw NSError(domain: "LAEyesEarsTest", code: 1)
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
                sampleID: "S_\(liquidID)_\(idx)",
                sessionID: "SES_\(liquidID)",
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
            modelVersion: modelVer,
            validated: true
        )
    }

    private func makeDistinctProfiles() throws -> [LiquidWaveLinearProfile] {
        let water = try buildProfile(
            liquidID: "WATER_SYNTH",
            baseLowAmp: 0.10, lowTempSlope: 0.002,
            baseUpperAmp: 0.08, decayBase: 16.0, decayTempSlope: 0.30
        )
        let oil = try buildProfile(
            liquidID: "OIL_SYNTH",
            baseLowAmp: 0.36, lowTempSlope: -0.003,
            baseUpperAmp: 0.24, decayBase: 32.0, decayTempSlope: -0.50
        )
        return [water, oil]
    }

    private func makeOverlappingProfiles() throws -> [LiquidWaveLinearProfile] {
        // Water and dilute saline deliberately overlap acoustically so Brain abstains
        // until Eyes provides label/barcode disambiguation (Scenario B).
        let water = try buildProfile(
            liquidID: "WATER_SYNTH",
            baseLowAmp: 0.12, lowTempSlope: 0.002,
            baseUpperAmp: 0.09, decayBase: 17.0, decayTempSlope: 0.25
        )
        let saline = try buildProfile(
            liquidID: "SALINE_SYNTH",
            baseLowAmp: 0.122, lowTempSlope: 0.002,
            baseUpperAmp: 0.091, decayBase: 17.2, decayTempSlope: 0.25
        )
        return [water, saline]
    }

    private func makeTempInput(_ tempC: Double) -> ThermalContextInput {
        ThermalContextInput(
            taylorAirTemp: TemperatureObservation(valueC: 21.0, standardUncertaintyC: 0.3, source: "taylor_digital_air"),
            wallAirTemp: nil,
            liquidTempC: tempC,
            liquidTempVarianceC2: 0.04,
            liquidThermalProvenance: "qualifiedLiquidTemperature"
        )
    }

    private func makeTempFileURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("LA_EyesEars_\(UUID().uuidString)_\(name).json")
    }

    // MARK: - EE01–EE06: Eyes Permission, Label OCR, Ingredient Extraction & Barcode Handling

    func testEE01CameraPermissionGrantedInitializesExistingEyesWrapper() async throws {
        let adapter = LAExistingVisualAnalyzerEyesAdapter(
            cameraState: .authorized,
            ocrTextOverride: "Purified Water"
        )
        let obs = try await adapter.inspectObservation()
        XCTAssertTrue(obs.initialized)
        XCTAssertEqual(obs.cameraState, .authorized)
        XCTAssertEqual(obs.sourceID, "VisualLiquidContextAnalyzer")
        XCTAssertNotNil(obs.visualHint)
    }

    func testEE02CameraPermissionDeniedFallsBackSafelyWithoutFalseEvidence() async throws {
        let adapter = LAExistingVisualAnalyzerEyesAdapter(
            cameraState: .denied,
            ocrTextOverride: "Purified Water" // Must NOT be read when camera permission is denied!
        )
        let obs = try await adapter.inspectObservation()
        XCTAssertFalse(obs.initialized)
        XCTAssertEqual(obs.cameraState, .denied)
        XCTAssertNil(obs.labelText)
        XCTAssertTrue(obs.extractedIngredients.isEmpty)

        let ev = try await adapter.inspect()
        XCTAssertEqual(ev.count, 1)
        XCTAssertEqual(ev[0].source, .eyes)
        XCTAssertNil(ev[0].supportsCandidateName)
        XCTAssertTrue(ev[0].description.contains("denied"))
    }

    func testEE03ClearProductLabelExtractsReadableTextAndIngredients() async throws {
        let adapter = LAExistingVisualAnalyzerEyesAdapter(
            cameraState: .authorized,
            ocrTextOverride: "Equate 3% Hydrogen Peroxide Topical Solution - Ingredients: Hydrogen Peroxide, Purified Water"
        )
        let obs = try await adapter.inspectObservation()
        XCTAssertTrue(obs.initialized)
        XCTAssertEqual(obs.extractedIngredients, ["purified water", "water", "hydrogen peroxide 3%"])
        let ev = try await adapter.inspect()
        XCTAssertTrue(ev.contains(where: { $0.source == .eyes && $0.description.contains("hydrogen peroxide 3%") }))
    }

    func testEE04UnreadableOrGarbledLabelNeverInventsIngredients() async throws {
        let garbled = LAExistingVisualAnalyzerEyesAdapter(
            cameraState: .authorized,
            ocrTextOverride: "### 9981 -- ... !! ???"
        )
        let obs = try await garbled.inspectObservation()
        XCTAssertTrue(obs.initialized)
        XCTAssertTrue(obs.extractedIngredients.isEmpty, "Must never invent ingredients for unreadable labels")
        let ev = try await garbled.inspect()
        XCTAssertTrue(ev.contains(where: { $0.description == "label_unreadable_no_ingredients" }))
        XCTAssertTrue(ev.allSatisfy { $0.supportsCandidateName == nil })
    }

    func testEE05ValidBarcodeReturnsMatchedProductIdentifier() async throws {
        let adapter = LAExistingVisualAnalyzerEyesAdapter(
            cameraState: .authorized,
            barcodeOverride: "078742123456",
            barcodeCatalog: ["078742123456": "WATER_SYNTH"]
        )
        let obs = try await adapter.inspectObservation()
        XCTAssertEqual(obs.barcodePayload, "078742123456")
        XCTAssertEqual(obs.barcodeMatchedProduct, "WATER_SYNTH")
        let ev = try await adapter.inspect()
        let barcodeEv = try XCTUnwrap(ev.first(where: { $0.source == .barcode }))
        XCTAssertEqual(barcodeEv.supportsCandidateName, "WATER_SYNTH")
        XCTAssertTrue(barcodeEv.description.contains("product=WATER_SYNTH"))
    }

    func testEE06UnknownBarcodePreservesUnknownWithoutGuessing() async throws {
        let adapter = LAExistingVisualAnalyzerEyesAdapter(
            cameraState: .authorized,
            barcodeOverride: "999999000000",
            barcodeCatalog: ["078742123456": "WATER_SYNTH"]
        )
        let obs = try await adapter.inspectObservation()
        XCTAssertEqual(obs.barcodePayload, "999999000000")
        XCTAssertNil(obs.barcodeMatchedProduct)
        let ev = try await adapter.inspect()
        let barcodeEv = try XCTUnwrap(ev.first(where: { $0.source == .barcode }))
        XCTAssertNil(barcodeEv.supportsCandidateName)
        XCTAssertTrue(barcodeEv.description.contains("product=unknown"))
    }

    // MARK: - EE07–EE10: Ears Speech Recognition, Yes/No Confirmation & Keyboard Fallback

    func testEE07SpokenLiquidNameTranscribesAndPromptsForConfirmation() async throws {
        let profiles = try makeDistinctProfiles()
        let unknownWAV = synthWAV(lowAmp: 0.72, midAmp: 0.15, upperAmp: 0.65, decayRatePerSec: 48.0)
        let brain = LARealPredictiveWaveBrainAdapter(
            wavData: unknownWAV, captureID: "EE07", setupID: setupID, routeID: routeID,
            thermalInput: makeTempInput(20.0), profiles: profiles
        )
        let voice = ScriptedVoiceMock(strings: ["Milk", "Yes"])
        let store = InMemoryTestStore()
        let lease = LAAudioLease()
        let coord = LAMultimodalCoordinator(
            eyes: LAExistingVisualAnalyzerEyesAdapter(cameraState: .authorized, ocrTextOverride: "???"),
            voice: voice, brain: brain, store: store, lease: lease, modelVersion: modelVer
        )

        let out = try await coord.run(sampleID: "EE07-S1", initialEvidence: [LAEvidence(source: .acoustic, description: "scan")])
        XCTAssertTrue(out.earsInvoked)
        XCTAssertEqual(out.dialogueLog.count, 3)
        XCTAssertEqual(out.dialogueLog[0], "I couldn't identify this liquid. Can you tell me what it is?")
        XCTAssertEqual(out.dialogueLog[1], "I heard Milk. Is that correct?")
        XCTAssertEqual(out.dialogueLog[2], "Thank you. I'll remember this sample as Milk.")
        XCTAssertEqual(out.record.proposedName, "Milk")
    }

    func testEE08SpokenConfirmationYesSavesProvisionalLabelWithoutAutoEnrollment() async throws {
        let profiles = try makeDistinctProfiles()
        let unknownWAV = synthWAV(lowAmp: 0.72, midAmp: 0.15, upperAmp: 0.65, decayRatePerSec: 48.0)
        let brain = LARealPredictiveWaveBrainAdapter(
            wavData: unknownWAV, captureID: "EE08", setupID: setupID, routeID: routeID,
            thermalInput: makeTempInput(20.0), profiles: profiles
        )
        let store = InMemoryTestStore()
        let coord = LAMultimodalCoordinator(
            eyes: LAExistingVisualAnalyzerEyesAdapter(cameraState: .authorized),
            voice: ScriptedVoiceMock(strings: ["Milk", "Yes"]),
            brain: brain, store: store, lease: LAAudioLease(), modelVersion: modelVer
        )

        let out = try await coord.run(sampleID: "EE08-S1", initialEvidence: [])
        XCTAssertEqual(out.result, .provisional)
        XCTAssertEqual(out.record.proposedName, "Milk")
        XCTAssertEqual(out.record.labelStatus, .userConfirmedProvisional)
        XCTAssertFalse(out.record.enrolledInClassifier, "User-confirmed spoken labels must never auto-enroll as validated chemical signatures")
        let saved = try await store.allRecords()
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved[0].proposedName, "Milk")
    }

    func testEE09SpokenConfirmationNoDoesNotSaveProposedIdentity() async throws {
        let profiles = try makeDistinctProfiles()
        let unknownWAV = synthWAV(lowAmp: 0.72, midAmp: 0.15, upperAmp: 0.65, decayRatePerSec: 48.0)
        let brain = LARealPredictiveWaveBrainAdapter(
            wavData: unknownWAV, captureID: "EE09", setupID: setupID, routeID: routeID,
            thermalInput: makeTempInput(20.0), profiles: profiles
        )
        let store = InMemoryTestStore()
        let coord = LAMultimodalCoordinator(
            eyes: LAExistingVisualAnalyzerEyesAdapter(cameraState: .authorized),
            voice: ScriptedVoiceMock(strings: ["Milk", "No"]),
            brain: brain, store: store, lease: LAAudioLease(), modelVersion: modelVer
        )

        let out = try await coord.run(sampleID: "EE09-S1", initialEvidence: [])
        XCTAssertEqual(out.result, .unknown)
        XCTAssertNil(out.record.proposedName)
        XCTAssertNil(out.record.labelStatus)
        XCTAssertTrue(out.dialogueLog.contains("Okay, I will not save that name."))
    }

    func testEE10SpeechRecognitionFailureFallsBackToKeyboardEntry() async throws {
        let profiles = try makeDistinctProfiles()
        let unknownWAV = synthWAV(lowAmp: 0.72, midAmp: 0.15, upperAmp: 0.65, decayRatePerSec: 48.0)
        let brain = LARealPredictiveWaveBrainAdapter(
            wavData: unknownWAV, captureID: "EE10", setupID: setupID, routeID: routeID,
            thermalInput: makeTempInput(20.0), profiles: profiles
        )
        let voice = ScriptedVoiceMock([.failure(LAFlowError.speechUnavailable)])
        let kb = ScriptedKeyboardFallbackMock(typedValue: "Oat Milk")
        let lease = LAAudioLease()
        let coord = LAMultimodalCoordinator(
            eyes: LAExistingVisualAnalyzerEyesAdapter(cameraState: .authorized),
            voice: voice, keyboardFallback: kb,
            brain: brain, store: InMemoryTestStore(), lease: lease, modelVersion: modelVer
        )

        let out = try await coord.run(sampleID: "EE10-S1", initialEvidence: [])
        XCTAssertTrue(out.usedKeyboardFallback)
        XCTAssertEqual(out.result, .provisional)
        XCTAssertEqual(out.record.proposedName, "Oat Milk")
        XCTAssertEqual(out.record.labelStatus, .userConfirmedProvisional)
        XCTAssertTrue(out.record.evidence.contains(where: { $0.source == .typedUser && $0.description == "Oat Milk" }))
        let mode = await lease.current()
        XCTAssertEqual(mode, .idle)
    }

    // MARK: - EE11–EE12: Audio Session Conflict & Interruption Recovery

    func testEE11VoiceBlockedWhileAcousticCaptureActiveAndAllowedAfterRelease() async throws {
        let lease = LAAudioLease()
        let acquiredAcoustic = await lease.begin(.acousticCapture)
        XCTAssertTrue(acquiredAcoustic)
        let blockedVoice = await lease.begin(.voiceListening)
        XCTAssertFalse(blockedVoice, "Must prevent overlapping acoustic and voice microphone sessions")

        let profiles = try makeDistinctProfiles()
        let unknownWAV = synthWAV(lowAmp: 0.72, midAmp: 0.15, upperAmp: 0.65, decayRatePerSec: 48.0)
        let brain = LARealPredictiveWaveBrainAdapter(
            wavData: unknownWAV, captureID: "EE11", setupID: setupID, routeID: routeID,
            thermalInput: makeTempInput(20.0), profiles: profiles
        )
        let coord = LAMultimodalCoordinator(
            eyes: LAExistingVisualAnalyzerEyesAdapter(cameraState: .authorized),
            voice: ScriptedVoiceMock(strings: ["Milk", "Yes"]),
            brain: brain, store: InMemoryTestStore(), lease: lease, modelVersion: modelVer
        )

        do {
            _ = try await coord.run(sampleID: "EE11-BUSY", initialEvidence: [])
            XCTFail("Expected LAFlowError.audioBusy while acousticCapture holds lease")
        } catch let err as LAFlowError {
            XCTAssertEqual(err, .audioBusy)
        }

        // Release acoustic capture -> IDLE -> voice listening now succeeds cleanly.
        await lease.end(.acousticCapture)
        let idleMode = await lease.current()
        XCTAssertEqual(idleMode, .idle)

        let out = try await coord.run(sampleID: "EE11-OK", initialEvidence: [])
        XCTAssertEqual(out.record.proposedName, "Milk")
        let finalMode = await lease.current()
        XCTAssertEqual(finalMode, .idle)
    }

    func testEE12AudioInterruptionDuringVoiceRecoversLeaseAndPreservesAcousticEvidence() async throws {
        let profiles = try makeDistinctProfiles()
        let unknownWAV = synthWAV(lowAmp: 0.72, midAmp: 0.15, upperAmp: 0.65, decayRatePerSec: 48.0)
        let brain = LARealPredictiveWaveBrainAdapter(
            wavData: unknownWAV, captureID: "EE12", setupID: setupID, routeID: routeID,
            thermalInput: makeTempInput(20.0), profiles: profiles
        )
        let lease = LAAudioLease()
        let voice = ScriptedVoiceMock([.failure(LAFlowError.audioInterrupted)])
        let initialAcoustic = LAEvidence(source: .acoustic, description: "raw_multiband_capture_sha=abc123")
        let coord = LAMultimodalCoordinator(
            eyes: LAExistingVisualAnalyzerEyesAdapter(cameraState: .authorized),
            voice: voice, brain: brain, store: InMemoryTestStore(), lease: lease, modelVersion: modelVer
        )

        let out = try await coord.run(sampleID: "EE12-INT", initialEvidence: [initialAcoustic])
        let modeAfter = await lease.current()
        let interruptions = await lease.totalInterruptions()
        XCTAssertEqual(modeAfter, .idle, "Lease must recover cleanly to .idle after audio interruption")
        XCTAssertEqual(interruptions, 1)
        XCTAssertEqual(out.result, .unknown)
        XCTAssertTrue(out.record.evidence.contains(initialAcoustic), "Prior acoustic evidence must not be corrupted")
    }

    // MARK: - EE13–EE15: Memory Association, Duplicate Guard & Retrieval

    func testEE13ConfirmedIdentitySavesExactSampleAssociationAndFullMetadata() async throws {
        let url = makeTempFileURL("EE13")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try LAFileMemoryStore(fileURL: url)
        let profiles = try makeDistinctProfiles()
        let unknownWAV = synthWAV(lowAmp: 0.72, midAmp: 0.15, upperAmp: 0.65, decayRatePerSec: 48.0)
        let brain = LARealPredictiveWaveBrainAdapter(
            wavData: unknownWAV, captureID: "EE13", setupID: setupID, routeID: routeID,
            thermalInput: makeTempInput(22.4), profiles: profiles
        )
        let coord = LAMultimodalCoordinator(
            eyes: LAExistingVisualAnalyzerEyesAdapter(cameraState: .authorized, ocrTextOverride: "Whole Milk"),
            voice: ScriptedVoiceMock(strings: ["Whole Milk", "Yes"]),
            brain: brain, store: store, lease: LAAudioLease(), modelVersion: modelVer
        )

        let fixedDate = Date(timeIntervalSince1970: 1_798_740_000)
        let out = try await coord.run(
            sampleID: "SAMPLE-EE13-001",
            initialEvidence: [LAEvidence(source: .acoustic, description: "multiband_v1")],
            acousticSummary: "low=-18.2dB, mid=-6.1dB, upper=-22.4dB",
            acousticProvenanceSHA256: "deadbeef01234567",
            temperatureC: 22.4,
            temperatureUncertaintyC: 0.2,
            temperatureSource: "directLiquidProbe",
            timestamp: fixedDate
        )

        XCTAssertEqual(out.record.sampleID, "SAMPLE-EE13-001")
        XCTAssertEqual(out.record.acousticSummary, "low=-18.2dB, mid=-6.1dB, upper=-22.4dB")
        XCTAssertEqual(out.record.acousticProvenanceSHA256, "deadbeef01234567")
        XCTAssertEqual(out.record.temperatureC ?? -1, 22.4, accuracy: 1e-9)
        XCTAssertEqual(out.record.temperatureSource, "directLiquidProbe")
        XCTAssertNotNil(out.record.opticalSummary)
        XCTAssertEqual(out.record.modelVersion, modelVer)
        XCTAssertEqual(out.record.timestamp, fixedDate)
    }

    func testEE14DuplicateObservationPreventsUncontrolledDuplicateEnrollment() async throws {
        let url = makeTempFileURL("EE14")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try LAFileMemoryStore(fileURL: url)

        let rec1 = LAMemoryRecord(
            sampleID: "DUP-SAMPLE-1",
            acousticSummary: "run1",
            acousticProvenanceSHA256: "sha_same_001",
            temperatureC: 21.0,
            proposedName: "Milk",
            labelStatus: .userConfirmedProvisional,
            result: .provisional,
            evidence: [LAEvidence(source: .spokenUser, description: "Milk")],
            modelVersion: modelVer
        )
        let rec2 = LAMemoryRecord(
            sampleID: "DUP-SAMPLE-1",
            acousticSummary: "run1",
            acousticProvenanceSHA256: "sha_same_001",
            temperatureC: 21.0,
            proposedName: "Milk",
            labelStatus: .userConfirmedProvisional,
            result: .provisional,
            evidence: [LAEvidence(source: .spokenUser, description: "Milk")],
            modelVersion: modelVer
        )
        try await store.save(rec1)
        try await store.save(rec2)

        let all = try await store.allRecords()
        XCTAssertEqual(all.count, 1, "Identical sampleID + provenance + name must deduplicate cleanly")
        XCTAssertFalse(all[0].enrolledInClassifier)
    }

    func testEE15PreviouslyValidatedLiquidRetrievedFromMemoryAndCompared() async throws {
        let url = makeTempFileURL("EE15")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try LAFileMemoryStore(fileURL: url)

        let validatedRec = LAMemoryRecord(
            sampleID: "WATER-PRIOR-01",
            acousticSummary: "WATER_SYNTH_20C",
            acousticProvenanceSHA256: "sha_water_01",
            temperatureC: 20.0,
            proposedName: "WATER_SYNTH",
            labelStatus: .independentlyValidated,
            result: .identified,
            evidence: [LAEvidence(source: .acoustic, description: "validated_water", isIndependentPhysicalProof: true)],
            modelVersion: modelVer
        )
        try await store.save(validatedRec)

        let retrieved = await store.retrieveMatching(proposedName: "WATER_SYNTH")
        XCTAssertEqual(retrieved.count, 1)
        XCTAssertEqual(retrieved[0].labelStatus, .independentlyValidated)

        let profiles = try makeDistinctProfiles()
        let waterWAV = synthWAV(lowAmp: 0.10, midAmp: 0.40, upperAmp: 0.08, decayRatePerSec: 16.0)
        let brain = LARealPredictiveWaveBrainAdapter(
            wavData: waterWAV, captureID: "EE15", setupID: setupID, routeID: routeID,
            thermalInput: makeTempInput(20.0), profiles: profiles
        )
        let coord = LAMultimodalCoordinator(
            eyes: LAExistingVisualAnalyzerEyesAdapter(cameraState: .authorized),
            voice: ScriptedVoiceMock(strings: []),
            brain: brain, store: store, lease: LAAudioLease(), modelVersion: modelVer
        )

        let out = try await coord.run(sampleID: "WATER-PRIOR-01", initialEvidence: [])
        XCTAssertEqual(out.result, .identified)
        XCTAssertEqual(out.candidate?.name, "WATER_SYNTH")
        XCTAssertTrue(out.record.evidence.contains(where: { $0.source == .memory && !$0.isIndependentPhysicalProof }))
    }

    // MARK: - EE16–EE20: Contradiction Handling, Stopping Rule, Termination, Persistence & Frozen Policy

    func testEE16ContradictoryOpticalEvidenceReevaluatesAndBlocksFalseIdentification() async throws {
        let profiles = try makeDistinctProfiles()
        let waterWAV = synthWAV(lowAmp: 0.10, midAmp: 0.40, upperAmp: 0.08, decayRatePerSec: 16.0)
        let brain = LARealPredictiveWaveBrainAdapter(
            wavData: waterWAV, captureID: "EE16", setupID: setupID, routeID: routeID,
            thermalInput: makeTempInput(20.0), profiles: profiles
        )

        // Without contradiction -> identified as WATER_SYNTH.
        let (cleanDecision, cleanCand) = try await brain.decide(evidence: [])
        XCTAssertEqual(cleanDecision, .identified)
        XCTAssertEqual(cleanCand?.name, "WATER_SYNTH")

        // With contradictory optical evidence (e.g. dark brown peroxide bottle contradicting WATER_SYNTH)
        // -> must downgrade to .provisional, blocking false confident identification!
        let contradiction = LAEvidence(
            source: .eyes,
            description: "visual_hint=brownPeroxideBottle",
            contradictsCandidateName: "WATER_SYNTH"
        )
        let (reevalDecision, reevalCand) = try await brain.decide(evidence: [contradiction])
        XCTAssertEqual(reevalDecision, .provisional)
        XCTAssertEqual(reevalCand?.name, "WATER_SYNTH")
    }

    func testEE17IntelligentStoppingRuleSkipsEyesAndEarsWhenPredictiveEvidenceSufficient() async throws {
        let profiles = try makeDistinctProfiles()
        let waterWAV = synthWAV(lowAmp: 0.10, midAmp: 0.40, upperAmp: 0.08, decayRatePerSec: 16.0)
        let brain = LARealPredictiveWaveBrainAdapter(
            wavData: waterWAV, captureID: "EE17", setupID: setupID, routeID: routeID,
            thermalInput: makeTempInput(20.0), profiles: profiles
        )
        let voice = ScriptedVoiceMock(strings: ["ShouldNeverBeCalled"])
        let coord = LAMultimodalCoordinator(
            eyes: LAExistingVisualAnalyzerEyesAdapter(cameraState: .authorized),
            voice: voice, brain: brain, store: InMemoryTestStore(), lease: LAAudioLease(), modelVersion: modelVer
        )

        let out = try await coord.run(sampleID: "EE17-STOP", initialEvidence: [LAEvidence(source: .acoustic, description: "water")])
        XCTAssertEqual(out.result, .identified)
        XCTAssertEqual(out.candidate?.name, "WATER_SYNTH")
        XCTAssertFalse(out.eyesInvoked, "Intelligent stopping rule must NOT invoke Eyes when predictive evidence already suffices")
        XCTAssertFalse(out.earsInvoked, "Intelligent stopping rule must NOT invoke Ears when predictive evidence already suffices")
        let voiceCalls = await voice.callCount
        XCTAssertEqual(voiceCalls, 0)
    }

    func testEE18UnresolvedIdentityTerminatesCleanlyWithoutEndlessPrompting() async throws {
        let profiles = try makeDistinctProfiles()
        let unknownWAV = synthWAV(lowAmp: 0.72, midAmp: 0.15, upperAmp: 0.65, decayRatePerSec: 48.0)
        let brain = LARealPredictiveWaveBrainAdapter(
            wavData: unknownWAV, captureID: "EE18", setupID: setupID, routeID: routeID,
            thermalInput: makeTempInput(20.0), profiles: profiles
        )
        // User gives unclear confirmation twice -> bounded single retry -> terminates cleanly!
        let voice = ScriptedVoiceMock(strings: ["Mystery Juice", "um maybe", "still unsure", "extra unused"])
        let coord = LAMultimodalCoordinator(
            eyes: LAExistingVisualAnalyzerEyesAdapter(cameraState: .authorized),
            voice: voice, brain: brain, store: InMemoryTestStore(), lease: LAAudioLease(), modelVersion: modelVer
        )

        let out = try await coord.run(sampleID: "EE18-TERM", initialEvidence: [])
        XCTAssertEqual(out.result, .unknown)
        XCTAssertNil(out.record.proposedName)
        let voiceCalls = await voice.callCount
        XCTAssertLessThanOrEqual(voiceCalls, 3, "Must terminate within bounded confirmation attempts")
    }

    func testEE19MemoryRecordPersistsAndReloadsCleanlyAcrossSessions() async throws {
        let url = makeTempFileURL("EE19")
        defer { try? FileManager.default.removeItem(at: url) }

        let store1 = try LAFileMemoryStore(fileURL: url)
        let fixedDate = Date(timeIntervalSince1970: 1_798_741_234)
        let record = LAMemoryRecord(
            sampleID: "PERSIST-01",
            timestamp: fixedDate,
            acousticSummary: "low=-15dB",
            acousticProvenanceSHA256: "abcdef987654",
            temperatureC: 23.1,
            temperatureUncertaintyC: 0.25,
            temperatureSource: "directLiquidProbe",
            opticalSummary: "label=Whole Milk",
            proposedName: "Milk",
            labelStatus: .userConfirmedProvisional,
            result: .provisional,
            evidence: [
                LAEvidence(source: .acoustic, description: "multiband"),
                LAEvidence(source: .spokenUser, description: "Milk")
            ],
            modelVersion: modelVer
        )
        try await store1.save(record)

        // Fresh instance simulating app restart.
        let store2 = try LAFileMemoryStore(fileURL: url)
        let reloaded = try await store2.allRecords()
        XCTAssertEqual(reloaded.count, 1)
        XCTAssertEqual(reloaded[0], record)
        XCTAssertEqual(reloaded[0].enrolledInClassifier, false)
    }

    func testEE20FrozenValidationPolicyAndCompilerThresholdsRemainUntouched() async throws {
        let beforeHash = PredictiveWaveBrain.frozenPolicySHA256()
        let policy = CompilerValidationPolicy.frozen

        // Run a full multimodal coordinator cycle and verify zero mutation to frozen policy or weights.
        let profiles = try makeDistinctProfiles()
        let unknownWAV = synthWAV(lowAmp: 0.72, midAmp: 0.15, upperAmp: 0.65, decayRatePerSec: 48.0)
        let brain = LARealPredictiveWaveBrainAdapter(
            wavData: unknownWAV, captureID: "EE20", setupID: setupID, routeID: routeID,
            thermalInput: makeTempInput(20.0), profiles: profiles
        )
        let coord = LAMultimodalCoordinator(
            eyes: LAExistingVisualAnalyzerEyesAdapter(cameraState: .authorized),
            voice: ScriptedVoiceMock(strings: ["Milk", "Yes"]),
            brain: brain, store: InMemoryTestStore(), lease: LAAudioLease(), modelVersion: modelVer
        )
        _ = try await coord.run(sampleID: "EE20-FROZEN", initialEvidence: [])

        let afterHash = PredictiveWaveBrain.frozenPolicySHA256()
        XCTAssertEqual(beforeHash, afterHash)
        XCTAssertEqual(policy.acceptanceDistanceThreshold, 2.50, accuracy: 1e-12)
        XCTAssertEqual(policy.minimumPositiveRecall, 0.80, accuracy: 1e-12)
        XCTAssertEqual(policy.maxNegativeFalseAccepts, 0)
        XCTAssertEqual(policy.minimumSeparationRatio, 1.50, accuracy: 1e-12)
        XCTAssertEqual(AcousticFeatureVector.defaultFeatureWeights.count, 15)
        XCTAssertEqual(AcousticFeatureVector.defaultFeatureWeights.filter { $0 > 0 }.count, 11)
        XCTAssertEqual(AcousticFeatureVector.defaultFeatureWeights.filter { $0 == 0 }.count, 4)
    }

    // MARK: - E2E-EYES-EARS-001: Complete Integrated Multimodal Scenarios (A–E)

    func testE2E_ScenarioA_SuccessfulPredictiveIdentificationStopsEarly() async throws {
        let url = makeTempFileURL("E2E_A")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try LAFileMemoryStore(fileURL: url)
        let profiles = try makeDistinctProfiles()
        // Temperature-shifted (23.5 C) WATER_SYNTH acoustic capture.
        let dt = 23.5 - 20.0
        let waterWAV = synthWAV(
            lowAmp: 0.10 + 0.002 * dt, midAmp: 0.40, upperAmp: 0.08,
            decayRatePerSec: 16.0 + 0.30 * dt, seed: 301
        )
        let brain = LARealPredictiveWaveBrainAdapter(
            wavData: waterWAV, captureID: "E2E-A", setupID: setupID, routeID: routeID,
            thermalInput: makeTempInput(23.5), profiles: profiles
        )
        let voice = ScriptedVoiceMock(strings: ["Unexpected"])
        let coord = LAMultimodalCoordinator(
            eyes: LAExistingVisualAnalyzerEyesAdapter(cameraState: .authorized),
            voice: voice, brain: brain, store: store, lease: LAAudioLease(), modelVersion: modelVer
        )

        let out = try await coord.run(
            sampleID: "E2E-A-WATER",
            initialEvidence: [LAEvidence(source: .acoustic, description: "water_23.5C")],
            acousticSummary: "WATER_SYNTH_23.5C",
            temperatureC: 23.5,
            temperatureSource: "directLiquidProbe"
        )
        XCTAssertEqual(out.result, .identified)
        XCTAssertEqual(out.candidate?.name, "WATER_SYNTH")
        XCTAssertFalse(out.eyesInvoked)
        XCTAssertFalse(out.earsInvoked)
        let voiceCalls = await voice.callCount
        XCTAssertEqual(voiceCalls, 0)
        let persisted = try await store.allRecords()
        XCTAssertEqual(persisted.count, 1)
    }

    func testE2E_ScenarioB_IdentificationNarrowedUsingEyesWithoutEars() async throws {
        let url = makeTempFileURL("E2E_B")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try LAFileMemoryStore(fileURL: url)
        let overlappingProfiles = try makeOverlappingProfiles()

        // Capture lies right between WATER_SYNTH and SALINE_SYNTH -> acoustic alone abstains (ambiguous).
        let ambiguousWAV = synthWAV(lowAmp: 0.121, midAmp: 0.40, upperAmp: 0.0905, decayRatePerSec: 17.1, seed: 401)
        let brain = LARealPredictiveWaveBrainAdapter(
            wavData: ambiguousWAV, captureID: "E2E-B", setupID: setupID, routeID: routeID,
            thermalInput: makeTempInput(20.0), profiles: overlappingProfiles
        )
        // Existing Eyes wrapper reads barcode matching WATER_SYNTH cleanly.
        let eyes = LAExistingVisualAnalyzerEyesAdapter(
            cameraState: .authorized,
            ocrTextOverride: "Purified Water",
            barcodeOverride: "012345678905",
            barcodeCatalog: ["012345678905": "WATER_SYNTH"]
        )
        let voice = ScriptedVoiceMock(strings: ["ShouldNotTrigger"])
        let coord = LAMultimodalCoordinator(
            eyes: eyes, voice: voice, brain: brain, store: store, lease: LAAudioLease(), modelVersion: modelVer
        )

        let out = try await coord.run(sampleID: "E2E-B-EYES", initialEvidence: [LAEvidence(source: .acoustic, description: "ambig")])
        XCTAssertEqual(out.result, .identified)
        XCTAssertEqual(out.candidate?.name, "WATER_SYNTH")
        XCTAssertTrue(out.eyesInvoked, "Eyes must be invoked when acoustic candidates overlap")
        XCTAssertFalse(out.earsInvoked, "Intelligent stopping rule must STOP after Eyes resolves identity without invoking Ears")
        let voiceCalls = await voice.callCount
        XCTAssertEqual(voiceCalls, 0)
    }

    func testE2E_ScenarioC_IdentificationAssistedByEarsStoresProvisionalLabel() async throws {
        let url = makeTempFileURL("E2E_C")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try LAFileMemoryStore(fileURL: url)
        let profiles = try makeDistinctProfiles()
        let unknownWAV = synthWAV(lowAmp: 0.72, midAmp: 0.15, upperAmp: 0.65, decayRatePerSec: 48.0, seed: 501)
        let brain = LARealPredictiveWaveBrainAdapter(
            wavData: unknownWAV, captureID: "E2E-C", setupID: setupID, routeID: routeID,
            thermalInput: makeTempInput(19.5), profiles: profiles
        )
        let eyes = LAExistingVisualAnalyzerEyesAdapter(cameraState: .authorized, ocrTextOverride: "....")
        let voice = ScriptedVoiceMock(strings: ["Milk", "Yes"])
        let lease = LAAudioLease()
        let coord = LAMultimodalCoordinator(
            eyes: eyes, voice: voice, brain: brain, store: store, lease: lease, modelVersion: modelVer
        )

        let out = try await coord.run(
            sampleID: "E2E-C-MILK",
            initialEvidence: [LAEvidence(source: .acoustic, description: "unknown_milk_scan")],
            acousticSummary: "unknown_multiband",
            acousticProvenanceSHA256: "sha_milk_e2e_c",
            temperatureC: 19.5
        )
        XCTAssertTrue(out.eyesInvoked)
        XCTAssertTrue(out.earsInvoked)
        XCTAssertEqual(out.result, .provisional)
        XCTAssertEqual(out.record.proposedName, "Milk")
        XCTAssertEqual(out.record.labelStatus, .userConfirmedProvisional)
        XCTAssertFalse(out.record.enrolledInClassifier)
        XCTAssertEqual(out.dialogueLog, [
            "I couldn't identify this liquid. Can you tell me what it is?",
            "I heard Milk. Is that correct?",
            "Thank you. I'll remember this sample as Milk."
        ])
        let leaseState = await lease.current()
        XCTAssertEqual(leaseState, .idle)
    }

    func testE2E_ScenarioD_ReturningObservationRetrievesMemoryWithoutTreatingItAsPhysicalProof() async throws {
        let url = makeTempFileURL("E2E_D")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try LAFileMemoryStore(fileURL: url)

        // Prior provisional memory for Milk.
        let priorMilk = LAMemoryRecord(
            sampleID: "E2E-D-RETURN-MILK",
            acousticSummary: "milk_19.5C",
            acousticProvenanceSHA256: "sha_milk_d1",
            temperatureC: 19.5,
            proposedName: "Milk",
            labelStatus: .userConfirmedProvisional,
            result: .provisional,
            evidence: [LAEvidence(source: .spokenUser, description: "Milk")],
            modelVersion: modelVer
        )
        try await store.save(priorMilk)

        // Reload fresh store simulating returning visit at slightly different temperature (22.0 C).
        let reloadedStore = try LAFileMemoryStore(fileURL: url)
        let profiles = try makeDistinctProfiles()
        let unknownMilkWAV = synthWAV(lowAmp: 0.70, midAmp: 0.16, upperAmp: 0.62, decayRatePerSec: 46.0, seed: 601)
        let brain = LARealPredictiveWaveBrainAdapter(
            wavData: unknownMilkWAV, captureID: "E2E-D", setupID: setupID, routeID: routeID,
            thermalInput: makeTempInput(22.0), profiles: profiles
        )
        let coord = LAMultimodalCoordinator(
            eyes: LAExistingVisualAnalyzerEyesAdapter(cameraState: .authorized),
            voice: ScriptedVoiceMock([.failure(LAFlowError.speechUnavailable)]),
            brain: brain, store: reloadedStore, lease: LAAudioLease(), modelVersion: modelVer
        )

        let out = try await coord.run(
            sampleID: "E2E-D-RETURN-MILK",
            initialEvidence: [LAEvidence(source: .acoustic, description: "milk_22.0C")],
            acousticProvenanceSHA256: "sha_milk_d2",
            temperatureC: 22.0
        )

        // Memory is retrieved and attached with isIndependentPhysicalProof == false,
        // and does NOT falsely elevate an unvalidated provisional label into .identified!
        let memEv = try XCTUnwrap(out.record.evidence.first(where: { $0.source == .memory }))
        XCTAssertFalse(memEv.isIndependentPhysicalProof)
        XCTAssertTrue(memEv.description.contains("prior_memory=Milk"))
        XCTAssertNotEqual(out.result, .identified, "Repeated memory label must never act as independent physical proof")
    }

    func testE2E_ScenarioE_CompleteUncertaintyPreservesObservationAndTerminatesNormally() async throws {
        let url = makeTempFileURL("E2E_E")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try LAFileMemoryStore(fileURL: url)
        let profiles = try makeDistinctProfiles()
        let unknownWAV = synthWAV(lowAmp: 0.75, midAmp: 0.12, upperAmp: 0.70, decayRatePerSec: 52.0, seed: 701)
        let brain = LARealPredictiveWaveBrainAdapter(
            wavData: unknownWAV, captureID: "E2E-E", setupID: setupID, routeID: routeID,
            thermalInput: makeTempInput(21.0), profiles: profiles
        )
        let eyes = LAExistingVisualAnalyzerEyesAdapter(cameraState: .denied)
        let voice = ScriptedVoiceMock([.failure(LAFlowError.speechUnavailable)])
        let kb = ScriptedKeyboardFallbackMock(typedValue: nil)
        let lease = LAAudioLease()
        let coord = LAMultimodalCoordinator(
            eyes: eyes, voice: voice, keyboardFallback: kb,
            brain: brain, store: store, lease: lease, modelVersion: modelVer
        )

        let out = try await coord.run(
            sampleID: "E2E-E-UNKNOWN",
            initialEvidence: [LAEvidence(source: .acoustic, description: "unknown_scan")],
            acousticSummary: "unmatched_multiband",
            temperatureC: 21.0
        )
        XCTAssertTrue(out.eyesInvoked)
        XCTAssertTrue(out.earsInvoked)
        XCTAssertFalse(out.usedKeyboardFallback)
        XCTAssertEqual(out.result, .unknown)
        XCTAssertNil(out.record.proposedName)
        XCTAssertNil(out.record.labelStatus)
        let leaseState = await lease.current()
        XCTAssertEqual(leaseState, .idle)
        let saved = try await store.allRecords()
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved[0].sampleID, "E2E-E-UNKNOWN")
    }
}
