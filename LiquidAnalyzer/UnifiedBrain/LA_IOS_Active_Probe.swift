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

#if os(iOS)
@preconcurrency import AVFoundation

// Active hardware capture adapter for LA-SELF-MEASURE-001.
// Experimental adapter requiring on-device timing, echo, audio-route, and permission verification.
// Never invoke automatically at app launch, during frozen validation, or during musical-note playback.
public final class IOSActiveAcousticProbe: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let captureLock = NSLock()
    private var collected: [Float] = []
    private var active = false

    public init() {}

    public func capture(
        signal: ProbeSignal = .chirp(),
        completion: @escaping @Sendable (Result<ProbeCapture, Error>) -> Void
    ) {
        // Caller must have obtained explicit user-triggered microphone consent in UI.
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
                try session.setPreferredSampleRate(signal.sampleRate)
                try session.setActive(true)

                let route = session.currentRoute
                guard route.inputs.contains(where: { $0.portType == .builtInMic }),
                      route.outputs.contains(where: { $0.portType == .builtInSpeaker }) else {
                    throw ProbeError.incompatibleRoute
                }
                let routeID = route.inputs.map { $0.portName }.joined(separator: "+") + "|" +
                    route.outputs.map { $0.portName }.joined(separator: "+")

                let inputFormat = self.engine.inputNode.outputFormat(forBus: 0)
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

                self.captureLock.lock()
                if self.active {
                    self.captureLock.unlock()
                    throw ProbeError.invalidCapture
                }
                self.active = true
                self.collected.removeAll(keepingCapacity: true)
                self.captureLock.unlock()

                if !self.engine.attachedNodes.contains(self.player) {
                    self.engine.attach(self.player)
                }
                self.engine.connect(self.player, to: self.engine.mainMixerNode, format: format)
                self.engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { pcm, _ in
                    guard let data = pcm.floatChannelData?[0] else { return }
                    let count = Int(pcm.frameLength)
                    self.captureLock.lock()
                    // Bound memory collected inside the audio callback.
                    if self.collected.count + count <= Int(rate * 0.65) {
                        self.collected.append(contentsOf: UnsafeBufferPointer(start: data, count: count))
                    }
                    self.captureLock.unlock()
                }
                try self.engine.start()

                // Pre-roll lets the microphone tap warm up; direct-path correlation provides
                // relative alignment, not absolute hardware latency calibration.
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.08) {
                    self.player.scheduleBuffer(buffer, at: nil, options: [])
                    self.player.play()
                }
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.55) {
                    self.player.stop()
                    self.engine.inputNode.removeTap(onBus: 0)
                    self.engine.stop()
                    if self.engine.attachedNodes.contains(self.player) {
                        self.engine.detach(self.player)
                    }
                    self.captureLock.lock()
                    let samples = self.collected
                    self.active = false
                    self.captureLock.unlock()
                    try? session.setActive(false)
                    let result = ProbeCapture(samples: samples, sampleRate: rate, routeID: routeID)
                    DispatchQueue.main.async { completion(.success(result)) }
                }
            } catch {
                self.player.stop()
                self.engine.inputNode.removeTap(onBus: 0)
                self.engine.stop()
                if self.engine.attachedNodes.contains(self.player) {
                    self.engine.detach(self.player)
                }
                self.captureLock.lock()
                self.active = false
                self.captureLock.unlock()
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }
}
#endif
