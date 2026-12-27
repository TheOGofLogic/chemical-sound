import Foundation
import XCTest
@testable import LiquidAnalyzer

/// Deterministic Slice 2 end-to-end consumer pipeline wiring tests verifying:
/// - `ConsumerScanCoordinator` evaluates legacy `SingleReadingDecision`, `LibrarySearchReceipt`,
///   and `BoundedReasoningAssessment` side-by-side without mutating Store B prototypes or Store C history.
/// - Default acquisition provenance routes strictly to `CHANNEL_A_AIRBORNE` (`Channel B == nil`).
/// - Handshake failures, missing Store B prototypes, and unresolved thermal context fail closed
///   with visible 5-axis `ConfidenceVector` and 5-question `BoundedExplanationReceipt`.
@MainActor
final class ConsumerSlice2WiringTests: XCTestCase {

    private let spectrumFreqs = [1_500.0, 3_000.0, 6_000.0, 9_000.0]
    private let spectrumLosses = [2.0, 4.0, 6.0, 8.0]

    private func makeCoordinator(tempDir: URL) throws -> (ConsumerScanCoordinator, ConsumerHistoryStore, CalibratedPrototypeStore) {
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let histStore = ConsumerHistoryStore(fileURL: tempDir.appendingPathComponent("history.json"))
        let protoStore = CalibratedPrototypeStore(fileURL: tempDir.appendingPathComponent("protos.json"))
        let logger = AuditLogger(logFileURL: tempDir.appendingPathComponent("audit.jsonl"))
        let machine = AcquisitionStateMachine(auditLogger: logger)
        let acq = AcquisitionCoordinator(stateMachine: machine, auditLogger: logger)
        let coord = ConsumerScanCoordinator(
            researchCoordinator: acq,
            historyStore: histStore,
            prototypeStore: protoStore
        )
        return (coord, histStore, protoStore)
    }

    private func makeSpectrum(_ losses: [Double]) throws -> [AttenuationPoint] {
        try zip(spectrumFreqs, losses).map { f, l in
            try AttenuationPoint(
                frequencyHz: f,
                transmittedAmplitude: 1.0,
                receivedAmplitude: pow(10.0, -l / 20.0),
                insertionLossDB: l,
                snrDB: 26.0,
                qualityOutcome: .pass
            )
        }
    }

    private func makeProfile(
        id: String = "WATER_BENCH_V1",
        label: String = "Reference Water",
        peakMeanHz: Double = 12_345.0,
        tofMeanSeconds: Double = 0.0012345,
        thermalModel: ThermalCompensationModel? = nil
    ) -> LiquidProfile {
        LiquidProfile(
            profileID: id,
            liquidLabel: label,
            geometryCondition: "FIXED_JIG_V1",
            couplingMode: "DIRECT_CONTACT",
            featureDistributions: [
                "resonance_frequency_hz": GaussianFeatureDistribution(mean: 12_300.0, standardDeviation: 150.0, weight: 0.12, critical: false, minimumSimilarity: 0.60),
                "peak_frequency_hz": GaussianFeatureDistribution(mean: peakMeanHz, standardDeviation: 150.0, weight: 0.10, critical: false, minimumSimilarity: 0.60),
                "normalized_amplitude": GaussianFeatureDistribution(mean: 0.500, standardDeviation: 0.03, weight: 0.12, critical: true, minimumSimilarity: 0.70),
                "insertion_loss_db": GaussianFeatureDistribution(mean: 6.0206, standardDeviation: 0.25, weight: 0.10, critical: false, minimumSimilarity: 0.60),
                "time_of_flight_seconds": GaussianFeatureDistribution(mean: tofMeanSeconds, standardDeviation: 0.000010, weight: 0.15, critical: true, minimumSimilarity: 0.75),
                "waveform_shape_score": GaussianFeatureDistribution(mean: 0.980, standardDeviation: 0.02, weight: 0.13, critical: true, minimumSimilarity: 0.85),
                "thermal_time_constant_seconds": GaussianFeatureDistribution(mean: 1.2345, standardDeviation: 0.05, weight: 0.08, critical: false, minimumSimilarity: 0.60)
            ],
            attenuationSpectrum: SpectrumDistribution(
                frequenciesHz: spectrumFreqs,
                means: spectrumLosses,
                standardDeviations: [0.25, 0.25, 0.25, 0.25],
                weight: 0.20,
                critical: true,
                minimumSimilarity: 0.80
            ),
            thermalModel: thermalModel,
            requiresTemperatureValidation: thermalModel != nil
        )
    }

    private func makeReading(
        id: String = "SLICE2_READ_1",
        rawSHA256: String,
        tempC: Double? = 20.0,
        secondaryTempC: Double? = 20.0,
        anchorStable: Bool = true
    ) throws -> LiquidReading {
        LiquidReading(
            readingID: id,
            temperatureC: tempC,
            secondaryTemperatureC: secondaryTempC,
            temperatureAnchorStable: anchorStable,
            resonanceFrequencyHz: 12_300.0,
            peakFrequencyHz: 12_345.0,
            transmittedAmplitude: 1.0,
            receivedAmplitude: 0.500,
            normalizedAmplitude: 0.500,
            insertionLossDB: 6.0206,
            attenuationSpectrum: try makeSpectrum(spectrumLosses),
            timeOfFlightSeconds: 0.0012345,
            waveformShapeScore: 0.980,
            thermalResponse: ThermalResponseFingerprint(thermalTimeConstantSeconds: 1.2345),
            geometryCondition: "FIXED_JIG_V1",
            couplingMode: "DIRECT_CONTACT",
            snrDB: 26.0,
            clippingFraction: 0.0,
            rawWaveformSHA256: rawSHA256
        )
    }

    private func makeValidQCFeatures() -> ExtractedConsumerFeatures {
        ExtractedConsumerFeatures(
            activeSNRDB: 22.0,
            peakDBFS: -12.0,
            clippedSamples: 0,
            dominantPeakHz: 2_314.5,
            spectralCentroidHz: 3_390.2,
            midToHighBandDB: -4.2,
            decaySlopeDBPerSec: 84.0
        )
    }

    private func makeScanItem(
        id: UUID = UUID(),
        status: ConsumerMatchStatus = .referenceMatch,
        title: String = "Reference Water",
        measuredFeatures: ExtractedConsumerFeatures? = nil,
        temperatureInsignia: TemperatureInsigniaAssessment? = nil
    ) -> ConsumerScanItem {
        let prof = ReferenceLiquidProfile.provisionalLibrary[0]
        return ConsumerScanItem(
            id: id,
            scanSequenceNumber: 1,
            batchRunID: "SLICE2_RUN_01",
            batchScanIndex: 1,
            batchTotalCount: 1,
            geometryCondition: GeometryTestCondition.stationary15InBaseline.rawValue,
            controlSeriesTag: ControlSeriesTag.water.rawValue,
            aeAfWbLockState: "LOCKED",
            targetLockState: "R1_STATIONARY_LOCKED",
            targetLockScore: 1.0,
            gateDecision: status == .referenceMatch ? "MATCH_ACCEPTED" : "NO_MATCH_OR_ABSTAIN",
            rejectionReason: nil,
            status: status,
            title: title,
            formulaDisplay: "Acoustic Profile",
            statusBadgeText: status.rawValue,
            confidencePercent: nil,
            scientificNote: "Slice 2 deterministic wiring test record.",
            constituents: [],
            tuneProfile: prof.tuneProfile,
            measuredPeakHz: 2_314.5,
            measuredCentroidHz: 3_390.2,
            measuredDecayDBPerSec: 84.0,
            measuredFeatures: measuredFeatures,
            temperatureInsignia: temperatureInsignia
        )
    }

    func testSlice2_CoordinatorDirectPipelineWiringPreservesLegacyReceiptChannelAAndImmutability() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LA_SLICE2_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (coord, histStore, protoStore) = try makeCoordinator(tempDir: tempDir)
        let p1 = makeProfile()
        let p2 = makeProfile(id: "MILK_BENCH_V1", label: "Reference Milk", peakMeanHz: 14_000.0, tofMeanSeconds: 0.0014500)
        let lib = LiquidProfileLibrary(libraryID: "SLICE2_LIB", profiles: [p1, p2])
        let thresholds = AppliedThresholds.provisionalDefault

        let capID = UUID()
        let txSamples: [Float] = (0..<256).map { Float(sin(2.0 * .pi * 4_000.0 * Double($0) / 48_000.0) * 0.8) }
        let rxSamples: [Float] = (0..<256).map { Float(sin(2.0 * .pi * 4_000.0 * Double($0) / 48_000.0) * 0.4) }
        let dTX = SignalHandoffStageDescriptor(waveformID: "SIG_SLICE2_TX", samples: txSamples, sampleRateHz: 48_000.0)
        let dRX = SignalHandoffStageDescriptor(waveformID: "SIG_SLICE2_RX", samples: rxSamples, sampleRateHz: 48_000.0)
        let txOK = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: "RUN_SLICE2", generated: dTX, scheduled: dTX)
        let reading = try makeReading(id: "READ_SLICE2_OK", rawSHA256: dRX.sha256)
        let rxOK = SignalHandshakeEvaluator.verifyRXLibraryHandshake(captureID: capID, runID: "RUN_SLICE2", rxCaptured: dRX, rxAnalyzed: dRX, rxLibraryInput: dRX, reading: reading)

        let bundle = coord.evaluateDirectReadingWithBoundedReasoning(
            captureID: capID,
            runID: "RUN_SLICE2",
            sampleID: "WATER_SAMPLE",
            reading: reading,
            library: lib,
            txHandshake: txOK,
            rxHandshake: rxOK,
            dualChannel: nil,
            thresholds: thresholds,
            mode: .quickScan1
        )

        XCTAssertEqual(bundle.legacyDecision.disposition, .identified)
        XCTAssertEqual(bundle.legacyDecision.identifiedProfileID, "WATER_BENCH_V1")
        XCTAssertTrue(bundle.searchReceipt.txHandshake.isVerified)
        XCTAssertTrue(bundle.searchReceipt.rxHandshake.isVerified)
        XCTAssertEqual(bundle.boundedAssessment.evidenceState, .valid)
        XCTAssertEqual(bundle.boundedAssessment.interpretationState, .identified)
        XCTAssertEqual(bundle.boundedAssessment.supportTier, .highEvidenceSupport)
        XCTAssertEqual(bundle.boundedAssessment.channelProvenance.channelA.channel, .channelA_Airborne)
        XCTAssertEqual(bundle.boundedAssessment.channelProvenance.channelA.couplingQualityState, .qualified)
        XCTAssertNil(bundle.boundedAssessment.channelProvenance.channelB)
        XCTAssertEqual(bundle.boundedAssessment.channelProvenance.crossChannelAgreement, .singleChannelAOnly)
        XCTAssertEqual(bundle.boundedAssessment.explanationReceipt.learningStatus, "DISABLED_SLICE1_NON_LEARNING")
        XCTAssertEqual(bundle.storeBHashBefore, lib.libraryHashSHA256)
        XCTAssertEqual(bundle.storeBHashAfter, lib.libraryHashSHA256)
        XCTAssertEqual(bundle.thresholdsHashBefore, thresholds.configurationHashSHA256)
        XCTAssertEqual(bundle.thresholdsHashAfter, thresholds.configurationHashSHA256)

        XCTAssertEqual(coord.latestBoundedAssessment, bundle.boundedAssessment)
        XCTAssertEqual(coord.latestLegacyDecision, bundle.legacyDecision)
        XCTAssertEqual(coord.latestSearchReceipt, bundle.searchReceipt)
        XCTAssertTrue(coord.history.isEmpty)
        XCTAssertTrue(histStore.loadAll().isEmpty)
        XCTAssertTrue(protoStore.loadAll().isEmpty)
    }

    func testSlice2_TamperedHandshakeAndUnresolvedContextFailClosedThroughCoordinator() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LA_SLICE2_FAIL_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (coord, _, _) = try makeCoordinator(tempDir: tempDir)
        let curve = ThermalFeatureCurve(linearCoeffPerC: 2.0, quadraticCoeffPerC2: 0.5)
        let tModel = ThermalCompensationModel(
            isCalibrated: true,
            calibrationID: "CAL_SLICE2",
            calibrationAnchorID: "ANCHOR_SLICE2",
            anchorStable: true,
            referenceTemperatureC: 20.0,
            validatedMinTempC: 15.0,
            validatedMaxTempC: 30.0,
            calibrationSampleCount: 20,
            featureCurves: ["peak_frequency_hz": curve]
        )
        let lib = LiquidProfileLibrary(libraryID: "SLICE2_CTX_LIB", profiles: [makeProfile(thermalModel: tModel)])

        let capID = UUID()
        let txSamples: [Float] = (0..<256).map { Float(sin(2.0 * .pi * 4_000.0 * Double($0) / 48_000.0) * 0.8) }
        var rxSamples: [Float] = (0..<256).map { Float(sin(2.0 * .pi * 4_000.0 * Double($0) / 48_000.0) * 0.4) }
        let dTX = SignalHandoffStageDescriptor(waveformID: "SIG_TX", samples: txSamples, sampleRateHz: 48_000.0)
        let dRXCaptured = SignalHandoffStageDescriptor(waveformID: "SIG_RX", samples: rxSamples, sampleRateHz: 48_000.0)
        rxSamples[42] += 0.002
        let dRXMutated = SignalHandoffStageDescriptor(waveformID: "SIG_RX", samples: rxSamples, sampleRateHz: 48_000.0)

        let txOK = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: "RUN_FAIL", generated: dTX, scheduled: dTX)
        let goodReading = try makeReading(id: "READ_TAMPER", rawSHA256: dRXCaptured.sha256)
        let rxFail = SignalHandshakeEvaluator.verifyRXLibraryHandshake(captureID: capID, runID: "RUN_FAIL", rxCaptured: dRXCaptured, rxAnalyzed: dRXMutated, rxLibraryInput: dRXMutated, reading: goodReading)

        let tamperedBundle = coord.evaluateDirectReadingWithBoundedReasoning(
            captureID: capID,
            runID: "RUN_FAIL",
            sampleID: "TAMPERED_SAMPLE",
            reading: goodReading,
            library: lib,
            txHandshake: txOK,
            rxHandshake: rxFail
        )
        XCTAssertNotEqual(tamperedBundle.legacyDecision.disposition, .identified)
        XCTAssertEqual(tamperedBundle.boundedAssessment.evidenceState, .degraded)
        XCTAssertEqual(tamperedBundle.boundedAssessment.interpretationState, .measurementDegraded)
        XCTAssertEqual(tamperedBundle.boundedAssessment.triggeredAbstentionRule, .ruleA1IntegrityFailure)
        XCTAssertEqual(tamperedBundle.boundedAssessment.confidenceVector.integrity, .degraded)

        // Unresolved anchor -> Rule A3 (INSUFFICIENT EVIDENCE), distinct from CONTEXT CHANGE
        let unresolvedReading = try makeReading(id: "READ_CTX_UNRES", rawSHA256: dRXCaptured.sha256, tempC: 22.0, secondaryTempC: 22.0, anchorStable: false)
        let rxUnresOK = SignalHandshakeEvaluator.verifyRXLibraryHandshake(captureID: capID, runID: "RUN_CTX", rxCaptured: dRXCaptured, rxAnalyzed: dRXCaptured, rxLibraryInput: dRXCaptured, reading: unresolvedReading)
        XCTAssertTrue(rxUnresOK.isVerified)
        let unresolvedBundle = coord.evaluateDirectReadingWithBoundedReasoning(
            captureID: capID,
            runID: "RUN_CTX",
            sampleID: "UNRESOLVED_ANCHOR",
            reading: unresolvedReading,
            library: lib,
            txHandshake: txOK,
            rxHandshake: rxUnresOK,
            dualChannel: DualChannelEvidenceContext(hasValidatedContextShiftEvidence: true)
        )
        XCTAssertEqual(unresolvedBundle.boundedAssessment.evidenceState, .contextUnresolved)
        XCTAssertEqual(unresolvedBundle.boundedAssessment.interpretationState, .insufficientEvidence)
        XCTAssertEqual(unresolvedBundle.boundedAssessment.triggeredAbstentionRule, .ruleA3ContextUnresolved)
    }

    func testSlice2_ConsumerScanItemBridgeExposesBoundedAssessmentEmptyStoreBAndHonestMissingReceipt() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LA_SLICE2_SCAN_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (coord, histStore, protoStore) = try makeCoordinator(tempDir: tempDir)
        let item = makeScanItem(
            status: .unmatchedSignature,
            title: "No Validated Match",
            measuredFeatures: makeValidQCFeatures()
        )

        // Unreceipted history item returns nil honestly instead of forging a SHA-256 handshake
        XCTAssertNil(coord.resolveOrEvaluateBoundedBundle(for: item))

        let txSamples: [Float] = (0..<128).map { Float(sin(2.0 * .pi * 3_000.0 * Double($0) / 48_000.0) * 0.5) }
        let rxSamples: [Float] = (0..<128).map { Float(sin(2.0 * .pi * 3_000.0 * Double($0) / 48_000.0) * 0.2) }
        let dTX = SignalHandoffStageDescriptor(waveformID: "TX_SCAN", samples: txSamples, sampleRateHz: 48_000.0)
        let dRX = SignalHandoffStageDescriptor(waveformID: "RX_SCAN", samples: rxSamples, sampleRateHz: 48_000.0)
        let txOK = SignalHandshakeEvaluator.verifyTXHandshake(captureID: item.id, runID: "SLICE2_RUN_01", generated: dTX, scheduled: dTX)
        let rxOK = SignalHandshakeEvaluator.verifyRXLibraryHandshake(captureID: item.id, runID: "SLICE2_RUN_01", rxCaptured: dRX, rxAnalyzed: dRX, rxLibraryInput: dRX, reading: nil)
        let receipt = SignalHandshakeEvaluator.buildConsumerScanReceipt(
            scanItem: item,
            sampleID: "UNMATCHED_SAMPLE",
            txHandshake: txOK,
            rxHandshake: rxOK
        )
        XCTAssertTrue(receipt.qualityFailures.isEmpty)

        // Valid QC + empty calibratedPrototypes (0 prototypes) -> Rule A2 (INSUFFICIENT EVIDENCE, evidenceState == .missing)
        let emptyBundle = coord.evaluateConsumerScanWithBoundedReasoning(scanItem: item, searchReceipt: receipt)
        XCTAssertEqual(emptyBundle.boundedAssessment.evidenceState, .missing)
        XCTAssertEqual(emptyBundle.boundedAssessment.interpretationState, .insufficientEvidence)
        XCTAssertEqual(emptyBundle.boundedAssessment.triggeredAbstentionRule, .ruleA2EssentialAttributeMissing)
        XCTAssertEqual(emptyBundle.boundedAssessment.channelProvenance.channelA.channel, .channelA_Airborne)
        XCTAssertNil(emptyBundle.boundedAssessment.channelProvenance.channelB)
        XCTAssertEqual(coord.boundedBundle(for: item), emptyBundle)
        XCTAssertEqual(coord.resolveOrEvaluateBoundedBundle(for: item), emptyBundle)
        XCTAssertTrue(coord.history.isEmpty)
        XCTAssertTrue(histStore.loadAll().isEmpty)
        XCTAssertTrue(protoStore.loadAll().isEmpty)
    }

    func testSlice2_MissingMeasuredFeaturesInScanItemFailsClosedAtRuleA1AheadOfEmptyStoreB() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LA_SLICE2_NILQC_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (coord, histStore, protoStore) = try makeCoordinator(tempDir: tempDir)
        let itemWithoutQC = makeScanItem(status: .unmatchedSignature, title: "Unchecked QC Scan", measuredFeatures: nil)

        let txSamples: [Float] = (0..<128).map { Float(sin(2.0 * .pi * 3_000.0 * Double($0) / 48_000.0) * 0.5) }
        let rxSamples: [Float] = (0..<128).map { Float(sin(2.0 * .pi * 3_000.0 * Double($0) / 48_000.0) * 0.2) }
        let dTX = SignalHandoffStageDescriptor(waveformID: "TX_SCAN_NILQC", samples: txSamples, sampleRateHz: 48_000.0)
        let dRX = SignalHandoffStageDescriptor(waveformID: "RX_SCAN_NILQC", samples: rxSamples, sampleRateHz: 48_000.0)
        let txOK = SignalHandshakeEvaluator.verifyTXHandshake(captureID: itemWithoutQC.id, runID: "SLICE2_RUN_01", generated: dTX, scheduled: dTX)
        let rxOK = SignalHandshakeEvaluator.verifyRXLibraryHandshake(captureID: itemWithoutQC.id, runID: "SLICE2_RUN_01", rxCaptured: dRX, rxAnalyzed: dRX, rxLibraryInput: dRX, reading: nil)
        let receipt = SignalHandshakeEvaluator.buildConsumerScanReceipt(
            scanItem: itemWithoutQC,
            sampleID: "MISSING_QC_SAMPLE",
            txHandshake: txOK,
            rxHandshake: rxOK
        )
        XCTAssertFalse(receipt.qualityFailures.isEmpty)

        // When measuredFeatures is nil, QC fails and Rule A1 (DEGRADED / MEASUREMENT DEGRADED) preempts Rule A2.
        let degradedBundle = coord.evaluateConsumerScanWithBoundedReasoning(scanItem: itemWithoutQC, searchReceipt: receipt)
        XCTAssertEqual(degradedBundle.boundedAssessment.evidenceState, .degraded)
        XCTAssertEqual(degradedBundle.boundedAssessment.interpretationState, .measurementDegraded)
        XCTAssertEqual(degradedBundle.boundedAssessment.triggeredAbstentionRule, .ruleA1IntegrityFailure)
        XCTAssertEqual(degradedBundle.boundedAssessment.confidenceVector.integrity, .degraded)
        XCTAssertTrue(coord.history.isEmpty)
        XCTAssertTrue(histStore.loadAll().isEmpty)
        XCTAssertTrue(protoStore.loadAll().isEmpty)
    }

    // MARK: - LA-BUG-VOICE-049: 20x Trial Spoken Feedback Tests

    func testVoice_LA_BUG_VOICE_049_CompilerTrainingCompletionPhrasesAreStrictlyBounded() {
        let pendingPhrase = LibraryVoiceRecitationFormatter.compilerTrainingCompletionText(
            substanceName: "Empty Container (Control)",
            acceptedCount: 17,
            totalCount: 20,
            compiledToPending: true
        )
        XCTAssertTrue(pendingPhrase.contains("20 scan training batch complete"))
        XCTAssertTrue(pendingPhrase.contains("17 of 20 scans accepted"))
        XCTAssertTrue(pendingPhrase.localizedCaseInsensitiveContains("validation pending"))
        XCTAssertTrue(pendingPhrase.localizedCaseInsensitiveContains("not yet active"))
        XCTAssertFalse(pendingPhrase.localizedCaseInsensitiveContains("identified"))

        let insufficientPhrase = LibraryVoiceRecitationFormatter.compilerTrainingCompletionText(
            substanceName: "Empty Container (Control)",
            acceptedCount: 6,
            totalCount: 20,
            compiledToPending: false,
            errorMessage: "Need at least 10 accepted scans (found 6)."
        )
        XCTAssertTrue(insufficientPhrase.contains("6 of 20 scans accepted"))
        XCTAssertTrue(insufficientPhrase.localizedCaseInsensitiveContains("insufficient accepted scans"))
        XCTAssertFalse(insufficientPhrase.localizedCaseInsensitiveContains("identified"))

        let holdoutPhrase = LibraryVoiceRecitationFormatter.compilerTrainingCompletionText(
            substanceName: "Whole Milk",
            acceptedCount: 0,
            totalCount: 20,
            compiledToPending: false,
            errorMessage: "Milk holdout excluded from training."
        )
        XCTAssertTrue(holdoutPhrase.localizedCaseInsensitiveContains("held-out test control"))
    }

    func testVoice_LA_BUG_VOICE_049_RepeatabilityBatchAndSingleScanAnnouncements() {
        let unknownItem = makeScanItem(status: .unmatchedSignature, title: "Unknown / Not in Active Library")

        let batch20 = LibraryVoiceRecitationFormatter.batchResultRecitationText(
            for: unknownItem,
            batchCount: 20
        )
        XCTAssertEqual(
            batch20,
            "20 scan batch complete. Material unknown. No validated library composition is available."
        )

        let single = LibraryVoiceRecitationFormatter.batchResultRecitationText(
            for: unknownItem,
            batchCount: 1
        )
        XCTAssertEqual(
            single,
            "Material unknown. No validated library composition is available."
        )

        let savedEmpty = LibraryVoiceRecitationFormatter.batchResultRecitationText(
            for: unknownItem,
            batchCount: 20,
            autoSavedTargetID: CalibratedAcousticPrototype.emptyContainerTargetID
        )
        XCTAssertEqual(savedEmpty, "Empty cup saved. Next, pour plain water.")
    }

    func testVoice_LA_BUG_VOICE_049_CoordinatorVoiceToggleAndOnDemandOverride() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LA_VOICE_049_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (coord, _, _) = try makeCoordinator(tempDir: tempDir)
        let unknownItem = makeScanItem(status: .unmatchedSignature, title: "Unknown / Not in Active Library")

        XCTAssertTrue(coord.voiceAnnouncementsEnabled)
        coord.speakCompilerTrainingAnnouncement(
            substanceName: "Empty Container",
            acceptedCount: 6,
            totalCount: 20,
            compiledToPending: false
        )
        XCTAssertEqual(
            coord.lastSpokenPhrase,
            "20 scan training batch complete for Empty Container. 6 of 20 scans accepted. Insufficient accepted scans to compile a signature."
        )

        coord.speakResultAnnouncement(for: unknownItem, batchCount: 20)
        XCTAssertEqual(
            coord.lastSpokenPhrase,
            "20 scan batch complete. Material unknown. No validated library composition is available."
        )

        // When auto announcements are disabled, automatic speak calls must stay silent,
        // while manual on-demand speaker taps still speak.
        coord.voiceAnnouncementsEnabled = false
        coord.speakCompilerTrainingAnnouncement(
            substanceName: "Tap Water",
            acceptedCount: 18,
            totalCount: 20,
            compiledToPending: true
        )
        XCTAssertEqual(
            coord.lastSpokenPhrase,
            "20 scan batch complete. Material unknown. No validated library composition is available."
        )

        coord.speakResultOnDemand(for: unknownItem)
        XCTAssertEqual(
            coord.lastSpokenPhrase,
            "Material unknown. No validated library composition is available."
        )
    }

    // MARK: - Guided Test Mode (20x) Parameters, Persistence, Voice & CSV Metadata Tests

    func testTestModeParameters_TemperatureConversionNetMassAndPersistence() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LA_TESTMODE_PARAMS_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        XCTAssertEqual(TemperatureDisplayUnit.fahrenheit.toCelsius(74.6), 23.6667, accuracy: 0.01)
        XCTAssertEqual(TemperatureDisplayUnit.fahrenheit.fromCelsius(23.7), 74.66, accuracy: 0.05)
        XCTAssertEqual(TemperatureDisplayUnit.celsius.toCelsius(23.7), 23.7, accuracy: 1e-9)

        let params = TestModeParameters(
            temperatureUnit: .fahrenheit,
            ambientTempC: TemperatureDisplayUnit.fahrenheit.toCelsius(74.6),
            ambientThermometerSource: .counterProbe,
            relativeHumidityPercent: 44.5,
            liquidTempC: 22.0,
            speakerToCupDistanceMM: 10.0,
            standBookHeightMM: 40.0,
            vesselID: "CUP_01",
            placementID: "P1",
            fillVolumeML: 300.0,
            dryCupMassGrams: 97.8,
            grossMassGrams: 397.8,
            cupMarkerIntact: true,
            sampleNotes: "Tap Water Run 1"
        )
        XCTAssertEqual(try XCTUnwrap(params.netLiquidMassGrams), 300.0, accuracy: 1e-6)
        XCTAssertTrue(params.compactSummary.contains("CUP_01"))
        XCTAssertTrue(params.compactSummary.contains("300 mL"))
        XCTAssertTrue(params.compactSummary.contains("10.0 mm gap"))
        XCTAssertTrue(params.compactSummary.contains("°F"))

        // Invalid gross < dry yields nil net mass cleanly
        var badMass = params
        badMass.grossMassGrams = 50.0
        XCTAssertNil(badMass.netLiquidMassGrams)

        // Atomic store persistence round-trip
        let store = TestModeParametersStore(fileURL: tempDir.appendingPathComponent("test_mode_parameters.json"))
        store.save(params)
        let reloaded = store.load()
        XCTAssertEqual(reloaded, params)
    }

    func testTestMode_StartVoiceAnnouncementAndCSVMetadataColumns() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LA_TESTMODE_CSV_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let histStore = ConsumerHistoryStore(fileURL: tempDir.appendingPathComponent("history.json"))
        let protoStore = CalibratedPrototypeStore(fileURL: tempDir.appendingPathComponent("protos.json"))
        let paramStore = TestModeParametersStore(fileURL: tempDir.appendingPathComponent("params.json"))
        let logger = AuditLogger(logFileURL: tempDir.appendingPathComponent("audit.jsonl"))
        let machine = AcquisitionStateMachine(auditLogger: logger)
        let acq = AcquisitionCoordinator(stateMachine: machine, auditLogger: logger)
        let coord = ConsumerScanCoordinator(
            researchCoordinator: acq,
            historyStore: histStore,
            prototypeStore: protoStore,
            testModeParametersStore: paramStore
        )

        await coord.speakTestModeStartAndAwaitSilence(
            mode: .repeatability20x,
            scanCount: 20,
            postSpeechSettleMs: 0
        )
        XCTAssertEqual(
            coord.lastSpokenPhrase,
            "Test mode active. Starting 20 scan repeatability trial. Keep container still."
        )

        await coord.speakTestModeStartAndAwaitSilence(
            mode: .trainSubstance20x,
            scanCount: 20,
            substanceName: "Empty Container (Control)",
            postSpeechSettleMs: 0
        )
        XCTAssertEqual(
            coord.lastSpokenPhrase,
            "Test mode active. Starting 20 scan training trial for Empty Container (Control). Keep container still."
        )

        let savedParams = TestModeParameters(
            temperatureUnit: .fahrenheit,
            ambientTempC: 23.7,
            ambientThermometerSource: .counterProbe,
            relativeHumidityPercent: 41.0,
            liquidTempC: nil,
            speakerToCupDistanceMM: 10.0,
            standBookHeightMM: 40.0,
            vesselID: "CUP_01",
            placementID: "P1",
            fillVolumeML: 0.0,
            dryCupMassGrams: 97.8,
            grossMassGrams: 97.8,
            cupMarkerIntact: true,
            sampleNotes: "Dry empty fixture check"
        )
        coord.saveTestModeParameters(savedParams)
        XCTAssertEqual(paramStore.load(), savedParams)

        let stampedItem = makeScanItem(status: .unmatchedSignature, title: "Unknown / Not in Active Library")
            .withB2Provenance(
                rawWavSHA256: nil,
                measurementSessionID: "R1_20X_TEST",
                containerID: savedParams.vesselID,
                recordingConditions: savedParams.compactSummary,
                measuredLiquidTempC: savedParams.liquidTempC,
                measuredAmbientTempC: savedParams.ambientTempC,
                testModeParameters: savedParams
            )

        let csv = coord.exportRepeatabilityCSVText(items: [stampedItem])
        let lines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 2)
        let headerCols = lines[0].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        let dataCols = lines[1].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(headerCols.count, 69)
        XCTAssertEqual(dataCols.count, 69)
        XCTAssertTrue(lines[0].contains("test_mode_provenance,operator_ambient_temp_c,operator_thermometer_source,operator_humidity_pct,operator_liquid_temp_c,operator_distance_mm,operator_stand_height_mm,operator_vessel_id,operator_fill_volume_ml,operator_dry_cup_mass_g,operator_gross_mass_g,operator_net_liquid_mass_g,operator_cup_marker_intact,operator_notes"))
        XCTAssertTrue(lines[1].contains("OPERATOR_LOGGED_METADATA,23.70,COUNTER_PROBE,41.0,,10.0,40.0,CUP_01,0.0,97.8,97.8,0.0,true,Dry empty fixture check"))
    }

    // MARK: - Build 52: Strict Silent-When-Unknown, Unique Liquid Musical Signatures & Library Storage

    func testMusicalNote_SilentWhenUnknownAndUniqueStoredInLibraryPerLiquid() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LA_MUSIC_LIB_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let synth = ChemicalTuneSynthesizer(sampleRateHz: 48_000.0, durationSeconds: 1.0)
        let store = LiquidMusicalSignatureStore(directoryURL: tempDir)

        // 1. Unknown / Empty / Invalid scans MUST stay 100% silent and never store a liquid musical signature
        let unknownItem = makeScanItem(status: .unmatchedSignature, title: "Unknown / Not in Active Library")
        XCTAssertFalse(ChemicalTunePlayer.canPlayMusicalNote(for: unknownItem))
        let unknownSamples = synth.synthesizeSamples(for: unknownItem)
        XCTAssertEqual(unknownSamples.map { abs($0) }.max() ?? 1.0, 0.0, accuracy: 1e-9)
        XCTAssertThrowsError(try store.storeIdentifiedSignature(for: unknownItem))

        // 2. Identified Liquid Water (H2O) vs. Soybean Oil produce distinct, non-generic musical signatures
        let waterItem = ConsumerScanItem(
            status: .referenceMatch,
            title: "Liquid Water",
            formulaDisplay: "H₂O",
            statusBadgeText: "Validated Match",
            confidencePercent: 95,
            scientificNote: "Validated match.",
            constituents: [],
            tuneProfile: ReferenceLiquidProfile.provisionalLibrary[0].tuneProfile,
            measuredPeakHz: 2_504.0,
            measuredCentroidHz: 3_400.0,
            measuredDecayDBPerSec: 85.0
        )
        let oilItem = ConsumerScanItem(
            status: .referenceMatch,
            title: "Soybean Oil",
            formulaDisplay: "C₅₇H₁₀₄O₆",
            statusBadgeText: "Validated Match",
            confidencePercent: 94,
            scientificNote: "Validated match.",
            constituents: [],
            tuneProfile: ReferenceLiquidProfile.provisionalLibrary[0].tuneProfile,
            measuredPeakHz: 2_504.0,
            measuredCentroidHz: 3_400.0,
            measuredDecayDBPerSec: 85.0
        )

        XCTAssertTrue(ChemicalTunePlayer.canPlayMusicalNote(for: waterItem))
        XCTAssertTrue(ChemicalTunePlayer.canPlayMusicalNote(for: oilItem))

        let waterProfile = ChemicalTuneSynthesizer.uniqueLiquidSignature(for: waterItem)
        let oilProfile = ChemicalTuneSynthesizer.uniqueLiquidSignature(for: oilItem)
        XCTAssertNotEqual(waterProfile.baseFrequenciesHz, oilProfile.baseFrequenciesHz)
        XCTAssertNotEqual(waterProfile.shimmerMultiplier, oilProfile.shimmerMultiplier)

        // 3. Storing Liquid Water persists its WAV sound & 3D acoustic coordinates in the library for recall
        let savedWater = try store.storeIdentifiedSignature(for: waterItem)
        XCTAssertEqual(savedWater.substanceName, "Liquid Water")
        XCTAssertEqual(savedWater.chemicalFormula, "H₂O")
        XCTAssertEqual(savedWater.measuredPeakHz, 2_504.0, accuracy: 1e-6)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.audioFileURL(for: savedWater).path))

        let reloaded = try XCTUnwrap(store.record(for: waterItem))
        XCTAssertEqual(reloaded.id, savedWater.id)
        XCTAssertEqual(reloaded.baseFrequenciesHz, waterProfile.baseFrequenciesHz)
    }

    // MARK: - Build 53: Custom Substance Creation & Persistence in Train Substance (20x)

    func testCustomSubstance_AddSelectPersistAndPreserveMilkHoldout() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LA_CUSTOM_SUB_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let histStore = ConsumerHistoryStore(fileURL: tempDir.appendingPathComponent("history.json"))
        let protoStore = CalibratedPrototypeStore(fileURL: tempDir.appendingPathComponent("protos.json"))
        let compilerStore = AcousticCompilerStore(directoryURL: tempDir.appendingPathComponent("compiler"), preloadBundledSignatures: false)
        let logger = AuditLogger(logFileURL: tempDir.appendingPathComponent("audit.jsonl"))
        let machine = AcquisitionStateMachine(auditLogger: logger)
        let acq = AcquisitionCoordinator(stateMachine: machine, auditLogger: logger)
        let coord = ConsumerScanCoordinator(
            researchCoordinator: acq,
            historyStore: histStore,
            prototypeStore: protoStore,
            compilerStore: compilerStore
        )

        let added = try coord.addCustomCompilerSubstance(
            name: "Pearl Milling Butter Lite Syrup",
            formula: "Commercial Reduced-Calorie Syrup"
        )
        XCTAssertEqual(added.id, "CUSTOM_PEARL_MILLING_BUTTER_LITE_SYRUP")
        XCTAssertEqual(added.commonName, "Pearl Milling Butter Lite Syrup")
        XCTAssertEqual(added.formula, "Commercial Reduced-Calorie Syrup")
        XCTAssertTrue(coord.compilerChemicalRecords.contains(where: { $0.id == added.id }))
        XCTAssertNotNil(compilerStore.chemicalRecord(id: added.id))

        // Frozen Milk holdout policy MUST remain enforced even via custom substance entry
        XCTAssertThrowsError(
            try coord.addCustomCompilerSubstance(name: "Creamland 2% Milk", formula: "Milk Emulsion")
        )
    }
}
