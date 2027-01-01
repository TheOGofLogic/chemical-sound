import AVFAudio
import Combine
import Foundation
#if os(iOS)
import AVFoundation
import UIKit

private final class SpeechCompletionBridge: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?

    func arm(_ continuation: CheckedContinuation<Void, Never>) {
        lock.lock()
        let prev = self.continuation
        self.continuation = continuation
        lock.unlock()
        prev?.resume()
    }

    func finish() {
        lock.lock()
        let cont = self.continuation
        self.continuation = nil
        lock.unlock()
        cont?.resume()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finish()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finish()
    }
}
#endif

/// Persists consumer scan items locally on disk for the History tab.
public final class ConsumerHistoryStore: @unchecked Sendable {
    public let fileURL: URL
    private let lock = NSLock()

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = docs
                .appendingPathComponent("LiquidAnalyzerSessions", isDirectory: true)
                .appendingPathComponent("consumer_history.json")
        }
    }

    public func loadAll() -> [ConsumerScanItem] {
        lock.lock()
        defer { lock.unlock() }
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([ConsumerScanItem].self, from: data)) ?? []
    }

    public func saveAll(_ items: [ConsumerScanItem]) {
        lock.lock()
        defer { lock.unlock() }
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

/// Orchestrates the consumer HOME -> AIM -> SCAN -> RESULT -> LISTEN experience on top of the Layer 2 Research Engine.
@MainActor
public final class ConsumerScanCoordinator: ObservableObject {
    @Published public var selectedTab: ConsumerTab = .scan
    @Published public var flowStep: ScanFlowStep = .home
    @Published public private(set) var scanProgress: Double = 0.0
    @Published public private(set) var scanningStatusTitle: String = "Analyzing Liquid..."
    @Published public private(set) var scanningStatusSubtitle: String = "Listening to sound-wave reflections"
    @Published public var consumerAlertMessage: String?
    @Published public private(set) var history: [ConsumerScanItem] = []
    @Published public private(set) var calibratedPrototypes: [CalibratedAcousticPrototype] = []
    @Published public var autoPlayTunePreview: Bool = true
    @Published public var autoScanWhenSteady: Bool = false {
        didSet {
            cameraService.isAutoScanEnabled = autoScanWhenSteady
        }
    }
    @Published public var hapticsEnabled: Bool = true
    @Published public var voiceAnnouncementsEnabled: Bool = true
    /// Explicitly isolated research-only reanalysis output (`B4-7`).
    /// Never overwrites original physical history records, `historyStore`, or Store B/C.
    public struct ResearchReanalysisDerivative: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let sourceScanID: UUID
        public let sourceRawWavSHA256: String?
        public let requestedMode: ConsumerInferenceMode
        public let provenanceTag: String
        public let createdAt: Date
        public let reanalyzedResult: ConsumerScanItem
    }

    @Published public var selectedGeometryCondition: GeometryTestCondition = .stationary15InBaseline
    @Published public var selectedControlSeriesTag: ControlSeriesTag = .unlabeledBlind
    /// Production live scans stay locked to `.signatureLibraryStrict`.
    /// Changing `selectedInferenceMode` only configures separate non-validated research reanalysis and NEVER mutates `history`, `historyStore`, or Store B (`B4-7`).
    @Published public var selectedInferenceMode: ConsumerInferenceMode = .signatureLibraryStrict
    @Published public private(set) var researchReanalysisDerivatives: [ResearchReanalysisDerivative] = []
    @Published public var isComparatorWizardPresented: Bool = false
    @Published public var comparatorActiveStep: GuidedComparatorStep = .emptyCup
    @Published public var armedComparatorStep: GuidedComparatorStep? = nil
    @Published public var comparatorBurstCount: Int = 6
    @Published public var isResearchConsolePresented: Bool = false

    public var hasEmptyBaselineForSelectedGeometry: Bool {
        activeReferenceBaseline != nil
    }

    /// Active saved Reference Baseline (`EMPTY_CONTAINER` slot) matching the selected geometry (or latest saved).
    public var activeReferenceBaseline: CalibratedAcousticPrototype? {
        let g = selectedGeometryCondition.rawValue
        if let exact = calibratedPrototypes.first(where: {
            $0.targetID == CalibratedAcousticPrototype.emptyContainerTargetID &&
                (($0.geometryCondition ?? "").isEmpty || $0.geometryCondition == g)
        }) {
            return exact
        }
        return calibratedPrototypes.first(where: {
            $0.targetID == CalibratedAcousticPrototype.emptyContainerTargetID
        })
    }

    /// Saves a scan's measured acoustic features as the active Reference Baseline for side-by-side delta comparisons,
    /// without mutating the scan's title or assigning chemical labels.
    public func setReferenceBaseline(from item: ConsumerScanItem) {
        guard let features = item.measuredFeatures else { return }
        let proto = CalibratedAcousticPrototype(
            id: item.id,
            createdAt: item.scannedAt,
            targetID: CalibratedAcousticPrototype.emptyContainerTargetID,
            features: features,
            geometryCondition: item.geometryCondition ?? selectedGeometryCondition.rawValue,
            sourceBatchRunID: item.batchRunID
        )
        prototypeStore.upsertBaseline(proto)
        calibratedPrototypes = prototypeStore.loadAll()
        triggerLightHaptic()
        reconcileHistoryWithCalibratedBaselines(forGeometry: proto.geometryCondition)
    }

    /// Clears all saved Reference Baselines so future comparisons start fresh.
    public func clearReferenceBaseline() {
        let remaining = calibratedPrototypes.filter {
            $0.targetID != CalibratedAcousticPrototype.emptyContainerTargetID
        }
        prototypeStore.saveAll(remaining)
        calibratedPrototypes = prototypeStore.loadAll()
        triggerLightHaptic()
    }

    public var hasWaterBaselineForSelectedGeometry: Bool {
        let g = selectedGeometryCondition.rawValue
        return calibratedPrototypes.contains {
            $0.targetID == CalibratedAcousticPrototype.waterReferenceTargetID &&
                (($0.geometryCondition ?? "").isEmpty || $0.geometryCondition == g)
        }
    }

    public private(set) var isConfiguringSession: Bool = false
    public let cameraService: CameraTargetingService
    public let tunePlayer: ChemicalTunePlayer
    public let warmAudioEngine = WarmBatchAudioEngine()

    // MARK: - Build 41: 4-Layer Acoustic-to-Chemical Compiler State
    public let compilerStore: AcousticCompilerStore
    public let enrollmentService: SignatureEnrollmentService
    public let acousticCompiler: AcousticChemicalCompiler
    @Published public private(set) var compilerChemicalRecords: [ChemicalRecord] = []
    @Published public private(set) var compilerSignatures: [AcousticSignature] = []
    @Published public private(set) var compilerAcquisitions: [TrainingAcquisition] = []
    @Published public var compilerVesselType: String = "Standard Cup / Beaker"
    @Published public var compilerFillVolumeML: Double = 100.0
    @Published public var compilerTemperatureC: Double = 20.0
    @Published public var compilerPlacementID: String = "P1"
    @Published public var compilerTeachTargetItem: ConsumerScanItem? = nil
    @Published public var lastCompilerStatusBanner: String? = nil
    /// LA-BIMODAL-001: Holds a completed training batch whose dominant-peak distribution triggered
    /// `MULTIMODAL_WARNING`, awaiting explicit operator review and acknowledgment before compiling.
    @Published public var pendingMultimodalCompilation: PendingMultimodalCompilation? = nil
    @Published public private(set) var lastSpokenPhrase: String? = nil
    @Published public private(set) var lastVoiceSessionError: String? = nil
    @Published public private(set) var storedMusicalSignatures: [LiquidMusicalSignatureRecord] = []
    @Published public var testModeParameters: TestModeParameters
    @Published public private(set) var latestWaveformMonitorRecord: WaveformMonitorCaptureRecord? = nil
    @Published public private(set) var latestBoundedAssessment: BoundedReasoningAssessment? = nil
    @Published public private(set) var latestLegacyDecision: SingleReadingDecision? = nil
    @Published public private(set) var latestSearchReceipt: LibrarySearchReceipt? = nil
    private let waveformPairStore = WaveformScanPairStore(capacity: 20)
    private var boundedBundlesByScanID: [UUID: ConsumerBoundedReasoningBundle] = [:]

    public struct PendingMultimodalCompilation: Identifiable, Sendable {
        public let id: UUID
        public let items: [ConsumerScanItem]
        public let chemicalRecordID: String
        public let substanceName: String
        public let vesselType: String
        public let fillVolumeML: Double
        public let temperatureC: Double
        public let placementID: String
        public let acceptedCount: Int
        public let rejectedCount: Int
        public let coherenceReport: TrainingCoherenceReport

        public init(
            id: UUID = UUID(),
            items: [ConsumerScanItem],
            chemicalRecordID: String,
            substanceName: String,
            vesselType: String,
            fillVolumeML: Double,
            temperatureC: Double,
            placementID: String,
            acceptedCount: Int,
            rejectedCount: Int,
            coherenceReport: TrainingCoherenceReport
        ) {
            self.id = id
            self.items = items
            self.chemicalRecordID = chemicalRecordID
            self.substanceName = substanceName
            self.vesselType = vesselType
            self.fillVolumeML = fillVolumeML
            self.temperatureC = temperatureC
            self.placementID = placementID
            self.acceptedCount = acceptedCount
            self.rejectedCount = rejectedCount
            self.coherenceReport = coherenceReport
        }
    }

    public struct CompilerTrainingRequest: Sendable {
        public let chemicalRecordID: String
        public let vesselType: String
        public let fillVolumeML: Double
        public let temperatureC: Double
        public let placementID: String

        public init(
            chemicalRecordID: String,
            vesselType: String,
            fillVolumeML: Double,
            temperatureC: Double,
            placementID: String
        ) {
            self.chemicalRecordID = chemicalRecordID
            self.vesselType = vesselType
            self.fillVolumeML = fillVolumeML
            self.temperatureC = temperatureC
            self.placementID = placementID
        }
    }

    private let researchCoordinator: AcquisitionCoordinator
    private let classifier: OnDeviceAcousticClassifier
    private let historyStore: ConsumerHistoryStore
    private let prototypeStore: CalibratedPrototypeStore
    private let testModeParametersStore: TestModeParametersStore
    private var activeScanTask: Task<Void, Never>?
    private var consumerScanCounter: Int = 0
    #if os(iOS)
    private let speechSynthesizer = AVSpeechSynthesizer()
    private let speechCompletionBridge = SpeechCompletionBridge()
    #endif

    public init(
        researchCoordinator: AcquisitionCoordinator,
        cameraService: CameraTargetingService? = nil,
        tunePlayer: ChemicalTunePlayer? = nil,
        classifier: OnDeviceAcousticClassifier = OnDeviceAcousticClassifier(),
        historyStore: ConsumerHistoryStore? = nil,
        prototypeStore: CalibratedPrototypeStore? = nil,
        compilerStore: AcousticCompilerStore? = nil,
        testModeParametersStore: TestModeParametersStore? = nil
    ) {
        self.researchCoordinator = researchCoordinator
        let resolvedCam = cameraService ?? CameraTargetingService()
        resolvedCam.isAutoScanEnabled = false
        self.cameraService = resolvedCam
        self.tunePlayer = tunePlayer ?? ChemicalTunePlayer()
        self.classifier = classifier
        let resolvedStore = historyStore ?? ConsumerHistoryStore()
        self.historyStore = resolvedStore
        let loadedHistory = resolvedStore.loadAll()
        self.history = loadedHistory
        self.consumerScanCounter = max(loadedHistory.compactMap(\.scanSequenceNumber).max() ?? 0, loadedHistory.count)
        let resolvedProtoStore = prototypeStore ?? CalibratedPrototypeStore()
        self.prototypeStore = resolvedProtoStore
        self.calibratedPrototypes = resolvedProtoStore.loadAll()

        let resolvedTestParamsStore = testModeParametersStore ?? TestModeParametersStore()
        self.testModeParametersStore = resolvedTestParamsStore
        let loadedParams = resolvedTestParamsStore.load()
        self.testModeParameters = loadedParams
        self.compilerVesselType = loadedParams.vesselID
        self.compilerFillVolumeML = loadedParams.fillVolumeML
        self.compilerTemperatureC = loadedParams.liquidTempC ?? loadedParams.ambientTempC ?? 20.0
        self.compilerPlacementID = loadedParams.placementID

        let resolvedCompilerStore = compilerStore ?? AcousticCompilerStore()
        self.compilerStore = resolvedCompilerStore
        self.enrollmentService = SignatureEnrollmentService(store: resolvedCompilerStore)
        self.acousticCompiler = AcousticChemicalCompiler(store: resolvedCompilerStore)
        self.compilerChemicalRecords = resolvedCompilerStore.allChemicalRecords()
        self.compilerSignatures = resolvedCompilerStore.loadAllSignatures()
        self.compilerAcquisitions = resolvedCompilerStore.loadAllAcquisitions()
        self.storedMusicalSignatures = self.tunePlayer.libraryStore.loadAll()

        resolvedCam.onAutoTargetLocked = { [weak self] in
            guard let self, self.autoScanWhenSteady, case .aim = self.flowStep else { return }
            self.triggerLightHaptic()
            self.beginScan(isAutoTriggered: true)
        }
    }

    // MARK: - Build 41: Compiler Operations (Train -> Compile -> Validate -> Activate -> Analyze)

    public func reloadCompilerState() {
        compilerChemicalRecords = compilerStore.allChemicalRecords()
        compilerSignatures = compilerStore.loadAllSignatures()
        compilerAcquisitions = compilerStore.loadAllAcquisitions()
    }

    public func currentAcquisitionContext(
        vesselTypeOverride: String? = nil,
        placementOverride: String? = nil,
        sessionID: UUID = UUID()
    ) -> AcquisitionContext {
        let vessel = (vesselTypeOverride ?? compilerVesselType).trimmingCharacters(in: .whitespacesAndNewlines)
        let placement = (placementOverride ?? compilerPlacementID).trimmingCharacters(in: .whitespacesAndNewlines)
        return AcquisitionContext(
            deviceModel: "iPhone",
            appBuild: "0.9.0-b41",
            vesselType: vessel.isEmpty ? nil : vessel,
            fillVolumeML: compilerFillVolumeML,
            temperatureC: compilerTemperatureC,
            placementID: placement.isEmpty ? nil : placement,
            couplingMode: selectedGeometryCondition.rawValue,
            sessionID: sessionID
        )
    }

    public func classifyWithCompiler(
        scanItem item: ConsumerScanItem,
        contextOverride: AcquisitionContext? = nil
    ) -> CompilerResult {
        guard let feat = item.measuredFeatures else {
            return CompilerResult(
                status: .poorQuality,
                reasonCodes: ["MISSING_EXTRACTED_FEATURES"]
            )
        }
        let vec = AcousticFeatureVector.from(features: feat)
        let qual = AcquisitionQualitySnapshot.from(scanItem: item)
        let ctx = contextOverride ?? currentAcquisitionContext()
        return acousticCompiler.classify(features: vec, quality: qual, context: ctx)
    }

    /// Read-only pre-compilation coherence check (LA-BIMODAL-001) on the accepted training scans of a batch.
    public func evaluateTrainingBatchCoherence(items: [ConsumerScanItem]) -> TrainingCoherenceReport {
        var acceptedVectors: [AcousticFeatureVector] = []
        for item in items {
            guard let feat = item.measuredFeatures else { continue }
            let vec = AcousticFeatureVector.from(features: feat)
            let qual = AcquisitionQualitySnapshot.from(scanItem: item)
            let eval = AcquisitionQualityGate.evaluate(features: vec, quality: qual)
            if eval.decision == .accepted {
                acceptedVectors.append(vec)
            }
        }
        return TrainingBatchCoherenceEvaluator.evaluate(vectors: acceptedVectors)
    }

    public func enrollAndCompileScans(
        items: [ConsumerScanItem],
        chemicalRecordID: String,
        vesselType: String,
        fillVolumeML: Double,
        temperatureC: Double,
        placementID: String,
        acknowledgeMultimodalWarning: Bool = false
    ) -> (
        acceptedCount: Int,
        rejectedCount: Int,
        signature: AcousticSignature?,
        coherenceWarning: TrainingCoherenceReport?,
        errorMessage: String?
    ) {
        compilerVesselType = vesselType
        compilerFillVolumeML = fillVolumeML
        compilerTemperatureC = temperatureC
        compilerPlacementID = placementID

        let ctx = currentAcquisitionContext(
            vesselTypeOverride: vesselType,
            placementOverride: placementID
        )
        var accepted = 0
        var rejected = 0
        do {
            var session = try enrollmentService.beginEnrollment(
                chemicalRecordID: chemicalRecordID,
                context: ctx
            )
            for item in items {
                guard let feat = item.measuredFeatures else { continue }
                let vec = AcousticFeatureVector.from(features: feat)
                let qual = AcquisitionQualitySnapshot.from(scanItem: item)
                let acq = try enrollmentService.addTrainingScan(
                    recordingID: item.id,
                    features: vec,
                    quality: qual,
                    contextOverride: ctx,
                    to: &session
                )
                if acq.qualityDecision == .accepted {
                    accepted += 1
                } else {
                    rejected += 1
                }
            }
            let compiled = try enrollmentService.compileSignature(
                from: &session,
                acknowledgeMultimodalWarning: acknowledgeMultimodalWarning
            )
            reloadCompilerState()
            triggerLightHaptic()
            return (accepted, rejected, compiled, nil, nil)
        } catch CompilerEnrollmentError.multimodalWarningRequiresAcknowledgment(let report) {
            reloadCompilerState()
            return (accepted, rejected, nil, report, nil)
        } catch {
            reloadCompilerState()
            return (accepted, rejected, nil, nil, error.localizedDescription)
        }
    }

    /// Explicitly compiles a held multimodal batch ONLY after operator review and acknowledgment.
    /// Produces a `.validationPending` (`isActive = false`) signature and never triggers validation or activation.
    @discardableResult
    public func confirmAndCompilePendingMultimodal() -> AcousticSignature? {
        guard let pending = pendingMultimodalCompilation else { return nil }
        pendingMultimodalCompilation = nil
        let outcome = enrollAndCompileScans(
            items: pending.items,
            chemicalRecordID: pending.chemicalRecordID,
            vesselType: pending.vesselType,
            fillVolumeML: pending.fillVolumeML,
            temperatureC: pending.temperatureC,
            placementID: pending.placementID,
            acknowledgeMultimodalWarning: true
        )
        if let sig = outcome.signature {
            lastCompilerStatusBanner = "Compiled '\(sig.displayLabel)' after multimodal review (\(outcome.acceptedCount) accepted scans). Status: Validation Pending (isActive = false) — held-out validation is still required."
            return sig
        } else {
            lastCompilerStatusBanner = nil
            consumerAlertMessage = outcome.errorMessage ?? "Unable to compile after multimodal acknowledgment."
            return nil
        }
    }

    /// Cancels compilation of a held multimodal batch while preserving all raw scans in History.
    public func cancelPendingMultimodalCompilation() {
        guard let pending = pendingMultimodalCompilation else { return }
        pendingMultimodalCompilation = nil
        lastCompilerStatusBanner = "Compilation canceled for '\(pending.substanceName)' after multimodal training review. All \(pending.items.count) raw scans remain preserved in History."
    }

    public func validateCompilerSignature(
        signatureID: UUID,
        positiveItems: [ConsumerScanItem],
        negativeItems: [ConsumerScanItem],
        negativeChemicalRecordID: String
    ) -> (report: ValidationReport?, errorMessage: String?) {
        guard let sig = compilerStore.signature(id: signatureID) else {
            return (nil, "Signature not found.")
        }
        let posCtx = currentAcquisitionContext(vesselTypeOverride: sig.supportedVesselTypes.first)
        let negCtx = currentAcquisitionContext(vesselTypeOverride: sig.supportedVesselTypes.first)

        var posAcqs: [TrainingAcquisition] = []
        for item in positiveItems {
            guard let feat = item.measuredFeatures else { continue }
            let vec = AcousticFeatureVector.from(features: feat)
            let qual = AcquisitionQualitySnapshot.from(scanItem: item)
            let eval = AcquisitionQualityGate.evaluate(features: vec, quality: qual)
            let acq = TrainingAcquisition(
                rawRecordingID: item.id,
                rawFeatures: vec,
                chemicalRecordID: sig.chemicalRecordID,
                context: posCtx,
                qualitySnapshot: qual,
                qualityDecision: eval.decision,
                qualityReasons: eval.reasonCodes,
                operatorConfirmedIdentity: true
            )
            try? compilerStore.saveAcquisition(acq)
            posAcqs.append(acq)
        }

        var negAcqs: [TrainingAcquisition] = []
        for item in negativeItems {
            guard let feat = item.measuredFeatures else { continue }
            let vec = AcousticFeatureVector.from(features: feat)
            let qual = AcquisitionQualitySnapshot.from(scanItem: item)
            let eval = AcquisitionQualityGate.evaluate(features: vec, quality: qual)
            let acq = TrainingAcquisition(
                rawRecordingID: item.id,
                rawFeatures: vec,
                chemicalRecordID: negativeChemicalRecordID,
                context: negCtx,
                qualitySnapshot: qual,
                qualityDecision: eval.decision,
                qualityReasons: eval.reasonCodes,
                operatorConfirmedIdentity: true
            )
            try? compilerStore.saveAcquisition(acq)
            negAcqs.append(acq)
        }

        do {
            let report = try enrollmentService.validateAndActivate(
                signatureID: signatureID,
                heldOutTargetScans: posAcqs,
                negativeControlScans: negAcqs
            )
            reloadCompilerState()
            triggerLightHaptic()
            return (report, nil)
        } catch {
            reloadCompilerState()
            return (nil, error.localizedDescription)
        }
    }

    public func retireCompilerSignature(id: UUID) {
        try? enrollmentService.retireSignature(id: id)
        reloadCompilerState()
    }

    public func deleteCompilerSignature(id: UUID) {
        try? compilerStore.deleteSignature(id: id)
        reloadCompilerState()
    }

    public func clearAllCompilerModels() {
        try? compilerStore.clearAllCompilerData()
        tunePlayer.libraryStore.clearAll()
        storedMusicalSignatures = []
        lastCompilerStatusBanner = nil
        reloadCompilerState()
    }

    /// Creates and persists a custom operator substance in the Acoustic Compiler library so samples
    /// outside the 110 built-in catalog entries (e.g. commercial syrups or mixtures) can be trained.
    /// Preserves the frozen Milk holdout policy fail-closed.
    @discardableResult
    public func addCustomCompilerSubstance(
        name: String,
        formula: String? = nil,
        category: String? = "Custom Operator Sample"
    ) throws -> ChemicalRecord {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw CompilerEnrollmentError.incompatibleAcquisitionConditions("Please enter a substance name.")
        }
        let holdout = CanonicalReferenceRegistry.checkMilkHoldout(rawID: trimmedName)
        let isMilkByName = trimmedName.localizedCaseInsensitiveContains("milk")
            || (formula?.localizedCaseInsensitiveContains("milk") ?? false)
        if holdout.isExcluded || isMilkByName {
            throw CompilerEnrollmentError.holdoutMilkExcludedFromTraining(
                holdout.detail ?? "\(CanonicalReferenceRegistry.milkHoldoutRejectionCode): '\(trimmedName)' is held out for unseen unknown testing."
            )
        }
        let allowed = CharacterSet.alphanumerics
        let cleanedScalars = trimmedName.uppercased().unicodeScalars.map {
            allowed.contains($0) ? Character($0) : Character("_")
        }
        var slug = String(cleanedScalars)
        while slug.contains("__") { slug = slug.replacingOccurrences(of: "__", with: "_") }
        slug = slug.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        let recordID = "CUSTOM_\(slug.isEmpty ? UUID().uuidString.prefix(8) : Substring(slug.prefix(48)))"

        let cleanFormula = formula?.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = ChemicalRecord(
            id: recordID,
            commonName: trimmedName,
            formula: (cleanFormula?.isEmpty == false) ? cleanFormula : nil,
            category: category,
            description: "Operator-defined custom sample for empirical acoustic training.",
            sourceNotes: "OPERATOR_CUSTOM_RECORD"
        )
        try compilerStore.upsertCustomChemicalRecord(record)
        reloadCompilerState()
        return record
    }

    public func saveTestModeParameters(_ params: TestModeParameters) {
        testModeParameters = params
        compilerVesselType = params.vesselID
        compilerFillVolumeML = params.fillVolumeML
        compilerTemperatureC = params.liquidTempC ?? params.ambientTempC ?? compilerTemperatureC
        compilerPlacementID = params.placementID
        testModeParametersStore.save(params)
    }

    /// Launches a 20x acoustic capture that automatically enrolls & compiles all accepted scans
    /// into the selected Chemical Library record and opens the Train & Library tab when complete.
    public func startCompilerTrainingBatch(
        chemicalRecordID: String,
        vesselType: String,
        fillVolumeML: Double,
        temperatureC: Double,
        placementID: String,
        count: Int = 20,
        testParameters: TestModeParameters? = nil
    ) {
        guard activeScanTask == nil else { return }
        stopVoiceAnnouncement()
        tunePlayer.stop()
        cameraService.stopCamera()
        consumerAlertMessage = nil
        lastCompilerStatusBanner = nil
        triggerLightHaptic()

        compilerVesselType = vesselType
        compilerFillVolumeML = fillVolumeML
        compilerTemperatureC = temperatureC
        compilerPlacementID = placementID
        if let testParameters {
            saveTestModeParameters(testParameters)
        }
        let activeTestParams = testParameters ?? testModeParameters

        let targetN = max(12, min(30, count))
        let geometryTag = selectedGeometryCondition.rawValue
        let controlTag = ControlSeriesTag.unlabeledBlind.rawValue
        let recordName = compilerStore.chemicalRecord(id: chemicalRecordID)?.commonName ?? chemicalRecordID
        let req = CompilerTrainingRequest(
            chemicalRecordID: chemicalRecordID,
            vesselType: vesselType,
            fillVolumeML: fillVolumeML,
            temperatureC: temperatureC,
            placementID: placementID
        )

        selectedTab = .scan
        scanProgress = 0.04
        scanningStatusTitle = "Test Mode • Training \(recordName) (1/\(targetN))…"
        scanningStatusSubtitle = "48 kHz Acoustic Capture • Auto-Compiles into Compiler"
        flowStep = .scanning

        let lockSnap = CameraLockSnapshot(
            opticsLocked: false,
            aeAfWbLockState: "AUDIO_ONLY",
            targetLockState: "COMPILER_TRAIN_BATCH",
            targetLockScore: 0.0
        )
        activeScanTask = Task { [weak self] in
            guard let self else { return }
            await self.runAutomatedConsumerScan(
                thumbnailData: nil,
                sceneContextData: nil,
                lockSnapshot: lockSnap,
                geometryCondition: geometryTag,
                controlSeriesTag: controlTag,
                batchTotalCount: targetN,
                autoEnrollCompilerRequest: req,
                testModeParameters: activeTestParams
            )
            self.activeScanTask = nil
        }
    }

    public func openCameraAiming(graceDelaySeconds: Double = 0.9) {
        // v0.8.5: Camera removed from consumer acoustic scanning — return cleanly to the Sonic-Bat acoustic home screen.
        _ = graceDelaySeconds
        returnToHome()
    }

    public func returnToHome() {
        stopVoiceAnnouncement()
        activeScanTask?.cancel()
        activeScanTask = nil
        armedComparatorStep = nil
        cameraService.stopCamera()
        tunePlayer.stop()
        scanProgress = 0.0
        flowStep = .home
    }

    public func beginScan(isAutoTriggered: Bool = false) {
        if let armedStep = armedComparatorStep {
            armedComparatorStep = nil
            executeGuidedComparatorStep(armedStep)
            return
        }
        guard activeScanTask == nil else { return }
        stopVoiceAnnouncement()
        tunePlayer.stop()
        cameraService.stopCamera()
        consumerAlertMessage = nil
        triggerLightHaptic()

        // v0.8.5: Pure speaker-to-mic blind acoustic scan — never boot camera or pass pre-scan liquid labels.
        let lockSnapshot = CameraLockSnapshot(
            opticsLocked: false,
            aeAfWbLockState: "AUDIO_ONLY",
            targetLockState: isAutoTriggered ? "AUTO_AUDIO" : "SPEAKER_MIC_BLIND",
            targetLockScore: 0.0
        )
        let geometryTag = selectedGeometryCondition.rawValue
        let controlTag = ControlSeriesTag.unlabeledBlind.rawValue

        scanProgress = 0.08
        scanningStatusTitle = "Scanning Liquid..."
        scanningStatusSubtitle = "Pure speaker → mic acoustic sweep"
        flowStep = .scanning

        activeScanTask = Task { [weak self] in
            guard let self else { return }
            await self.runAutomatedConsumerScan(
                thumbnailData: nil,
                sceneContextData: nil,
                lockSnapshot: lockSnapshot,
                geometryCondition: geometryTag,
                controlSeriesTag: controlTag,
                batchTotalCount: 1
            )
            self.activeScanTask = nil
        }
    }

    /// Runs a hands-free N-scan untouched blind acoustic batch (default 20 sweeps) using a single warm
    /// measurement-mode `AVAudioEngine` with zero camera startup delay, preserving every sweep for CSV export.
    public func startRepeatabilityGateR1Batch(
        count: Int = 20,
        testParameters: TestModeParameters? = nil
    ) {
        guard activeScanTask == nil else { return }
        stopVoiceAnnouncement()
        tunePlayer.stop()
        cameraService.stopCamera()
        consumerAlertMessage = nil
        triggerLightHaptic()

        if let testParameters {
            saveTestModeParameters(testParameters)
        }
        let activeTestParams = testParameters ?? testModeParameters

        let targetN = max(2, min(30, count))
        let geometryTag = selectedGeometryCondition.rawValue
        let controlTag = ControlSeriesTag.unlabeledBlind.rawValue

        scanProgress = 0.04
        scanningStatusTitle = "Test Mode • 20× Batch (1 / \(targetN))"
        scanningStatusSubtitle = "Speaker → mic sweep • Keep cup untouched"
        flowStep = .scanning

        let lockSnapshot = CameraLockSnapshot(
            opticsLocked: false,
            aeAfWbLockState: "AUDIO_ONLY",
            targetLockState: "SPEAKER_MIC_BATCH",
            targetLockScore: 0.0
        )

        activeScanTask = Task { [weak self] in
            guard let self else { return }
            await self.runAutomatedConsumerScan(
                thumbnailData: nil,
                sceneContextData: nil,
                lockSnapshot: lockSnapshot,
                geometryCondition: geometryTag,
                controlSeriesTag: controlTag,
                batchTotalCount: targetN,
                testModeParameters: activeTestParams
            )
            self.activeScanTask = nil
        }
    }

    /// Opens the v0.5.0 Guided 3-Step Cup Comparator Wizard advancing automatically to the next unlocked step.
    public func openGuidedComparatorWizard() {
        if !hasEmptyBaselineForSelectedGeometry {
            comparatorActiveStep = .emptyCup
        } else if !hasWaterBaselineForSelectedGeometry {
            comparatorActiveStep = .waterBlank
        } else {
            comparatorActiveStep = .testSample
        }
        isComparatorWizardPresented = true
    }

    /// Arms a 3-Step Cup Comparator step and opens the live aiming camera so the user can focus on the glass before scanning.
    public func armGuidedComparatorStepForAiming(_ step: GuidedComparatorStep) {
        guard activeScanTask == nil else { return }
        stopVoiceAnnouncement()
        tunePlayer.stop()
        consumerAlertMessage = nil
        isComparatorWizardPresented = false
        comparatorActiveStep = step
        armedComparatorStep = step
        selectedTab = .scan
        openCameraAiming(graceDelaySeconds: 0.9)
    }

    public func cancelArmedComparatorStep() {
        armedComparatorStep = nil
    }

    /// Executes Step 1 (Empty Cup), Step 2 (Water Blank), or Step 3 (Test Liquid) of the Guided 3-Step Cup Comparator.
    public func executeGuidedComparatorStep(_ step: GuidedComparatorStep) {
        guard activeScanTask == nil else { return }
        stopVoiceAnnouncement()
        tunePlayer.stop()
        consumerAlertMessage = nil
        isComparatorWizardPresented = false
        armedComparatorStep = nil
        triggerLightHaptic()

        let targetN = max(5, min(20, comparatorBurstCount))
        let geometryTag = selectedGeometryCondition.rawValue
        let autoTargetID: String?
        let nextStep: GuidedComparatorStep?
        let controlTag: String

        switch step {
        case .emptyCup:
            autoTargetID = CalibratedAcousticPrototype.emptyContainerTargetID
            nextStep = .waterBlank
            controlTag = ControlSeriesTag.emptyContainer.rawValue
        case .waterBlank:
            autoTargetID = CalibratedAcousticPrototype.waterReferenceTargetID
            nextStep = .testSample
            controlTag = ControlSeriesTag.water.rawValue
        case .testSample:
            autoTargetID = nil
            nextStep = nil
            controlTag = ControlSeriesTag.unlabeledBlind.rawValue
        }

        scanProgress = 0.04
        scanningStatusTitle = "\(step.stepTitle) (1 / \(targetN))"
        scanningStatusSubtitle = "Locking camera & acoustics • Hold steady"
        selectedTab = .scan
        flowStep = .scanning

        activeScanTask = Task { [weak self] in
            guard let self else { return }
            if !self.cameraService.isCameraLive {
                self.cameraService.clearCachedFrames()
                self.cameraService.startCamera(graceDelaySeconds: 0.0)
                for _ in 0..<3 {
                    try? await self.researchCoordinator.timing.sleepMilliseconds(300)
                    if self.cameraService.latestTargetingThumbnail() != nil {
                        break
                    }
                }
            }
            _ = await self.cameraService.lockOpticsForControlledBatchIfLive()
            let thumbnailData = self.cameraService.latestTargetingThumbnail()
            let sceneContextData = self.cameraService.latestSceneContextJPEG()
            let lockSnapshot = self.cameraService.captureLockSnapshot(isAutoTriggered: false, isControlledBatch: true)
            self.cameraService.stopCamera()

            await self.runAutomatedConsumerScan(
                thumbnailData: thumbnailData,
                sceneContextData: sceneContextData,
                lockSnapshot: lockSnapshot,
                geometryCondition: geometryTag,
                controlSeriesTag: controlTag,
                batchTotalCount: targetN,
                autoSaveBaselineTargetID: autoTargetID,
                comparatorFollowUpStep: nextStep,
                stayOnResultAfterBatch: step == .testSample
            )
            self.activeScanTask = nil
        }
    }

    public func cancelActiveScan() {
        guard !isConfiguringSession else { return }
        activeScanTask?.cancel()
        activeScanTask = nil
        warmAudioEngine.stopWarmBatchEngine()
        Task {
            await researchCoordinator.audioEngine.abortImmediately()
        }
        scanProgress = 0.0
        returnToHome()
    }

    public func resetToAim() {
        returnToHome()
    }

    private func triggerLightHaptic() {
        #if os(iOS)
        guard hapticsEnabled else { return }
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        #endif
    }

    nonisolated public static func spokenAnnouncementText(
        for item: ConsumerScanItem,
        autoSavedTargetID: String? = nil
    ) -> String {
        if autoSavedTargetID == CalibratedAcousticPrototype.emptyContainerTargetID {
            return "Empty cup saved. Next, pour plain water."
        }
        if autoSavedTargetID == CalibratedAcousticPrototype.waterReferenceTargetID {
            return "Plain water saved. Ready for your test liquid."
        }
        switch item.status {
        case .referenceMatch:
            let lower = item.title.lowercased()
            if lower == "water" || item.formulaDisplay == "H₂O" { return "Water" }
            if lower.contains("saline") || lower.contains("salt") { return "Salt water" }
            if lower.contains("vinegar") { return "Vinegar" }
            if lower.contains("seltzer") { return "Carbonated seltzer" }
            if lower.contains("oil") { return "Cooking oil" }
            if lower.contains("milk") { return "Milk" }
            if lower.contains("wine") { return "Red wine" }
            if lower.contains("cola") { return "Cola" }
            if lower.contains("coffee") { return "Coffee" }
            if lower.contains("juice") || lower.contains("citrus") { return "Citrus juice" }
            if lower.contains("tea") { return "Iced tea" }
            return item.title.replacingOccurrences(of: " / ", with: " or ")
        case .emptyContainer:
            return "Empty cup"
        case .nonLiquidMaterial:
            return "Non-liquid surface"
        case .unclearScan:
            return "Scan unclear. Please hold steady and try again."
        case .unmatchedSignature:
            switch item.modeAScreeningState {
            case .liquidLoaded:
                return "Liquid detected, unmatched class."
            case .bubbleScatterDetected:
                return "Carbonated liquid detected."
            case .rejectedBaselineMismatch:
                return "Container shifted. Please recalibrate empty cup."
            case .rejectedSignalQuality:
                return "Scan unclear. Please hold steady and try again."
            case .emptyContainer:
                return "Empty cup"
            case .nonstandardSurfaceResponse:
                return "Non-liquid surface"
            case .calibratedClassCandidate, .noValidatedMatch, .none:
                return "Inconclusive. No fluid identified."
            }
        }
    }

    public func speakCalibrationFailureAnnouncement() {
        guard voiceAnnouncementsEnabled else { return }
        speakPhrase("Calibration failed. Please hold steady and try again.")
    }

    public func speakCompilerTrainingAnnouncement(
        substanceName: String,
        acceptedCount: Int,
        totalCount: Int,
        compiledToPending: Bool,
        errorMessage: String? = nil
    ) {
        guard voiceAnnouncementsEnabled else { return }
        speakPhrase(
            LibraryVoiceRecitationFormatter.compilerTrainingCompletionText(
                substanceName: substanceName,
                acceptedCount: acceptedCount,
                totalCount: totalCount,
                compiledToPending: compiledToPending,
                errorMessage: errorMessage
            )
        )
    }

    public func speakResultAnnouncement(
        for item: ConsumerScanItem,
        autoSavedTargetID: String? = nil,
        batchCount: Int = 1
    ) {
        guard voiceAnnouncementsEnabled else { return }
        speakPhrase(
            LibraryVoiceRecitationFormatter.batchResultRecitationText(
                for: item,
                batchCount: batchCount,
                autoSavedTargetID: autoSavedTargetID
            )
        )
    }

    /// Explicitly speaks the library identification and stored chemical formula when the user taps the Speaker button,
    /// even if automatic post-scan announcements are muted.
    public func speakResultOnDemand(for item: ConsumerScanItem) {
        speakPhrase(LibraryVoiceRecitationFormatter.recitationText(for: item))
    }

    /// Speaks a guided consumer announcement (e.g. "Liquid identified: Hydrogen Peroxide" or "Liquid not identified")
    /// cleanly through the iPhone speaker using `.playback` + `.spokenAudio`.
    public func speakGuidedAnnouncement(_ phrase: String) {
        speakPhrase(phrase)
    }

    private func speakPhrase(_ phrase: String) {
        guard !phrase.isEmpty else { return }
        lastSpokenPhrase = phrase
        lastVoiceSessionError = nil
        tunePlayer.stop()
        #if os(iOS)
        if speechSynthesizer.isSpeaking {
            speechSynthesizer.stopSpeaking(at: .immediate)
        }
        let session = AVAudioSession.sharedInstance()
        do {
            // Clear any prior .playAndRecord/.speaker port override left by WarmBatchAudioEngine
            // before switching to .playback so iOS routes speech cleanly out of the speaker.
            try? session.overrideOutputAudioPort(.none)
            do {
                try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            } catch {
                try session.setCategory(.playback, mode: .default, options: [])
            }
            try session.setActive(true)
        } catch {
            lastVoiceSessionError = error.localizedDescription
        }
        speechSynthesizer.usesApplicationAudioSession = true
        let utterance = AVSpeechUtterance(string: phrase)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
            ?? AVSpeechSynthesisVoice(language: Locale.current.identifier)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.94
        utterance.volume = 1.0
        utterance.preUtteranceDelay = 0.08
        speechSynthesizer.speak(utterance)
        #endif
    }

    /// Speaks a pre-scan Test Mode announcement and awaits completion (plus quiet settle)
    /// BEFORE `WarmBatchAudioEngine` opens the microphone so zero speech leaks into sweep #1.
    public func speakTestModeStartAndAwaitSilence(
        mode: TestModeTrialKind,
        scanCount: Int,
        substanceName: String? = nil,
        postSpeechSettleMs: Int = 250
    ) async {
        guard voiceAnnouncementsEnabled else { return }
        let phrase = LibraryVoiceRecitationFormatter.testModeStartText(
            mode: mode,
            scanCount: scanCount,
            substanceName: substanceName
        )
        #if os(iOS)
        let bridge = speechCompletionBridge
        speechSynthesizer.delegate = bridge
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    bridge.arm(cont)
                    self.speakPhrase(phrase)
                }
            }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(6_500))
                bridge.finish()
            }
            await group.next()
            group.cancelAll()
        }
        bridge.finish()
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        if postSpeechSettleMs > 0 {
            try? await Task.sleep(for: .milliseconds(postSpeechSettleMs))
        }
        #else
        speakPhrase(phrase)
        _ = postSpeechSettleMs
        #endif
    }

    public func stopVoiceAnnouncement() {
        #if os(iOS)
        if speechSynthesizer.isSpeaking {
            speechSynthesizer.stopSpeaking(at: .immediate)
        }
        speechCompletionBridge.finish()
        #endif
    }

    public func openHistoryItem(_ item: ConsumerScanItem) {
        tunePlayer.stop()
        selectedTab = .scan
        flowStep = .result(item)
    }

    public func clearHistory() {
        history = []
        consumerScanCounter = 0
        historyStore.saveAll([])
    }

    /// Generates the complete UTF-8 Repeatability Gate R1 CSV string for a cohort or full history.
    public func exportRepeatabilityCSVText(items subset: [ConsumerScanItem]? = nil) -> String {
        let source = subset ?? history
        guard !source.isEmpty else { return "" }
        let ordered = Array(source.reversed())
        var lines: [String] = [
            "scan_num,batch_run_id,batch_index,batch_total,timestamp_iso,geometry_condition,control_series_tag,ae_af_wb_lock_state,target_lock_state,target_lock_score,final_status,gate_decision,rejection_reason,final_classification,primary_peak_hz,primary_peak_db,secondary_peaks_hz,secondary_peaks_db,intra_scan_persistence,container_centroid_hz,active_rms_dbfs,peak_dbfs,snr_db,echo_rms_dbfs,echo_return_db,tail_snr_db,alignment_offset_samples,echo_arrival_delay_ms,hf_scatter_db,decay_db_per_s,cavity_multipath_db,feature_checksum,subband_db_vector,top_candidate,top_dist,second_candidate,second_dist,winning_margin,all_candidate_scores,is_conditioning_cycle,mode_a_screening,modal_f1_f4_hz,modal_mask_1_4,modal_q1_q4,modal_edc_alpha1_4_per_s,modal_s_att_db_per_khz,late_preroll_dbfs,delta_f_empty_pct_1_4,delta_f_water_pct_1_4,delta_s_hf_db,vision_hue_deg,vision_sat_wb,vision_turbidity,meniscus_angle_deg,fusion_mode,test_mode_provenance,operator_ambient_temp_c,operator_thermometer_source,operator_humidity_pct,operator_liquid_temp_c,operator_distance_mm,operator_stand_height_mm,operator_vessel_id,operator_fill_volume_ml,operator_dry_cup_mass_g,operator_gross_mass_g,operator_net_liquid_mass_g,operator_cup_marker_intact,operator_notes"
        ]
        let isoFmt = ISO8601DateFormatter()
        for (idx, item) in ordered.enumerated() {
            let seq = item.scanSequenceNumber ?? (idx + 1)
            let iso = isoFmt.string(from: item.scannedAt)
            let f = item.measuredFeatures
            let mv = f?.modalVector
            let secPeaks = f?.secondaryPeaksHz.map { String(format: "%.1f", $0) }.joined(separator: ";") ?? ""
            let secAmps = f?.secondaryPeakAmplitudesDB.map { String(format: "%.2f", $0) }.joined(separator: ";") ?? ""
            let subBands = f?.subBandShapeDB.map { String(format: "%+.2f", $0) }.joined(separator: ";") ?? ""
            let allScores = item.allCandidateDistances?.map { "\($0.profileID):\(String(format: "%.3f", $0.distance))" }.joined(separator: ";") ?? ""
            let modalFreqs = mv?.frequenciesHz.map { $0.map { String(format: "%.2f", $0) } ?? "NaN" }.joined(separator: ";") ?? ""
            let modalMask = mv?.validityMask.map { "\($0)" }.joined(separator: ";") ?? ""
            let modalQs = mv?.qualityFactorsQ.map { $0.map { String(format: "%.2f", $0) } ?? "NaN" }.joined(separator: ";") ?? ""
            let modalAlphas = mv?.decayAlphaPerSec.map { $0.map { String(format: "%.2f", $0) } ?? "NaN" }.joined(separator: ";") ?? ""
            let sAttStr = mv?.spectralAttenuationSlopeDBPerKHz.map { String(format: "%.3f", $0) } ?? ""
            let latePreStr = f.map { String(format: "%.2f", $0.latePreRollNoiseDBFS) } ?? ""
            let dEmptyPct = item.deltaEmptyBaseline?.relativeFrequencyShifts.map { $0.map { String(format: "%+.2f", $0 * 100.0) } ?? "NaN" }.joined(separator: ";") ?? ""
            let dWaterPct = item.deltaWaterBaseline?.relativeFrequencyShifts.map { $0.map { String(format: "%+.2f", $0 * 100.0) } ?? "NaN" }.joined(separator: ";") ?? ""
            let deltaSHFStr: String = {
                guard let f else { return "" }
                return OnDeviceAcousticClassifier.computeDifferentialBubbleScatterDB(
                    features: f,
                    geometryCondition: item.geometryCondition,
                    prototypes: calibratedPrototypes
                ).map { String(format: "%+.2f", $0) } ?? ""
            }()
            let vf = f?.visionFeatures
            let vHueStr = vf.map { String(format: "%.1f", $0.meanHueDegrees) } ?? ""
            let vSatStr = vf.map { String(format: "%.3f", $0.meanSaturationWB) } ?? ""
            let vTurbStr = vf.map { String(format: "%.3f", $0.opticalTurbidity) } ?? ""
            let vMeniscusStr = vf.map { String(format: "%.1f", $0.meniscusContactAngleDegrees) } ?? ""
            let fusionModeStr = item.fusionAttribution?.inferenceMode ?? ""
            var columns: [String] = []
            columns.reserveCapacity(69)
            columns.append("\(seq)")
            columns.append(Self.csvEscape(item.batchRunID ?? ""))
            columns.append(item.batchScanIndex.map { "\($0)" } ?? "1")
            columns.append(item.batchTotalCount.map { "\($0)" } ?? "1")
            columns.append(iso)
            columns.append(Self.csvEscape(item.geometryCondition ?? GeometryTestCondition.handheldGeneral.rawValue))
            columns.append(Self.csvEscape(item.controlSeriesTag ?? ControlSeriesTag.unlabeledBlind.rawValue))
            columns.append(Self.csvEscape(item.aeAfWbLockState ?? ""))
            columns.append(Self.csvEscape(item.targetLockState ?? ""))
            columns.append(item.targetLockScore.map { String(format: "%.2f", $0) } ?? "")
            columns.append(item.status.rawValue)
            columns.append(Self.csvEscape(item.gateDecision ?? ""))
            columns.append(Self.csvEscape(item.rejectionReason ?? ""))
            columns.append(Self.csvEscape(item.title))
            columns.append(String(format: "%.2f", item.measuredPeakHz))
            columns.append(String(format: "%.2f", f?.primaryPeakAmplitudeDB ?? 0.0))
            columns.append(Self.csvEscape(secPeaks))
            columns.append(Self.csvEscape(secAmps))
            columns.append(String(format: "%.3f", f?.intraScanPersistenceRatio ?? 0.0))
            columns.append(String(format: "%.2f", item.measuredCentroidHz))
            columns.append(String(format: "%.2f", f?.activeRMSDBFS ?? 0.0))
            columns.append(String(format: "%.2f", f?.peakDBFS ?? 0.0))
            columns.append(String(format: "%.2f", f?.activeSNRDB ?? 0.0))
            columns.append(String(format: "%.2f", f?.echoRMSDBFS ?? 0.0))
            columns.append(String(format: "%.2f", f?.echoReturnDB ?? 0.0))
            columns.append(String(format: "%.2f", f?.tailSNRDB ?? 0.0))
            columns.append("\(f?.alignmentOffsetSamples ?? 0)")
            columns.append(String(format: "%.2f", f?.echoArrivalDelayMs ?? 0.0))
            columns.append(String(format: "%.2f", f?.highFreqBubbleScatterDB ?? 0.0))
            columns.append(String(format: "%.2f", item.measuredDecayDBPerSec))
            columns.append(String(format: "%.2f", f?.cavityMultipathDB ?? 0.0))
            columns.append(f?.featureVectorChecksum ?? "")
            columns.append(Self.csvEscape(subBands))
            columns.append(Self.csvEscape(item.topCandidateName ?? ""))
            columns.append(item.topCandidateDistance.map { String(format: "%.4f", $0) } ?? "")
            columns.append(Self.csvEscape(item.runnerUpTitle ?? ""))
            columns.append(item.secondCandidateDistance.map { String(format: "%.4f", $0) } ?? "")
            columns.append(item.winningMargin.map { String(format: "%.4f", $0) } ?? "")
            columns.append(Self.csvEscape(allScores))
            columns.append(item.isConditioningCycle ? "true" : "false")
            columns.append(Self.csvEscape(item.modeAScreeningState?.rawValue ?? ""))
            columns.append(Self.csvEscape(modalFreqs))
            columns.append(Self.csvEscape(modalMask))
            columns.append(Self.csvEscape(modalQs))
            columns.append(Self.csvEscape(modalAlphas))
            columns.append(sAttStr)
            columns.append(latePreStr)
            columns.append(Self.csvEscape(dEmptyPct))
            columns.append(Self.csvEscape(dWaterPct))
            columns.append(deltaSHFStr)
            columns.append(vHueStr)
            columns.append(vSatStr)
            columns.append(vTurbStr)
            columns.append(vMeniscusStr)
            columns.append(Self.csvEscape(fusionModeStr))
            let tp = item.testModeParameters
            columns.append(Self.csvEscape(tp?.provenanceTag ?? ""))
            columns.append((tp?.ambientTempC ?? item.measuredAmbientTempC).map { String(format: "%.2f", $0) } ?? "")
            columns.append(Self.csvEscape(tp?.ambientThermometerSource.rawValue ?? ""))
            columns.append(tp?.relativeHumidityPercent.map { String(format: "%.1f", $0) } ?? "")
            columns.append((tp?.liquidTempC ?? item.measuredLiquidTempC).map { String(format: "%.2f", $0) } ?? "")
            columns.append(tp?.speakerToCupDistanceMM.map { String(format: "%.1f", $0) } ?? "")
            columns.append(tp?.standBookHeightMM.map { String(format: "%.1f", $0) } ?? "")
            columns.append(Self.csvEscape(tp?.vesselID ?? ""))
            columns.append(tp.map { String(format: "%.1f", $0.fillVolumeML) } ?? "")
            columns.append(tp?.dryCupMassGrams.map { String(format: "%.1f", $0) } ?? "")
            columns.append(tp?.grossMassGrams.map { String(format: "%.1f", $0) } ?? "")
            columns.append(tp?.netLiquidMassGrams.map { String(format: "%.1f", $0) } ?? "")
            columns.append(tp.map { $0.cupMarkerIntact ? "true" : "false" } ?? "")
            columns.append(Self.csvEscape(tp?.sampleNotes ?? ""))
            lines.append(columns.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func sanitizedCSVFilename(suffix: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        let cleaned = suffix.unicodeScalars
            .map { allowed.contains($0) ? Character($0) : Character("_") }
        var compact = String(cleaned)
        while compact.contains("__") {
            compact = compact.replacingOccurrences(of: "__", with: "_")
        }
        compact = compact.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        let trimmed = compact.isEmpty ? "cohort" : String(compact.prefix(48))
        return "LiquidAnalyzer_R1_\(trimmed).csv"
    }

    /// Writes unlocked Repeatability Gate R1 CSV into `Documents/R1_Exports/` (`NSFileProtectionNone`),
    /// making it immediately accessible without file-protection locks in Files (`On My Device -> Liquid Analyzer -> R1_Exports`) and Share Sheet.
    @discardableResult
    public func exportRepeatabilityCSVURL(items subset: [ConsumerScanItem]? = nil, filenameSuffix: String = "all") -> URL? {
        let csvContent = exportRepeatabilityCSVText(items: subset)
        guard !csvContent.isEmpty, let utf8Data = csvContent.data(using: .utf8) else { return nil }

        let fm = FileManager.default
        let baseDocs = fm.urls(for: .documentDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let exportDir = baseDocs.appendingPathComponent("R1_Exports", isDirectory: true)
        #if os(iOS)
        try? fm.createDirectory(
            at: exportDir,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.none]
        )
        try? fm.setAttributes([.protectionKey: FileProtectionType.none], ofItemAtPath: exportDir.path)
        #else
        try? fm.createDirectory(at: exportDir, withIntermediateDirectories: true)
        #endif

        let outURL = exportDir.appendingPathComponent(Self.sanitizedCSVFilename(suffix: filenameSuffix))
        do {
            #if os(iOS)
            try utf8Data.write(to: outURL, options: [.atomic, .noFileProtection])
            try? fm.setAttributes([.protectionKey: FileProtectionType.none], ofItemAtPath: outURL.path)
            #else
            try utf8Data.write(to: outURL, options: .atomic)
            #endif
            var rv = URLResourceValues()
            rv.isExcludedFromBackup = false
            var mutableURL = outURL
            try? mutableURL.setResourceValues(rv)
            return outURL
        } catch {
            let fallbackURL = fm.temporaryDirectory.appendingPathComponent(Self.sanitizedCSVFilename(suffix: filenameSuffix))
            try? utf8Data.write(to: fallbackURL, options: .atomic)
            return fallbackURL
        }
    }

    /// Copies the complete UTF-8 R1 CSV text directly to the system clipboard and returns the number of scan rows copied.
    @discardableResult
    public func copyRepeatabilityCSVToClipboard(items subset: [ConsumerScanItem]? = nil) -> Int {
        let source = subset ?? history
        let csvText = exportRepeatabilityCSVText(items: source)
        guard !csvText.isEmpty else { return 0 }
        #if os(iOS)
        UIPasteboard.general.string = csvText
        triggerLightHaptic()
        #endif
        return source.count
    }

    /// Presents a native UIKit `UIActivityViewController` properly anchored for both iPhone and iPad compatibility windows.
    public func presentNativeCSVShareSheet(items subset: [ConsumerScanItem]? = nil, filenameSuffix: String = "cohort") {
        guard let fileURL = exportRepeatabilityCSVURL(items: subset, filenameSuffix: filenameSuffix) else {
            consumerAlertMessage = "No scans available to export yet."
            return
        }
        #if os(iOS)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        guard let keyWindow = activeScene?.windows.first(where: \.isKeyWindow) ?? activeScene?.windows.first,
              var topVC = keyWindow.rootViewController else {
            consumerAlertMessage = "CSV saved unlocked to Files -> On My Device -> Liquid Analyzer -> R1_Exports/\(fileURL.lastPathComponent)."
            return
        }
        while let presented = topVC.presentedViewController {
            topVC = presented
        }
        let activityVC = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
        if let popover = activityVC.popoverPresentationController {
            popover.sourceView = topVC.view
            popover.sourceRect = CGRect(
                x: topVC.view.bounds.midX,
                y: topVC.view.bounds.midY,
                width: 1,
                height: 1
            )
            popover.permittedArrowDirections = []
        }
        topVC.present(activityVC, animated: true)
        #endif
    }

    private static func csvEscape(_ raw: String) -> String {
        if raw.contains(",") || raw.contains("\"") || raw.contains("\n") {
            return "\"" + raw.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return raw
    }

    public func removeCalibratedStandard(id: UUID) {
        prototypeStore.remove(id: id)
        calibratedPrototypes = prototypeStore.loadAll()
        reconcileHistoryWithCalibratedBaselines(forGeometry: nil)
    }

    /// Returns the most recent R1 20× batch (if any) or the most recent measured scan ready to pair into the Active Library.
    /// Accepts any scan with extracted finite acoustic features (including dry Empty Cup scans that may have low tail SNR).
    public func latestPairableScanItems() -> [ConsumerScanItem] {
        guard let latest = history.first(where: { item in
            guard let f = item.measuredFeatures else { return false }
            return f.dominantPeakHz.isFinite && f.dominantPeakHz > 0.0
        }) else {
            return []
        }
        if let bID = latest.batchRunID, !bID.isEmpty {
            let members = history.filter { item in
                guard item.batchRunID == bID, let f = item.measuredFeatures else { return false }
                return f.dominantPeakHz.isFinite && f.dominantPeakHz > 0.0
            }
            if !members.isEmpty {
                return members
            }
        }
        return [latest]
    }

    /// Commits a verified 5-Placement x 4-Scan (20-Scan) robust MAD placement-aware Pair into persistent storage.
    @discardableResult
    public func commitPlacementAwarePairVerified(
        targetID: String,
        displayName: String,
        placementItems: [String: [ConsumerScanItem]]
    ) throws -> (prototype: CalibratedAcousticPrototype, report: LSLPlacementPairReport) {
        let holdout = CanonicalReferenceRegistry.checkMilkHoldout(rawID: targetID)
        if holdout.isExcluded {
            throw CalibrationError.baselineCaptureFailed(
                targetID: targetID,
                reason: holdout.detail ?? CanonicalReferenceRegistry.milkHoldoutRejectionCode
            )
        }
        let allItems = LSLPlacementPairingEngine.requiredPlacements.flatMap { placementItems[$0] ?? [] }
        guard let agg = BatchSteadyStateFeatureAggregator.aggregate(items: allItems, targetID: targetID) else {
            throw CalibrationError.baselineCaptureFailed(
                targetID: targetID,
                reason: "No valid measured acoustic features in the 5-placement capture."
            )
        }
        let geom = agg.geometryCondition ?? GeometryTestCondition.stationary15InBaseline.rawValue
        let emptyProto = LSLSignatureLibraryEvaluator.matchingEmptyBaseline(
            geometryCondition: geom,
            prototypes: calibratedPrototypes
        )
        let iso = ISO8601DateFormatter()
        var snapshots: [LSLPlacementScanSnapshot] = []
        var globalIdx = 0
        for pid in LSLPlacementPairingEngine.requiredPlacements {
            let cond = LSLPlacementPairingEngine.placementConditions[pid] ?? pid
            let list = placementItems[pid] ?? []
            for (repIdx, item) in list.enumerated() {
                globalIdx += 1
                guard let f = item.measuredFeatures else { continue }
                let fmap = LSLSignatureLibraryEvaluator.canonicalFeatureMap(from: f, emptyBaseline: emptyProto?.features)
                snapshots.append(
                    LSLPlacementScanSnapshot(
                        scanIndex: globalIdx,
                        placementID: pid,
                        placementCondition: cond,
                        replicateInPlacement: repIdx + 1,
                        timestampISO: iso.string(from: item.scannedAt),
                        geometryCondition: item.geometryCondition ?? geom,
                        emptyReferenceID: emptyProto?.sourceBatchRunID ?? emptyProto?.id.uuidString,
                        checksum: f.featureVectorChecksum,
                        parameters: fmap,
                        envelope64DB: f.spectralEnvelopeDB ?? [],
                        qualityStatus: (f.dominantPeakHz.isFinite && f.dominantPeakHz > 0.0) ? "VALID" : "INVALID"
                    )
                )
            }
        }
        let sessionID = "PAIR5X4_\(targetID)_\(Int(Date().timeIntervalSince1970))"
        let report = LSLPlacementPairingEngine.evaluate(
            sampleID: targetID,
            knownIdentity: displayName,
            pairSessionID: sessionID,
            scans: snapshots,
            emptyEnvelope64DB: emptyProto?.features.spectralEnvelopeDB,
            requireEmptyReference: targetID != CalibratedAcousticPrototype.emptyContainerTargetID
        )
        guard report.ready else {
            throw CalibrationError.baselineCaptureFailed(
                targetID: targetID,
                reason: "Pair NOT READY: \(report.failureReasons.joined(separator: "; "))"
            )
        }
        var operatingScales: [String: Double] = [:]
        for (k, st) in report.parameterStats {
            operatingScales[k] = st.operatingScale
        }
        let proto = CalibratedAcousticPrototype(
            targetID: targetID,
            features: agg.features,
            geometryCondition: geom,
            sourceBatchRunID: sessionID,
            steadyStateSweepCount: report.validScanCount,
            featureStdDevs: operatingScales,
            placementTrainingReport: report
        )
        try prototypeStore.upsertBaselineVerified(proto)
        let verifiedList = prototypeStore.loadAll()
        guard verifiedList.contains(where: { $0.id == proto.id }) else {
            throw CalibrationError.baselineCaptureFailed(
                targetID: targetID,
                reason: "Placement-aware pair did not persist to local storage."
            )
        }
        calibratedPrototypes = verifiedList
        triggerLightHaptic()
        reconcileHistoryWithCalibratedBaselines(forGeometry: geom)
        return (proto, report)
    }

    public func clearCalibratedStandards() {
        calibratedPrototypes = []
        prototypeStore.clearAll()
        reconcileHistoryWithCalibratedBaselines(forGeometry: nil)
    }

    /// Phase R2-C / Build 19: Verified steady-state median (`Sweeps 3..20`, `K_cond = 2` purged) baseline save.
    /// Throws `CalibrationError.baselineCaptureFailed` or `CalibrationError.persistenceFailed` instead of silently
    /// succeeding when frames are dropped or disk write fails — preventing ghost Step 1 / Step 2 calibration states.
    @discardableResult
    public func teachCalibratedBatchBaselineVerified(
        items: [ConsumerScanItem],
        targetID: String
    ) throws -> CalibratedAcousticPrototype {
        let holdout = CanonicalReferenceRegistry.checkMilkHoldout(rawID: targetID)
        if holdout.isExcluded {
            throw CalibrationError.baselineCaptureFailed(
                targetID: targetID,
                reason: holdout.detail ?? CanonicalReferenceRegistry.milkHoldoutRejectionCode
            )
        }
        guard !items.isEmpty else {
            throw CalibrationError.baselineCaptureFailed(
                targetID: targetID,
                reason: "No calibration sweeps were recorded."
            )
        }
        guard let agg = BatchSteadyStateFeatureAggregator.aggregate(items: items, targetID: targetID) else {
            let unclearCount = items.filter { $0.status == .unclearScan }.count
            let reason: String
            if unclearCount == items.count {
                reason = "All \(items.count) sweeps failed signal quality (too quiet, clipped, or noisy)."
            } else {
                reason = "Usable acoustic resonance frames were dropped during capture."
            }
            throw CalibrationError.baselineCaptureFailed(targetID: targetID, reason: reason)
        }

        let firstItem = items.first
        let rawWAVs = items.compactMap { $0.rawWavSHA256?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let opticalProv = B2OpticalSensorProvenance(
            opticalCenterBrightness: agg.features.opticalCenterBrightness,
            opticalInteriorContrast: agg.features.opticalInteriorContrast,
            opticalRimContrast: agg.features.opticalRimContrast,
            opticsLocked: agg.features.opticsLocked
        )
        let thermalProv = B2ThermalProvenance(
            measuredLiquidTempC: firstItem?.measuredLiquidTempC,
            measuredAmbientTempC: firstItem?.measuredAmbientTempC,
            temperatureState: firstItem?.temperatureInsignia?.state
        )
        let proto = CalibratedAcousticPrototype(
            targetID: targetID,
            features: agg.features,
            geometryCondition: agg.geometryCondition,
            sourceBatchRunID: agg.batchRunID,
            steadyStateSweepCount: agg.steadyStateSweepCount,
            featureStdDevs: agg.featureStdDevs.isEmpty ? nil : agg.featureStdDevs,
            rawWavSHA256: rawWAVs.first,
            captureID: firstItem?.id,
            measurementSessionID: ConsumerScanItem.normalizedSessionID(firstItem?.measurementSessionID)
                ?? ConsumerScanItem.normalizedSessionID(agg.batchRunID),
            physicalSampleID: firstItem?.physicalSampleID,
            containerID: firstItem?.containerID ?? agg.geometryCondition,
            recordingConditions: firstItem?.recordingConditions,
            acousticValidationReport: nil,
            opticalProvenance: opticalProv,
            barcodeProvenance: firstItem?.barcodeProvenance,
            thermalProvenance: thermalProv,
            admissionAuthorityID: nil
        )

        // When locking a fresh Empty Cup baseline, invalidate any prior Water Blank for this geometry
        // so Step 2 is never compared against an older cup or moved position.
        if targetID == CalibratedAcousticPrototype.emptyContainerTargetID {
            prototypeStore.removeBaselines(
                targetID: CalibratedAcousticPrototype.waterReferenceTargetID,
                geometryCondition: agg.geometryCondition
            )
        }

        try prototypeStore.upsertBaselineVerified(proto)
        let verifiedList = prototypeStore.loadAll()
        guard verifiedList.contains(where: { $0.id == proto.id }) else {
            throw CalibrationError.baselineCaptureFailed(
                targetID: targetID,
                reason: "Baseline did not persist to local calibration storage."
            )
        }
        calibratedPrototypes = verifiedList
        triggerLightHaptic()

        reconcileHistoryWithCalibratedBaselines(forGeometry: agg.geometryCondition)
        return proto
    }

    /// Convenience non-throwing wrapper that surfaces `CalibrationError` directly into `consumerAlertMessage`.
    @discardableResult
    public func teachCalibratedBatchBaseline(
        items: [ConsumerScanItem],
        targetID: String
    ) -> CalibratedAcousticPrototype? {
        do {
            return try teachCalibratedBatchBaselineVerified(items: items, targetID: targetID)
        } catch {
            consumerAlertMessage = error.localizedDescription
            return nil
        }
    }

    /// Re-evaluates existing matching-geometry scans in `history` strictly under `.signatureLibraryStrict` when baselines update, preserving raw features.
    public func reconcileHistoryWithCalibratedBaselines(forGeometry geometryCondition: String?) {
        guard !history.isEmpty else { return }
        var updatedCurrentResult: ConsumerScanItem?
        let currentResultID: UUID? = {
            if case .result(let current) = flowStep { return current.id }
            return nil
        }()

        history = history.map { existing in
            if let geom = geometryCondition, !geom.isEmpty,
               let itemGeom = existing.geometryCondition, !itemGeom.isEmpty,
               geom != itemGeom {
                return existing
            }
            let refreshed = classifier.reevaluateExistingItem(
                existing,
                calibratedPrototypes: calibratedPrototypes,
                inferenceModeOverride: .signatureLibraryStrict
            )
            if refreshed.id == currentResultID {
                updatedCurrentResult = refreshed
            }
            return refreshed
        }
        historyStore.saveAll(history)
        _ = exportRepeatabilityCSVURL(items: nil, filenameSuffix: "latest_all")
        if let updatedCurrentResult {
            flowStep = .result(updatedCurrentResult)
        }
    }

    /// Runs non-destructive research reanalysis on an existing physical scan item (`B4-7`),
    /// returning a separately labeled `ResearchReanalysisDerivative` without modifying `history`, `historyStore`, or Store B.
    @discardableResult
    public func runResearchReanalysis(
        for item: ConsumerScanItem,
        mode: ConsumerInferenceMode? = nil
    ) -> ResearchReanalysisDerivative {
        let targetMode = mode ?? selectedInferenceMode
        let researchClassifier: OnDeviceAcousticClassifier
        if targetMode == .multiModalFusion || targetMode == .pureAcousticModeA {
            researchClassifier = OnDeviceAcousticClassifier(
                referenceLibrary: ReferenceLiquidProfile.provisionalLibrary,
                inferenceMode: targetMode
            )
        } else {
            researchClassifier = classifier
        }
        let reanalyzed = researchClassifier.reevaluateExistingItem(
            item,
            calibratedPrototypes: calibratedPrototypes,
            inferenceModeOverride: targetMode
        )
        let derivative = ResearchReanalysisDerivative(
            id: UUID(),
            sourceScanID: item.id,
            sourceRawWavSHA256: item.rawWavSHA256,
            requestedMode: targetMode,
            provenanceTag: "RESEARCH_REANALYSIS_DERIVATIVE_UNVALIDATED",
            createdAt: Date(),
            reanalyzedResult: reanalyzed
        )
        researchReanalysisDerivatives.insert(derivative, at: 0)
        return derivative
    }

    /// Saves the measured 11D acoustic scattering vector from a scan as a known empirical standard
    /// (enabling calibrated indirect acoustic inference for blind testing in clear or opaque containers).
    public func teachCalibratedStandard(from item: ConsumerScanItem, targetID: String) {
        guard let features = item.measuredFeatures else { return }
        let holdout = CanonicalReferenceRegistry.checkMilkHoldout(rawID: targetID)
        if holdout.isExcluded {
            consumerAlertMessage = holdout.detail ?? CanonicalReferenceRegistry.milkHoldoutRejectionCode
            return
        }
        let resolved = CanonicalReferenceRegistry.resolveCanonicalID(rawID: targetID)
        // Guard against premature training/admission of newly added B1 entries or unresolved legacy aliases
        if resolved.status == .unresolvedMissingConcentration || resolved.status == .unresolvedAmbiguousFormulation {
            consumerAlertMessage = resolved.reason
            return
        }
        let normalizedTargetID = resolved.canonicalID ?? targetID
        if let entryDef = CanonicalReferenceRegistry.authorizedFiveClassEntries.first(where: { $0.id == normalizedTargetID }),
           entryDef.isPrematureAdmissionBlocked {
            consumerAlertMessage = "\(entryDef.displayName) (\(entryDef.id)) is locked against reference enrollment until Blockers B2-B5 close."
            return
        }
        let proto = CalibratedAcousticPrototype(
            targetID: normalizedTargetID,
            referenceRole: resolved.role,
            features: features,
            geometryCondition: item.geometryCondition,
            rawWavSHA256: item.rawWavSHA256,
            captureID: item.id,
            measurementSessionID: ConsumerScanItem.normalizedSessionID(item.measurementSessionID)
                ?? ConsumerScanItem.normalizedSessionID(item.batchRunID),
            physicalSampleID: item.physicalSampleID,
            containerID: item.containerID ?? item.geometryCondition,
            recordingConditions: item.recordingConditions,
            acousticValidationReport: nil,
            opticalProvenance: B2OpticalSensorProvenance(
                opticalCenterBrightness: features.opticalCenterBrightness,
                opticalInteriorContrast: features.opticalInteriorContrast,
                opticalRimContrast: features.opticalRimContrast,
                opticsLocked: features.opticsLocked
            ),
            barcodeProvenance: item.barcodeProvenance,
            thermalProvenance: B2ThermalProvenance(
                measuredLiquidTempC: item.measuredLiquidTempC,
                measuredAmbientTempC: item.measuredAmbientTempC,
                temperatureState: item.temperatureInsignia?.state
            ),
            admissionAuthorityID: nil
        )
        // Replace any stale prototype for this (targetID, geometryCondition) instead of appending duplicates
        prototypeStore.upsertBaseline(proto)
        calibratedPrototypes = prototypeStore.loadAll()
        triggerLightHaptic()
        reconcileHistoryWithCalibratedBaselines(forGeometry: item.geometryCondition)

        let updatedItem: ConsumerScanItem
        if targetID == CalibratedAcousticPrototype.emptyContainerTargetID {
            updatedItem = ConsumerScanItem(
                id: item.id,
                scannedAt: item.scannedAt,
                scanSequenceNumber: item.scanSequenceNumber,
                batchRunID: item.batchRunID,
                batchScanIndex: item.batchScanIndex,
                batchTotalCount: item.batchTotalCount,
                geometryCondition: item.geometryCondition,
                controlSeriesTag: item.controlSeriesTag,
                aeAfWbLockState: item.aeAfWbLockState,
                targetLockState: item.targetLockState,
                targetLockScore: item.targetLockScore,
                gateDecision: "CALIBRATED_EMPTY_CONTAINER",
                rejectionReason: nil,
                status: .emptyContainer,
                title: "Empty Container",
                formulaDisplay: "Calibrated Empty Glass Control",
                statusBadgeText: "Calibrated Empty Glass Saved",
                confidencePercent: 95,
                scientificNote: "Saved as your calibrated empty-container standard for this setup so dry glass resonance is separated from liquid fills.",
                constituents: [],
                tuneProfile: item.tuneProfile,
                measuredPeakHz: item.measuredPeakHz,
                measuredCentroidHz: item.measuredCentroidHz,
                measuredDecayDBPerSec: item.measuredDecayDBPerSec,
                measuredFeatures: features,
                thumbnailJPEGData: item.thumbnailJPEGData
            )
            history.removeAll { $0.id == item.id }
            history.insert(updatedItem, at: 0)
            if history.count > 500 { history = Array(history.prefix(500)) }
            historyStore.saveAll(history)
        } else if targetID == CalibratedAcousticPrototype.solidSurfaceTargetID {
            updatedItem = ConsumerScanItem(
                id: item.id,
                scannedAt: item.scannedAt,
                scanSequenceNumber: item.scanSequenceNumber,
                batchRunID: item.batchRunID,
                batchScanIndex: item.batchScanIndex,
                batchTotalCount: item.batchTotalCount,
                geometryCondition: item.geometryCondition,
                controlSeriesTag: item.controlSeriesTag,
                aeAfWbLockState: item.aeAfWbLockState,
                targetLockState: item.targetLockState,
                targetLockScore: item.targetLockScore,
                gateDecision: "CALIBRATED_SOLID_SURFACE",
                rejectionReason: nil,
                status: .nonLiquidMaterial,
                title: "Solid / Non-Liquid Material",
                formulaDisplay: "Calibrated Surface Standard",
                statusBadgeText: "Calibrated Solid Echo Saved",
                confidencePercent: nil,
                scientificNote: "Saved as a known solid-surface reflection standard on this iPhone so similar non-liquid echoes are rejected.",
                constituents: [],
                tuneProfile: item.tuneProfile,
                measuredPeakHz: item.measuredPeakHz,
                measuredCentroidHz: item.measuredCentroidHz,
                measuredDecayDBPerSec: item.measuredDecayDBPerSec,
                measuredFeatures: features,
                thumbnailJPEGData: item.thumbnailJPEGData
            )
        } else if let profile = ReferenceLiquidProfile.provisionalLibrary.first(where: { $0.id == targetID }) {
            // Preserve non-validated status honestly: saving an unvalidated bench reference never fabricates a 95% `.referenceMatch`.
            updatedItem = ConsumerScanItem(
                id: item.id,
                scannedAt: item.scannedAt,
                scanSequenceNumber: item.scanSequenceNumber,
                batchRunID: item.batchRunID,
                batchScanIndex: item.batchScanIndex,
                batchTotalCount: item.batchTotalCount,
                geometryCondition: item.geometryCondition,
                controlSeriesTag: item.controlSeriesTag,
                aeAfWbLockState: item.aeAfWbLockState,
                targetLockState: item.targetLockState,
                targetLockScore: item.targetLockScore,
                gateDecision: "PROVISIONAL_BENCH_STANDARD_SAVED",
                rejectionReason: "UNVALIDATED_PROVISIONAL_BENCH_ENTRY",
                status: .unmatchedSignature,
                title: item.title,
                formulaDisplay: profile.displayName,
                statusBadgeText: "Provisional Bench Reference Saved (Unvalidated)",
                confidencePercent: nil,
                scientificNote: "Saved as an unvalidated provisional bench reference for \(profile.displayName.lowercased()). Remains ineligible for validated identification until held-out validation and decision authority close.",
                constituents: [],
                tuneProfile: item.tuneProfile,
                measuredPeakHz: item.measuredPeakHz,
                measuredCentroidHz: item.measuredCentroidHz,
                measuredDecayDBPerSec: item.measuredDecayDBPerSec,
                measuredFeatures: features,
                thumbnailJPEGData: item.thumbnailJPEGData
            )
            history.removeAll { $0.id == item.id }
            history.insert(updatedItem, at: 0)
            if history.count > 500 { history = Array(history.prefix(500)) }
            historyStore.saveAll(history)
        } else {
            return
        }

        flowStep = .result(updatedItem)
    }

    // MARK: - Automated Layer 2 Research Sequence

    private func runAutomatedConsumerScan(
        thumbnailData: Data?,
        sceneContextData: Data?,
        lockSnapshot: CameraLockSnapshot,
        geometryCondition: String,
        controlSeriesTag: String,
        batchTotalCount: Int,
        autoSaveBaselineTargetID: String? = nil,
        comparatorFollowUpStep: GuidedComparatorStep? = nil,
        stayOnResultAfterBatch: Bool = false,
        autoEnrollCompilerRequest: CompilerTrainingRequest? = nil,
        testModeParameters: TestModeParameters? = nil
    ) async {
        let protocolConfig = researchCoordinator.protocolConfiguration
        let waveformRepo = researchCoordinator.waveformRepository
        let timing = researchCoordinator.timing
        let store = researchCoordinator.store
        let targetCount = max(1, batchTotalCount)

        let slugFmt = DateFormatter()
        slugFmt.locale = Locale(identifier: "en_US_POSIX")
        slugFmt.dateFormat = "yyyyMMdd_HHmmss"
        let slug = slugFmt.string(from: Date())
        let batchRunID = targetCount > 1 ? "R1_\(targetCount)X_\(slug)" : "SINGLE_\(slug)"

        do {
            try await store.verifySufficientStorage()
            try waveformRepo.verifyAllAssets()
            if Task.isCancelled { return }
            scanProgress = targetCount > 1 ? 0.06 : 0.22

            let assetMeta = try waveformRepo.assetMetadata(assetID: "SIG_ESS_v1")
            let excitationURL = try waveformRepo.assetURL(assetID: "SIG_ESS_v1")
            let inverseURL = try? waveformRepo.assetURL(assetID: "SIG_ESS_v1_inverse")
            _ = try waveformRepo.audioFile(assetID: "SIG_ESS_v1")
            let generatedTXLoaded = try OnDeviceAcousticClassifier.readMonoFloatSamplesAndRate(from: excitationURL)
            let generatedTXDescriptor = SignalHandoffStageDescriptor(
                waveformID: assetMeta.assetID,
                waveformVersion: "1.0",
                samples: generatedTXLoaded.samples,
                sampleRateHz: generatedTXLoaded.sampleRateHz,
                channelCount: 1
            )

            warmAudioEngine.stopWarmBatchEngine()
            if targetCount > 1, autoSaveBaselineTargetID == nil {
                let trialKind: TestModeTrialKind = (autoEnrollCompilerRequest != nil) ? .trainSubstance20x : .repeatability20x
                let spokenSampleName: String? = autoEnrollCompilerRequest.map { req in
                    compilerStore.chemicalRecord(id: req.chemicalRecordID)?.commonName ?? req.chemicalRecordID
                }
                scanningStatusTitle = "Test Mode Active • Starting \(targetCount)× Trial…"
                scanningStatusSubtitle = "Waiting for voice announcement to finish before sweep 1"
                await speakTestModeStartAndAwaitSilence(
                    mode: trialKind,
                    scanCount: targetCount,
                    substanceName: spokenSampleName
                )
                if Task.isCancelled { return }
            }
            isConfiguringSession = true
            let routeSnapshot: WarmBatchAudioEngine.RouteSnapshot
            do {
                routeSnapshot = try await warmAudioEngine.startWarmBatchEngine(
                    waveformFormat: (try waveformRepo.audioFile(assetID: "SIG_ESS_v1")).processingFormat
                )
                isConfiguringSession = false
            } catch WarmAudioEngineError.mutedOutputVolume {
                isConfiguringSession = false
                warmAudioEngine.stopWarmBatchEngine()
                flowStep = .home
                scanProgress = 0.0
                consumerAlertMessage = "Your device volume is muted. Please press Volume Up slightly so Liquid Analyzer can play its acoustic test sound."
                return
            } catch {
                isConfiguringSession = false
                throw error
            }

            let actualRate = routeSnapshot.sampleRate > 0 ? routeSnapshot.sampleRate : 48_000.0
            let preRollMs = max(180, protocolConfig.preRollMs)
            let postRollMs = max(180, protocolConfig.postRollMs)
            var lastResultItem: ConsumerScanItem?

            for batchIdx in 1...targetCount {
                if Task.isCancelled {
                    warmAudioEngine.stopWarmBatchEngine()
                    return
                }
                let isCondSweep = WarmBatchAudioEngine.isConditioningSweep(batchIndex: batchIdx, batchTotalCount: targetCount)
                if targetCount > 1 {
                    let phaseLabel = isCondSweep ? "Conditioning Purge K2" : "Steady-State"
                    scanningStatusTitle = "Repeatability Gate R2 (\(batchIdx) / \(targetCount) • \(phaseLabel))"
                    scanningStatusSubtitle = "Keep device & target untouched (\(geometryCondition == GeometryTestCondition.stationary15InBaseline.rawValue ? "15-in Baseline" : "Fixed Geometry"))"
                    scanProgress = Double(batchIdx - 1) / Double(targetCount)
                }

                if batchIdx == 1 {
                    let remainingCooldownMs = timing.remainingCooldownMilliseconds
                    if remainingCooldownMs > 0 {
                        try await timing.sleepMilliseconds(min(remainingCooldownMs, 2_050))
                    }
                } else {
                    // Phase R2-B mandatory >= 900 ms inter-sweep acoustic ring-down dissipation gap on warm engine
                    try await warmAudioEngine.awaitInterSweepSettle(
                        requestedMs: WarmBatchAudioEngine.minimumInterSweepSettleMs
                    )
                }

                if Task.isCancelled {
                    warmAudioEngine.stopWarmBatchEngine()
                    return
                }
                if targetCount == 1 { scanProgress = 0.38 }

                consumerScanCounter += 1
                let currentSeq = consumerScanCounter
                let sessionID = "CONSUMER_SESS"
                let sampleID = String(format: "SCAN_%04d", currentSeq)
                let tempURL = try await store.temporaryRecordingURL(
                    sessionID: sessionID,
                    sampleID: sampleID,
                    repetition: batchIdx
                )

                // Verify audio route & mic data source remain strictly unchanged before opening RAM segment
                try warmAudioEngine.validateRouteUnchanged()
                try warmAudioEngine.openSweepRecording()

                try await timing.sleepMilliseconds(preRollMs)
                if Task.isCancelled {
                    warmAudioEngine.stopWarmBatchEngine()
                    return
                }
                if targetCount == 1 { scanProgress = 0.56 }

                let scanCaptureID = UUID()
                let preRollFrames = Int(round(Double(preRollMs) * actualRate / 1_000.0))
                let routeSummary = "\(routeSnapshot.outputPorts.joined(separator: ", ")) -> \(routeSnapshot.inputPorts.joined(separator: ", "))"
                let playTimes = try await warmAudioEngine.playSweep(fileURL: excitationURL)
                if targetCount == 1 { scanProgress = 0.78 }

                let scheduledTXDescriptor = SignalHandoffStageDescriptor(
                    waveformID: assetMeta.assetID,
                    waveformVersion: "1.0",
                    samples: playTimes.scheduledTXSamples,
                    sampleRateHz: playTimes.scheduledSampleRateHz ?? actualRate,
                    channelCount: 1
                )
                let txHandshake = SignalHandshakeEvaluator.verifyTXHandshake(
                    captureID: scanCaptureID,
                    runID: batchRunID,
                    generated: generatedTXDescriptor,
                    scheduled: scheduledTXDescriptor
                )

                // Fail-closed TX Integrity Gate: reject BEFORE classification if TX identity mismatches
                if !txHandshake.isVerified {
                    _ = try? warmAudioEngine.closeSweepRecording()
                    warmAudioEngine.stopWarmBatchEngine()
                    let emptyRX = SignalHandoffStageDescriptor(
                        waveformID: sampleID,
                        samples: [],
                        sampleRateHz: actualRate
                    )
                    let emptyRXHandshake = RXLibraryHandshakeVerification(
                        captureID: scanCaptureID,
                        runID: batchRunID,
                        rxCapturedSHA256: emptyRX.sha256,
                        rxCapturedSampleCount: 0,
                        rxCapturedSampleRateHz: actualRate,
                        rxAnalyzedSHA256: emptyRX.sha256,
                        rxAnalyzedSampleCount: 0,
                        rxAnalyzedSampleRateHz: actualRate,
                        rxLibraryInputSHA256: emptyRX.sha256,
                        rxLibraryInputSampleCount: 0,
                        rxLibraryInputSampleRateHz: actualRate,
                        libraryReadingID: nil,
                        libraryReadingRawSHA256: nil,
                        librarySchemaVersion: SignalHandshakeEvaluator.expectedLibrarySchemaVersion,
                        status: .unavailableNoCapture,
                        failureReasons: ["ABORTED_AT_TX_HANDSHAKE"]
                    )
                    let failReceipt = SignalHandshakeEvaluator.buildHandshakeFailureReceipt(
                        captureID: scanCaptureID,
                        runID: batchRunID,
                        sampleID: sampleID,
                        txHandshake: txHandshake,
                        rxHandshake: emptyRXHandshake
                    )
                    recordWaveformMonitorSnapshot(
                        scanID: scanCaptureID,
                        runID: batchRunID,
                        sampleID: sampleID,
                        scanSequenceNumber: currentSeq,
                        batchScanIndex: batchIdx,
                        sampleRateHz: actualRate,
                        txReferenceID: assetMeta.assetID,
                        txReferenceSHA256: assetMeta.sha256,
                        txScheduledStartUptimeSec: playTimes.startUptimeSeconds,
                        txScheduledEndUptimeSec: playTimes.endUptimeSeconds,
                        txSamples: playTimes.scheduledTXSamples,
                        rxSamples: [],
                        preRollFrames: preRollFrames,
                        temperatureInsignia: nil,
                        geometryCondition: geometryCondition,
                        routeSummary: routeSummary,
                        txHandshake: txHandshake,
                        rxHandshake: emptyRXHandshake,
                        librarySearchReceipt: failReceipt
                    )
                    recordFailedHandshakeBoundedState(receipt: failReceipt, geometryCondition: geometryCondition)
                    flowStep = .home
                    scanProgress = 0.0
                    consumerAlertMessage = "TX_HANDSHAKE_FAILED: \(txHandshake.failureReasons.joined(separator: ", ")). Scan rejected before classification."
                    return
                }

                try await timing.sleepMilliseconds(postRollMs)
                let activeFrames = Int(round(Double(assetMeta.durationMs) * actualRate / 1_000.0))
                let captureSegment = try warmAudioEngine.closeSweepRecordingSegment(
                    nominalPreRollFrames: preRollFrames,
                    sampleRateHz: actualRate
                )
                let capturedSamples = captureSegment.fullSamples
                timing.recordExcitationCompleted(atUptime: playTimes.endUptimeSeconds)

                // Archive lossless Float32 WAV to disk outside the real-time capture window
                try WarmBatchAudioEngine.writeLosslessMonoWAV(
                    samples: capturedSamples,
                    sampleRateHz: actualRate,
                    to: tempURL
                )

                let committed = try await store.commitRecordingFile(
                    temporaryURL: tempURL,
                    sessionID: sessionID,
                    sampleID: sampleID,
                    repetition: batchIdx
                )
                if Task.isCancelled {
                    warmAudioEngine.stopWarmBatchEngine()
                    return
                }
                if targetCount == 1 { scanProgress = 0.92 }

                // Handshake 2: Verify exact bit-for-bit H(RX_captured) == H(RX_analyzed) == H(RX_library_input) BEFORE classifying
                let rxCapturedDescriptor = SignalHandoffStageDescriptor(
                    waveformID: sampleID,
                    waveformVersion: "1.0",
                    samples: capturedSamples,
                    sampleRateHz: actualRate,
                    channelCount: 1
                )
                let analyzedLoaded = try OnDeviceAcousticClassifier.readMonoFloatSamplesAndRate(from: committed.finalURL)
                let rxAnalyzedDescriptor = SignalHandoffStageDescriptor(
                    waveformID: sampleID,
                    waveformVersion: "1.0",
                    samples: analyzedLoaded.samples,
                    sampleRateHz: analyzedLoaded.sampleRateHz,
                    channelCount: 1
                )
                let rxHandshake = SignalHandshakeEvaluator.verifyRXLibraryHandshake(
                    captureID: scanCaptureID,
                    runID: batchRunID,
                    expectedCaptureID: scanCaptureID,
                    expectedRunID: batchRunID,
                    rxCaptured: rxCapturedDescriptor,
                    rxAnalyzed: rxAnalyzedDescriptor,
                    rxLibraryInput: rxAnalyzedDescriptor,
                    reading: nil
                )

                if !rxHandshake.isVerified {
                    warmAudioEngine.stopWarmBatchEngine()
                    let failReceipt = SignalHandshakeEvaluator.buildHandshakeFailureReceipt(
                        captureID: scanCaptureID,
                        runID: batchRunID,
                        sampleID: sampleID,
                        txHandshake: txHandshake,
                        rxHandshake: rxHandshake
                    )
                    recordWaveformMonitorSnapshot(
                        scanID: scanCaptureID,
                        runID: batchRunID,
                        sampleID: sampleID,
                        scanSequenceNumber: currentSeq,
                        batchScanIndex: batchIdx,
                        sampleRateHz: actualRate,
                        txReferenceID: assetMeta.assetID,
                        txReferenceSHA256: assetMeta.sha256,
                        txScheduledStartUptimeSec: playTimes.startUptimeSeconds,
                        txScheduledEndUptimeSec: playTimes.endUptimeSeconds,
                        txSamples: playTimes.scheduledTXSamples,
                        rxSamples: capturedSamples,
                        rxAnalyzedSamples: analyzedLoaded.samples,
                        rxAnalyzedSampleRateHz: analyzedLoaded.sampleRateHz,
                        preRollFrames: preRollFrames,
                        temperatureInsignia: nil,
                        geometryCondition: geometryCondition,
                        routeSummary: routeSummary,
                        txHandshake: txHandshake,
                        rxHandshake: rxHandshake,
                        librarySearchReceipt: failReceipt
                    )
                    recordFailedHandshakeBoundedState(receipt: failReceipt, geometryCondition: geometryCondition)
                    flowStep = .home
                    scanProgress = 0.0
                    consumerAlertMessage = "LIBRARY_INPUT_HANDSHAKE_FAILED: \(rxHandshake.failureReasons.joined(separator: ", ")). Classification rejected."
                    return
                }

                let inverseSamples = inverseURL.flatMap { try? OnDeviceAcousticClassifier.readMonoFloatSamplesAndRate(from: $0).samples }
                var resultItem = classifier.classifySamples(
                    samples: analyzedLoaded.samples,
                    inverseFilter: inverseSamples,
                    sampleRateHz: analyzedLoaded.sampleRateHz,
                    preRollFrames: preRollFrames,
                    activeFrames: activeFrames,
                    clippingCeilingDBFS: protocolConfig.clippingCeilingDBFS,
                    scanSequenceNumber: currentSeq,
                    batchRunID: batchRunID,
                    batchScanIndex: batchIdx,
                    batchTotalCount: targetCount,
                    geometryCondition: geometryCondition,
                    controlSeriesTag: controlSeriesTag,
                    aeAfWbLockState: lockSnapshot.aeAfWbLockState,
                    targetLockState: lockSnapshot.targetLockState,
                    targetLockScore: lockSnapshot.targetLockScore,
                    thumbnailJPEGData: thumbnailData,
                    sceneContextJPEGData: sceneContextData,
                    opticsLocked: lockSnapshot.opticsLocked,
                    calibratedPrototypes: calibratedPrototypes,
                    latePreRollSilence: captureSegment.latePreRollSilenceSamples,
                    inferenceModeOverride: .signatureLibraryStrict
                )

                // Re-bind receipt strictly onto resultItem.id and preserve read-only audit snapshot
                let boundTXHandshake = SignalHandshakeEvaluator.verifyTXHandshake(
                    captureID: resultItem.id,
                    runID: batchRunID,
                    generated: generatedTXDescriptor,
                    scheduled: scheduledTXDescriptor
                )
                let boundRXHandshake = SignalHandshakeEvaluator.verifyRXLibraryHandshake(
                    captureID: resultItem.id,
                    runID: batchRunID,
                    expectedCaptureID: resultItem.id,
                    expectedRunID: batchRunID,
                    rxCaptured: rxCapturedDescriptor,
                    rxAnalyzed: rxAnalyzedDescriptor,
                    rxLibraryInput: rxAnalyzedDescriptor,
                    reading: nil
                )
                resultItem = resultItem.withB2Provenance(
                    rawWavSHA256: rxCapturedDescriptor.sha256,
                    measurementSessionID: ConsumerScanItem.normalizedSessionID(batchRunID),
                    containerID: testModeParameters?.vesselID ?? geometryCondition,
                    recordingConditions: testModeParameters?.compactSummary,
                    measuredLiquidTempC: testModeParameters?.liquidTempC,
                    measuredAmbientTempC: testModeParameters?.ambientTempC,
                    testModeParameters: testModeParameters
                )
                let monitorSnap = WaveformMonitorDSP.analyze(
                    record: WaveformMonitorCaptureRecord(
                        id: resultItem.id,
                        runID: batchRunID,
                        sampleID: sampleID,
                        appVersion: "0.9.0 (45)",
                        sampleRateHz: analyzedLoaded.sampleRateHz,
                        txReferenceID: assetMeta.assetID,
                        txReferenceSHA256: assetMeta.sha256,
                        txBufferProvenance: .scheduledExactScanBuffer,
                        txSamples: playTimes.scheduledTXSamples,
                        rxSamples: analyzedLoaded.samples
                    )
                )
                let usableLosses = monitorSnap.insertionLossCurve.compactMap { $0.isUsable ? $0.insertionLossDB : nil }
                let meanLoss = usableLosses.isEmpty ? nil : (usableLosses.reduce(0.0, +) / Double(usableLosses.count))
                let matchedAuthority: DecisionReferenceAuthority? = {
                    guard resultItem.status == .referenceMatch,
                          resultItem.gateDecision == "LSL_MATCH" else { return nil }
                    let matchingEntries = resultItem.allCandidateDistances?.first?.profileID
                    guard let targetID = matchingEntries else { return nil }
                    return calibratedPrototypes
                        .filter { $0.targetID == targetID }
                        .compactMap(\.decisionAuthority)
                        .first
                }()
                let receipt = SignalHandshakeEvaluator.buildConsumerScanReceipt(
                    scanItem: resultItem,
                    sampleID: sampleID,
                    txHandshake: boundTXHandshake,
                    rxHandshake: boundRXHandshake,
                    insertionLossMeanDB: meanLoss,
                    attenuationBinCount: usableLosses.count,
                    decisionAuthority: matchedAuthority
                )
                let _ = evaluateConsumerScanWithBoundedReasoning(
                    scanItem: resultItem,
                    searchReceipt: receipt,
                    dualChannel: nil
                )

                // Store the unique liquid musical sound & 3D acoustic coordinates in the library
                // strictly when a liquid is validated & identified (never for Unknown / Empty / Invalid).
                if ChemicalTunePlayer.canPlayMusicalNote(for: resultItem) {
                    _ = try? tunePlayer.libraryStore.storeIdentifiedSignature(for: resultItem)
                    storedMusicalSignatures = tunePlayer.libraryStore.loadAll()
                }

                // Preserve EVERY scan (including rejected quality & non-liquid controls) — never silently drop!
                history.insert(resultItem, at: 0)
                if history.count > 500 {
                    history = Array(history.prefix(500))
                }
                historyStore.saveAll(history)
                recordWaveformMonitorSnapshot(
                    scanID: resultItem.id,
                    runID: batchRunID,
                    sampleID: sampleID,
                    scanSequenceNumber: currentSeq,
                    batchScanIndex: batchIdx,
                    sampleRateHz: playTimes.scheduledSampleRateHz ?? actualRate,
                    txReferenceID: assetMeta.assetID,
                    txReferenceSHA256: assetMeta.sha256,
                    txScheduledStartUptimeSec: playTimes.startUptimeSeconds,
                    txScheduledEndUptimeSec: playTimes.endUptimeSeconds,
                    txSamples: playTimes.scheduledTXSamples,
                    rxSamples: capturedSamples,
                    rxAnalyzedSamples: analyzedLoaded.samples,
                    rxAnalyzedSampleRateHz: analyzedLoaded.sampleRateHz,
                    preRollFrames: preRollFrames,
                    temperatureInsignia: resultItem.temperatureInsignia,
                    geometryCondition: geometryCondition,
                    routeSummary: routeSummary,
                    txHandshake: boundTXHandshake,
                    rxHandshake: boundRXHandshake,
                    librarySearchReceipt: receipt
                )
                lastResultItem = resultItem
                scanProgress = Double(batchIdx) / Double(targetCount)
            }

            warmAudioEngine.stopWarmBatchEngine()
            // Auto-save baseline when invoked from Guided 3-Step Cup Comparator (Step 1 Empty or Step 2 Water Blank).
            // Fails loudly on CalibrationError and blocks advancing to the next step so ghost baselines never occur.
            var calibrationFailureError: Error?
            if let autoSaveTarget = autoSaveBaselineTargetID {
                let batchMembers = history.filter { $0.batchRunID == batchRunID }
                do {
                    _ = try teachCalibratedBatchBaselineVerified(items: batchMembers, targetID: autoSaveTarget)
                    if let refreshedLast = history.first(where: { $0.batchRunID == batchRunID }) {
                        lastResultItem = refreshedLast
                    }
                } catch {
                    calibrationFailureError = error
                }
            }

            // Auto-save unlocked CSV copies into Documents/R1_Exports/ so they are always available in the Files app
            _ = exportRepeatabilityCSVURL(items: nil, filenameSuffix: "latest_all")
            if targetCount > 1 {
                let batchMembers = history.filter { $0.batchRunID == batchRunID }
                _ = exportRepeatabilityCSVURL(items: batchMembers, filenameSuffix: batchRunID)
            }
            try? await timing.sleepMilliseconds(180)
            if Task.isCancelled { return }
            scanProgress = 1.0

            if let req = autoEnrollCompilerRequest {
                let batchMembers = history.filter { $0.batchRunID == batchRunID }
                let outcome = enrollAndCompileScans(
                    items: batchMembers,
                    chemicalRecordID: req.chemicalRecordID,
                    vesselType: req.vesselType,
                    fillVolumeML: req.fillVolumeML,
                    temperatureC: req.temperatureC,
                    placementID: req.placementID,
                    acknowledgeMultimodalWarning: false
                )
                selectedTab = .library
                flowStep = .home
                let spokenName = outcome.signature?.displayLabel
                    ?? compilerStore.chemicalRecord(id: req.chemicalRecordID)?.commonName
                    ?? req.chemicalRecordID
                if let sig = outcome.signature {
                    lastCompilerStatusBanner = "Compiled '\(sig.displayLabel)' from \(outcome.acceptedCount) accepted scans (\(outcome.rejectedCount) rejected). Status: Validation Pending — tap Validate & Activate to test held-out controls."
                } else if let warningReport = outcome.coherenceWarning {
                    pendingMultimodalCompilation = PendingMultimodalCompilation(
                        items: batchMembers,
                        chemicalRecordID: req.chemicalRecordID,
                        substanceName: spokenName,
                        vesselType: req.vesselType,
                        fillVolumeML: req.fillVolumeML,
                        temperatureC: req.temperatureC,
                        placementID: req.placementID,
                        acceptedCount: outcome.acceptedCount,
                        rejectedCount: outcome.rejectedCount,
                        coherenceReport: warningReport
                    )
                    lastCompilerStatusBanner = "Competing acoustic resonances detected for '\(spokenName)'. Explicit review is required before compiling — no signature was persisted."
                } else {
                    lastCompilerStatusBanner = nil
                    consumerAlertMessage = outcome.errorMessage ?? "Training batch captured, but signature compilation did not pass minimum accepted scans."
                }
                speakCompilerTrainingAnnouncement(
                    substanceName: spokenName,
                    acceptedCount: outcome.acceptedCount,
                    totalCount: batchMembers.count,
                    compiledToPending: outcome.signature != nil,
                    errorMessage: outcome.coherenceWarning != nil
                        ? "Competing acoustic resonances detected. Review required before compiling."
                        : outcome.errorMessage
                )
            } else if let calErr = calibrationFailureError {
                selectedTab = .scan
                flowStep = .home
                if autoSaveBaselineTargetID == CalibratedAcousticPrototype.emptyContainerTargetID {
                    comparatorActiveStep = .emptyCup
                } else if autoSaveBaselineTargetID == CalibratedAcousticPrototype.waterReferenceTargetID {
                    comparatorActiveStep = .waterBlank
                }
                isComparatorWizardPresented = true
                consumerAlertMessage = calErr.localizedDescription
                speakCalibrationFailureAnnouncement()
            } else if let nextStep = comparatorFollowUpStep {
                comparatorActiveStep = nextStep
                selectedTab = .scan
                flowStep = .home
                isComparatorWizardPresented = true
                if let lastResultItem {
                    speakResultAnnouncement(for: lastResultItem, autoSavedTargetID: autoSaveBaselineTargetID)
                }
            } else if stayOnResultAfterBatch {
                selectedTab = .scan
                if let lastResultItem {
                    flowStep = .result(lastResultItem)
                    speakResultAnnouncement(
                        for: lastResultItem,
                        autoSavedTargetID: autoSaveBaselineTargetID,
                        batchCount: targetCount
                    )
                } else {
                    flowStep = .home
                }
            } else if targetCount > 1 {
                selectedTab = .scan
                if let lastResultItem {
                    flowStep = .result(lastResultItem)
                    speakResultAnnouncement(
                        for: lastResultItem,
                        autoSavedTargetID: autoSaveBaselineTargetID,
                        batchCount: targetCount
                    )
                } else {
                    flowStep = .home
                }
            } else if let lastResultItem {
                flowStep = .result(lastResultItem)
                speakResultAnnouncement(for: lastResultItem, autoSavedTargetID: autoSaveBaselineTargetID)
            }
        } catch {
            isConfiguringSession = false
            warmAudioEngine.stopWarmBatchEngine()
            await researchCoordinator.audioEngine.abortImmediately()
            if Task.isCancelled { return }
            scanProgress = 0.0
            flowStep = .home
            consumerAlertMessage = friendlyConsumerMessage(for: error)
        }
    }

    private func friendlyConsumerMessage(for error: Error) -> String {
        if let warmErr = error as? WarmAudioEngineError {
            return warmErr.localizedDescription
        }
        guard let failure = error as? AcquisitionFailure else {
            return "Unable to complete the scan right now. Please hold your device steady in a quiet spot and try again."
        }
        switch failure {
        case .microphonePermissionDenied:
            return "Microphone access is turned off. Please enable Microphone access for Liquid Analyzer in Settings so it can hear sound-wave reflections."
        case .externalAudioRoute, .unsupportedAudioRoute:
            return "Headphones or Bluetooth audio are connected. Please disconnect external audio so Liquid Analyzer can use your iPhone's built-in speaker and microphone."
        case .insufficientStorage:
            return "Your iPhone is low on storage space. Please free a small amount of space and try again."
        default:
            return "Could not capture a clean sound reflection (\(failure.localizedDescription)). Please unplug any audio accessories, turn up media volume, and try again."
        }
    }

    // MARK: - Read-Only Waveform Monitor Integration (Observer Only)

    public func waveformMonitorRecord(for item: ConsumerScanItem? = nil) -> WaveformMonitorCaptureRecord {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.9.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "45"
        let appVersion = "\(ver) (\(build))"
        return waveformPairStore.record(
            forScanID: item?.id,
            expectedRunID: item?.batchRunID,
            sampleID: item?.scanSequenceNumber.map { String(format: "SCAN_%04d", $0) },
            scanSequenceNumber: item?.scanSequenceNumber,
            batchScanIndex: item?.batchScanIndex,
            appVersion: appVersion,
            geometryCondition: item?.geometryCondition,
            temperatureInsignia: item?.temperatureInsignia,
            idlePreviewBuilder: { WaveformMonitorLiveController.defaultPreviewRecord(appVersion: appVersion) }
        )
    }

    // MARK: - Slice 2 Bounded Reasoning Consumer Pipeline Wiring (`LA-ILP-v0.2`, Read-Only)

    /// Returns a cached Slice 2 `ConsumerBoundedReasoningBundle` for `item` if present.
    public func boundedBundle(for item: ConsumerScanItem) -> ConsumerBoundedReasoningBundle? {
        boundedBundlesByScanID[item.id]
    }

    /// Evaluates `scanItem` + `searchReceipt` through `BoundedReasoningEvaluator.evaluateConsumerScan`
    /// with default Channel A (airborne) provenance, Channel B `nil`, and ZERO Store B/C mutations.
    @discardableResult
    public func evaluateConsumerScanWithBoundedReasoning(
        scanItem: ConsumerScanItem,
        searchReceipt: LibrarySearchReceipt,
        dualChannel: DualChannelEvidenceContext? = nil,
        thresholds: AppliedThresholds = .provisionalDefault
    ) -> ConsumerBoundedReasoningBundle {
        let bundle = BoundedReasoningEvaluator.evaluateConsumerScan(
            scanItem: scanItem,
            searchReceipt: searchReceipt,
            calibratedPrototypeCount: calibratedPrototypes.count,
            dualChannel: dualChannel,
            thresholds: thresholds
        )
        boundedBundlesByScanID[scanItem.id] = bundle
        latestSearchReceipt = bundle.searchReceipt
        latestLegacyDecision = bundle.legacyDecision
        latestBoundedAssessment = bundle.boundedAssessment
        return bundle
    }

    /// Evaluates a direct `LiquidReading` + `LiquidProfileLibrary` through
    /// `BoundedReasoningEvaluator.evaluateConsumerPipeline` preserving legacy `SingleReadingDecision`,
    /// `LibrarySearchReceipt`, and `BoundedReasoningAssessment` side-by-side with zero Store B/C mutations.
    @discardableResult
    public func evaluateDirectReadingWithBoundedReasoning(
        captureID: UUID = UUID(),
        runID: String = "CONSUMER_DIRECT_RUN",
        sampleID: String = "CONSUMER_DIRECT_READ",
        reading: LiquidReading,
        library: LiquidProfileLibrary,
        txHandshake: TXHandshakeVerification,
        rxHandshake: RXLibraryHandshakeVerification,
        dualChannel: DualChannelEvidenceContext? = nil,
        thresholds: AppliedThresholds = .provisionalDefault,
        mode: AnalyzerMode = .quickScan1
    ) -> ConsumerBoundedReasoningBundle {
        let bundle = BoundedReasoningEvaluator.evaluateConsumerPipeline(
            captureID: captureID,
            runID: runID,
            sampleID: sampleID,
            reading: reading,
            library: library,
            txHandshake: txHandshake,
            rxHandshake: rxHandshake,
            dualChannel: dualChannel,
            thresholds: thresholds,
            mode: mode
        )
        boundedBundlesByScanID[captureID] = bundle
        latestSearchReceipt = bundle.searchReceipt
        latestLegacyDecision = bundle.legacyDecision
        latestBoundedAssessment = bundle.boundedAssessment
        return bundle
    }

    /// Resolves a read-only `ConsumerBoundedReasoningBundle` for `item` from memory cache or
    /// stored `WaveformScanPairStore` receipt without mutating Store B prototypes or Store C history.
    public func resolveOrEvaluateBoundedBundle(for item: ConsumerScanItem) -> ConsumerBoundedReasoningBundle? {
        if let cached = boundedBundlesByScanID[item.id] {
            return cached
        }
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.9.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "45"
        let currentAppVersion = "\(ver) (\(build))"
        let record = waveformPairStore.record(
            forScanID: item.id,
            expectedRunID: item.batchRunID,
            sampleID: nil,
            appVersion: currentAppVersion,
            geometryCondition: item.geometryCondition,
            temperatureInsignia: item.temperatureInsignia,
            idlePreviewBuilder: {
                WaveformMonitorLiveController.defaultPreviewRecord(appVersion: currentAppVersion)
            }
        )
        guard record.txBufferProvenance != WaveformTXBufferProvenance.unavailableMissingRawCapture,
              record.verifyPairIntegrity(expectedScanID: item.id, expectedRunID: item.batchRunID),
              let storedReceipt = record.librarySearchReceipt else {
            return nil
        }
        return BoundedReasoningEvaluator.evaluateConsumerScan(
            scanItem: item,
            searchReceipt: storedReceipt,
            calibratedPrototypeCount: calibratedPrototypes.count,
            dualChannel: nil,
            thresholds: .provisionalDefault
        )
    }

    private func recordFailedHandshakeBoundedState(
        receipt: LibrarySearchReceipt,
        geometryCondition: String
    ) {
        let reading = LiquidReading(
            readingID: receipt.captureID.uuidString,
            timestampISO: ISO8601DateFormatter().string(from: Date()),
            geometryCondition: geometryCondition,
            couplingMode: AcousticChannelKind.channelA_Airborne.rawValue,
            rawWaveformSHA256: receipt.rxHandshake.rxCapturedSHA256
        )
        let bundle = BoundedReasoningEvaluator.evaluateConsumerPipeline(
            captureID: receipt.captureID,
            runID: receipt.runID,
            sampleID: receipt.sampleID,
            reading: reading,
            library: LiquidProfileLibrary(libraryID: "CONSUMER_ON_DEVICE_PROTOTYPES", profiles: []),
            txHandshake: receipt.txHandshake,
            rxHandshake: receipt.rxHandshake,
            dualChannel: DualChannelEvidenceContext(
                channelA: .defaultAirbornePresent(containerSpec: geometryCondition),
                channelB: nil,
                crossChannelAgreement: .singleChannelAOnly,
                isCandidateStoreBEntryValidated: false
            ),
            thresholds: .provisionalDefault,
            mode: .quickScan1
        )
        boundedBundlesByScanID[receipt.captureID] = bundle
        latestSearchReceipt = bundle.searchReceipt
        latestLegacyDecision = bundle.legacyDecision
        latestBoundedAssessment = bundle.boundedAssessment
    }

    private func recordWaveformMonitorSnapshot(
        scanID: UUID,
        runID: String,
        sampleID: String,
        scanSequenceNumber: Int,
        batchScanIndex: Int,
        sampleRateHz: Double,
        txReferenceID: String,
        txReferenceSHA256: String,
        txScheduledStartUptimeSec: Double,
        txScheduledEndUptimeSec: Double,
        txSamples: [Float],
        rxSamples: [Float],
        rxAnalyzedSamples: [Float]? = nil,
        rxAnalyzedSampleRateHz: Double? = nil,
        preRollFrames: Int,
        temperatureInsignia: TemperatureInsigniaAssessment?,
        geometryCondition: String?,
        routeSummary: String,
        txHandshake: TXHandshakeVerification? = nil,
        rxHandshake: RXLibraryHandshakeVerification? = nil,
        librarySearchReceipt: LibrarySearchReceipt? = nil
    ) {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.9.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "45"
        let provenance: WaveformTXBufferProvenance = txSamples.isEmpty
            ? .unavailableMissingRawCapture
            : .scheduledExactScanBuffer
        let record = WaveformMonitorCaptureRecord(
            id: scanID,
            capturedAt: Date(),
            runID: runID,
            sampleID: sampleID,
            scanSequenceNumber: scanSequenceNumber,
            batchScanIndex: batchScanIndex,
            appVersion: "\(ver) (\(build))",
            sampleRateHz: sampleRateHz,
            channelCount: 1,
            txReferenceID: txReferenceID,
            txReferenceSHA256: txReferenceSHA256,
            txBufferProvenance: provenance,
            txScheduledStartUptimeSec: txScheduledStartUptimeSec,
            txScheduledEndUptimeSec: txScheduledEndUptimeSec,
            txSamples: txSamples,
            rxSamples: rxSamples,
            rxAnalyzedSamples: rxAnalyzedSamples,
            rxAnalyzedSampleRateHz: rxAnalyzedSampleRateHz,
            preRollFrames: preRollFrames,
            expectedEchoWindowUS: [1_369.9, 1_875.0],
            pickerGateStatus: .notRunGated("P2-G0 NOT_RUN"),
            audioRouteSummary: routeSummary,
            temperatureInsignia: temperatureInsignia,
            geometryCondition: geometryCondition,
            txHandshake: txHandshake,
            rxHandshake: rxHandshake,
            librarySearchReceipt: librarySearchReceipt
        )
        waveformPairStore.store(record)
        latestWaveformMonitorRecord = record
    }
}
