import Foundation

// LA-BRAIN-UNIFIED-001 | Isolated integration module on development branch.
// Preserves Build 53/54 compiler, frozen validation thresholds, and Signia sound governance.

public enum BrainVerdict: String, Codable, Equatable, Sendable {
    case unknown
    case insufficientEvidence
    case candidate
    case recognized
}

public enum SignatureState: String, Codable, Equatable, Sendable {
    case pending
    case rejected
    case validated
}

public enum CoherenceState: String, Codable, Equatable, Sendable {
    case coherent
    case competingResonances
    case insufficientData
}

public struct Resonance: Codable, Equatable, Sendable {
    public let hz: Double
    public let db: Double
    public let decayDBPerS: Double?

    public init(hz: Double, db: Double, decayDBPerS: Double?) {
        self.hz = hz
        self.db = db
        self.decayDBPerS = decayDBPerS
    }

    public var valid: Bool {
        hz.isFinite && hz > 0 && db.isFinite && (decayDBPerS == nil || (decayDBPerS!.isFinite && decayDBPerS! >= 0))
    }
}

public struct UnifiedBrainContext: Codable, Equatable, Sendable {
    public let vesselID: String
    public let nominalFillML: Double?
    public let roomTempC: Double?
    public let liquidTempC: Double?
    public let phoneThermalState: String?
    public let operatorDistanceMM: Double?
    public let pathDistanceMM: Double?
    public let pathCalibrationLatencyMS: Double?
    public let echoDelayMS: Double?
    public let elapsedSinceFillS: Double?
    /// Immutable link to the pre-scan environmental measuring baseline established prior to 20x capture.
    public let baselineID: UUID?
    public let timestamp: Date

    public init(
        vesselID: String,
        nominalFillML: Double?,
        roomTempC: Double?,
        liquidTempC: Double?,
        phoneThermalState: String?,
        operatorDistanceMM: Double?,
        pathDistanceMM: Double?,
        pathCalibrationLatencyMS: Double?,
        echoDelayMS: Double?,
        elapsedSinceFillS: Double?,
        baselineID: UUID? = nil,
        timestamp: Date = Date()
    ) {
        self.vesselID = vesselID
        self.nominalFillML = nominalFillML
        self.roomTempC = roomTempC
        self.liquidTempC = liquidTempC
        self.phoneThermalState = phoneThermalState
        self.operatorDistanceMM = operatorDistanceMM
        self.pathDistanceMM = pathDistanceMM
        self.pathCalibrationLatencyMS = pathCalibrationLatencyMS
        self.echoDelayMS = echoDelayMS
        self.elapsedSinceFillS = elapsedSinceFillS
        self.baselineID = baselineID
        self.timestamp = timestamp
    }
}

public struct BaselineReport: Codable, Equatable, Sendable {
    public let predictedDelayMS: Double?
    public let residualMS: Double?
    public let provenance: String
    public let usableForCorrection: Bool

    public init(predictedDelayMS: Double?, residualMS: Double?, provenance: String, usableForCorrection: Bool) {
        self.predictedDelayMS = predictedDelayMS
        self.residualMS = residualMS
        self.provenance = provenance
        self.usableForCorrection = usableForCorrection
    }
}

public enum AcousticBaseline {
    /// A known calibrated ONE-WAY reflection path is required. A fixture gap is NOT a path.
    public static func assess(_ c: UnifiedBrainContext) -> BaselineReport {
        guard let temp = c.roomTempC, temp.isFinite, (-20...60).contains(temp),
              let mm = c.pathDistanceMM, mm.isFinite, mm > 0,
              let latency = c.pathCalibrationLatencyMS, latency.isFinite, latency >= 0 else {
            return BaselineReport(
                predictedDelayMS: nil,
                residualMS: nil,
                provenance: "UNCALIBRATED_PATH",
                usableForCorrection: false
            )
        }
        let speed = 331.3 + 0.606 * temp
        let predicted = (2.0 * mm / 1000.0) / speed * 1000.0 + latency
        let observed = c.echoDelayMS.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        return BaselineReport(
            predictedDelayMS: predicted,
            residualMS: observed.map { $0 - predicted },
            provenance: "OPERATOR_TEMPERATURE_CALIBRATED_PATH",
            usableForCorrection: false
        )
    }
}

public struct AcousticScan: Codable, Equatable, Sendable {
    public let scanID: String
    public let peaks: [Resonance]
    public let centroidHz: Double
    public let hfScatterDB: Double
    public let subbandsDB: [Double] // six measured bands, unmodified
    public let context: UnifiedBrainContext
    public let rawRecordingID: String? // immutable recording reference, not embedded audio

    public init(
        scanID: String,
        peaks: [Resonance],
        centroidHz: Double,
        hfScatterDB: Double,
        subbandsDB: [Double],
        context: UnifiedBrainContext,
        rawRecordingID: String?
    ) {
        self.scanID = scanID
        self.peaks = peaks
        self.centroidHz = centroidHz
        self.hfScatterDB = hfScatterDB
        self.subbandsDB = subbandsDB
        self.context = context
        self.rawRecordingID = rawRecordingID
    }

    public var valid: Bool {
        peaks.count >= 2 &&
        peaks.allSatisfy(\.valid) &&
        centroidHz.isFinite &&
        hfScatterDB.isFinite &&
        subbandsDB.count == 6 &&
        subbandsDB.allSatisfy(\.isFinite)
    }
}

public struct FeatureRange: Codable, Equatable, Sendable {
    public let median: Double
    public let p05: Double
    public let p95: Double
    public let sampleSD: Double

    public init(median: Double, p05: Double, p95: Double, sampleSD: Double) {
        self.median = median
        self.p05 = p05
        self.p95 = p95
        self.sampleSD = sampleSD
    }
}

public enum Stats {
    public static func summarize(_ a: [Double]) -> FeatureRange? {
        guard a.count >= 2 && a.allSatisfy(\.isFinite) else { return nil }
        let s = a.sorted(), n = Double(a.count)
        let mean = a.reduce(0, +) / n
        let sd = sqrt(max(0.0, a.reduce(0) { $0 + pow($1 - mean, 2) } / (n - 1)))
        func quantile(_ q: Double) -> Double {
            let p = q * Double(s.count - 1), lo = Int(p.rounded(.down)), hi = Int(p.rounded(.up))
            return s[lo] + (s[hi] - s[lo]) * (p - Double(lo))
        }
        return FeatureRange(median: quantile(0.5), p05: quantile(0.05), p95: quantile(0.95), sampleSD: sd)
    }
}

public struct PairedBands: Codable, Equatable, Sendable {
    public let low: Resonance
    public let high: Resonance
    public var deltaF: Double { high.hz - low.hz }
    public var deltaDB: Double { high.db - low.db }

    public init(low: Resonance, high: Resonance) {
        self.low = low
        self.high = high
    }
}

public enum BandMatcher {
    public static func trainingPair(_ scan: AcousticScan) -> PairedBands? {
        // Training anchor: two strongest observed peaks, sorted by frequency.
        guard scan.valid else { return nil }
        let strongest = Array(scan.peaks.sorted { $0.db > $1.db }.prefix(2)).sorted { $0.hz < $1.hz }
        guard strongest.count == 2, strongest[0].hz < strongest[1].hz else { return nil }
        return PairedBands(low: strongest[0], high: strongest[1])
    }

    public static func match(
        _ scan: AcousticScan,
        lowAnchor: Double,
        highAnchor: Double,
        lowWindow: Double,
        highWindow: Double
    ) -> PairedBands? {
        guard scan.valid, lowWindow > 0, highWindow > 0 else { return nil }
        let peaks = scan.peaks
        var best: (PairedBands, Double)?
        for i in peaks.indices {
            for j in peaks.indices where i != j {
                let l = peaks[i], h = peaks[j]
                guard l.hz < h.hz,
                      abs(l.hz - lowAnchor) <= lowWindow,
                      abs(h.hz - highAnchor) <= highWindow else { continue }
                let score = abs(l.hz - lowAnchor) / lowWindow + abs(h.hz - highAnchor) / highWindow
                if best == nil || score < best!.1 {
                    best = (PairedBands(low: l, high: h), score)
                }
            }
        }
        return best?.0
    }
}

public struct Fingerprint: Codable, Equatable, Sendable {
    public let ranges: [FeatureRange] // lowHz, highHz, deltaF, lowDB, highDB, deltaDB, lowDecay, highDecay, centroid, hf, 6 subbands
    public let lowWindowHz: Double
    public let highWindowHz: Double
    public let trainingScanIDs: [String]
    public let contexts: [UnifiedBrainContext]
    public let recordingIDs: [String]
    public let coherence: CoherenceState
    public let schemaVersion: Int

    public init(
        ranges: [FeatureRange],
        lowWindowHz: Double,
        highWindowHz: Double,
        trainingScanIDs: [String],
        contexts: [UnifiedBrainContext],
        recordingIDs: [String],
        coherence: CoherenceState,
        schemaVersion: Int
    ) {
        self.ranges = ranges
        self.lowWindowHz = lowWindowHz
        self.highWindowHz = highWindowHz
        self.trainingScanIDs = trainingScanIDs
        self.contexts = contexts
        self.recordingIDs = recordingIDs
        self.coherence = coherence
        self.schemaVersion = schemaVersion
    }
}

public enum FingerprintBuilder {
    public static func features(_ scan: AcousticScan, _ pair: PairedBands) -> [Double]? {
        guard let ld = pair.low.decayDBPerS, let hd = pair.high.decayDBPerS else { return nil }
        return [
            pair.low.hz,
            pair.high.hz,
            pair.deltaF,
            pair.low.db,
            pair.high.db,
            pair.deltaDB,
            ld,
            hd,
            scan.centroidHz,
            scan.hfScatterDB
        ] + scan.subbandsDB
    }

    public static func build(_ scans: [AcousticScan], minCount: Int = 10) -> Fingerprint? {
        let paired = scans.compactMap { scan -> (AcousticScan, PairedBands, [Double])? in
            guard let pair = BandMatcher.trainingPair(scan), let f = features(scan, pair) else { return nil }
            return (scan, pair, f)
        }
        guard paired.count >= minCount else { return nil }
        let count = paired[0].2.count
        let ranges = (0..<count).compactMap { j in Stats.summarize(paired.map { $0.2[j] }) }
        guard ranges.count == count else { return nil }
        let dominant = paired.map { $0.0.peaks.max(by: { $0.db < $1.db })!.hz }
        guard let domStats = Stats.summarize(dominant) else { return nil }
        let sd = domStats.sampleSD
        let sorted = dominant.sorted()
        let gap = zip(sorted.dropFirst(), sorted).map { $0.0 - $0.1 }.max() ?? 0
        let coherence: CoherenceState = sd > 67.5 || gap > 100 ? .competingResonances : .coherent
        // Windows are PROVISIONAL correspondence windows, not validated classification thresholds.
        let lowWindow = max(45.0, 3 * ranges[0].sampleSD)
        let highWindow = max(45.0, 3 * ranges[1].sampleSD)
        return Fingerprint(
            ranges: ranges,
            lowWindowHz: lowWindow,
            highWindowHz: highWindow,
            trainingScanIDs: paired.map { $0.0.scanID },
            contexts: paired.map { $0.0.context },
            recordingIDs: paired.compactMap { $0.0.rawRecordingID },
            coherence: coherence,
            schemaVersion: 1
        )
    }
}

public struct DistanceReport: Codable, Equatable, Sendable {
    public let distance: Double?
    public let comparedDimensions: Int
    public let missingBand: String?
    public let baseline: BaselineReport

    public init(distance: Double?, comparedDimensions: Int, missingBand: String?, baseline: BaselineReport) {
        self.distance = distance
        self.comparedDimensions = comparedDimensions
        self.missingBand = missingBand
        self.baseline = baseline
    }
}

public enum FingerprintScorer {
    // Provisional distance: requires prospective calibration; NOT interchangeable with Build 54 d<=2.50.
    private static let floors: [Double] = [45, 45, 45, 1, 1, 1, 60, 60, 100, 1] + Array(repeating: 1.0, count: 6)

    public static func score(_ scan: AcousticScan, against fp: Fingerprint) -> DistanceReport {
        let baseline = AcousticBaseline.assess(scan.context)
        guard fp.ranges.count == floors.count else {
            return DistanceReport(distance: nil, comparedDimensions: 0, missingBand: "SCHEMA_MISMATCH", baseline: baseline)
        }
        guard let pair = BandMatcher.match(
            scan,
            lowAnchor: fp.ranges[0].median,
            highAnchor: fp.ranges[1].median,
            lowWindow: fp.lowWindowHz,
            highWindow: fp.highWindowHz
        ) else {
            return DistanceReport(distance: nil, comparedDimensions: 0, missingBand: "LOW_OR_HIGH_BAND_MISSING", baseline: baseline)
        }
        guard let x = FingerprintBuilder.features(scan, pair) else {
            return DistanceReport(distance: nil, comparedDimensions: 0, missingBand: "BAND_DECAY_MISSING", baseline: baseline)
        }
        let squared = zip(x.indices, x).reduce(0.0) { acc, element in
            let (i, value) = element
            let r = fp.ranges[i], denom = max(r.sampleSD, floors[i])
            return acc + pow((value - r.median) / denom, 2)
        }
        let d = sqrt(squared / Double(x.count))
        return DistanceReport(distance: d.isFinite ? d : nil, comparedDimensions: x.count, missingBand: nil, baseline: baseline)
    }
}

public struct Identity: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let label: String // e.g. Municipal Tap Water, NOT molecular proof
    public var state: SignatureState
    public let fingerprint: Fingerprint
    public var validationReceipt: String?
    public var signiaSoundFile: String?
    public let soundVersion: Int

    public init(
        id: UUID,
        label: String,
        state: SignatureState,
        fingerprint: Fingerprint,
        validationReceipt: String?,
        signiaSoundFile: String?,
        soundVersion: Int
    ) {
        self.id = id
        self.label = label
        self.state = state
        self.fingerprint = fingerprint
        self.validationReceipt = validationReceipt
        self.signiaSoundFile = signiaSoundFile
        self.soundVersion = soundVersion
    }
}

public struct FusionEvidence: Equatable, Sendable {
    public let thermometerSupported: Bool?
    public let visionSupported: Bool?
    public let contextCompatible: Bool
    public let independentValidationSatisfied: Bool

    public init(
        thermometerSupported: Bool?,
        visionSupported: Bool?,
        contextCompatible: Bool,
        independentValidationSatisfied: Bool
    ) {
        self.thermometerSupported = thermometerSupported
        self.visionSupported = visionSupported
        self.contextCompatible = contextCompatible
        self.independentValidationSatisfied = independentValidationSatisfied
    }
}

public struct BrainResult: Equatable, Sendable {
    public let verdict: BrainVerdict
    public let label: String?
    public let soundFile: String?
    public let reason: String
    public let distance: Double?

    public init(verdict: BrainVerdict, label: String?, soundFile: String?, reason: String, distance: Double?) {
        self.verdict = verdict
        self.label = label
        self.soundFile = soundFile
        self.reason = reason
        self.distance = distance
    }
}

public enum UnifiedBrain {
    public static func evaluate(
        _ scan: AcousticScan,
        library: [Identity],
        fusion: FusionEvidence,
        calibratedDistanceGate: Double?
    ) -> BrainResult {
        guard scan.valid else {
            return BrainResult(verdict: .insufficientEvidence, label: nil, soundFile: nil, reason: "INVALID_SCAN", distance: nil)
        }
        guard fusion.contextCompatible, fusion.thermometerSupported != false, fusion.visionSupported != false else {
            return BrainResult(
                verdict: .insufficientEvidence,
                label: nil,
                soundFile: nil,
                reason: "CONTRADICTORY_OR_INCOMPATIBLE_CONTEXT",
                distance: nil
            )
        }
        // No calibrated gate means no identification, even if descriptive ranges appear compatible.
        guard let gate = calibratedDistanceGate, gate.isFinite, gate > 0 else {
            return BrainResult(
                verdict: .insufficientEvidence,
                label: nil,
                soundFile: nil,
                reason: "UNVALIDATED_MULTIBAND_SCORING",
                distance: nil
            )
        }
        let hits = library.filter { $0.state == .validated }.compactMap { id -> (Identity, Double)? in
            let report = FingerprintScorer.score(scan, against: id.fingerprint)
            guard let d = report.distance, d <= gate else { return nil }
            return (id, d)
        }
        guard hits.count == 1, let hit = hits.first else {
            return BrainResult(
                verdict: .unknown,
                label: nil,
                soundFile: nil,
                reason: hits.isEmpty ? "NO_VALIDATED_MATCH" : "AMBIGUOUS_MATCH",
                distance: nil
            )
        }
        guard fusion.independentValidationSatisfied else {
            return BrainResult(
                verdict: .insufficientEvidence,
                label: nil,
                soundFile: nil,
                reason: "INDEPENDENT_EVIDENCE_MISSING",
                distance: hit.1
            )
        }
        return BrainResult(
            verdict: .recognized,
            label: hit.0.label,
            soundFile: hit.0.signiaSoundFile,
            reason: "VALIDATED_REFERENCE_MATCH",
            distance: hit.1
        )
    }
}

public enum SigniaLibraryStorage {
    public static func save(_ identities: [Identity], to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(identities)
        try data.write(to: url, options: .atomic)
    }

    public static func load(from url: URL) throws -> [Identity] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([Identity].self, from: Data(contentsOf: url))
    }
}

// Trusted validation adapter contract (not an activation shortcut):
// Only the existing frozen validation coordinator may set Identity.state = .validated,
// attach a signed/traceable validationReceipt, and provision a deterministic versioned
// Signia audio file. Sound playback must additionally require recognized verdict.
// Raw recordings must be stored separately and never overwritten by musical assets.
