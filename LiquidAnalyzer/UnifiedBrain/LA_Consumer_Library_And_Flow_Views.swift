import AVFAudio
import Foundation
import SwiftUI

// LA-CONSUMER-FLOW-001 | Build 59 Seamless Consumer Library, Guided Unknown/Identified Flow,
// and Automatic + Independent Acoustic Distance & Acoustic Thermometer Views.
//
// Preserves all frozen scientific boundaries:
// - CompilerValidationPolicy.frozen and LiquidAnalyzer/Compiler/ remain untouched.
// - Air-path acoustic temperature is NEVER mislabeled as a validated liquid temperature.
// - Musical notes derive strictly from the read-only Molecular Note Library (composition-linked).

// MARK: - 1. Automatic & Independent Acoustic Distance + Acoustic Thermometer Estimator

public enum LAAcousticSensorAutoEstimator {
    /// Speed of sound in dry air (m/s) as a function of air temperature (°C).
    public static func speedOfSoundAirMPerS(tempC: Double) -> Double {
        LALinearRegressionWaveSensor.speedOfSoundAirMPerS(tempC: tempC)
    }

    /// Computes automatic Acoustic Distance (mm) and coupled Air-Path Acoustic Thermometer status
    /// using matched-filter sub-sample echo detection + OLS Linear Regression baseline wave selection
    /// whenever RX (and optional TX) waveforms are available, while keeping Liquid Temp strictly gated.
    public static func estimateFromScan(
        echoArrivalDelayMs: Double?,
        operatorDistanceMM: Double?,
        measuredLiquidTempC: Double?,
        measuredAmbientTempC: Double?,
        rxSamples: [Float]? = nil,
        txSamples: [Float]? = nil,
        sampleRate: Double = 48_000,
        regressionState: LABenchRegressionStore.State? = nil
    ) -> LAAcousticDistanceAndTempReading {
        let refAirTempC = measuredAmbientTempC ?? 20.0
        let expectedDist = operatorDistanceMM ?? regressionState?.fixedBenchDistanceMM
        let regFit = regressionState.flatMap { LALinearRegressionWaveSensor.fitLinearRegression(anchors: $0.anchors, defaultAirTempC: refAirTempC) }

        var distanceMM: Double = 0.0
        var distanceUncMM: Double = 0.0
        var distSource: String = "Unavailable"
        var derivedAirTempC: Double? = nil

        // Prefer matched-filter sub-sample echo detection + linear-regression baseline wave selection when waveforms exist.
        if let rx = rxSamples, rx.count >= 256 {
            let candidates = LALinearRegressionWaveSensor.detectSubSampleEchoCandidates(
                rxSamples: rx,
                txSamples: txSamples,
                sampleRate: sampleRate
            )
            if let regOutcome = LALinearRegressionWaveSensor.evaluateWaveMeasurement(
                candidates: candidates,
                regressionFit: regFit,
                expectedDistanceMM: expectedDist,
                referenceAirTempC: refAirTempC
            ) {
                distanceMM = regOutcome.acousticDistanceMM
                distanceUncMM = regOutcome.distanceUncertaintyMM
                distSource = regOutcome.provenanceLabel
                if regOutcome.airPathTempGatePassed {
                    derivedAirTempC = regOutcome.airPathAcousticTempC
                }
            }
        }

        // Fallback to extracted echoArrivalDelayMs (with regression fit if available) or fixture geometry.
        if distanceMM <= 0 {
            let cAir = speedOfSoundAirMPerS(tempC: refAirTempC)
            if let tof = echoArrivalDelayMs, tof.isFinite, tof > 0.05 {
                if let fit = regFit {
                    distanceMM = max(5.0, fit.predictDistanceMM(forEchoTimeMS: tof))
                    distanceUncMM = max(0.5, fit.residualStdErrorMM)
                    distSource = String(format: "Linear Regression Echo (TOF %.2f ms • R²=%.3f)", tof, fit.rSquared)
                    if let knownD = expectedDist, knownD >= 20.0 {
                        derivedAirTempC = LALinearRegressionWaveSensor.airTempFromKnownDistance(
                            echoTimeMS: tof,
                            hardwareLatencyMS: fit.hardwareLatencyMS,
                            knownDistanceMM: knownD
                        )
                    }
                } else {
                    let rawEchoMM = 0.5 * cAir * tof
                    distanceMM = rawEchoMM
                    distanceUncMM = max(1.5, rawEchoMM * 0.025)
                    distSource = String(format: "Auto Acoustic Echo (TOF %.2f ms)", tof)
                }
            } else if let opDist = operatorDistanceMM, opDist.isFinite, opDist > 0 {
                distanceMM = opDist
                distanceUncMM = 1.0
                distSource = "Fixture Geometry"
            }
        }

        // Air-path acoustic temperature reference (explicitly separated from liquid temperature).
        let airPathTempC: Double? = derivedAirTempC
            ?? ((measuredAmbientTempC != nil && measuredAmbientTempC!.isFinite) ? measuredAmbientTempC : nil)

        // Strict scientific rule: liquid temperature is populated ONLY from a qualified liquid measurement/estimator.
        if let liqC = measuredLiquidTempC, liqC.isFinite {
            return LAAcousticDistanceAndTempReading(
                distanceMM: distanceMM,
                distanceUncertaintyMM: distanceUncMM,
                estimatedLiquidTempC: liqC,
                estimatedLiquidTempUncertaintyC: 0.2,
                temperatureStatus: .measured,
                isValidatedLiquidTempEstimator: false,
                isAirPathOnly: false,
                airPathAcousticTempC: airPathTempC,
                provenanceLabel: "\(distSource) • Qualified Liquid Temp"
            )
        }

        return LAAcousticDistanceAndTempReading(
            distanceMM: distanceMM,
            distanceUncertaintyMM: distanceUncMM,
            estimatedLiquidTempC: nil,
            estimatedLiquidTempUncertaintyC: nil,
            temperatureStatus: .unavailable,
            isValidatedLiquidTempEstimator: false,
            isAirPathOnly: true,
            airPathAcousticTempC: airPathTempC,
            provenanceLabel: "\(distSource) • Air-Path Only (Liquid Temp Unavailable)"
        )
    }

    /// Computes a standalone acoustic distance & coupled air-path acoustic temperature reading
    /// using matched-filter sub-sample echo detection and optional linear regression baseline.
    public static func analyzeStandalonePing(
        samples: [Float],
        sampleRate: Double,
        referenceKnownDistanceMM: Double?,
        referenceAirTempC: Double = 21.0,
        txSamples: [Float]? = nil,
        regressionState: LABenchRegressionStore.State? = nil
    ) -> LAAcousticDistanceAndTempReading {
        guard !samples.isEmpty, sampleRate > 8_000 else {
            return LAAcousticDistanceAndTempReading(
                distanceMM: 0,
                distanceUncertaintyMM: 0,
                temperatureStatus: .unavailable,
                isAirPathOnly: true,
                provenanceLabel: "Standalone Acoustic Ping Failed"
            )
        }

        let expectedD = referenceKnownDistanceMM ?? regressionState?.fixedBenchDistanceMM
        let regFit = regressionState.flatMap { LALinearRegressionWaveSensor.fitLinearRegression(anchors: $0.anchors, defaultAirTempC: referenceAirTempC) }

        // If a calibrated empty-path reflector baseline exists (e.g. 8.5" x 11" board at 300 mm),
        // enforce Gate-Before-Select hard ToF masking [t0*(1±0.02)], near-field dead-zone blanking,
        // occlusion detection, and specular reflector signature verification!
        if let reflector = regressionState?.reflectorBaseline {
            let gated = LALinearRegressionWaveSensor.evaluateGatedReflectorMeasurement(
                rxSamples: samples,
                txSamples: txSamples,
                sampleRate: sampleRate,
                reflectorBaseline: reflector,
                regressionFit: regFit,
                ambientTempC: referenceAirTempC
            )
            if gated.status == .verifiedReflectorMatch, let outcome = gated.measurement {
                return LAAcousticDistanceAndTempReading(
                    distanceMM: outcome.acousticDistanceMM,
                    distanceUncertaintyMM: outcome.distanceUncertaintyMM,
                    estimatedLiquidTempC: nil,
                    estimatedLiquidTempUncertaintyC: nil,
                    temperatureStatus: .unavailable,
                    isValidatedLiquidTempEstimator: false,
                    isAirPathOnly: true,
                    airPathAcousticTempC: outcome.airPathTempGatePassed ? outcome.airPathAcousticTempC : nil,
                    provenanceLabel: "\(gated.reason) • \(outcome.provenanceLabel)"
                )
            } else {
                // Fail closed on shadowing/occlusion or foreign object signature mismatch — never leak 5 mm or 140 mm!
                return LAAcousticDistanceAndTempReading(
                    distanceMM: 0,
                    distanceUncertaintyMM: 0,
                    estimatedLiquidTempC: nil,
                    estimatedLiquidTempUncertaintyC: nil,
                    temperatureStatus: .unavailable,
                    isValidatedLiquidTempEstimator: false,
                    isAirPathOnly: true,
                    airPathAcousticTempC: nil,
                    provenanceLabel: gated.reason
                )
            }
        }

        let candidates = LALinearRegressionWaveSensor.detectSubSampleEchoCandidates(
            rxSamples: samples,
            txSamples: txSamples,
            sampleRate: sampleRate
        )
        if let outcome = LALinearRegressionWaveSensor.evaluateWaveMeasurement(
            candidates: candidates,
            regressionFit: regFit,
            expectedDistanceMM: expectedD,
            referenceAirTempC: referenceAirTempC
        ) {
            return LAAcousticDistanceAndTempReading(
                distanceMM: outcome.acousticDistanceMM,
                distanceUncertaintyMM: outcome.distanceUncertaintyMM,
                estimatedLiquidTempC: nil,
                estimatedLiquidTempUncertaintyC: nil,
                temperatureStatus: .unavailable,
                isValidatedLiquidTempEstimator: false,
                isAirPathOnly: true,
                airPathAcousticTempC: outcome.airPathTempGatePassed ? outcome.airPathAcousticTempC : nil,
                provenanceLabel: outcome.provenanceLabel
            )
        }

        // Fallback if synthetic pulse is shorter than matched-filter window: direct-to-echo sub-sample search.
        var directIdx = 0
        var directAmp: Float = 0
        for i in 0..<samples.count {
            let a = abs(samples[i])
            if a > directAmp { directAmp = a; directIdx = i }
        }
        let minOffset = max(12, Int((0.0003 * sampleRate).rounded()))
        let maxOffset = min(samples.count - 1 - directIdx, Int((0.0080 * sampleRate).rounded()))
        var echoOffset = minOffset
        var echoAmp: Float = 0
        if maxOffset > minOffset {
            for off in minOffset...maxOffset {
                let a = abs(samples[directIdx + off])
                if a > echoAmp { echoAmp = a; echoOffset = off }
            }
        }
        let tofMs = Double(echoOffset) * 1_000.0 / sampleRate
        let measuredDistMM = max(5.0, LALinearRegressionWaveSensor.distanceFromTemperature(echoTimeMS: tofMs, airTempC: referenceAirTempC))
        let solvedAirT = expectedD.flatMap { LALinearRegressionWaveSensor.airTempFromKnownDistance(echoTimeMS: tofMs, knownDistanceMM: $0) }

        return LAAcousticDistanceAndTempReading(
            distanceMM: measuredDistMM,
            distanceUncertaintyMM: max(1.2, measuredDistMM * 0.02),
            estimatedLiquidTempC: nil,
            estimatedLiquidTempUncertaintyC: nil,
            temperatureStatus: .unavailable,
            isValidatedLiquidTempEstimator: false,
            isAirPathOnly: true,
            airPathAcousticTempC: solvedAirT,
            provenanceLabel: String(format: "Standalone Acoustic Ping (TOF %.3f ms • Air-Path Only)", tofMs)
        )
    }
}

// MARK: - 2. Persisted Consumer "My Liquid Library" Store (Auto-Saves Acoustic Signature + 3D Molecule)

public struct LAUserLibraryEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public var displayName: String
    public var formula: String
    public var canonicalTargetID: String?
    public var molecule3DRawValue: String
    public var dominantPeakHz: Double
    public var spectralCentroidHz: Double
    public var decayDBPerSec: Double
    public var highFreqScatterDB: Double
    public var subBandShapeDB: [Double]
    public var acousticDistanceMM: Double?
    public var liquidTempC: Double?
    public var temperatureStatusRaw: String
    public var assignedNoteDisplay: String?
    public var noteFrequenciesHz: [Double]
    public var wavFileName: String?
    public var rawWavSHA256: String?
    public var sourceStatusLabel: String

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        displayName: String,
        formula: String,
        canonicalTargetID: String? = nil,
        molecule3DKind: LAMolecule3DKind,
        dominantPeakHz: Double,
        spectralCentroidHz: Double = 0.0,
        decayDBPerSec: Double,
        highFreqScatterDB: Double = 0.0,
        subBandShapeDB: [Double] = [],
        acousticDistanceMM: Double? = nil,
        liquidTempC: Double? = nil,
        temperatureStatus: LALiquidTemperatureStatus = .unavailable,
        assignedNoteDisplay: String? = nil,
        noteFrequenciesHz: [Double] = [],
        wavFileName: String? = nil,
        rawWavSHA256: String? = nil,
        sourceStatusLabel: String = "User-Added (User Discretion)"
    ) {
        self.id = id
        self.createdAt = createdAt
        self.displayName = displayName
        self.formula = formula
        self.canonicalTargetID = canonicalTargetID
        self.molecule3DRawValue = molecule3DKind.rawValue
        self.dominantPeakHz = dominantPeakHz
        self.spectralCentroidHz = spectralCentroidHz
        self.decayDBPerSec = decayDBPerSec
        self.highFreqScatterDB = highFreqScatterDB
        self.subBandShapeDB = subBandShapeDB
        self.acousticDistanceMM = acousticDistanceMM
        self.liquidTempC = liquidTempC
        self.temperatureStatusRaw = temperatureStatus.rawValue
        self.assignedNoteDisplay = assignedNoteDisplay
        self.noteFrequenciesHz = noteFrequenciesHz
        self.wavFileName = wavFileName
        self.rawWavSHA256 = rawWavSHA256
        self.sourceStatusLabel = sourceStatusLabel
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.createdAt = try c.decode(Date.self, forKey: .createdAt)
        self.displayName = try c.decode(String.self, forKey: .displayName)
        self.formula = try c.decode(String.self, forKey: .formula)
        self.canonicalTargetID = try c.decodeIfPresent(String.self, forKey: .canonicalTargetID)
        self.molecule3DRawValue = try c.decode(String.self, forKey: .molecule3DRawValue)
        self.dominantPeakHz = try c.decode(Double.self, forKey: .dominantPeakHz)
        self.spectralCentroidHz = try c.decodeIfPresent(Double.self, forKey: .spectralCentroidHz) ?? 0.0
        self.decayDBPerSec = try c.decode(Double.self, forKey: .decayDBPerSec)
        self.highFreqScatterDB = try c.decodeIfPresent(Double.self, forKey: .highFreqScatterDB) ?? 0.0
        self.subBandShapeDB = try c.decodeIfPresent([Double].self, forKey: .subBandShapeDB) ?? []
        self.acousticDistanceMM = try c.decodeIfPresent(Double.self, forKey: .acousticDistanceMM)
        self.liquidTempC = try c.decodeIfPresent(Double.self, forKey: .liquidTempC)
        self.temperatureStatusRaw = try c.decodeIfPresent(String.self, forKey: .temperatureStatusRaw) ?? LALiquidTemperatureStatus.unavailable.rawValue
        self.assignedNoteDisplay = try c.decodeIfPresent(String.self, forKey: .assignedNoteDisplay)
        self.noteFrequenciesHz = try c.decodeIfPresent([Double].self, forKey: .noteFrequenciesHz) ?? []
        self.wavFileName = try c.decodeIfPresent(String.self, forKey: .wavFileName)
        self.rawWavSHA256 = try c.decodeIfPresent(String.self, forKey: .rawWavSHA256)
        self.sourceStatusLabel = try c.decodeIfPresent(String.self, forKey: .sourceStatusLabel) ?? "User-Added (User Discretion)"
    }

    public var molecule3D: LAMolecule3DKind {
        LAMolecule3DKind(rawValue: molecule3DRawValue)
            ?? LAMolecule3DKind.resolve(title: displayName, formula: formula)
    }
}

/// Self-contained acoustic matcher for user-saved `My Liquid Library` entries (completely independent of
/// frozen B1 `CanonicalReferenceRegistry` and frozen `CompilerValidationPolicy`).
public struct LAUserLibraryMatchResult: Equatable, Sendable {
    public let entry: LAUserLibraryEntry
    public let normalizedDistance: Double
}

public enum LAUserLibraryMatcher {
    public static let defaultMaxNormalizedDistance: Double = 1.45

    public static func normalizedDistance(
        peakHz: Double,
        centroidHz: Double,
        decayDBPerSec: Double,
        highFreqScatterDB: Double,
        subBandShapeDB: [Double],
        against entry: LAUserLibraryEntry
    ) -> Double {
        var sqTerms: [Double] = []

        if entry.dominantPeakHz > 50, peakHz > 50 {
            let relPeak = abs(peakHz - entry.dominantPeakHz) / max(200.0, entry.dominantPeakHz)
            sqTerms.append(pow(relPeak / 0.08, 2))
        }
        if entry.spectralCentroidHz > 50, centroidHz > 50 {
            let relCent = abs(centroidHz - entry.spectralCentroidHz) / max(200.0, entry.spectralCentroidHz)
            sqTerms.append(pow(relCent / 0.10, 2))
        }
        if entry.decayDBPerSec > 50, decayDBPerSec > 50 {
            let relDecay = abs(decayDBPerSec - entry.decayDBPerSec) / max(400.0, entry.decayDBPerSec)
            sqTerms.append(pow(relDecay / 0.22, 2))
        }
        if entry.highFreqScatterDB.isFinite, highFreqScatterDB.isFinite,
           (abs(entry.highFreqScatterDB) > 0.001 || abs(highFreqScatterDB) > 0.001) {
            sqTerms.append(pow(abs(highFreqScatterDB - entry.highFreqScatterDB) / 4.5, 2))
        }
        let sharedBands = min(subBandShapeDB.count, entry.subBandShapeDB.count)
        if sharedBands >= 3 {
            var bandSqSum = 0.0
            for i in 0..<sharedBands {
                let diff = subBandShapeDB[i] - entry.subBandShapeDB[i]
                bandSqSum += diff * diff
            }
            let rmse = sqrt(bandSqSum / Double(sharedBands))
            sqTerms.append(pow(rmse / 3.8, 2))
        }

        guard !sqTerms.isEmpty else { return .infinity }
        return sqrt(sqTerms.reduce(0.0, +) / Double(sqTerms.count))
    }

    public static func match(
        peakHz: Double,
        centroidHz: Double,
        decayDBPerSec: Double,
        highFreqScatterDB: Double,
        subBandShapeDB: [Double],
        entries: [LAUserLibraryEntry],
        maxDistance: Double = defaultMaxNormalizedDistance
    ) -> LAUserLibraryMatchResult? {
        var best: LAUserLibraryMatchResult? = nil
        for entry in entries {
            let d = normalizedDistance(
                peakHz: peakHz,
                centroidHz: centroidHz,
                decayDBPerSec: decayDBPerSec,
                highFreqScatterDB: highFreqScatterDB,
                subBandShapeDB: subBandShapeDB,
                against: entry
            )
            if d.isFinite, d <= maxDistance {
                if best == nil || d < best!.normalizedDistance {
                    best = LAUserLibraryMatchResult(entry: entry, normalizedDistance: d)
                }
            }
        }
        return best
    }
}

public final class LAUserLibraryStore: @unchecked Sendable {
    private let lock = NSLock()
    public let directoryURL: URL
    private let jsonURL: URL
    private let audioDirURL: URL

    public static func isPlaceholderJunkName(_ name: String) -> Bool {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return key.isEmpty
            || key == "custom liquid"
            || key == "unknown"
            || key == "unknown liquid"
            || key == "liquid"
            || key == "provisional"
    }

    /// Peak-normalizes raw microphone samples to -2 dBFS (0.78) strictly for audible speaker playback
    /// without ever modifying stored DSP features or raw capture SHA-256 provenance.
    public static func normalizeSamplesForAudiblePlayback(_ samples: [Float], targetPeak: Float = 0.78) -> [Float] {
        guard !samples.isEmpty else { return [] }
        var maxAmp: Float = 0
        for s in samples {
            let a = abs(s)
            if a.isFinite && a > maxAmp { maxAmp = a }
        }
        guard maxAmp > 1e-6 else { return samples }
        let gain = min(40.0, targetPeak / maxAmp)
        return samples.map { max(-0.98, min(0.98, $0 * gain)) }
    }

    public init(directoryURL: URL? = nil) {
        let base = directoryURL ?? {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            return docs.appendingPathComponent("UnifiedBrain", isDirectory: true)
        }()
        self.directoryURL = base
        self.jsonURL = base.appendingPathComponent("my_liquid_library.json")
        self.audioDirURL = base.appendingPathComponent("library_audio", isDirectory: true)
    }

    public func loadAll() -> [LAUserLibraryEntry] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: jsonURL) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let decoded = (try? dec.decode([LAUserLibraryEntry].self, from: data)) ?? []
        let cleaned = decoded.filter { !Self.isPlaceholderJunkName($0.displayName) }
        if cleaned.count != decoded.count {
            persistUnlocked(cleaned)
        }
        return cleaned
    }

    @discardableResult
    public func upsert(_ entry: LAUserLibraryEntry, wavData: Data? = nil) -> LAUserLibraryEntry {
        lock.lock()
        defer { lock.unlock() }
        guard !Self.isPlaceholderJunkName(entry.displayName) else {
            return entry
        }
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        var finalEntry = entry
        if let wavData, !wavData.isEmpty {
            try? FileManager.default.createDirectory(at: audioDirURL, withIntermediateDirectories: true)
            let fileName = "lib_\(entry.id.uuidString).wav"
            let targetURL = audioDirURL.appendingPathComponent(fileName)
            if (try? wavData.write(to: targetURL, options: .atomic)) != nil {
                finalEntry.wavFileName = fileName
            }
        }
        var current = (try? Data(contentsOf: jsonURL)).flatMap { data -> [LAUserLibraryEntry]? in
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            return try? dec.decode([LAUserLibraryEntry].self, from: data)
        } ?? []
        let key = finalEntry.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        current.removeAll { $0.id == finalEntry.id || $0.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key }
        current.insert(finalEntry, at: 0)
        persistUnlocked(current)
        return finalEntry
    }

    public func delete(id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        var current = (try? Data(contentsOf: jsonURL)).flatMap { data -> [LAUserLibraryEntry]? in
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            return try? dec.decode([LAUserLibraryEntry].self, from: data)
        } ?? []
        if let victim = current.first(where: { $0.id == id }), let wav = victim.wavFileName {
            try? FileManager.default.removeItem(at: audioDirURL.appendingPathComponent(wav))
        }
        current.removeAll { $0.id == id }
        persistUnlocked(current)
    }

    public func wavURL(for entry: LAUserLibraryEntry) -> URL? {
        guard let name = entry.wavFileName else { return nil }
        let url = audioDirURL.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func persistUnlocked(_ entries: [LAUserLibraryEntry]) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(entries) {
            try? data.write(to: jsonURL, options: .atomic)
        }
    }
}

// MARK: - 3. Dedicated "My Liquid Library" View (Top Library Tab — Distinct from Bottom Compare Tab)

public struct LAMyLiquidLibraryView: View {
    @ObservedObject var coordinator: ConsumerScanCoordinator
    let userLibraryStore: LAUserLibraryStore
    let onRefreshCount: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var userEntries: [LAUserLibraryEntry] = []
    @State private var selected3DMolecule: LAMolecule3DKind?
    @State private var activeAudioPlayer: AVAudioPlayer?
    @State private var playingLabel: String?

    private let noteLibrary = LAExistingMolecularNoteLibraryAdapter()

    public init(
        coordinator: ConsumerScanCoordinator,
        userLibraryStore: LAUserLibraryStore,
        onRefreshCount: @escaping () -> Void = {}
    ) {
        self.coordinator = coordinator
        self.userLibraryStore = userLibraryStore
        self.onRefreshCount = onRefreshCount
    }

    private var activeValidatedCompilerSignatures: [AcousticSignature] {
        coordinator.compilerSignatures.filter { $0.status == .validated && $0.isActive }
    }

    public var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.03, green: 0.07, blue: 0.17),
                    Color(red: 0.05, green: 0.12, blue: 0.27),
                    Color(red: 0.02, green: 0.05, blue: 0.12)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                // Header
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("My Liquid Library")
                            .font(.title2.weight(.heavy))
                            .foregroundStyle(.white)
                        Text("Saved acoustic signatures, 3D molecules & molecular notes")
                            .font(.caption)
                            .foregroundStyle(Color(red: 0.20, green: 0.82, blue: 0.98))
                    }
                    Spacer()
                    Button("Done") {
                        activeAudioPlayer?.stop()
                        dismiss()
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color(red: 0.20, green: 0.82, blue: 0.98)))
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 10)

                if let playing = playingLabel {
                    HStack(spacing: 8) {
                        Image(systemName: "speaker.wave.2.fill")
                            .foregroundStyle(Color(red: 0.20, green: 0.82, blue: 0.98))
                        Text(playing)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                        Spacer()
                        Button("Stop") {
                            activeAudioPlayer?.stop()
                            playingLabel = nil
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.orange)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.08))
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // Section 1: Saved & Trained on This iPhone
                        sectionHeader(
                            title: "Saved on This iPhone (\(userEntries.count + activeValidatedCompilerSignatures.count))",
                            subtitle: "Every saved chemical has its own 3D model & acoustic signature"
                        )

                        if userEntries.isEmpty && activeValidatedCompilerSignatures.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "tray")
                                    .font(.title2)
                                    .foregroundStyle(.white.opacity(0.5))
                                Text("No liquids saved in your personal Library yet")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.white)
                                Text("Scan any liquid on Analyze and tap \"Add to Library\" to automatically save its acoustic signature and 3D molecular model here.")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.72))
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(18)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(Color.white.opacity(0.05))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .stroke(Color.white.opacity(0.14), lineWidth: 1)
                                    )
                            )
                        } else {
                            // Validated Compiler Signatures
                            ForEach(activeValidatedCompilerSignatures) { sig in
                                let mol = LAMolecule3DKind.resolve(title: sig.displayLabel, formula: sig.chemicalRecordID)
                                validatedCompilerRow(sig: sig, molecule: mol)
                            }
                            // User-Added Library Entries
                            ForEach(userEntries) { entry in
                                savedUserEntryRow(entry: entry)
                            }
                        }

                        // Section 2: Built-In Molecular & Musical Note Reference Catalog
                        sectionHeader(
                            title: "Built-In Molecular & Note Catalog (\(LAMolecule3DKind.chemicalCatalogCases.count))",
                            subtitle: "Authoritative 3D molecular structures & composition-linked notes"
                        )

                        ForEach(LAMolecule3DKind.chemicalCatalogCases) { mol in
                            catalogReferenceRow(molecule: mol)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                }
            }
        }
        .onAppear {
            userEntries = userLibraryStore.loadAll()
        }
        .sheet(item: $selected3DMolecule) { mol in
            LAMolecular3DViewerSheet(initialMolecule: mol)
        }
    }

    private func sectionHeader(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.68))
        }
        .padding(.top, 6)
    }

    private func validatedCompilerRow(sig: AcousticSignature, molecule: LAMolecule3DKind) -> some View {
        let noteDesc: LAExistingNoteDescriptor? = {
            if case .found(let d) = noteLibrary.lookupNote(forCompositionKey: sig.chemicalRecordID) { return d }
            if case .found(let d) = noteLibrary.lookupNote(forCompositionKey: molecule.canonicalReferenceID) { return d }
            return nil
        }()

        return HStack(spacing: 12) {
            LAMolecular3DSceneView(molecule: molecule, allowsCameraControl: false)
                .frame(width: 68, height: 68)
                .onTapGesture { selected3DMolecule = molecule }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(sig.displayLabel)
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(.white)
                    Text("VALIDATED")
                        .font(.system(size: 9, weight: .black))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color(red: 0.16, green: 0.88, blue: 0.52)))
                }
                Text("\(molecule.rawValue) • \(sig.trainingSampleCount) training scans • Acoustic Signature Active")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.75))

                HStack(spacing: 8) {
                    if let note = noteDesc {
                        smallActionPill(title: "Note: \(note.displayNoteName)", icon: "music.note", tint: Color(red: 0.62, green: 0.42, blue: 1.0)) {
                            playFrequencies(note.baseFrequenciesHz, label: "\(sig.displayLabel) (\(note.displayNoteName))")
                        }
                    }
                    smallActionPill(title: "3D View", icon: "cube.transparent", tint: Color(red: 0.20, green: 0.82, blue: 0.98)) {
                        selected3DMolecule = molecule
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(red: 0.06, green: 0.16, blue: 0.28).opacity(0.9))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color(red: 0.16, green: 0.88, blue: 0.52).opacity(0.5), lineWidth: 1.1)
                )
        )
    }

    private func savedUserEntryRow(entry: LAUserLibraryEntry) -> some View {
        let mol = entry.molecule3D
        let wavURL = userLibraryStore.wavURL(for: entry)

        return HStack(spacing: 12) {
            LAMolecular3DSceneView(molecule: mol, allowsCameraControl: false)
                .frame(width: 68, height: 68)
                .onTapGesture { selected3DMolecule = mol }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(entry.displayName)
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(entry.formula)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color(red: 0.20, green: 0.82, blue: 0.98))
                    Spacer()
                    Button {
                        userLibraryStore.delete(id: entry.id)
                        userEntries = userLibraryStore.loadAll()
                        onRefreshCount()
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                            .foregroundStyle(.red.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                }

                Text(String(
                    format: "Signature Saved ✓ • Peak %.0f Hz%@%@",
                    entry.dominantPeakHz,
                    entry.acousticDistanceMM.map { $0 > 0 ? String(format: " • %.1f mm", $0) : "" } ?? "",
                    entry.liquidTempC.map { String(format: " • %.1f °C", $0) } ?? ""
                ))
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.78))

                Text(entry.sourceStatusLabel)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(red: 0.16, green: 0.88, blue: 0.52))

                HStack(spacing: 6) {
                    if let url = wavURL {
                        smallActionPill(title: "Acoustic ✓", icon: "waveform", tint: Color(red: 0.18, green: 0.68, blue: 0.98)) {
                            playWAV(url: url, label: "\(entry.displayName) Acoustic Sound")
                        }
                    } else {
                        smallActionPill(title: "Acoustic —", icon: "waveform", tint: .gray) {}
                    }
                    if !entry.noteFrequenciesHz.isEmpty {
                        smallActionPill(title: "Note: \(entry.assignedNoteDisplay ?? "Play")", icon: "music.note", tint: Color(red: 0.62, green: 0.42, blue: 1.0)) {
                            playFrequencies(entry.noteFrequenciesHz, label: "\(entry.displayName) Musical Note")
                        }
                    } else if case .found(let desc) = noteLibrary.lookupNote(forCompositionKey: mol.canonicalReferenceID) {
                        smallActionPill(title: "Note: \(desc.displayNoteName)", icon: "music.note", tint: Color(red: 0.62, green: 0.42, blue: 1.0)) {
                            playFrequencies(desc.baseFrequenciesHz, label: "\(entry.displayName) Musical Note")
                        }
                    } else {
                        smallActionPill(title: "Note Pending", icon: "music.note", tint: .gray) {}
                    }
                    smallActionPill(title: "3D ✓", icon: "cube.transparent", tint: Color(red: 0.20, green: 0.82, blue: 0.98)) {
                        selected3DMolecule = mol
                    }
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(red: 0.06, green: 0.14, blue: 0.28).opacity(0.88))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color(red: 0.20, green: 0.82, blue: 0.98).opacity(0.45), lineWidth: 1.0)
                )
        )
    }

    private func catalogReferenceRow(molecule: LAMolecule3DKind) -> some View {
        let noteDesc: LAExistingNoteDescriptor? = {
            if case .found(let d) = noteLibrary.lookupNote(forCompositionKey: molecule.canonicalReferenceID) { return d }
            return nil
        }()
        let isSaved = userEntries.contains { $0.molecule3D == molecule }
            || activeValidatedCompilerSignatures.contains { LAMolecule3DKind.resolve(title: $0.displayLabel, formula: $0.chemicalRecordID) == molecule }

        return HStack(spacing: 12) {
            LAMolecular3DSceneView(molecule: molecule, allowsCameraControl: false)
                .frame(width: 56, height: 56)
                .onTapGesture { selected3DMolecule = molecule }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(molecule.displayName)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                    Text(molecule.rawValue)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color(red: 0.20, green: 0.82, blue: 0.98))
                    if isSaved {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption2)
                            .foregroundStyle(Color(red: 0.16, green: 0.88, blue: 0.52))
                    }
                }
                Text(molecule.geometrySummary)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if let note = noteDesc {
                        smallActionPill(title: "Note: \(note.displayNoteName)", icon: "music.note", tint: Color(red: 0.62, green: 0.42, blue: 1.0)) {
                            playFrequencies(note.baseFrequenciesHz, label: "\(molecule.displayName) (\(note.displayNoteName))")
                        }
                    }
                    smallActionPill(title: "3D Model", icon: "cube.transparent", tint: Color(red: 0.20, green: 0.82, blue: 0.98)) {
                        selected3DMolecule = molecule
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )
        )
    }

    private func smallActionPill(title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
                Text(title)
                    .font(.system(size: 10, weight: .bold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Capsule().fill(tint.opacity(0.32)))
            .overlay(Capsule().stroke(tint.opacity(0.75), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }

    private func activateSpeaker() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.overrideOutputAudioPort(.none)
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
        #endif
    }

    private func playWAV(url: URL, label: String) {
        activeAudioPlayer?.stop()
        activateSpeaker()
        if let player = try? AVAudioPlayer(contentsOf: url) {
            player.volume = 1.0
            player.prepareToPlay()
            player.play()
            activeAudioPlayer = player
            playingLabel = "Playing: \(label)"
        }
    }

    private func playFrequencies(_ freqs: [Double], label: String) {
        activeAudioPlayer?.stop()
        activateSpeaker()
        let wav = LAMusicalReplayRecognizer.synthesizeNotePlaybackWAV(frequenciesHz: freqs, timbre: .warmBell, durationSeconds: 2.0)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("LA_LibNote_\(UUID().uuidString).wav")
        if (try? wav.write(to: tmp, options: .atomic)) != nil,
           let player = try? AVAudioPlayer(contentsOf: tmp) {
            player.volume = 1.0
            player.prepareToPlay()
            player.play()
            activeAudioPlayer = player
            playingLabel = "Playing: \(label)"
        }
    }
}

// MARK: - 4. Strict Vetted Post-Scan Conversation ("May I see it?" -> "Can you identify the liquid?" -> Vetted-Only Save)

public enum LAUnknownGuidedStage: String, Equatable, Sendable {
    case askToSee = "ASK_TO_SEE"
    case askToIdentify = "ASK_TO_IDENTIFY"
    case confirmSaveVetted = "CONFIRM_SAVE_VETTED"
}

public enum LAVettingMethod: String, Equatable, Sendable {
    case acousticMatch = "Acoustic Match"
    case visualCamera = "Visual (Camera / Label)"
    case oralSpeech = "Oral (Voice)"
    case typedUser = "Typed Identification"
}

/// Deterministic, unit-testable state machine enforcing Gerald's exact guided protocol:
/// Unidentified -> "May I see it?" -> "Can you identify the liquid?" -> Vetted-Only Save (NEVER saves unknown!).
public struct LAUnknownLiquidConversationController: Equatable, Sendable {
    public private(set) var stage: LAUnknownGuidedStage
    public private(set) var vettedName: String?
    public private(set) var vettingMethod: LAVettingMethod?

    public init(isIdentified: Bool, identifiedTitle: String?) {
        if isIdentified, let t = identifiedTitle, !LAUserLibraryStore.isPlaceholderJunkName(t) {
            self.stage = .confirmSaveVetted
            self.vettedName = t
            self.vettingMethod = .acousticMatch
        } else {
            self.stage = .askToSee
            self.vettedName = nil
            self.vettingMethod = nil
        }
    }

    public var canSaveToLibrary: Bool {
        stage == .confirmSaveVetted
            && vettingMethod != nil
            && vettedName != nil
            && !LAUserLibraryStore.isPlaceholderJunkName(vettedName ?? "")
    }

    public var promptText: String {
        switch stage {
        case .askToSee:
            return "Liquid not identified. May I see it?"
        case .askToIdentify:
            return "Can you identify the liquid?"
        case .confirmSaveVetted:
            let name = vettedName ?? ""
            return "Liquid identified as \(name). Would you like to save \(name) to your library?"
        }
    }

    public mutating func skipVisualOrNoLabelFound() {
        guard stage == .askToSee else { return }
        stage = .askToIdentify
    }

    @discardableResult
    public mutating func submitVettedIdentification(name: String, method: LAVettingMethod) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !LAUserLibraryStore.isPlaceholderJunkName(clean) else {
            return false
        }
        vettedName = clean
        vettingMethod = method
        stage = .confirmSaveVetted
        return true
    }

    public mutating func resetToIdentify() {
        vettedName = nil
        vettingMethod = nil
        stage = .askToIdentify
    }
}

public enum LAPostScanActionChoice: Equatable, Sendable {
    case saveToLibrary(name: String, molecule: LAMolecule3DKind)
    case trainApp20x(suggestedName: String?)
    case rejectScan
    case viewTechnicalReport
    case closeOnly
}

public struct LAPostScanGuidedSheet: View {
    public let scanItem: ConsumerScanItem
    public let isIdentified: Bool
    public let identifiedTitle: String
    public let identifiedFormula: String
    public let autoDistanceAndTemp: LAAcousticDistanceAndTempReading
    public let initialSuggestedName: String
    public let measuredWAVURL: URL?
    public let authoritativeNote: LANoteLinkRecord?
    public let onSpeakAnnouncement: (String) -> Void
    public let onStopAnnouncement: () -> Void
    public let onChoice: (LAPostScanActionChoice) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var conversation: LAUnknownLiquidConversationController
    @State private var nameInput: String
    @State private var showCameraScanner: Bool = false
    @State private var isListeningVoice: Bool = false
    @State private var helperBanner: String?
    @State private var audioPlayer: AVAudioPlayer?
    @State private var show3DFullSheet: Bool = false
    @State private var didAnnounce: Bool = false

    private let quickPicks: [LAMolecule3DKind] = [
        .water, .hydrogenPeroxide, .oil, .vinegar, .saline, .milk, .coffee, .sucrose, .alcohol
    ]

    public init(
        scanItem: ConsumerScanItem,
        isIdentified: Bool,
        identifiedTitle: String,
        identifiedFormula: String,
        autoDistanceAndTemp: LAAcousticDistanceAndTempReading,
        initialSuggestedName: String,
        measuredWAVURL: URL?,
        authoritativeNote: LANoteLinkRecord?,
        onSpeakAnnouncement: @escaping (String) -> Void = { _ in },
        onStopAnnouncement: @escaping () -> Void = {},
        onChoice: @escaping (LAPostScanActionChoice) -> Void
    ) {
        self.scanItem = scanItem
        self.isIdentified = isIdentified
        self.identifiedTitle = identifiedTitle
        self.identifiedFormula = identifiedFormula
        self.autoDistanceAndTemp = autoDistanceAndTemp
        self.initialSuggestedName = initialSuggestedName
        self.measuredWAVURL = measuredWAVURL
        self.authoritativeNote = authoritativeNote
        self.onSpeakAnnouncement = onSpeakAnnouncement
        self.onStopAnnouncement = onStopAnnouncement
        self.onChoice = onChoice
        self._conversation = State(initialValue: LAUnknownLiquidConversationController(isIdentified: isIdentified, identifiedTitle: identifiedTitle))
        self._nameInput = State(initialValue: isIdentified ? identifiedTitle : initialSuggestedName)
    }

    public static func spokenAnnouncementText(isIdentified: Bool, identifiedTitle: String, distanceMM: Double) -> String {
        if isIdentified, !LAUserLibraryStore.isPlaceholderJunkName(identifiedTitle) {
            if distanceMM > 0 {
                return String(format: "Liquid identified: %@. Acoustic distance %.0f millimeters. Would you like to save it to your library?", identifiedTitle, distanceMM)
            }
            return "Liquid identified: \(identifiedTitle). Would you like to save it to your library?"
        }
        return "Liquid not identified. May I see it?"
    }

    private var previewMolecule: LAMolecule3DKind {
        if let vetted = conversation.vettedName, !vetted.isEmpty {
            return LAMolecule3DKind.resolve(title: vetted, formula: isIdentified ? identifiedFormula : nil)
        }
        let trimmed = nameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return LAMolecule3DKind.resolve(title: trimmed, formula: isIdentified ? identifiedFormula : nil)
        }
        return isIdentified
            ? LAMolecule3DKind.resolve(title: identifiedTitle, formula: identifiedFormula)
            : .unknown
    }

    public var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.03, green: 0.07, blue: 0.17),
                    Color(red: 0.05, green: 0.12, blue: 0.27),
                    Color(red: 0.02, green: 0.05, blue: 0.12)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 14) {
                    // Top header bar
                    HStack {
                        Label(
                            conversation.canSaveToLibrary ? "Liquid Identified" : "Liquid Not Identified",
                            systemImage: conversation.canSaveToLibrary ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
                        )
                        .font(.title3.weight(.heavy))
                        .foregroundStyle(conversation.canSaveToLibrary ? Color(red: 0.16, green: 0.88, blue: 0.52) : Color(red: 0.98, green: 0.62, blue: 0.22))
                        Spacer()
                        Button {
                            onSpeakAnnouncement(conversation.promptText)
                        } label: {
                            Image(systemName: "speaker.wave.2.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(8)
                                .background(Circle().fill(Color.white.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        Button("Close") {
                            audioPlayer?.stop()
                            onStopAnnouncement()
                            onChoice(.closeOnly)
                            dismiss()
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                    }

                    // Live 3D Molecule + Auto Distance & Thermometer Summary Card
                    HStack(spacing: 12) {
                        LAMolecular3DSceneView(molecule: previewMolecule, allowsCameraControl: false)
                            .frame(width: 96, height: 96)
                            .onTapGesture { show3DFullSheet = true }

                        VStack(alignment: .leading, spacing: 5) {
                            Text(conversation.vettedName ?? "Liquid Not Identified")
                                .font(.headline.weight(.heavy))
                                .foregroundStyle(.white)
                            if let method = conversation.vettingMethod {
                                Text("Vetted via: \(method.rawValue)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(Color(red: 0.16, green: 0.88, blue: 0.52))
                            } else {
                                Text("Cannot save to Library until identified")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.orange)
                            }

                            Divider().background(Color.white.opacity(0.15))

                            Label(
                                autoDistanceAndTemp.distanceMM > 0
                                    ? String(format: "Acoustic Distance: %.1f mm (±%.1f mm)", autoDistanceAndTemp.distanceMM, autoDistanceAndTemp.distanceUncertaintyMM)
                                    : "Acoustic Distance: Pending",
                                systemImage: "ruler"
                            )
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))

                            Label(temperatureSummaryText, systemImage: "thermometer.medium")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(autoDistanceAndTemp.temperatureStatus == .unavailable ? .orange : Color(red: 0.16, green: 0.88, blue: 0.52))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .stroke(Color(red: 0.20, green: 0.82, blue: 0.98).opacity(0.45), lineWidth: 1.1)
                            )
                    )

                    // Sound Explore Row
                    HStack(spacing: 10) {
                        Button {
                            playMeasuredSound()
                        } label: {
                            Label("Hear Acoustic Sound", systemImage: "waveform")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(red: 0.12, green: 0.36, blue: 0.66)))
                        }
                        .buttonStyle(.plain)
                        .disabled(measuredWAVURL == nil)
                        .opacity(measuredWAVURL == nil ? 0.5 : 1.0)

                        Button {
                            playAuthoritativeOrCatalogNote()
                        } label: {
                            Label("Hear Musical Note", systemImage: "music.note")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(red: 0.34, green: 0.20, blue: 0.64)))
                        }
                        .buttonStyle(.plain)
                        .disabled(previewMolecule == .unknown && authoritativeNote == nil)
                        .opacity((previewMolecule == .unknown && authoritativeNote == nil) ? 0.5 : 1.0)
                    }

                    // STAGE-DRIVEN CONVERSATION CARD
                    VStack(alignment: .leading, spacing: 12) {
                        Text(conversation.promptText)
                            .font(.headline.weight(.heavy))
                            .foregroundStyle(.white)

                        switch conversation.stage {
                        case .askToSee:
                            Text("Step 1 of 2: Show the bottle label or barcode so Eyes can try to identify it.")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.78))

                            Button {
                                onStopAnnouncement()
                                showCameraScanner = true
                            } label: {
                                Label("Yes — Show Camera (Scan Label / Barcode)", systemImage: "camera.viewfinder")
                                    .font(.headline.weight(.heavy))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(red: 0.12, green: 0.52, blue: 0.88)))
                            }
                            .buttonStyle(.plain)

                            Button {
                                conversation.skipVisualOrNoLabelFound()
                                onSpeakAnnouncement(conversation.promptText)
                            } label: {
                                Label("No Label / Skip Camera → Identify Manually", systemImage: "arrow.right.circle.fill")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.12)))
                            }
                            .buttonStyle(.plain)

                        case .askToIdentify:
                            Text("Step 2 of 2: Speak or type the liquid name to vet it. Unknown liquids cannot be saved.")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.78))

                            HStack(spacing: 8) {
                                Button {
                                    captureVoiceName()
                                } label: {
                                    Label(isListeningVoice ? "Listening..." : "Speak Name", systemImage: "mic.fill")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 11)
                                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color(red: 0.36, green: 0.22, blue: 0.66)))
                                }
                                .buttonStyle(.plain)

                                Button {
                                    showCameraScanner = true
                                } label: {
                                    Label("Scan Label", systemImage: "barcode.viewfinder")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 11)
                                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color(red: 0.12, green: 0.42, blue: 0.68)))
                                }
                                .buttonStyle(.plain)
                            }

                            TextField("Type liquid name (e.g., Distilled Water, Hydrogen Peroxide)...", text: $nameInput)
                                .textFieldStyle(.plain)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color(red: 0.08, green: 0.12, blue: 0.20))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 11)
                                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.95)))

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(quickPicks) { mol in
                                        Button {
                                            nameInput = mol.displayName
                                            if conversation.submitVettedIdentification(name: mol.displayName, method: .typedUser) {
                                                onSpeakAnnouncement(conversation.promptText)
                                            }
                                        } label: {
                                            Text(mol.displayName)
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(Capsule().fill(Color.white.opacity(0.12)))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            Button {
                                if conversation.submitVettedIdentification(name: nameInput, method: .typedUser) {
                                    helperBanner = nil
                                    onSpeakAnnouncement(conversation.promptText)
                                } else {
                                    helperBanner = "Please enter a valid liquid name — unknown liquids cannot be saved."
                                }
                            } label: {
                                Label("Confirm Identification", systemImage: "checkmark.circle.fill")
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color(red: 0.14, green: 0.62, blue: 0.92)))
                            }
                            .buttonStyle(.plain)

                        case .confirmSaveVetted:
                            if let vetted = conversation.vettedName {
                                Text("Saves all 3 together in My Library: Acoustic Signature + Molecular Note + 3D \(previewMolecule.rawValue) Model.")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.82))

                                Button {
                                    audioPlayer?.stop()
                                    onStopAnnouncement()
                                    onChoice(.saveToLibrary(name: vetted, molecule: previewMolecule))
                                    dismiss()
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "plus.circle.fill")
                                            .font(.title3.weight(.bold))
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text("Yes — Save '\(vetted)' to My Library")
                                                .font(.headline.weight(.heavy))
                                            Text("Saves Acoustic Sound, Musical Note & 3D Model together")
                                                .font(.caption2)
                                                .opacity(0.9)
                                        }
                                        Spacer()
                                    }
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 13)
                                    .background(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .fill(LinearGradient(
                                                colors: [Color(red: 0.08, green: 0.78, blue: 0.44), Color(red: 0.04, green: 0.54, blue: 0.34)],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            ))
                                    )
                                }
                                .buttonStyle(.plain)

                                Button {
                                    audioPlayer?.stop()
                                    onStopAnnouncement()
                                    onChoice(.trainApp20x(suggestedName: vetted))
                                    dismiss()
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "graduationcap.fill")
                                            .font(.title3.weight(.bold))
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text("Train '\(vetted)' (20× Scientific Validation)")
                                                .font(.subheadline.weight(.heavy))
                                            Text("Capture 20 sweeps for full preregistered Compiler validation")
                                                .font(.caption2)
                                                .opacity(0.85)
                                        }
                                        Spacer()
                                    }
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                                    .background(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .fill(Color(red: 0.32, green: 0.20, blue: 0.62))
                                    )
                                }
                                .buttonStyle(.plain)

                                if !isIdentified {
                                    Button("Change Liquid Name") {
                                        conversation.resetToIdentify()
                                    }
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Color(red: 0.20, green: 0.82, blue: 0.98))
                                }
                            }
                        }

                        if let banner = helperBanner {
                            Text(banner)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color(red: 0.20, green: 0.82, blue: 0.98))
                        }
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.white.opacity(0.05))
                    )

                    // Always-available Reject / Discard & Full Report row
                    HStack(spacing: 10) {
                        Button {
                            audioPlayer?.stop()
                            onStopAnnouncement()
                            onChoice(.rejectScan)
                            dismiss()
                        } label: {
                            Label("Reject / Discard", systemImage: "xmark.circle.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(Color.red.opacity(0.28))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .stroke(Color.red.opacity(0.65), lineWidth: 1)
                                        )
                                )
                        }
                        .buttonStyle(.plain)

                        Button {
                            audioPlayer?.stop()
                            onStopAnnouncement()
                            onChoice(.viewTechnicalReport)
                            dismiss()
                        } label: {
                            Label("Full Report", systemImage: "doc.text.magnifyingglass")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(Color.white.opacity(0.10))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
        }
        .sheet(isPresented: $showCameraScanner) {
            LALabelAndBarcodeScannerSheet { result in
                let label = (result.suggestedLiquidHint ?? result.rawText).trimmingCharacters(in: .whitespacesAndNewlines)
                if !label.isEmpty, conversation.submitVettedIdentification(name: label, method: .visualCamera) {
                    nameInput = label
                    helperBanner = "Eyes read label: \"\(label)\""
                    onSpeakAnnouncement(conversation.promptText)
                } else {
                    conversation.skipVisualOrNoLabelFound()
                    helperBanner = "Label unreadable — can you identify the liquid?"
                    onSpeakAnnouncement(conversation.promptText)
                }
            }
        }
        .sheet(isPresented: $show3DFullSheet) {
            LAMolecular3DViewerSheet(initialMolecule: previewMolecule)
        }
        .onAppear {
            if !didAnnounce {
                didAnnounce = true
                let phrase = Self.spokenAnnouncementText(
                    isIdentified: isIdentified,
                    identifiedTitle: identifiedTitle,
                    distanceMM: autoDistanceAndTemp.distanceMM
                )
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                    onSpeakAnnouncement(phrase)
                }
            }
        }
        .onDisappear {
            audioPlayer?.stop()
            onStopAnnouncement()
        }
    }

    private var temperatureSummaryText: String {
        if let t = autoDistanceAndTemp.estimatedLiquidTempC, autoDistanceAndTemp.temperatureStatus != .unavailable {
            return String(format: "Liquid Temp: %.1f °C (%@)", t, autoDistanceAndTemp.temperatureStatus.rawValue)
        }
        if let airT = autoDistanceAndTemp.airPathAcousticTempC {
            return String(format: "Air-Path Acoustic: %.1f °C • Liquid Temp: Unavailable", airT)
        }
        return "Liquid Temp: Unavailable (Air-Path Only)"
    }

    private func captureVoiceName() {
        #if os(iOS)
        onStopAnnouncement()
        isListeningVoice = true
        Task { @MainActor in
            do {
                let spoken = try await LAAppleSpeechInput().transcribeOnce().trimmingCharacters(in: .whitespacesAndNewlines)
                if !spoken.isEmpty, conversation.submitVettedIdentification(name: spoken, method: .oralSpeech) {
                    nameInput = spoken
                    helperBanner = "Heard \"\(spoken)\""
                    onSpeakAnnouncement(conversation.promptText)
                } else {
                    helperBanner = "No speech detected — try typing or tapping a quick pick."
                }
            } catch {
                helperBanner = "Speech unavailable — type or tap a quick pick below."
            }
            isListeningVoice = false
        }
        #else
        helperBanner = "Voice capture requires iOS."
        #endif
    }

    private func playMeasuredSound() {
        guard let url = measuredWAVURL else {
            helperBanner = "No recorded acoustic waveform available for this scan."
            return
        }
        onStopAnnouncement()
        audioPlayer?.stop()
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.overrideOutputAudioPort(.none)
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
        #endif
        do {
            let p = try AVAudioPlayer(contentsOf: url)
            p.volume = 1.0
            p.prepareToPlay()
            p.play()
            audioPlayer = p
            helperBanner = "Playing recorded liquid acoustic sound..."
        } catch {
            helperBanner = "Unable to play acoustic sound: \(error.localizedDescription)"
        }
    }

    private func playAuthoritativeOrCatalogNote() {
        let freqs: [Double]
        if let note = authoritativeNote, !note.authoritativeFrequenciesHz.isEmpty {
            freqs = note.authoritativeFrequenciesHz
        } else {
            let adapter = LAExistingMolecularNoteLibraryAdapter()
            if case .found(let desc) = adapter.lookupNote(forCompositionKey: previewMolecule.canonicalReferenceID) {
                freqs = desc.baseFrequenciesHz
            } else {
                helperBanner = "Identify or name the liquid first to unlock its molecular note."
                return
            }
        }
        onStopAnnouncement()
        audioPlayer?.stop()
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.overrideOutputAudioPort(.none)
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
        #endif
        let wav = LAMusicalReplayRecognizer.synthesizeNotePlaybackWAV(frequenciesHz: freqs, timbre: .warmBell, durationSeconds: 2.2)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("LA_GuidedNote_\(UUID().uuidString).wav")
        if (try? wav.write(to: tmp, options: .atomic)) != nil,
           let p = try? AVAudioPlayer(contentsOf: tmp) {
            p.volume = 1.0
            p.prepareToPlay()
            p.play()
            audioPlayer = p
            helperBanner = "Playing molecular musical note..."
        }
    }
}

// MARK: - 5. Standalone Independent Acoustic Distance Sheet (Runs Without Scanning + Updates Home Panel)

public struct LAIndependentAcousticDistanceSheet: View {
    @ObservedObject var viewModel: LAUnifiedFrontPanelViewModel
    let onOpenFullCalibrationLab: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var isRunningPing: Bool = false
    @State private var referenceAirTempText: String = "21.0"
    @State private var knownDistanceText: String = "120.0"
    @State private var regressionState: LABenchRegressionStore.State = LABenchRegressionStore().load()
    @State private var statusText: String?
    private let regressionStore = LABenchRegressionStore()
    #if os(iOS)
    private let probe = IOSActiveAcousticProbe()
    #endif

    public init(
        viewModel: LAUnifiedFrontPanelViewModel,
        onOpenFullCalibrationLab: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.onOpenFullCalibrationLab = onOpenFullCalibrationLab
    }

    public var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.03, green: 0.07, blue: 0.17),
                    Color(red: 0.05, green: 0.12, blue: 0.27)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Acoustic Distance")
                            .font(.title3.weight(.heavy))
                            .foregroundStyle(.white)
                        Text("Runs independently or automatically with every scan")
                            .font(.caption)
                            .foregroundStyle(Color(red: 0.20, green: 0.82, blue: 0.98))
                    }
                    Spacer()
                    Button("Done") { dismiss() }
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color(red: 0.20, green: 0.82, blue: 0.98)))
                }

                // Live readout panel
                VStack(spacing: 8) {
                    if let d = viewModel.acousticDistanceAndTemp, d.distanceMM > 0 {
                        Text(String(format: "%.1f mm", d.distanceMM))
                            .font(.system(size: 42, weight: .heavy, design: .rounded))
                            .foregroundStyle(Color(red: 0.20, green: 0.82, blue: 0.98))
                        Text(String(format: "± %.1f mm • %@", d.distanceUncertaintyMM, d.provenanceLabel))
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.8))
                            .multilineTextAlignment(.center)
                    } else {
                        Text("Ready to Measure")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.white)
                        Text("Tap Measure Distance Now for a quick standalone acoustic ping without scanning a liquid.")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.75))
                            .multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(20)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(Color(red: 0.20, green: 0.82, blue: 0.98).opacity(0.45), lineWidth: 1)
                        )
                )

                HStack {
                    Text("Known Bench Distance (mm)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    TextField("120.0", text: $knownDistanceText)
                        .multilineTextAlignment(.trailing)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(width: 84)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.95)))
                }
                .padding(.horizontal, 4)

                HStack {
                    Text("Reference Room Temp (°C)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    TextField("21.0", text: $referenceAirTempText)
                        .multilineTextAlignment(.trailing)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(width: 84)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.95)))
                }
                .padding(.horizontal, 4)

                // Linear Regression Baseline Status + 1-Tap Anchor
                let fit = LALinearRegressionWaveSensor.fitLinearRegression(anchors: regressionState.anchors)
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Linear Regression Baseline: \(regressionState.anchors.count) anchor(s)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                        if let f = fit {
                            Text(String(format: "R² = %.3f • SE = ±%.1f mm • Latency = %.2f ms", f.rSquared, f.residualStdErrorMM, f.hardwareLatencyMS))
                                .font(.system(size: 10))
                                .foregroundStyle(Color(red: 0.16, green: 0.88, blue: 0.52))
                        } else {
                            Text("Tap 'Calibrate Anchor' at 1–2 known distances to lock wave regression")
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.65))
                        }
                    }
                    Spacer()
                    Button("Calibrate Anchor") {
                        runIndependentPing(recordAnchor: true)
                    }
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color(red: 0.34, green: 0.22, blue: 0.72)))
                    .disabled(isRunningPing)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))

                Button {
                    runIndependentPing(recordAnchor: false)
                } label: {
                    HStack(spacing: 10) {
                        if isRunningPing {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "ruler.fill")
                                .font(.title3.weight(.bold))
                        }
                        Text(isRunningPing ? "Measuring Acoustic Distance..." : "Measure Distance Now (Standalone)")
                            .font(.headline.weight(.heavy))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(LinearGradient(
                                colors: [Color(red: 0.14, green: 0.62, blue: 0.98), Color(red: 0.08, green: 0.40, blue: 0.78)],
                                startPoint: .leading,
                                endPoint: .trailing
                            ))
                    )
                }
                .buttonStyle(.plain)
                .disabled(isRunningPing)

                if let status = statusText {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.82))
                        .multilineTextAlignment(.center)
                }

                Button {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        onOpenFullCalibrationLab()
                    }
                } label: {
                    Label("Open Advanced Self-Measure Lab (Tester)", systemImage: "wrench.and.screwdriver")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color(red: 0.20, green: 0.82, blue: 0.98))
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)

                Spacer()
            }
            .padding(18)
        }
    }

    private func runIndependentPing(recordAnchor: Bool = false) {
        #if os(iOS)
        isRunningPing = true
        statusText = recordAnchor ? "Recording regression anchor ping..." : "Emitting matched-filter acoustic chirp..."
        let refT = Double(referenceAirTempText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 21.0
        let knownD = Double(knownDistanceText.trimmingCharacters(in: .whitespacesAndNewlines))
        let chirp = ProbeSignal.shortChirp()
        probe.capture(signal: chirp) { result in
            Task { @MainActor in
                switch result {
                case .success(let capture):
                    if recordAnchor, let kd = knownD, kd >= 20.0 {
                        let cAir = LALinearRegressionWaveSensor.speedOfSoundAirMPerS(tempC: refT)
                        let expectedT = (2.0 * kd) / cAir
                        let cands = LALinearRegressionWaveSensor.detectSubSampleEchoCandidates(
                            rxSamples: capture.samples,
                            txSamples: chirp.samples,
                            sampleRate: capture.sampleRate,
                            nearFieldDeadZoneMS: max(0.35, expectedT * 0.45),
                            hardTimeGateMS: (minMS: max(0.35, expectedT * 0.75), maxMS: expectedT * 1.35)
                        )
                        if let best = cands.first {
                            var updated = regressionStore.addAnchor(
                                LARegressionAnchorPoint(echoTimeMS: best.echoTimeMS, knownDistanceMM: kd, referenceAirTempC: refT)
                            )
                            let fitNow = LALinearRegressionWaveSensor.fitLinearRegression(anchors: updated.anchors, defaultAirTempC: refT)
                            updated.reflectorBaseline = LAReflectorBaselineSignature(
                                knownDistanceMM: kd,
                                referenceAirTempC: refT,
                                hardwareLatencyMS: fitNow?.hardwareLatencyMS ?? 0.0,
                                baselineEchoTimeMS: best.echoTimeMS,
                                baselineCorrelationScore: best.correlationScore,
                                baselineEchoAmplitudeRMS: best.echoAmplitudeRMS,
                                gateRelativeTolerance: 0.02,
                                nearFieldDeadZoneMS: max(0.35, expectedT * 0.45)
                            )
                            regressionStore.save(updated)
                            regressionState = updated
                        }
                    }
                    let reading = LAAcousticSensorAutoEstimator.analyzeStandalonePing(
                        samples: capture.samples,
                        sampleRate: capture.sampleRate,
                        referenceKnownDistanceMM: knownD,
                        referenceAirTempC: refT,
                        txSamples: chirp.samples,
                        regressionState: regressionState
                    )
                    let prior = viewModel.acousticDistanceAndTemp
                    let merged = LAAcousticDistanceAndTempReading(
                        distanceMM: reading.distanceMM,
                        distanceUncertaintyMM: reading.distanceUncertaintyMM,
                        estimatedLiquidTempC: prior?.estimatedLiquidTempC,
                        estimatedLiquidTempUncertaintyC: prior?.estimatedLiquidTempUncertaintyC,
                        temperatureStatus: prior?.temperatureStatus ?? .unavailable,
                        isValidatedLiquidTempEstimator: prior?.isValidatedLiquidTempEstimator ?? false,
                        isAirPathOnly: (prior?.estimatedLiquidTempC == nil),
                        airPathAcousticTempC: reading.airPathAcousticTempC,
                        provenanceLabel: reading.provenanceLabel
                    )
                    viewModel.acousticDistanceAndTemp = merged
                    viewModel.statusBanner = String(format: "Acoustic Distance: %.1f mm (±%.1f mm)", merged.distanceMM, merged.distanceUncertaintyMM)
                    statusText = recordAnchor
                        ? String(format: "Anchor saved at %.1f mm! Reading: %.1f mm (±%.1f mm)", knownD ?? 0, merged.distanceMM, merged.distanceUncertaintyMM)
                        : String(format: "Measured %.1f mm (±%.1f mm)%@", merged.distanceMM, merged.distanceUncertaintyMM, merged.airPathAcousticTempC.map { String(format: " • Air Temp %.1f °C", $0) } ?? "")
                case .failure(let err):
                    statusText = "Probe error: \(err.localizedDescription). Make sure Bluetooth audio is OFF and microphone access is allowed."
                }
                isRunningPing = false
            }
        }
        #else
        statusText = "Live acoustic ping requires iPhone speaker & microphone."
        #endif
    }
}
