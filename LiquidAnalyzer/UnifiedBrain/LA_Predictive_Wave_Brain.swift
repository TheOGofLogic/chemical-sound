import CryptoKit
import Foundation

// LA-WAVE-REGRESSION-TEST-001 | Standalone Predictive Wave Brain Orchestrator.
// Connects WAV ingestion, gain-invariant multiband + temporal feature extraction,
// thermal provenance resolution, regularized linear wave training/ranking,
// redundancy-guarded multiband scoring, consent-gated optical escalation,
// quarantined provisional label storage, and deterministic SHA-256 trace export/replay.
// Does NOT modify Builds 53–56, frozen chemical validation thresholds, M0/M2 peak detection,
// or AcousticCompilerStore.

public struct PredictiveWaveBrainConfig: Codable, Equatable, Sendable {
    public let configVersion: String
    public let expectedSampleRate: Double
    public let minimumSamples: Int
    public let minimumValidFeatures: Int
    public let maxAcceptedScore: Double
    public let minimumSeparationRatio: Double
    public let clipThreshold: Float
    public let minimumBandEnergyDB: Double

    public static let defaultEvaluation = PredictiveWaveBrainConfig(
        configVersion: "PWB-CFG-001",
        expectedSampleRate: 48_000.0,
        minimumSamples: 1_024,
        minimumValidFeatures: 4,
        maxAcceptedScore: 2.50,
        minimumSeparationRatio: 1.50,
        clipThreshold: 0.999,
        minimumBandEnergyDB: -75.0
    )

    public init(
        configVersion: String,
        expectedSampleRate: Double,
        minimumSamples: Int,
        minimumValidFeatures: Int,
        maxAcceptedScore: Double,
        minimumSeparationRatio: Double,
        clipThreshold: Float,
        minimumBandEnergyDB: Double
    ) {
        self.configVersion = configVersion
        self.expectedSampleRate = expectedSampleRate
        self.minimumSamples = minimumSamples
        self.minimumValidFeatures = minimumValidFeatures
        self.maxAcceptedScore = maxAcceptedScore
        self.minimumSeparationRatio = minimumSeparationRatio
        self.clipThreshold = clipThreshold
        self.minimumBandEnergyDB = minimumBandEnergyDB
    }
}

public enum WaveAudioIngestionError: Error, Equatable, Sendable, CustomStringConvertible {
    case emptyInput
    case invalidWAVHeader
    case truncatedData(expectedBytes: Int, actualBytes: Int)
    case unsupportedSampleRate(Double)
    case insufficientSamples(recorded: Int, required: Int)
    case nonFiniteSamples(count: Int)

    public var description: String {
        switch self {
        case .emptyInput: return "EMPTY_WAV_INPUT"
        case .invalidWAVHeader: return "INVALID_WAV_HEADER"
        case .truncatedData(let exp, let act): return "TRUNCATED_WAV_DATA(\(act)/\(exp))"
        case .unsupportedSampleRate(let sr): return "UNSUPPORTED_SAMPLE_RATE(\(Int(sr)))"
        case .insufficientSamples(let rec, let req): return "INSUFFICIENT_WAV_SAMPLES(\(rec)/\(req))"
        case .nonFiniteSamples(let c): return "NON_FINITE_SAMPLES(\(c))"
        }
    }
}

public struct IngestedWaveCapture: Codable, Equatable, Sendable {
    public let captureID: String
    public let setupID: String
    public let routeID: String
    public let sampleRate: Double
    public let sampleCount: Int
    public let rawSHA256: String
    public let samples: [Float]

    public init(
        captureID: String,
        setupID: String,
        routeID: String,
        sampleRate: Double,
        sampleCount: Int,
        rawSHA256: String,
        samples: [Float]
    ) {
        self.captureID = captureID
        self.setupID = setupID
        self.routeID = routeID
        self.sampleRate = sampleRate
        self.sampleCount = sampleCount
        self.rawSHA256 = rawSHA256
        self.samples = samples
    }
}

public enum WaveAudioIngestion {
    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func encodePCM16WAV(samples: [Float], sampleRate: Int = 48_000) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate: UInt32 = UInt32(sampleRate) * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign: UInt16 = numChannels * (bitsPerSample / 8)
        let dataSize: UInt32 = UInt32(samples.count * 2)
        let chunkSize: UInt32 = 36 + dataSize

        var data = Data(capacity: Int(44 + dataSize))
        func appendLE<T: FixedWidthInteger>(_ value: T) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        data.append("RIFF".data(using: .ascii)!)
        appendLE(chunkSize)
        data.append("WAVE".data(using: .ascii)!)
        data.append("fmt ".data(using: .ascii)!)
        appendLE(UInt32(16))
        appendLE(UInt16(1))
        appendLE(numChannels)
        appendLE(UInt32(sampleRate))
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bitsPerSample)
        data.append("data".data(using: .ascii)!)
        appendLE(dataSize)
        for s in samples {
            let clamped = s.isFinite ? max(-1.0, min(1.0, s)) : 0.0
            let int16 = Int16((clamped * 32767.0).rounded())
            appendLE(int16)
        }
        return data
    }

    public static func ingestWAV(
        data: Data,
        captureID: String,
        setupID: String,
        routeID: String,
        expectedSampleRate: Double = 48_000.0,
        minimumSamples: Int = 1_024
    ) -> Result<IngestedWaveCapture, WaveAudioIngestionError> {
        guard !data.isEmpty else { return .failure(.emptyInput) }
        guard data.count >= 44 else { return .failure(.invalidWAVHeader) }
        let riff = String(data: data.subdata(in: 0..<4), encoding: .ascii)
        let wave = String(data: data.subdata(in: 8..<12), encoding: .ascii)
        let fmt = String(data: data.subdata(in: 12..<16), encoding: .ascii)
        let dataTag = String(data: data.subdata(in: 36..<40), encoding: .ascii)
        guard riff == "RIFF", wave == "WAVE", fmt == "fmt ", dataTag == "data" else {
            return .failure(.invalidWAVHeader)
        }
        func readU16(_ offset: Int) -> UInt16 {
            UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
        }
        func readU32(_ offset: Int) -> UInt32 {
            UInt32(data[offset]) |
            (UInt32(data[offset + 1]) << 8) |
            (UInt32(data[offset + 2]) << 16) |
            (UInt32(data[offset + 3]) << 24)
        }
        let audioFmt = readU16(20)
        let channels = readU16(22)
        let sr = Double(readU32(24))
        let bits = readU16(34)
        let declaredBytes = Int(readU32(40))
        guard audioFmt == 1, channels == 1, bits == 16 else {
            return .failure(.invalidWAVHeader)
        }
        guard abs(sr - expectedSampleRate) < 1.0 else {
            return .failure(.unsupportedSampleRate(sr))
        }
        let availableBytes = data.count - 44
        guard availableBytes >= declaredBytes, declaredBytes % 2 == 0 else {
            return .failure(.truncatedData(expectedBytes: declaredBytes, actualBytes: availableBytes))
        }
        let sampleCount = declaredBytes / 2
        guard sampleCount >= minimumSamples else {
            return .failure(.insufficientSamples(recorded: sampleCount, required: minimumSamples))
        }
        var samples = [Float](repeating: 0, count: sampleCount)
        for i in 0..<sampleCount {
            let off = 44 + i * 2
            let raw = Int16(bitPattern: readU16(off))
            samples[i] = Float(Double(raw) / 32767.0)
        }
        return .success(IngestedWaveCapture(
            captureID: captureID,
            setupID: setupID,
            routeID: routeID,
            sampleRate: sr,
            sampleCount: sampleCount,
            rawSHA256: sha256Hex(data),
            samples: samples
        ))
    }

    public static func ingestFloatSamples(
        _ samples: [Float],
        sampleRate: Double,
        captureID: String,
        setupID: String,
        routeID: String,
        expectedSampleRate: Double = 48_000.0,
        minimumSamples: Int = 1_024
    ) -> Result<IngestedWaveCapture, WaveAudioIngestionError> {
        guard !samples.isEmpty else { return .failure(.emptyInput) }
        guard abs(sampleRate - expectedSampleRate) < 1.0 else {
            return .failure(.unsupportedSampleRate(sampleRate))
        }
        let nonFinite = samples.filter { !$0.isFinite }.count
        guard nonFinite == 0 else { return .failure(.nonFiniteSamples(count: nonFinite)) }
        guard samples.count >= minimumSamples else {
            return .failure(.insufficientSamples(recorded: samples.count, required: minimumSamples))
        }
        let wav = encodePCM16WAV(samples: samples, sampleRate: Int(sampleRate.rounded()))
        return .success(IngestedWaveCapture(
            captureID: captureID,
            setupID: setupID,
            routeID: routeID,
            sampleRate: sampleRate,
            sampleCount: samples.count,
            rawSHA256: sha256Hex(wav),
            samples: samples
        ))
    }
}

public struct ExtractedWaveFeatures: Codable, Equatable, Sendable {
    public let featureNames: [String]
    public let values: [Double]
    public let variances: [Double]
    public let validMask: [Bool]
    public let clippedSamples: Int
    public let totalRMSDB: Double
    public let dominantBandIndex: Int?
    public let qualityFlags: [String]

    public var isRejectedForQuality: Bool {
        clippedSamples > 0 || !qualityFlags.filter { $0.hasPrefix("REJECT_") }.isEmpty
    }
}

/// Deterministic fixed-band & temporal feature extractor (C02, C03).
/// Computes gain-invariant relative band log-energy ratios across preregistered bands:
///   - lowBandRatioDB  (300–1200 Hz)
///   - midBandRatioDB  (1200–3500 Hz)
///   - upperBandRatioDB (3500–8000 Hz)
///   - lowToUpperContrastDB (lowBand - upperBand)
///   - temporalDecayDBPerS (envelope decay rate across active halves)
public enum PredictiveWaveFeatureExtractor {
    public static let standardFeatureNames: [String] = [
        "lowBandRatioDB",
        "midBandRatioDB",
        "upperBandRatioDB",
        "lowToUpperContrastDB",
        "temporalDecayDBPerS"
    ]

    /// Goertzel DFT bin power normalized by N^2.
    public static func goertzelPower(samples: [Double], sampleRate: Double, freqHz: Double) -> Double {
        let n = samples.count
        guard n > 0, freqHz > 0, freqHz < sampleRate / 2.0 else { return 0.0 }
        let omega = 2.0 * Double.pi * freqHz / sampleRate
        let coeff = 2.0 * cos(omega)
        var sPrev = 0.0
        var sPrev2 = 0.0
        for x in samples {
            let s = x + coeff * sPrev - sPrev2
            sPrev2 = sPrev
            sPrev = s
        }
        let power = sPrev2 * sPrev2 + sPrev * sPrev - coeff * sPrev * sPrev2
        return max(0.0, power) / Double(n * n)
    }

    public static func extract(
        from capture: IngestedWaveCapture,
        config: PredictiveWaveBrainConfig = .defaultEvaluation
    ) -> ExtractedWaveFeatures {
        let n = capture.samples.count
        var flags: [String] = []
        let clipped = capture.samples.filter { !$0.isFinite || abs($0) >= config.clipThreshold }.count
        if clipped > 0 {
            flags.append("REJECT_CLIPPED_SAMPLES")
        }

        // Apply Hann window over the analysis slice (up to 4096 samples for deterministic speed).
        let useN = min(n, 4096)
        var rawSlice = [Double](repeating: 0, count: useN)
        var windowed = [Double](repeating: 0, count: useN)
        var sumSq = 0.0
        for i in 0..<useN {
            let v = Double(capture.samples[i])
            rawSlice[i] = v
            sumSq += v * v
            let w = 0.5 * (1.0 - cos(2.0 * Double.pi * Double(i) / Double(max(1, useN - 1))))
            windowed[i] = v * w
        }
        let rms = sqrt(sumSq / Double(max(1, useN)))
        let rmsDB = 20.0 * log10(max(rms, 1e-12))
        if rmsDB < config.minimumBandEnergyDB {
            flags.append("REJECT_BELOW_NOISE_FLOOR")
        }

        if clipped > 0 || rmsDB < config.minimumBandEnergyDB {
            return ExtractedWaveFeatures(
                featureNames: standardFeatureNames,
                values: [Double](repeating: 0.0, count: standardFeatureNames.count),
                variances: [Double](repeating: 1.0, count: standardFeatureNames.count),
                validMask: [Bool](repeating: false, count: standardFeatureNames.count),
                clippedSamples: clipped,
                totalRMSDB: rmsDB,
                dominantBandIndex: nil,
                qualityFlags: flags
            )
        }

        let lowFreqs: [Double] = [400, 550, 700, 850, 1000, 1150]
        let midFreqs: [Double] = [1400, 1750, 2100, 2500, 2900, 3300]
        let upperFreqs: [Double] = [3800, 4500, 5200, 6000, 6800, 7600]

        let lowE = lowFreqs.reduce(0.0) { $0 + goertzelPower(samples: windowed, sampleRate: capture.sampleRate, freqHz: $1) }
        let midE = midFreqs.reduce(0.0) { $0 + goertzelPower(samples: windowed, sampleRate: capture.sampleRate, freqHz: $1) }
        let upperE = upperFreqs.reduce(0.0) { $0 + goertzelPower(samples: windowed, sampleRate: capture.sampleRate, freqHz: $1) }
        let totalBandE = max(lowE + midE + upperE, 1e-18)

        let lowDB = 10.0 * log10(max(lowE, 1e-18))
        let midDB = 10.0 * log10(max(midE, 1e-18))
        let upperDB = 10.0 * log10(max(upperE, 1e-18))

        let lowValid = lowDB >= config.minimumBandEnergyDB
        let midValid = midDB >= config.minimumBandEnergyDB
        let upperValid = upperDB >= config.minimumBandEnergyDB

        // Gain-invariant ratios: dividing by totalBandE cancels linear gain scaling exactly (C03).
        let lowRatioDB = lowValid ? 10.0 * log10(max(lowE / totalBandE, 1e-12)) : 0.0
        let midRatioDB = midValid ? 10.0 * log10(max(midE / totalBandE, 1e-12)) : 0.0
        let upperRatioDB = upperValid ? 10.0 * log10(max(upperE / totalBandE, 1e-12)) : 0.0
        let contrastValid = lowValid && upperValid
        let contrastDB = contrastValid ? (lowRatioDB - upperRatioDB) : 0.0

        // Gain-invariant temporal decay slope (dB/s) comparing first half vs second half RMS.
        let half = useN / 2
        let firstE = rawSlice[0..<half].reduce(0.0) { $0 + $1 * $1 } / Double(max(1, half))
        let secondE = rawSlice[half..<useN].reduce(0.0) { $0 + $1 * $1 } / Double(max(1, useN - half))
        let dt = Double(half) / capture.sampleRate
        let decayValid = firstE > 1e-12 && secondE > 1e-12 && dt > 0
        let decaySlope = decayValid ? (10.0 * log10(firstE / secondE)) / dt : 0.0

        let bandEnergies = [lowE, midE, upperE]
        let domIdx = bandEnergies.enumerated().max(by: { $0.element < $1.element })?.offset

        if !lowValid { flags.append("LOW_BAND_MISSING") }
        if !midValid { flags.append("MID_BAND_MISSING") }
        if !upperValid { flags.append("UPPER_BAND_MISSING") }

        return ExtractedWaveFeatures(
            featureNames: standardFeatureNames,
            values: [lowRatioDB, midRatioDB, upperRatioDB, contrastDB, decaySlope],
            variances: [0.25, 0.25, 0.25, 0.35, 16.0],
            validMask: [lowValid, midValid, upperValid, contrastValid, decayValid],
            clippedSamples: 0,
            totalRMSDB: rmsDB,
            dominantBandIndex: domIdx,
            qualityFlags: flags
        )
    }
}

public struct ThermalContextInput: Codable, Equatable, Sendable {
    public let taylorAirTemp: TemperatureObservation?
    public let wallAirTemp: TemperatureObservation?
    public let liquidTempC: Double?
    public let liquidTempVarianceC2: Double?
    public let liquidThermalProvenance: String

    public init(
        taylorAirTemp: TemperatureObservation? = nil,
        wallAirTemp: TemperatureObservation? = nil,
        liquidTempC: Double? = nil,
        liquidTempVarianceC2: Double? = nil,
        liquidThermalProvenance: String = "unknown"
    ) {
        self.taylorAirTemp = taylorAirTemp
        self.wallAirTemp = wallAirTemp
        self.liquidTempC = liquidTempC
        self.liquidTempVarianceC2 = liquidTempVarianceC2
        self.liquidThermalProvenance = liquidThermalProvenance
    }
}

public struct ResolvedThermalContext: Codable, Equatable, Sendable {
    public let airPathEstimate: ThermalEstimate
    public let qualifiedLiquidTempC: Double?
    public let qualifiedLiquidVarianceC2: Double?
    public let provenance: String
    public let airAndLiquidKeptDistinct: Bool
}

public enum ThermalContextResolver {
    public static func resolve(
        _ input: ThermalContextInput,
        baselineCenterC: Double? = nil,
        baselineToleranceC: Double? = nil
    ) -> ResolvedThermalContext {
        let airEst = ThermalLinearEstimator.referenceOnly(
            taylor: input.taylorAirTemp,
            ambient: input.wallAirTemp,
            baselineCenterC: baselineCenterC,
            baselineToleranceC: baselineToleranceC
        )
        let isQualifiedLiquid =
            input.liquidThermalProvenance == "qualifiedLiquidTemperature" &&
            input.liquidTempC != nil && input.liquidTempC!.isFinite &&
            input.liquidTempVarianceC2 != nil && input.liquidTempVarianceC2!.isFinite &&
            input.liquidTempVarianceC2! >= 0
        return ResolvedThermalContext(
            airPathEstimate: airEst,
            qualifiedLiquidTempC: isQualifiedLiquid ? input.liquidTempC : nil,
            qualifiedLiquidVarianceC2: isQualifiedLiquid ? input.liquidTempVarianceC2 : nil,
            provenance: isQualifiedLiquid ? "qualifiedLiquidTemperature" : input.liquidThermalProvenance,
            airAndLiquidKeptDistinct: true
        )
    }
}

public struct LabeledWaveTrainingRecord: Codable, Equatable, Sendable {
    public let sampleID: String
    public let sessionID: String
    public let dayID: String
    public let liquidID: String
    public let setupID: String
    public let observation: WaveObservation

    public init(
        sampleID: String,
        sessionID: String,
        dayID: String,
        liquidID: String,
        setupID: String,
        observation: WaveObservation
    ) {
        self.sampleID = sampleID
        self.sessionID = sessionID
        self.dayID = dayID
        self.liquidID = liquidID
        self.setupID = setupID
        self.observation = observation
    }
}

public enum WaveModelTrainerError: Error, Equatable, Sendable {
    case insufficientTrainingRecords
    case trainingHoldoutLeakage(String)
    case invalidTrainingData(String)
}

/// Regularized (ridge) linear wave profile trainer with strict leakage checks (T01, T02).
public enum WaveLinearModelTrainer {
    public static func verifyDisjointSplit(
        train: [LabeledWaveTrainingRecord],
        holdout: [LabeledWaveTrainingRecord]
    ) throws {
        let trainSamples = Set(train.map(\.sampleID))
        let holdSamples = Set(holdout.map(\.sampleID))
        if !trainSamples.isDisjoint(with: holdSamples) {
            throw WaveModelTrainerError.trainingHoldoutLeakage("OVERLAPPING_SAMPLE_IDS")
        }
        let trainSessions = Set(train.map(\.sessionID))
        let holdSessions = Set(holdout.map(\.sessionID))
        if !trainSessions.isDisjoint(with: holdSessions) {
            throw WaveModelTrainerError.trainingHoldoutLeakage("OVERLAPPING_SESSION_IDS")
        }
    }

    public static func fitProfile(
        liquidID: String,
        setupID: String,
        records: [LabeledWaveTrainingRecord],
        ridgeLambda: Double = 0.0,
        modelVersion: String,
        validated: Bool = false
    ) throws -> LiquidWaveLinearProfile {
        let matching = records.filter {
            $0.liquidID == liquidID &&
            $0.setupID == setupID &&
            $0.observation.thermalProvenance == "qualifiedLiquidTemperature" &&
            $0.observation.temperatureC != nil &&
            $0.observation.temperatureC!.isFinite
        }
        guard matching.count >= 4, ridgeLambda.isFinite, ridgeLambda >= 0 else {
            throw WaveModelTrainerError.insufficientTrainingRecords
        }
        let featureNames = matching[0].observation.featureNames
        let d = featureNames.count
        guard d > 0, matching.allSatisfy({ $0.observation.featureNames == featureNames && $0.observation.values.count == d }) else {
            throw WaveModelTrainerError.invalidTrainingData("INCONSISTENT_FEATURE_SCHEMA")
        }
        let temps = matching.compactMap(\.observation.temperatureC)
        guard let minT = temps.min(), let maxT = temps.max() else {
            throw WaveModelTrainerError.insufficientTrainingRecords
        }
        let refT = temps.reduce(0.0, +) / Double(temps.count)

        var intercepts = [Double](repeating: 0.0, count: d)
        var slopes = [Double](repeating: 0.0, count: d)
        var resVars = [Double](repeating: 0.0, count: d)

        for j in 0..<d {
            var pairs: [(dt: Double, y: Double)] = []
            for rec in matching where rec.observation.validMask[j] {
                guard let t = rec.observation.temperatureC, rec.observation.values[j].isFinite else { continue }
                pairs.append((t - refT, rec.observation.values[j]))
            }
            guard pairs.count >= 3 else {
                throw WaveModelTrainerError.insufficientTrainingRecords
            }
            let meanDT = pairs.reduce(0.0) { $0 + $1.dt } / Double(pairs.count)
            let meanY = pairs.reduce(0.0) { $0 + $1.y } / Double(pairs.count)
            var sxx = 0.0
            var sxy = 0.0
            for p in pairs {
                let dx = p.dt - meanDT
                sxx += dx * dx
                sxy += dx * (p.y - meanY)
            }
            let b = (sxx + ridgeLambda) > 1e-12 ? (sxy / (sxx + ridgeLambda)) : 0.0
            let a = meanY - b * meanDT
            var rss = 0.0
            for p in pairs {
                let pred = a + b * p.dt
                let err = p.y - pred
                rss += err * err
            }
            let dof = max(1, pairs.count - 2)
            let sigma2 = max(rss / Double(dof), 1e-6)
            intercepts[j] = a
            slopes[j] = b
            resVars[j] = sigma2
        }

        return LiquidWaveLinearProfile(
            liquidID: liquidID,
            setupID: setupID,
            featureNames: featureNames,
            referenceTempC: refT,
            minTempC: minT,
            maxTempC: maxT,
            intercepts: intercepts,
            slopesPerC: slopes,
            residualVariances: resVars,
            validated: validated,
            modelVersion: modelVersion
        )
    }
}

/// Redundancy-aware feature weighting safeguard (C08): prevents duplicated or
/// identically repeated feature columns from double-counting independent evidence.
public enum RedundancyGuardedWaveScorer {
    public static func rankWithRedundancyWeights(
        _ scan: WaveObservation,
        profiles: [LiquidWaveLinearProfile],
        featureGroups: [String],
        minimumEffectiveFeatures: Double
    ) -> WaveRegressionResult {
        let n = scan.values.count
        guard n > 0, featureGroups.count == n,
              scan.featureNames.count == n,
              scan.variances.count == n,
              scan.validMask.count == n,
              let t = scan.temperatureC, t.isFinite,
              let tv = scan.temperatureVarianceC2, tv.isFinite, tv >= 0,
              scan.thermalProvenance == "qualifiedLiquidTemperature" else {
            return .insufficientEvidence("No qualified thermal/feature context")
        }
        // Count active valid features per semantic group; each member gets weight 1 / groupCount
        // so duplicating a band k times contributes total weight 1.0 instead of k.0!
        var groupCounts: [String: Int] = [:]
        for j in 0..<n where scan.validMask[j] {
            groupCounts[featureGroups[j], default: 0] += 1
        }
        let effFeatures = Double(groupCounts.count)
        guard effFeatures >= minimumEffectiveFeatures else {
            return .insufficientEvidence("Insufficient distinct feature groups")
        }

        var scores: [WaveCandidateScore] = []
        for profile in profiles where profile.validated &&
            profile.setupID == scan.setupID &&
            t >= profile.minTempC && t <= profile.maxTempC {
            guard profile.featureNames == scan.featureNames,
                  profile.intercepts.count == n,
                  profile.slopesPerC.count == n,
                  profile.residualVariances.count == n else { continue }
            var weightedTotal = 0.0
            var weightSum = 0.0
            var invalid = false
            for j in 0..<n where scan.validMask[j] {
                let x = scan.values[j]
                let v = scan.variances[j]
                let a = profile.intercepts[j]
                let b = profile.slopesPerC[j]
                let r = profile.residualVariances[j]
                let denom = v + r + b * b * tv
                guard x.isFinite, v.isFinite, v >= 0,
                      a.isFinite, b.isFinite, r.isFinite, r >= 0,
                      denom.isFinite, denom > 0 else {
                    invalid = true
                    break
                }
                let pred = a + b * (t - profile.referenceTempC)
                let z = (x - pred) / sqrt(denom)
                guard z.isFinite else { invalid = true; break }
                let w = 1.0 / Double(max(1, groupCounts[featureGroups[j]] ?? 1))
                weightedTotal += w * min(z * z, 100.0)
                weightSum += w
            }
            if !invalid && weightSum >= minimumEffectiveFeatures && weightedTotal.isFinite {
                scores.append(WaveCandidateScore(
                    liquidID: profile.liquidID,
                    score: weightedTotal / weightSum,
                    featureCount: groupCounts.count,
                    modelVersion: profile.modelVersion
                ))
            }
        }
        guard !scores.isEmpty else {
            return .insufficientEvidence("No eligible validated profile")
        }
        scores.sort { $0.score < $1.score }
        return .ranked(scores)
    }
}

public enum OpticalCameraPermissionState: String, Codable, Equatable, Sendable {
    case notNeeded
    case unavailable
    case denied
    case grantedInconclusive
    case grantedContradictory
    case grantedConsistentVisualNote
}

public struct OpticalEscalationOutcome: Codable, Equatable, Sendable {
    public let triggered: Bool
    public let prompt: String?
    public let cameraState: OpticalCameraPermissionState
    public let visualNote: String?
    public let forcesIdentity: Bool
    public let reason: String
}

public enum ProvisionalLabelStatus: String, Codable, Equatable, Sendable {
    case provisional
    case verifiedForFutureHoldout
    case revoked
}

public struct QuarantinedLabelEntry: Codable, Equatable, Sendable {
    public let captureID: String
    public let proposedLabel: String
    public let provenance: String
    public let status: ProvisionalLabelStatus
    public let recordedAt: Date
    public let enrolledInClassifier: Bool

    public init(
        captureID: String,
        proposedLabel: String,
        provenance: String,
        status: ProvisionalLabelStatus = .provisional,
        recordedAt: Date
    ) {
        self.captureID = captureID
        self.proposedLabel = proposedLabel
        self.provenance = provenance
        self.status = status
        self.recordedAt = recordedAt
        self.enrolledInClassifier = false
    }
}

/// Quarantined evidence queue with duplicate and revocation tracking (C11).
/// Never touches AcousticCompilerStore or training/holdout splits.
public struct QuarantinedEvidenceQueue: Codable, Equatable, Sendable {
    public private(set) var entries: [QuarantinedLabelEntry] = []

    public init(entries: [QuarantinedLabelEntry] = []) {
        self.entries = entries
    }

    @discardableResult
    public mutating func enqueue(_ entry: QuarantinedLabelEntry) -> Bool {
        if entries.contains(where: { $0.captureID == entry.captureID && $0.status != .revoked }) {
            return false // reject duplicate active label for same capture
        }
        entries.append(entry)
        return true
    }

    @discardableResult
    public mutating func revoke(captureID: String) -> Bool {
        guard let idx = entries.firstIndex(where: { $0.captureID == captureID && $0.status != .revoked }) else {
            return false
        }
        let old = entries[idx]
        entries[idx] = QuarantinedLabelEntry(
            captureID: old.captureID,
            proposedLabel: old.proposedLabel,
            provenance: old.provenance,
            status: .revoked,
            recordedAt: old.recordedAt
        )
        return true
    }
}

public struct PredictiveWaveBrainTrace: Codable, Equatable, Sendable {
    public let configVersion: String
    public let frozenPolicySHA256: String
    public let captureID: String
    public let setupID: String
    public let rawInputSHA256: String
    public let recordedSamples: Int
    public let ingestionError: String?
    public let integrityError: String?
    public let extractedFeatures: ExtractedWaveFeatures?
    public let thermalContext: ResolvedThermalContext?
    public let rankingResult: WaveRegressionResult?
    public let decisionOutcome: WaveDecisionOutcome
    public let opticalOutcome: OpticalEscalationOutcome
    public let provisionalLabelQueued: Bool
    public let traceDigestSHA256: String
}

/// End-to-end Predictive Wave Brain orchestrator executing all 10 substeps cleanly (E2E-PWB-001).
public enum PredictiveWaveBrain {
    public static func frozenPolicySHA256() -> String {
        let p = CompilerValidationPolicy.frozen
        let canonical = [
            "clip=\(p.maxClippedSamples)",
            "aSNR=\(p.minActiveSNRDB)",
            "tSNR=\(p.minTailSNRDB)",
            "pers=\(p.minPersistenceRatio)",
            "minTrain=\(p.minimumAcceptedTrainingScans)",
            "minPos=\(p.minimumPositiveValidationScans)",
            "minNeg=\(p.minimumNegativeValidationScans)",
            "d=\(p.acceptanceDistanceThreshold)",
            "ambM=\(p.ambiguityMarginThreshold)",
            "ambC=\(p.ambiguityRunnerUpCeiling)",
            "minRec=\(p.minimumPositiveRecall)",
            "maxFA=\(p.maxNegativeFalseAccepts)",
            "minSep=\(p.minimumSeparationRatio)",
            "weights=\(AcousticFeatureVector.defaultFeatureWeights.map { String($0) }.joined(separator: ","))"
        ].joined(separator: "|")
        return WaveAudioIngestion.sha256Hex(Data(canonical.utf8))
    }

    public static func verifyModelIntegrity(_ profiles: [LiquidWaveLinearProfile]) -> String? {
        for p in profiles {
            let d = p.featureNames.count
            guard !p.liquidID.isEmpty, !p.setupID.isEmpty, !p.modelVersion.isEmpty,
                  d > 0,
                  p.intercepts.count == d,
                  p.slopesPerC.count == d,
                  p.residualVariances.count == d,
                  p.referenceTempC.isFinite,
                  p.minTempC.isFinite, p.maxTempC.isFinite,
                  p.minTempC < p.maxTempC,
                  p.intercepts.allSatisfy(\.isFinite),
                  p.slopesPerC.allSatisfy(\.isFinite),
                  p.residualVariances.allSatisfy({ $0.isFinite && $0 >= 0 }) else {
                return "CORRUPTED_MODEL_PROFILE(\(p.liquidID))"
            }
        }
        return nil
    }

    /// Executes Substeps 1 through 10 in one uninterrupted deterministic run (E2E-PWB-001).
    public static func run(
        wavData: Data,
        captureID: String,
        setupID: String,
        routeID: String,
        thermalInput: ThermalContextInput,
        profiles: [LiquidWaveLinearProfile],
        config: PredictiveWaveBrainConfig = .defaultEvaluation,
        cameraStateOnAmbiguity: OpticalCameraPermissionState = .grantedInconclusive,
        visualNoteOnAmbiguity: String? = nil,
        operatorProvisionalLabel: String? = nil,
        recordedAt: Date = Date(timeIntervalSince1970: 1_798_725_000),
        quarantineQueue: inout QuarantinedEvidenceQueue
    ) -> PredictiveWaveBrainTrace {
        // Substep 1: Load frozen configuration & verify model integrity.
        let policyHash = frozenPolicySHA256()
        let rawHash = WaveAudioIngestion.sha256Hex(wavData)

        if let modelErr = verifyModelIntegrity(profiles) {
            let decision = WaveDecisionOutcome.abstain(
                reason: modelErr,
                visualPrompt: WaveThermalRegression.visualConfirmationPrompt
            )
            let optical = OpticalEscalationOutcome(
                triggered: false,
                prompt: nil,
                cameraState: .notNeeded,
                visualNote: nil,
                forcesIdentity: false,
                reason: "HALTED_ON_CORRUPTED_MODEL"
            )
            return finalizedTrace(
                configVersion: config.configVersion,
                policyHash: policyHash,
                captureID: captureID,
                setupID: setupID,
                rawHash: rawHash,
                recordedSamples: 0,
                ingestionError: nil,
                integrityError: modelErr,
                extracted: nil,
                thermal: nil,
                ranking: nil,
                decision: decision,
                optical: optical,
                queued: false
            )
        }

        // Substep 2: Read qualified archived/synthetic WAV capture & provenance.
        let ingestion = WaveAudioIngestion.ingestWAV(
            data: wavData,
            captureID: captureID,
            setupID: setupID,
            routeID: routeID,
            expectedSampleRate: config.expectedSampleRate,
            minimumSamples: config.minimumSamples
        )
        let capture: IngestedWaveCapture
        switch ingestion {
        case .success(let cap):
            capture = cap
        case .failure(let err):
            let decision = WaveDecisionOutcome.abstain(
                reason: "INVALID_WAV_INGESTION: \(err.description)",
                visualPrompt: WaveThermalRegression.visualConfirmationPrompt
            )
            let optical = OpticalEscalationOutcome(
                triggered: false,
                prompt: nil,
                cameraState: .notNeeded,
                visualNote: nil,
                forcesIdentity: false,
                reason: "HALTED_ON_INGESTION_ERROR"
            )
            return finalizedTrace(
                configVersion: config.configVersion,
                policyHash: policyHash,
                captureID: captureID,
                setupID: setupID,
                rawHash: rawHash,
                recordedSamples: 0,
                ingestionError: err.description,
                integrityError: nil,
                extracted: nil,
                thermal: nil,
                ranking: nil,
                decision: decision,
                optical: optical,
                queued: false
            )
        }

        // Substep 3: Extract all acoustic bands and temporal features.
        let extracted = PredictiveWaveFeatureExtractor.extract(from: capture, config: config)

        // Substep 4: Resolve qualified thermal context & uncertainty (no air/liquid conflation).
        let thermal = ThermalContextResolver.resolve(thermalInput)

        // Substeps 5 & 6: Predict class-conditional multiband responses & rank all eligible validated candidates.
        let obs = WaveObservation(
            featureNames: extracted.featureNames,
            values: extracted.values,
            variances: extracted.variances,
            validMask: extracted.validMask,
            temperatureC: thermal.qualifiedLiquidTempC,
            temperatureVarianceC2: thermal.qualifiedLiquidVarianceC2,
            thermalProvenance: thermal.provenance,
            setupID: setupID,
            captureID: captureID
        )
        let ranking: WaveRegressionResult
        if extracted.isRejectedForQuality {
            ranking = .insufficientEvidence("QUALITY_REJECTED: \(extracted.qualityFlags.joined(separator: ";"))")
        } else {
            ranking = WaveThermalRegression.rank(
                obs,
                profiles: profiles,
                minimumValidFeatures: config.minimumValidFeatures
            )
        }

        // Substep 7: Apply frozen policy & ambiguity/unknown gates.
        var decision = WaveThermalRegression.evaluateDecision(
            ranking,
            maxAcceptedScore: config.maxAcceptedScore,
            minimumSeparationRatio: config.minimumSeparationRatio
        )

        // Substep 8: Trigger optional consent-gated visual confirmation branch ONLY on ambiguity/unknown.
        // Contradictory optical evidence can also veto a candidate; inconclusive/denied camera NEVER forces identity.
        let optical: OpticalEscalationOutcome
        switch decision {
        case .boundedCandidate:
            if cameraStateOnAmbiguity == .grantedContradictory {
                decision = .abstain(
                    reason: "OPTICAL_CONTRADICTION",
                    visualPrompt: WaveThermalRegression.visualConfirmationPrompt
                )
                optical = OpticalEscalationOutcome(
                    triggered: true,
                    prompt: WaveThermalRegression.visualConfirmationPrompt,
                    cameraState: .grantedContradictory,
                    visualNote: visualNoteOnAmbiguity,
                    forcesIdentity: false,
                    reason: "OPTICAL_CONTRADICTION_VETOED_CANDIDATE"
                )
            } else {
                optical = OpticalEscalationOutcome(
                    triggered: false,
                    prompt: nil,
                    cameraState: .notNeeded,
                    visualNote: nil,
                    forcesIdentity: false,
                    reason: "NOT_NEEDED"
                )
            }
        case .abstain:
            let optReason: String
            switch cameraStateOnAmbiguity {
            case .unavailable: optReason = "CAMERA_UNAVAILABLE"
            case .denied: optReason = "CAMERA_PERMISSION_DENIED"
            case .grantedInconclusive: optReason = "OPTICAL_INCONCLUSIVE_REMAINS_ABSTAINED"
            case .grantedContradictory: optReason = "OPTICAL_CONTRADICTION"
            case .grantedConsistentVisualNote: optReason = "OPTICAL_PROVISIONAL_NOTE_ONLY_NO_AUTO_IDENTITY"
            case .notNeeded: optReason = "OPTICAL_SKIPPED"
            }
            optical = OpticalEscalationOutcome(
                triggered: true,
                prompt: WaveThermalRegression.visualConfirmationPrompt,
                cameraState: cameraStateOnAmbiguity,
                visualNote: visualNoteOnAmbiguity,
                forcesIdentity: false,
                reason: optReason
            )
        }

        // Substep 9: Queue operator provisional label strictly in quarantine (never auto-enrolls).
        var queued = false
        if let opLabel = operatorProvisionalLabel, !opLabel.isEmpty {
            queued = quarantineQueue.enqueue(QuarantinedLabelEntry(
                captureID: captureID,
                proposedLabel: opLabel,
                provenance: "operatorProvisionalConfirmation",
                status: .provisional,
                recordedAt: recordedAt
            ))
        }

        // Substep 10: Produce deterministic SHA-256 trace digest for export & replay verification.
        return finalizedTrace(
            configVersion: config.configVersion,
            policyHash: policyHash,
            captureID: captureID,
            setupID: setupID,
            rawHash: capture.rawSHA256,
            recordedSamples: capture.sampleCount,
            ingestionError: nil,
            integrityError: nil,
            extracted: extracted,
            thermal: thermal,
            ranking: ranking,
            decision: decision,
            optical: optical,
            queued: queued
        )
    }

    public static func exportTraceJSON(_ trace: PredictiveWaveBrainTrace) throws -> Data {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(trace)
    }

    private static func finalizedTrace(
        configVersion: String,
        policyHash: String,
        captureID: String,
        setupID: String,
        rawHash: String,
        recordedSamples: Int,
        ingestionError: String?,
        integrityError: String?,
        extracted: ExtractedWaveFeatures?,
        thermal: ResolvedThermalContext?,
        ranking: WaveRegressionResult?,
        decision: WaveDecisionOutcome,
        optical: OpticalEscalationOutcome,
        queued: Bool
    ) -> PredictiveWaveBrainTrace {
        let prelim = PredictiveWaveBrainTrace(
            configVersion: configVersion,
            frozenPolicySHA256: policyHash,
            captureID: captureID,
            setupID: setupID,
            rawInputSHA256: rawHash,
            recordedSamples: recordedSamples,
            ingestionError: ingestionError,
            integrityError: integrityError,
            extractedFeatures: extracted,
            thermalContext: thermal,
            rankingResult: ranking,
            decisionOutcome: decision,
            opticalOutcome: optical,
            provisionalLabelQueued: queued,
            traceDigestSHA256: ""
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        let payload = (try? enc.encode(prelim)) ?? Data()
        let digest = WaveAudioIngestion.sha256Hex(payload)
        return PredictiveWaveBrainTrace(
            configVersion: configVersion,
            frozenPolicySHA256: policyHash,
            captureID: captureID,
            setupID: setupID,
            rawInputSHA256: rawHash,
            recordedSamples: recordedSamples,
            ingestionError: ingestionError,
            integrityError: integrityError,
            extractedFeatures: extracted,
            thermalContext: thermal,
            rankingResult: ranking,
            decisionOutcome: decision,
            opticalOutcome: optical,
            provisionalLabelQueued: queued,
            traceDigestSHA256: digest
        )
    }
}
