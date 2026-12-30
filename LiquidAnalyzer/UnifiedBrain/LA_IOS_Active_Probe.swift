import Foundation

/// Cross-platform thermal-state reader using Apple's categorical `ProcessInfo.thermalState`.
/// Never fabricates an internal numeric temperature.
public enum IOSThermalContext {
    public static func currentState() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }
}

/// Explicit hardware-capture errors for LA-PROBE-ENGINE-001 so empty buffers,
/// truncated captures, and overlapping invocations remain distinguishable.
public enum ActiveProbeHardwareError: Error, Equatable, Sendable, CustomStringConvertible {
    case emptyCaptureBuffer
    case insufficientCaptureSamples(recorded: Int, required: Int)
    case captureAlreadyInProgress

    public var description: String {
        switch self {
        case .emptyCaptureBuffer:
            return "EMPTY_CAPTURE_BUFFER"
        case .insufficientCaptureSamples(let recorded, let required):
            return "INSUFFICIENT_CAPTURE_SAMPLES(\(recorded)/\(required))"
        case .captureAlreadyInProgress:
            return "CAPTURE_ALREADY_IN_PROGRESS"
        }
    }
}

#if os(iOS)
@preconcurrency import AVFoundation

/// Per-capture thread-safe sample accumulator so callbacks from a finished
/// engine can never race with a subsequent capture's recording buffer.
private final class ProbeCaptureBufferBox: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private let maxSamples: Int
    private var closed = false

    init(maxSamples: Int) {
        self.maxSamples = maxSamples
        self.samples.reserveCapacity(min(maxSamples, 32_768))
    }

    func append(_ buffer: UnsafeBufferPointer<Float>) {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        let remaining = maxSamples - samples.count
        guard remaining > 0 else { return }
        let take = min(remaining, buffer.count)
        if take > 0 {
            samples.append(contentsOf: buffer[0..<take])
        }
    }

    func finishAndDrain() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        closed = true
        return samples
    }
}

/// Per-capture lifecycle state holding a fresh AVAudioEngine + AVAudioPlayerNode.
/// Guarantees idempotent, complete teardown on both success and failure paths before
/// releasing the active-capture guard.
private final class ProbeCaptureSessionBox: @unchecked Sendable {
    let session: AVAudioSession
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    private let lock = NSLock()
    private var tapInstalled = false
    private var sessionActivated = false
    private var tornDown = false

    init(session: AVAudioSession) {
        self.session = session
    }

    func markSessionActivated() {
        lock.lock()
        sessionActivated = true
        lock.unlock()
    }

    func markTapInstalled() {
        lock.lock()
        tapInstalled = true
        lock.unlock()
    }

    func teardownCompletely(onComplete: () -> Void) {
        lock.lock()
        if tornDown {
            lock.unlock()
            return
        }
        tornDown = true
        let hadTap = tapInstalled
        let hadSession = sessionActivated
        tapInstalled = false
        sessionActivated = false
        lock.unlock()

        player.stop()
        if hadTap {
            engine.inputNode.removeTap(onBus: 0)
        }
        if engine.isRunning {
            engine.stop()
        }
        if engine.attachedNodes.contains(player) {
            engine.detach(player)
        }
        engine.reset()
        if hadSession {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
        onComplete()
    }
}

// Active hardware capture adapter for LA-SELF-MEASURE-001 / LA-PROBE-ENGINE-001.
// Creates a fresh AVAudioEngine and AVAudioPlayerNode per capture, calls prepare()
// before start(), guarantees complete teardown before releasing the capture lock,
// and rejects empty or truncated buffers explicitly.
// Never invoke automatically at app launch, during frozen validation, or during musical-note playback.
public final class IOSActiveAcousticProbe: @unchecked Sendable {
    private let lifecycleQueue = DispatchQueue(label: "org.chemicalsound.activeProbe.lifecycle", qos: .userInitiated)
    private let stateLock = NSLock()
    private var isCaptureActive = false

    public init() {}

    private func releaseCaptureLock() {
        stateLock.lock()
        isCaptureActive = false
        stateLock.unlock()
    }

    public func capture(
        signal: ProbeSignal = .chirp(),
        completion: @escaping @Sendable (Result<ProbeCapture, Error>) -> Void
    ) {
        // Reject overlapping capture requests before touching AVAudioSession or audio hardware.
        stateLock.lock()
        if isCaptureActive {
            stateLock.unlock()
            DispatchQueue.main.async {
                completion(.failure(ActiveProbeHardwareError.captureAlreadyInProgress))
            }
            return
        }
        isCaptureActive = true
        stateLock.unlock()

        // Caller must have obtained explicit user-triggered microphone consent in UI.
        lifecycleQueue.async {
            let sessionBox = ProbeCaptureSessionBox(session: AVAudioSession.sharedInstance())
            let session = sessionBox.session
            let engine = sessionBox.engine
            let player = sessionBox.player

            do {
                try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
                try session.setPreferredSampleRate(signal.sampleRate)
                try session.setActive(true)
                sessionBox.markSessionActivated()

                let route = session.currentRoute
                guard route.inputs.contains(where: { $0.portType == .builtInMic }),
                      route.outputs.contains(where: { $0.portType == .builtInSpeaker }) else {
                    throw ProbeError.incompatibleRoute
                }
                let routeID = route.inputs.map { $0.portName }.joined(separator: "+") + "|" +
                    route.outputs.map { $0.portName }.joined(separator: "+")

                let inputNode = engine.inputNode
                let inputFormat = inputNode.outputFormat(forBus: 0)
                let rate = inputFormat.sampleRate
                guard abs(rate - signal.sampleRate) < 1, inputFormat.channelCount > 0,
                      let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
                      let buffer = AVAudioPCMBuffer(
                          pcmFormat: format,
                          frameCapacity: AVAudioFrameCount(signal.samples.count)
                      ),
                      let channel = buffer.floatChannelData?[0] else {
                    throw ProbeError.invalidSignal
                }
                for (i, value) in signal.samples.enumerated() {
                    channel[i] = value
                }
                buffer.frameLength = AVAudioFrameCount(signal.samples.count)

                let bufferBox = ProbeCaptureBufferBox(maxSamples: Int(rate * 0.65))
                engine.attach(player)
                engine.connect(player, to: engine.mainMixerNode, format: format)
                inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { pcm, _ in
                    guard let data = pcm.floatChannelData?[0] else { return }
                    let count = Int(pcm.frameLength)
                    guard count > 0 else { return }
                    bufferBox.append(UnsafeBufferPointer(start: data, count: count))
                }
                sessionBox.markTapInstalled()

                engine.prepare()
                try engine.start()

                // Pre-roll lets the microphone tap warm up; direct-path correlation provides
                // relative alignment, not absolute hardware latency calibration.
                self.lifecycleQueue.asyncAfter(deadline: .now() + 0.08) {
                    guard sessionBox.engine.isRunning else { return }
                    sessionBox.player.scheduleBuffer(buffer, at: nil, options: [])
                    sessionBox.player.play()
                }
                self.lifecycleQueue.asyncAfter(deadline: .now() + 0.56) {
                    let samples = bufferBox.finishAndDrain()
                    sessionBox.teardownCompletely {
                        self.releaseCaptureLock()
                    }
                    if samples.isEmpty {
                        DispatchQueue.main.async {
                            completion(.failure(ActiveProbeHardwareError.emptyCaptureBuffer))
                        }
                        return
                    }
                    if samples.count < signal.samples.count {
                        DispatchQueue.main.async {
                            completion(.failure(ActiveProbeHardwareError.insufficientCaptureSamples(
                                recorded: samples.count,
                                required: signal.samples.count
                            )))
                        }
                        return
                    }
                    let result = ProbeCapture(samples: samples, sampleRate: rate, routeID: routeID)
                    DispatchQueue.main.async { completion(.success(result)) }
                }
            } catch {
                sessionBox.teardownCompletely {
                    self.releaseCaptureLock()
                }
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }
}
#endif
