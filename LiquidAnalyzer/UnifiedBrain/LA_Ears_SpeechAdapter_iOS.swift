#if os(iOS)
@preconcurrency import AVFoundation
import Foundation
@preconcurrency import Speech

/// Thread-safe one-shot gate preventing double-resume of Swift continuations from Speech callbacks.
private final class SpeechContinuationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var completed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if completed { return false }
        completed = true
        return true
    }
}

/// iOS Speech framework adapter for LA-BRAIN-EYES-EARS-001.
/// Must ONLY be invoked while `LAAudioLease` holds `.voiceListening`.
/// Uses fresh per-utterance `AVAudioEngine`, bounded timeout, and deterministic cleanup on defer.
public final class LAAppleSpeechInput: NSObject, LAVoiceInput, @unchecked Sendable {
    public enum SpeechError: Error, Equatable, Sendable {
        case permissionDenied
        case unavailable
        case emptyResult
        case timeout
    }

    private let recognizer: SFSpeechRecognizer?
    private let timeoutSeconds: Double

    public init(locale: Locale = Locale(identifier: "en_US"), timeoutSeconds: Double = 8.0) {
        self.recognizer = SFSpeechRecognizer(locale: locale)
        self.timeoutSeconds = max(1.0, timeoutSeconds)
        super.init()
    }

    private func authorized() async -> Bool {
        let speechStatus: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        let micGranted = await AVAudioApplication.requestRecordPermission()
        return speechStatus == .authorized && micGranted
    }

    public func transcribeOnce() async throws -> String {
        guard await authorized() else { throw SpeechError.permissionDenied }
        guard let recognizer, recognizer.isAvailable else { throw SpeechError.unavailable }

        let engine = AVAudioEngine()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = false

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
        try session.setActive(true)

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }

        var task: SFSpeechRecognitionTask?
        defer {
            engine.stop()
            input.removeTap(onBus: 0)
            engine.reset()
            request.endAudio()
            task?.cancel()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }

        engine.prepare()
        try engine.start()

        let gate = SpeechContinuationBox()
        let maxSeconds = self.timeoutSeconds

        return try await withCheckedThrowingContinuation { continuation in
            task = recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    guard gate.claim() else { return }
                    continuation.resume(throwing: error)
                } else if let result, result.isFinal {
                    guard gate.claim() else { return }
                    let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    if text.isEmpty {
                        continuation.resume(throwing: SpeechError.emptyResult)
                    } else {
                        continuation.resume(returning: text)
                    }
                }
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + maxSeconds) {
                guard gate.claim() else { return }
                continuation.resume(throwing: SpeechError.timeout)
            }
        }
    }
}
#endif
