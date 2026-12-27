import AVFAudio
import Combine
import Foundation

/// Synthesizes a musical audio representation ("Chemical Tune") from a defined constituent-to-pitch
/// mapping modulated by the scan's measured acoustic resonance characteristics.
public struct ChemicalTuneSynthesizer: Sendable {
    public let sampleRateHz: Double
    public let durationSeconds: Double

    public init(sampleRateHz: Double = 48_000.0, durationSeconds: Double = 6.0) {
        self.sampleRateHz = sampleRateHz
        self.durationSeconds = durationSeconds
    }

    /// Stage 3 strict entry point: synthesizes audio directly from a preserved `LSLAnalysisResult`.
    public func synthesizeSamples(for result: LSLAnalysisResult) -> [Float] {
        let profile = LSLPostAnalysisSonifier.buildTuneProfile(from: result)
        let peakHz = result.measuredFeatures["dominant_peak_hz"] ?? result.measuredFeatures["sound_speed_m_s"] ?? 2_200.0
        return synthesizeSamples(from: profile, measuredPeakHz: peakHz)
    }

    /// Strictly gates musical playback to captured, validated-identified liquids (`.referenceMatch`).
    /// Unknown, empty, ambiguous, invalid, or unrecorded scans produce ZERO sound.
    public static func canPlayMusicalNote(for item: ConsumerScanItem) -> Bool {
        item.status == .referenceMatch
    }

    /// Deterministic unique musical signature profile for each identified liquid identity & formula.
    /// Guarantees Liquid Water (`H₂O`) has its own signature distinct from Oil, Peroxide, Syrup, etc.,
    /// rather than a generic sound shared across substances.
    public static func uniqueLiquidSignature(for item: ConsumerScanItem) -> ChemicalTuneProfile {
        let key = "\(item.title) \(item.formulaDisplay)".lowercased()
        let baseFreqs: [Double]
        let shimmer: Double
        let decay: Double
        let voicingLabel: String

        if key.contains("peroxide") || key.contains("h2o2") || key.contains("h₂o₂") {
            // F#-Lydian high effervescent sparkle
            baseFreqs = [369.99, 466.16, 554.37, 739.99]
            shimmer = 1.36
            decay = 1.55
            voicingLabel = "F# Lydian Peroxide Signature"
        } else if key.contains("oil") || key.contains("soy") || key.contains("lipid") || key.contains("triglyceride") {
            // D-minor-9 warm viscous low amber motif
            baseFreqs = [293.66, 349.23, 440.00, 523.25]
            shimmer = 0.78
            decay = 2.45
            voicingLabel = "D Minor Viscous Oil Signature"
        } else if key.contains("syrup") || key.contains("sucrose") || key.contains("sugar") || key.contains("c12h22o11") || key.contains("c₁₂h₂₂o₁₁") {
            // G-major-6 deep velvety sweet motif
            baseFreqs = [196.00, 246.94, 293.66, 329.63]
            shimmer = 0.88
            decay = 2.30
            voicingLabel = "G Major-6 Syrup Signature"
        } else if key.contains("saline") || key.contains("brine") || key.contains("nacl") || key.contains("salt") {
            // E-Dorian crisp ionic motif
            baseFreqs = [329.63, 392.00, 493.88, 659.25]
            shimmer = 1.18
            decay = 1.65
            voicingLabel = "E Dorian Saline Signature"
        } else if key.contains("vinegar") || key.contains("acetic") || key.contains("ch3cooh") {
            // A-Mixolydian bright acetic motif
            baseFreqs = [220.00, 277.18, 329.63, 392.00]
            shimmer = 1.24
            decay = 1.75
            voicingLabel = "A Mixolydian Acetic Signature"
        } else if key.contains("ethanol") || key.contains("isopropyl") || key.contains("alcohol") || key.contains("methanol") {
            // B-minor-7 airy volatile motif
            baseFreqs = [246.94, 293.66, 369.99, 440.00]
            shimmer = 1.32
            decay = 1.40
            voicingLabel = "B Minor-7 Alcohol Signature"
        } else if key.contains("milk") {
            // F-major-9 soft emulsion motif
            baseFreqs = [174.61, 220.00, 261.63, 349.23]
            shimmer = 0.84
            decay = 2.15
            voicingLabel = "F Major-9 Milk Emulsion Signature"
        } else if key.contains("water") || key.contains("h2o") || key.contains("h₂o") {
            // Pure crystalline C-major pentatonic H2O signature
            baseFreqs = [261.63, 329.63, 392.00, 523.25]
            shimmer = 1.25
            decay = 1.50
            voicingLabel = "C Major Crystalline H₂O Signature"
        } else {
            // Deterministic FNV-1a mapping across 12 musical keys × 4 voicings for any other catalog liquid
            var hash: UInt64 = 14_695_981_039_346_656_037
            for b in key.utf8 {
                hash ^= UInt64(b)
                hash = hash &* 1_099_511_628_211
            }
            let semitone = Int(hash % 12)
            let voicing = Int((hash >> 8) % 4)
            let root = 220.0 * pow(2.0, Double(semitone) / 12.0)
            let ratios: [Double]
            switch voicing {
            case 0: ratios = [1.0, 1.2599, 1.4983, 2.0]      // Major
            case 1: ratios = [1.0, 1.1892, 1.4983, 1.7818]   // Minor 7
            case 2: ratios = [1.0, 1.1225, 1.4983, 2.0]      // Sus2
            default: ratios = [1.0, 1.2599, 1.4142, 1.8877]  // Lydian
            }
            baseFreqs = ratios.map { root * $0 }
            shimmer = 0.85 + Double((hash >> 16) % 50) * 0.01
            decay = 1.35 + Double((hash >> 24) % 110) * 0.01
            voicingLabel = "Unique Library Chemical Signature"
        }

        return ChemicalTuneProfile(
            formulaDisplay: item.formulaDisplay.isEmpty ? item.title : item.formulaDisplay,
            subtitle: "\(item.title) • \(voicingLabel)",
            mappingSummary: "Unique stored acoustic-musical signature for \(item.title) (\(item.formulaDisplay)) for library recall and 3D acoustic imaging.",
            baseFrequenciesHz: baseFreqs,
            shimmerMultiplier: shimmer,
            warmthDecayPerSec: decay
        )
    }

    public func synthesizeSamples(for item: ConsumerScanItem) -> [Float] {
        let totalFrames = max(1, Int(round(sampleRateHz * durationSeconds)))
        guard Self.canPlayMusicalNote(for: item) else {
            // Strictly silent when no liquid is identified (Unknown / Empty / Ambiguous / Invalid).
            return [Float](repeating: 0.0, count: totalFrames)
        }
        let uniqueProfile = Self.uniqueLiquidSignature(for: item)
        return synthesizeSamples(from: uniqueProfile, measuredPeakHz: item.measuredPeakHz)
    }

    private func synthesizeSamples(from tuneProfile: ChemicalTuneProfile, measuredPeakHz: Double) -> [Float] {
        let totalFrames = max(1, Int(round(sampleRateHz * durationSeconds)))
        var buffer = [Double](repeating: 0.0, count: totalFrames)

        let freqs = tuneProfile.baseFrequenciesHz.isEmpty
            ? [392.00, 493.88, 587.33, 783.99]
            : tuneProfile.baseFrequenciesHz

        let shimmer = max(0.65, min(1.40, tuneProfile.shimmerMultiplier))
        let decayRate = max(1.0, min(3.0, tuneProfile.warmthDecayPerSec))
        let resonanceDetune = ((measuredPeakHz.truncatingRemainder(dividingBy: 500.0)) - 250.0) * 0.00004

        // 1. Warm sustained harmonic chord bed
        for (voiceIdx, baseFreq) in freqs.prefix(4).enumerated() {
            let f = baseFreq * (1.0 + resonanceDetune * Double(voiceIdx))
            let amp = 0.11 / Double(1 + voiceIdx / 2)
            for n in 0..<totalFrames {
                let t = Double(n) / sampleRateHz
                let slowLFO = 0.85 + 0.15 * sin(2.0 * Double.pi * (0.35 + 0.08 * Double(voiceIdx)) * t)
                let fundamental = sin(2.0 * Double.pi * f * t)
                let secondHarm = 0.25 * shimmer * sin(2.0 * Double.pi * (2.0 * f) * t)
                buffer[n] += amp * slowLFO * (fundamental + secondHarm)
            }
        }

        // 2. Crystalline arpeggiated signature motif (8 gentle bell notes across the 6 s phrase)
        let noteCount = 8
        let stepSpacing = (durationSeconds - 0.8) / Double(noteCount)
        for step in 0..<noteCount {
            let fNote = freqs[step % freqs.count] * (step >= freqs.count ? 1.0 : 1.0)
            let noteStartSec = 0.18 + Double(step) * stepSpacing
            let startFrame = max(0, Int(round(noteStartSec * sampleRateHz)))
            let noteLenFrames = min(totalFrames - startFrame, Int(round(1.65 * sampleRateHz)))
            guard noteLenFrames > 64 else { continue }

            let attackFrames = max(32, Int(round(0.018 * sampleRateHz)))
            for k in 0..<noteLenFrames {
                let dt = Double(k) / sampleRateHz
                let attackEnv = k < attackFrames
                    ? 0.5 * (1.0 - cos(Double.pi * Double(k) / Double(attackFrames)))
                    : 1.0
                let decayEnv = exp(-decayRate * dt)
                let releaseTail = k > (noteLenFrames - 960)
                    ? Double(noteLenFrames - k) / 960.0
                    : 1.0
                let env = attackEnv * decayEnv * max(0.0, releaseTail)

                let s1 = sin(2.0 * Double.pi * fNote * dt)
                let s2 = 0.32 * shimmer * sin(2.0 * Double.pi * (2.0 * fNote) * dt)
                let s3 = 0.10 * shimmer * sin(2.0 * Double.pi * (3.0 * fNote) * dt)
                buffer[startFrame + k] += 0.22 * env * (s1 + s2 + s3)
            }
        }

        // 3. Smooth global fade-in (40 ms) & fade-out (280 ms) + -3 dBFS peak normalization
        let fadeIn = min(totalFrames / 4, Int(round(0.040 * sampleRateHz)))
        let fadeOut = min(totalFrames / 3, Int(round(0.280 * sampleRateHz)))
        for i in 0..<fadeIn {
            let w = 0.5 * (1.0 - cos(Double.pi * Double(i) / Double(max(1, fadeIn))))
            buffer[i] *= w
        }
        for i in 0..<fadeOut {
            let w = 0.5 * (1.0 - cos(Double.pi * Double(i) / Double(max(1, fadeOut))))
            buffer[totalFrames - 1 - i] *= w
        }

        var peak = 1e-9
        for v in buffer where abs(v) > peak { peak = abs(v) }
        let targetPeak = pow(10.0, -3.0 / 20.0) // ~0.7079 (-3 dBFS)
        let gain = targetPeak / peak

        return buffer.map { Float($0 * gain) }
    }

    public func writeTemporaryWAV(for item: ConsumerScanItem) throws -> URL {
        let samples = synthesizeSamples(for: item)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("LiquidAnalyzer_Tune_\(item.id.uuidString).wav")

        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRateHz,
            channels: 1,
            interleaved: false
        ),
        let pcmBuffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: AVAudioFrameCount(samples.count)
        ) else {
            throw AcquisitionFailure.fileWriteFailure("Unable to allocate Chemical Tune audio buffer.")
        }

        pcmBuffer.frameLength = AVAudioFrameCount(samples.count)
        if let channelPtr = pcmBuffer.floatChannelData?[0] {
            for i in 0..<samples.count {
                channelPtr[i] = samples[i]
            }
        }

        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
        let file = try AVAudioFile(
            forWriting: url,
            settings: format.settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        try file.write(from: pcmBuffer)
        return url
    }

    /// Writes a lossless 48 kHz Float32 WAV of an identified liquid's unique musical signature
    /// to an explicit destination URL for persistent library archival and 3D acoustic imaging.
    public func writePersistentLibraryWAV(for item: ConsumerScanItem, to destinationURL: URL) throws {
        guard Self.canPlayMusicalNote(for: item) else {
            throw AcquisitionFailure.fileWriteFailure("Cannot store a musical sound for an unidentified sample.")
        }
        let samples = synthesizeSamples(for: item)
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRateHz,
            channels: 1,
            interleaved: false
        ),
        let pcmBuffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: AVAudioFrameCount(samples.count)
        ) else {
            throw AcquisitionFailure.fileWriteFailure("Unable to allocate Chemical Tune library audio buffer.")
        }

        pcmBuffer.frameLength = AVAudioFrameCount(samples.count)
        if let channelPtr = pcmBuffer.floatChannelData?[0] {
            for i in 0..<samples.count {
                channelPtr[i] = samples[i]
            }
        }

        let dir = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try? FileManager.default.removeItem(at: destinationURL)
        }
        let file = try AVAudioFile(
            forWriting: destinationURL,
            settings: format.settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        try file.write(from: pcmBuffer)
    }
}

/// Persistent library record associating an identified liquid's unique musical sound & 3D acoustic
/// coordinates with that liquid (e.g., Liquid Water / H₂O) for recall and downstream 3D imaging.
public struct LiquidMusicalSignatureRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let substanceName: String
    public let chemicalFormula: String
    public let musicalNoteName: String
    public let foldedFrequencyHz: Double
    public let baseFrequenciesHz: [Double]
    public let shimmerMultiplier: Double
    public let warmthDecayPerSec: Double
    public let measuredPeakHz: Double
    public let measuredCentroidHz: Double
    public let measuredDecayDBPerSec: Double
    public let subBandShapeDB: [Double]
    public let sourceScanID: UUID
    public let sourceRawWavSHA256: String?
    public let storedAudioFilename: String
    public let savedAt: Date

    public static func canonicalKey(substanceName: String, chemicalFormula: String) -> String {
        let raw = "\(substanceName)_\(chemicalFormula)".lowercased()
        let allowed = CharacterSet.alphanumerics
        let cleaned = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : Character("_") }
        var s = String(cleaned)
        while s.contains("__") { s = s.replacingOccurrences(of: "__", with: "_") }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return s.isEmpty ? "identified_liquid" : String(s.prefix(64))
    }
}

/// Stores and recalls persistent liquid-associated acoustic musical signatures and WAV assets inside
/// the Acoustic Compiler Library so every identified liquid's sound is remembered for 3D acoustic imaging.
public final class LiquidMusicalSignatureStore: @unchecked Sendable {
    public let directoryURL: URL
    public let indexURL: URL
    public let audioDirectoryURL: URL
    private let lock = NSLock()
    private let synthesizer = ChemicalTuneSynthesizer()

    public init(directoryURL: URL? = nil) {
        let baseDir: URL = directoryURL ?? {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            return docs.appendingPathComponent("AcousticCompiler", isDirectory: true)
        }()
        self.directoryURL = baseDir
        self.indexURL = baseDir.appendingPathComponent("musical_signatures.json")
        self.audioDirectoryURL = baseDir.appendingPathComponent("MusicalSignatures", isDirectory: true)
    }

    public func loadAll() -> [LiquidMusicalSignatureRecord] {
        lock.lock()
        defer { lock.unlock() }
        return readAllUnlocked()
    }

    public func record(for item: ConsumerScanItem) -> LiquidMusicalSignatureRecord? {
        let key = LiquidMusicalSignatureRecord.canonicalKey(
            substanceName: item.title,
            chemicalFormula: item.formulaDisplay
        )
        return loadAll().first(where: { $0.id == key })
    }

    public func audioFileURL(for record: LiquidMusicalSignatureRecord) -> URL {
        audioDirectoryURL.appendingPathComponent(record.storedAudioFilename)
    }

    /// Associates and persists an identified liquid's unique musical sound WAV and acoustic coordinates
    /// into the library. Strictly declines unidentified (`status != .referenceMatch`) scans.
    @discardableResult
    public func storeIdentifiedSignature(for item: ConsumerScanItem) throws -> LiquidMusicalSignatureRecord {
        guard ChemicalTuneSynthesizer.canPlayMusicalNote(for: item) else {
            throw AcquisitionFailure.fileWriteFailure("Unidentified scan cannot be stored as a liquid musical signature.")
        }
        let key = LiquidMusicalSignatureRecord.canonicalKey(
            substanceName: item.title,
            chemicalFormula: item.formulaDisplay
        )
        let filename = "\(key)_signature.wav"
        let wavURL = audioDirectoryURL.appendingPathComponent(filename)
        try synthesizer.writePersistentLibraryWAV(for: item, to: wavURL)

        let profile = ChemicalTuneSynthesizer.uniqueLiquidSignature(for: item)
        let note = SignalMusicalNote.from(item: item)
        let rec = LiquidMusicalSignatureRecord(
            id: key,
            substanceName: item.title,
            chemicalFormula: item.formulaDisplay,
            musicalNoteName: note.noteName,
            foldedFrequencyHz: note.foldedFrequencyHz,
            baseFrequenciesHz: profile.baseFrequenciesHz,
            shimmerMultiplier: profile.shimmerMultiplier,
            warmthDecayPerSec: profile.warmthDecayPerSec,
            measuredPeakHz: item.measuredPeakHz,
            measuredCentroidHz: item.measuredCentroidHz,
            measuredDecayDBPerSec: item.measuredDecayDBPerSec,
            subBandShapeDB: item.measuredFeatures?.subBandShapeDB ?? [],
            sourceScanID: item.id,
            sourceRawWavSHA256: item.rawWavSHA256,
            storedAudioFilename: filename,
            savedAt: Date()
        )

        lock.lock()
        defer { lock.unlock() }
        var all = readAllUnlocked()
        all.removeAll { $0.id == key }
        all.insert(rec, at: 0)
        try writeAllUnlocked(all)
        return rec
    }

    public func clearAll() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: indexURL)
        try? FileManager.default.removeItem(at: audioDirectoryURL)
    }

    private func readAllUnlocked() -> [LiquidMusicalSignatureRecord] {
        guard FileManager.default.fileExists(atPath: indexURL.path),
              let data = try? Data(contentsOf: indexURL) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([LiquidMusicalSignatureRecord].self, from: data)) ?? []
    }

    private func writeAllUnlocked(_ records: [LiquidMusicalSignatureRecord]) throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateDecodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(records)
        try data.write(to: indexURL, options: .atomic)
    }
}

/// Playback controller driving the Chemical Tune screen's Play / Pause & scrubber UI.
@MainActor
public final class ChemicalTunePlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published public private(set) var isPlaying: Bool = false
    @Published public var progress: Double = 0.0
    @Published public private(set) var durationSeconds: Double = 6.0

    private let synthesizer = ChemicalTuneSynthesizer()
    public let libraryStore: LiquidMusicalSignatureStore
    private var audioPlayer: AVAudioPlayer?
    private var preparedItemID: UUID?
    private var preparedURL: URL?
    private var timer: Timer?

    public init(libraryStore: LiquidMusicalSignatureStore = LiquidMusicalSignatureStore()) {
        self.libraryStore = libraryStore
        super.init()
    }

    public static func canPlayMusicalNote(for item: ConsumerScanItem) -> Bool {
        ChemicalTuneSynthesizer.canPlayMusicalNote(for: item)
    }

    public func prepareIfNeeded(for item: ConsumerScanItem) {
        guard Self.canPlayMusicalNote(for: item) else {
            stop()
            audioPlayer = nil
            preparedItemID = nil
            preparedURL = nil
            return
        }
        guard preparedItemID != item.id else { return }
        stop()
        do {
            // Recall previously stored library WAV for this identified liquid, or persist it now.
            let wavURL: URL
            if let stored = libraryStore.record(for: item) {
                let candidateURL = libraryStore.audioFileURL(for: stored)
                if FileManager.default.fileExists(atPath: candidateURL.path) {
                    wavURL = candidateURL
                } else {
                    let saved = try libraryStore.storeIdentifiedSignature(for: item)
                    wavURL = libraryStore.audioFileURL(for: saved)
                }
            } else {
                let saved = try libraryStore.storeIdentifiedSignature(for: item)
                wavURL = libraryStore.audioFileURL(for: saved)
            }
            preparedURL = wavURL
            preparedItemID = item.id
            let player = try AVAudioPlayer(contentsOf: wavURL)
            player.delegate = self
            player.prepareToPlay()
            audioPlayer = player
            durationSeconds = max(0.5, player.duration)
            progress = 0.0
        } catch {
            audioPlayer = nil
        }
    }

    public func togglePlayPause(for item: ConsumerScanItem) {
        guard Self.canPlayMusicalNote(for: item) else {
            stop()
            return
        }
        prepareIfNeeded(for: item)
        guard let player = audioPlayer else { return }

        if player.isPlaying {
            player.pause()
            isPlaying = false
            stopTimer()
        } else {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try? session.overrideOutputAudioPort(.none)
            try? session.setCategory(.playback, mode: .default, options: [])
            try? session.setActive(true)
            #endif

            if player.currentTime >= player.duration - 0.05 {
                player.currentTime = 0.0
                progress = 0.0
            }
            player.play()
            isPlaying = true
            startTimer()
        }
    }

    public func seek(to normalizedProgress: Double, for item: ConsumerScanItem) {
        prepareIfNeeded(for: item)
        let clamped = max(0.0, min(1.0, normalizedProgress))
        progress = clamped
        if let player = audioPlayer {
            player.currentTime = clamped * player.duration
        }
    }

    public func stop() {
        stopTimer()
        audioPlayer?.stop()
        isPlaying = false
        progress = 0.0
    }

    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.stopTimer()
            self.isPlaying = false
            self.progress = 1.0
        }
    }

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let player = self.audioPlayer, player.duration > 0 else { return }
                if player.isPlaying {
                    self.progress = max(0.0, min(1.0, player.currentTime / player.duration))
                }
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}
