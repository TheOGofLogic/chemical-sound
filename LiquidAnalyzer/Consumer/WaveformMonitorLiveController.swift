import AVFAudio
import AVFoundation
import Foundation
import SwiftUI

/// Fixed-capacity lock-protected ring buffer preventing unbounded memory growth during prolonged monitoring.
public final class BoundedMonitorRingBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Float]
    private var writeIndex: Int = 0
    private var validCount: Int = 0
    public let capacity: Int
    private(set) public var droppedFrameCount: Int = 0

    public init(capacity: Int = 96_000) {
        self.capacity = max(256, capacity)
        self.storage = [Float](repeating: 0.0, count: max(256, capacity))
    }

    public func append(samples: UnsafePointer<Float>, count: Int) {
        guard count > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        for idx in 0..<count {
            storage[writeIndex] = samples[idx]
            writeIndex = (writeIndex + 1) % capacity
            if validCount < capacity {
                validCount += 1
            } else {
                droppedFrameCount += 1
            }
        }
    }

    public func appendArray(_ samples: [Float]) {
        samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            append(samples: base, count: buf.count)
        }
    }

    public func noteDiscontinuity(estimatedMissingFrames: Int) {
        guard estimatedMissingFrames > 0 else { return }
        lock.lock()
        droppedFrameCount += estimatedMissingFrames
        lock.unlock()
    }

    public func snapshot(maxFrames: Int? = nil) -> (samples: [Float], overwrittenFrames: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard validCount > 0 else { return ([], droppedFrameCount) }
        let take = min(validCount, maxFrames ?? validCount)
        var out = [Float](repeating: 0.0, count: take)
        let start = (writeIndex - take + capacity) % capacity
        for i in 0..<take {
            out[i] = storage[(start + i) % capacity]
        }
        return (out, droppedFrameCount)
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        writeIndex = 0
        validCount = 0
        droppedFrameCount = 0
    }
}

/// Read-only observable controller driving live bounded monitoring, library overlay selection,
/// DSP snapshots, and orderly audio tap lifecycle management.
@MainActor
public final class WaveformMonitorLiveController: ObservableObject {
    @Published public private(set) var lifecycleState: WaveformMonitorLifecycleState = .idle
    @Published public private(set) var currentRecord: WaveformMonitorCaptureRecord
    @Published public private(set) var snapshot: WaveformMonitorAnalysisSnapshot

    @Published public var displayScaleMode: WaveformDisplayScaleMode = .rawFullScale {
        didSet { recomputeAnalysis() }
    }
    @Published public var alignMode: WaveformAlignMode = .txStart {
        didSet { recomputeAnalysis() }
    }
    @Published public var selectedLibraryID: String? {
        didSet { recomputeAnalysis() }
    }
    @Published public var showTXTrace: Bool = true
    @Published public var showRXTrace: Bool = true
    @Published public var showLibraryTrace: Bool = true
    @Published public var rxBoundaryTraceMode: RXBoundaryTraceMode = .overlayAB

    public let libraryReferences: [WaveformLibraryReference]

    private let ringBuffer: BoundedMonitorRingBuffer
    private var engine: AVAudioEngine?
    private var tapInstalled: Bool = false
    private var refreshTimer: Timer?
    private var observerTokens: [NSObjectProtocol] = []
    private let initialImmutableRecord: WaveformMonitorCaptureRecord

    /// Optional dependency hook allowing tests to deterministically simulate mic permission / hardware state.
    public var permissionRequester: (@Sendable () async -> Bool)?

    public init(
        initialRecord: WaveformMonitorCaptureRecord,
        libraryReferences: [WaveformLibraryReference] = [],
        ringCapacityFrames: Int = 96_000,
        permissionRequester: (@Sendable () async -> Bool)? = nil
    ) {
        self.initialImmutableRecord = initialRecord
        self.currentRecord = initialRecord
        self.libraryReferences = libraryReferences
        self.selectedLibraryID = libraryReferences.first?.id
        self.ringBuffer = BoundedMonitorRingBuffer(capacity: ringCapacityFrames)
        self.permissionRequester = permissionRequester
        self.snapshot = WaveformMonitorDSP.analyze(
            record: initialRecord,
            libraryReference: libraryReferences.first,
            displayScale: .rawFullScale,
            alignMode: .txStart
        )
    }

    deinit {
        if tapInstalled, let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        refreshTimer?.invalidate()
        for token in observerTokens {
            NotificationCenter.default.removeObserver(token)
        }
    }

    public var selectedLibraryReference: WaveformLibraryReference? {
        guard let selectedLibraryID else { return nil }
        return libraryReferences.first { $0.id == selectedLibraryID }
    }

    public func recomputeAnalysis() {
        snapshot = WaveformMonitorDSP.analyze(
            record: currentRecord,
            libraryReference: selectedLibraryReference,
            displayScale: displayScaleMode,
            alignMode: alignMode
        )
    }

    /// Restores the original immutable capture record without losing any archived samples.
    public func restoreSavedCapture() {
        stopMonitoring(reason: nil)
        currentRecord = initialImmutableRecord
        recomputeAnalysis()
    }

    /// Transitions lifecycle cleanly for backgrounding or external scene interruptions.
    public func handleSceneBackgrounded() {
        guard case .active = lifecycleState else { return }
        stopMonitoring(reason: "Suspended on app backgrounding")
        lifecycleState = .interrupted("App moved to background; input tap removed cleanly.")
    }

    /// Starts bounded read-only microphone monitoring, requesting permission ONLY when invoked.
    public func startMonitoring() async {
        if case .active = lifecycleState { return }

        let granted = await requestMicrophonePermissionIfNeeded()
        guard granted else {
            lifecycleState = .permissionDenied(
                "Microphone permission was denied. Enable microphone access in Settings to observe live input."
            )
            return
        }

        ringBuffer.reset()

        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
            try? session.setPreferredSampleRate(48_000)
            try session.setActive(true)
        } catch {
            lifecycleState = .unavailable("Unable to configure read-only monitor audio session: \(error.localizedDescription)")
            return
        }
        #endif

        // Ensure zero duplicate taps prior to installing
        teardownAudioEngineOnly()

        let audioEngine = AVAudioEngine()
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            lifecycleState = .unavailable("Audio input hardware format unavailable (\(format.sampleRate) Hz, \(format.channelCount) ch).")
            return
        }

        let ringRef = ringBuffer
        inputNode.installTap(onBus: 0, bufferSize: 1_024, format: format) { buffer, _ in
            guard let channelData = buffer.floatChannelData?[0] else { return }
            let count = Int(buffer.frameLength)
            ringRef.append(samples: channelData, count: count)
        }
        tapInstalled = true

        do {
            audioEngine.prepare()
            try audioEngine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            tapInstalled = false
            lifecycleState = .unavailable("Failed to start AVAudioEngine: \(error.localizedDescription)")
            return
        }

        self.engine = audioEngine
        self.lifecycleState = .active
        installAudioLifecycleObservers()
        startDisplayRefreshTimer(sampleRateHz: format.sampleRate, channelCount: Int(format.channelCount))
    }

    public func stopMonitoring(reason: String? = nil) {
        refreshTimer?.invalidate()
        refreshTimer = nil
        removeAudioLifecycleObservers()
        teardownAudioEngineOnly()

        if let reason {
            lifecycleState = .interrupted(reason)
        } else if case .permissionDenied = lifecycleState {
            // preserve permission-denied state
        } else if case .unavailable = lifecycleState {
            // preserve unavailable state
        } else {
            lifecycleState = .stopped
        }
    }

    /// Deterministic test helper simulating route change / interruption transitions without hardware.
    public func simulateRouteOrInterruptionEvent(_ message: String) {
        stopMonitoring(reason: message)
    }

    public func exportBundle() -> WaveformMonitorExportBundle {
        var visible: [String] = []
        if showTXTrace { visible.append("Digital TX Reference") }
        if showRXTrace { visible.append("Recorded RX Waveform") }
        if showLibraryTrace { visible.append("Library Reference") }
        visible.append("RX Boundary View: \(rxBoundaryTraceMode.rawValue)")

        return WaveformMonitorExportBundle(
            schemaVersion: "LA-WAVEFORM-MONITOR-EXPORT-1.0",
            exportedAt: Date(),
            captureRecord: currentRecord,
            displayScaleAtExport: displayScaleMode,
            alignModeAtExport: alignMode,
            visibleTraces: visible,
            selectedLibraryID: selectedLibraryID,
            traceProvenances: [
                "tx": .commandedDigitalReference,
                "rx": displayScaleMode == .displayNormalized ? .displayNormalizedPreviewOnly : .rawCaptured,
                "rxAnalyzed": .rawCaptured,
                "library": .libraryProfileMean,
            ],
            observationalDisclaimer: WaveformSignalMetrics.strengthDisclaimer
        )
    }

    // MARK: - Private Audio & Observer Helpers

    private func teardownAudioEngineOnly() {
        if tapInstalled, let engine {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        engine?.stop()
        engine = nil
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private func startDisplayRefreshTimer(sampleRateHz: Double, channelCount: Int) {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, case .active = self.lifecycleState else { return }
                let snap = self.ringBuffer.snapshot(maxFrames: 4_096)
                guard !snap.samples.isEmpty else { return }
                self.currentRecord = WaveformMonitorCaptureRecord(
                    capturedAt: Date(),
                    runID: "LIVE_DIAGNOSTIC_MONITOR",
                    sampleID: "LIVE_FRAME",
                    scanSequenceNumber: nil,
                    batchScanIndex: nil,
                    appVersion: self.initialImmutableRecord.appVersion,
                    instrumentID: self.initialImmutableRecord.instrumentID,
                    sampleRateHz: sampleRateHz,
                    channelCount: channelCount,
                    txReferenceID: "NONE (RX-Only Live Mic Monitor — No TX Scheduled)",
                    txReferenceSHA256: "NONE",
                    txBufferProvenance: .rxOnlyLiveMicMonitor,
                    txScheduledStartUptimeSec: nil,
                    txScheduledEndUptimeSec: nil,
                    txSamples: [],
                    rxSamples: snap.samples,
                    preRollFrames: 0,
                    expectedEchoWindowUS: self.initialImmutableRecord.expectedEchoWindowUS,
                    pickerGateStatus: self.initialImmutableRecord.pickerGateStatus,
                    audioRouteSummary: self.initialImmutableRecord.audioRouteSummary,
                    outputGainSetting: self.initialImmutableRecord.outputGainSetting,
                    droppedBufferCount: snap.overwrittenFrames,
                    discontinuityFlagged: false,
                    temperatureInsignia: self.initialImmutableRecord.temperatureInsignia,
                    geometryCondition: self.initialImmutableRecord.geometryCondition,
                    displayTraceNote: "Bounded live RX-only monitor frame (no stale TX substituted; saved scan buffers unaffected)."
                )
                self.recomputeAnalysis()
            }
        }
    }

    private func requestMicrophonePermissionIfNeeded() async -> Bool {
        if let permissionRequester {
            return await permissionRequester()
        }
        #if os(iOS)
        if #available(iOS 17.0, *) {
            return await AVAudioApplication.requestRecordPermission()
        } else {
            return await withCheckedContinuation { cont in
                AVAudioSession.sharedInstance().requestRecordPermission { ok in
                    cont.resume(returning: ok)
                }
            }
        }
        #else
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { cont in
                AVCaptureDevice.requestAccess(for: .audio) { ok in
                    cont.resume(returning: ok)
                }
            }
        default:
            return false
        }
        #endif
    }

    private func installAudioLifecycleObservers() {
        removeAudioLifecycleObservers()
        #if os(iOS)
        let routeToken = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stopMonitoring(reason: "Audio route changed; monitoring stopped cleanly.")
            }
        }
        let interruptionToken = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stopMonitoring(reason: "Audio session interrupted.")
            }
        }
        let resetToken = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stopMonitoring(reason: "Media services reset.")
            }
        }
        observerTokens = [routeToken, interruptionToken, resetToken]
        #endif
    }

    private func removeAudioLifecycleObservers() {
        for token in observerTokens {
            NotificationCenter.default.removeObserver(token)
        }
        observerTokens.removeAll()
    }

    // MARK: - Built-In Read-Only Reference Builders

    nonisolated public static func defaultPreviewRecord(appVersion: String = "0.9.0 (45)") -> WaveformMonitorCaptureRecord {
        let fs = 48_000.0
        let count = 2_048
        let tx: [Float] = (0..<count).map { i in
            let t = Double(i) / fs
            let env = 0.5 * (1.0 - cos(2.0 * .pi * Double(i) / Double(count - 1)))
            let freq = 2_000.0 + (8_000.0 * Double(i) / Double(count - 1))
            return Float(0.65 * env * sin(2.0 * .pi * freq * t))
        }
        // Synthetic placeholder preview only when no real capture has been run yet
        let rx: [Float] = []
        return WaveformMonitorCaptureRecord(
            runID: "IDLE_DIAGNOSTIC_PREVIEW_ONLY",
            sampleID: "NO_CAPTURE_SELECTED",
            appVersion: appVersion,
            sampleRateHz: fs,
            channelCount: 1,
            txReferenceID: "SIG_ESS_v1 (Idle Digital Preview Template)",
            txReferenceSHA256: WaveformMonitorCaptureRecord.floatArraySHA256(tx),
            txBufferProvenance: .idleDiagnosticPreviewOnly,
            txSamples: tx,
            rxSamples: rx,
            preRollFrames: 0,
            expectedEchoWindowUS: [1_369.9, 1_875.0],
            pickerGateStatus: .notRunGated("P2-G0 NOT_RUN"),
            audioRouteSummary: "No live or captured session active",
            temperatureInsignia: nil,
            displayTraceNote: "Idle preview only; not a physical scan capture."
        )
    }

    nonisolated public static func defaultLibraryReferences(
        prototypes: [CalibratedAcousticPrototype] = [],
        sampleRateHz: Double = 48_000.0
    ) -> [WaveformLibraryReference] {
        var refs: [WaveformLibraryReference] = []

        // Convert any saved calibrated prototypes (personal drink / current tonight baseline / water) read-only
        for proto in prototypes {
            let freqs = proto.features.modalVector?.frequenciesHz.compactMap { $0 } ?? [1_500, 3_000, 6_000, 10_000]
            let losses = Array(repeating: max(0.5, abs(proto.features.decaySlopeDBPerSec) * 0.2), count: freqs.count)
            let stds = Array(repeating: 1.5, count: freqs.count)
            refs.append(WaveformLibraryReference(
                id: "PROTO_\(proto.targetID)_\(proto.id.uuidString.prefix(8))",
                displayName: "\(proto.targetID) (\(proto.targetID == CalibratedAcousticPrototype.waterReferenceTargetID ? "Tonight Reference" : "Personal Drink Reference"))",
                categoryLabel: "Saved Reference Mean (Not Raw Capture)",
                traceProvenance: .libraryProfileMean,
                sampleRateHz: sampleRateHz,
                attenuationFrequenciesHz: freqs,
                attenuationMeanLossDB: losses,
                attenuationStdDB: stds
            ))
        }

        // Standard illustrative library envelopes for Water, Milk, Oil (read-only shape/spectrum templates)
        let standardFreqs = [1_000.0, 2_000.0, 4_000.0, 6_000.0, 8_000.0, 10_000.0]
        refs.append(WaveformLibraryReference(
            id: "LIB_WATER_TEMPLATE",
            displayName: "Water Profile (Library Mean Template)",
            categoryLabel: "Library Profile Mean (Not Raw Historical Capture)",
            traceProvenance: .libraryProfileMean,
            sampleRateHz: sampleRateHz,
            representativeWaveform: syntheticTemplateWave(count: 1_024, sampleRateHz: sampleRateHz, decay: 1.2, baseFreq: 2_800.0, amp: 0.45),
            waveformVariabilityBand: Array(repeating: 0.04, count: 1_024),
            spectrumFrequenciesHz: standardFreqs,
            spectrumMeanDBFS: [-14.0, -12.0, -13.0, -16.0, -19.0, -23.0],
            attenuationFrequenciesHz: standardFreqs,
            attenuationMeanLossDB: [3.2, 3.8, 4.6, 5.4, 6.2, 7.1],
            attenuationStdDB: [1.0, 1.0, 1.1, 1.2, 1.3, 1.4]
        ))
        refs.append(WaveformLibraryReference(
            id: "LIB_MILK_TEMPLATE",
            displayName: "Milk Profile (Library Mean Template)",
            categoryLabel: "Library Profile Mean (Not Raw Historical Capture)",
            traceProvenance: .libraryProfileMean,
            sampleRateHz: sampleRateHz,
            representativeWaveform: syntheticTemplateWave(count: 1_024, sampleRateHz: sampleRateHz, decay: 2.8, baseFreq: 2_400.0, amp: 0.34),
            waveformVariabilityBand: Array(repeating: 0.05, count: 1_024),
            spectrumFrequenciesHz: standardFreqs,
            spectrumMeanDBFS: [-16.0, -17.5, -20.5, -25.0, -30.0, -35.0],
            attenuationFrequenciesHz: standardFreqs,
            attenuationMeanLossDB: [5.5, 7.4, 10.2, 13.0, 15.8, 18.6],
            attenuationStdDB: [1.2, 1.3, 1.5, 1.6, 1.8, 2.0]
        ))
        refs.append(WaveformLibraryReference(
            id: "LIB_OIL_TEMPLATE",
            displayName: "Oil Profile (Library Mean Template)",
            categoryLabel: "Library Profile Mean (Not Raw Historical Capture)",
            traceProvenance: .libraryProfileMean,
            sampleRateHz: sampleRateHz,
            representativeWaveform: syntheticTemplateWave(count: 1_024, sampleRateHz: sampleRateHz, decay: 2.1, baseFreq: 2_100.0, amp: 0.38),
            waveformVariabilityBand: Array(repeating: 0.045, count: 1_024),
            spectrumFrequenciesHz: standardFreqs,
            spectrumMeanDBFS: [-15.0, -15.5, -17.5, -21.0, -25.0, -29.0],
            attenuationFrequenciesHz: standardFreqs,
            attenuationMeanLossDB: [4.4, 5.6, 7.3, 9.2, 11.4, 13.6],
            attenuationStdDB: [1.1, 1.2, 1.3, 1.4, 1.5, 1.6]
        ))
        return refs
    }

    nonisolated private static func syntheticTemplateWave(
        count: Int,
        sampleRateHz: Double,
        decay: Double,
        baseFreq: Double,
        amp: Double
    ) -> [Double] {
        (0..<count).map { idx in
            let t = Double(idx) / sampleRateHz
            let env = exp(-decay * t * 12.0)
            return amp * env * sin(2.0 * .pi * baseFreq * t)
        }
    }
}
