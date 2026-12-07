import Foundation

/// Quality and validity state attached to every measured acoustic metric so questionable
/// estimates are never presented as authoritative physical measurements.
public enum MetricValidity: String, Codable, Equatable, CaseIterable, Sendable {
    case valid
    case lowSignal
    case ambiguousPeak
    case poorDecayFit
    case insufficientCoherence
    case unavailable

    public var displayLabel: String {
        switch self {
        case .valid:
            return "Valid"
        case .lowSignal:
            return "Low signal"
        case .ambiguousPeak:
            return "Ambiguous peak"
        case .poorDecayFit:
            return "Poor decay fit"
        case .insufficientCoherence:
            return "Insufficient coherence"
        case .unavailable:
            return "Unavailable"
        }
    }
}

/// App-defined descriptive display bands for measured acoustic energy decay slope (dB/s).
/// These bands are display buckets only and do NOT represent material, fill-state, or viscosity classifications.
public enum DecayRateDisplayBand: String, Codable, Equatable, CaseIterable, Sendable {
    case slowerMeasuredDecay = "SLOWER_MEASURED_DECAY"
    case intermediateMeasuredDecay = "INTERMEDIATE_MEASURED_DECAY"
    case fasterMeasuredDecay = "FASTER_MEASURED_DECAY"
    case unavailable = "UNAVAILABLE"

    public var displayLabel: String {
        switch self {
        case .slowerMeasuredDecay:
            return "Slower measured decay"
        case .intermediateMeasuredDecay:
            return "Intermediate measured decay"
        case .fasterMeasuredDecay:
            return "Faster measured decay"
        case .unavailable:
            return "Decay unavailable"
        }
    }

    /// Maps a validated measured decay slope (dB/s) into a descriptive display band.
    /// Thresholds (250 and 750 dB/s) are app-defined visual scale breakpoints only.
    public static func from(decayDbPerSec: Double?, validity: MetricValidity) -> DecayRateDisplayBand {
        guard validity == .valid, let slope = decayDbPerSec, slope.isFinite, slope > 0.0 else {
            return .unavailable
        }
        switch slope {
        case ..<250.0:
            return .slowerMeasuredDecay
        case 250.0..<750.0:
            return .intermediateMeasuredDecay
        default:
            return .fasterMeasuredDecay
        }
    }
}

/// Single detected spectral peak / candidate mode paired with its own validity mask,
/// eliminating parallel-array mismatches between frequencies, Q factors, and decay fits.
public struct ModeEstimate: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let slotIndex: Int
    public let frequencyHz: Double
    public let qFactor: Double?
    public let decayDbPerSec: Double?
    public let decayFitRSquared: Double?
    public let relativeShiftFromReferencePct: Double?
    public let validity: MetricValidity

    public init(
        id: UUID = UUID(),
        slotIndex: Int,
        frequencyHz: Double,
        qFactor: Double? = nil,
        decayDbPerSec: Double? = nil,
        decayFitRSquared: Double? = nil,
        relativeShiftFromReferencePct: Double? = nil,
        validity: MetricValidity
    ) {
        self.id = id
        self.slotIndex = slotIndex
        self.frequencyHz = frequencyHz
        self.qFactor = qFactor
        self.decayDbPerSec = decayDbPerSec
        self.decayFitRSquared = decayFitRSquared
        self.relativeShiftFromReferencePct = relativeShiftFromReferencePct
        self.validity = validity
    }
}

/// Measured-response telemetry summary for the coupled acoustic system:
/// phone speaker + air path + microphone + container wall + geometry + fill level + contents + placement + room reflections.
///
/// Strictly avoids assigning intrinsic chemical identity, material composition, or unverified causal attributions.
public struct AcousticResponseResult: Identifiable, Codable, Equatable, Sendable {
    public static let defaultProcessingVersion = "acoustic-lab-pivot-0.9.0-draft"
    public static let coupledSystemDisclaimer =
        "Results describe the combined response of the phone speaker, air path, microphone, container wall, geometry, fill level, contents, placement, and surrounding room. They do not identify chemical composition, purity, or safety."

    public let id: UUID
    public let timestamp: Date
    public let scanNumber: Int

    // Spectral & decay measurements (real telemetry only)
    public let dominantPeakFrequencyHz: Double?
    public let dominantPeakValidity: MetricValidity
    public let candidateModes: [ModeEstimate]
    public let spectralCentroidHz: Double?
    public let midToHighBandDB: Double?
    public let measuredDecaySlopeDBPerSec: Double?
    public let measuredDecayValidity: MetricValidity
    public let decayDisplayBand: DecayRateDisplayBand
    public let highFreqScatterDB: Double?

    // Signal quality, alignment & phase (kept strictly separate)
    public let activeSNRDB: Double?
    public let tailSNRDB: Double?
    public let alignmentOffsetSamples: Int?
    public let intraScanPersistenceRatio: Double?
    public let alignmentCorrelation: Double?
    public let phaseConcentration: Double?

    // Provenance & acquisition boundaries
    public let sampleRateHz: Double
    public let acceptedBurstCount: Int
    public let attemptedBurstCount: Int
    public let clippedSampleCount: Int
    public let measurementGeometry: String
    public let processingVersion: String
    public let sourceSessionID: String
    public let overallValidity: MetricValidity
    public let qualityNotes: [String]

    /// Convenience view of detected peak frequencies aligned 1:1 with `candidateModes`.
    public var detectedPeakFrequenciesHz: [Double] {
        candidateModes.map(\.frequencyHz)
    }

    /// Convenience view of optional Q-factor estimates aligned 1:1 with `candidateModes`.
    public var candidateQFactors: [Double?] {
        candidateModes.map(\.qFactor)
    }

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        scanNumber: Int,
        dominantPeakFrequencyHz: Double?,
        dominantPeakValidity: MetricValidity,
        candidateModes: [ModeEstimate],
        spectralCentroidHz: Double?,
        midToHighBandDB: Double?,
        measuredDecaySlopeDBPerSec: Double?,
        measuredDecayValidity: MetricValidity,
        decayDisplayBand: DecayRateDisplayBand,
        highFreqScatterDB: Double?,
        activeSNRDB: Double?,
        tailSNRDB: Double?,
        alignmentOffsetSamples: Int?,
        intraScanPersistenceRatio: Double?,
        alignmentCorrelation: Double?,
        phaseConcentration: Double?,
        sampleRateHz: Double,
        acceptedBurstCount: Int,
        attemptedBurstCount: Int,
        clippedSampleCount: Int,
        measurementGeometry: String,
        processingVersion: String = AcousticResponseResult.defaultProcessingVersion,
        sourceSessionID: String,
        overallValidity: MetricValidity,
        qualityNotes: [String]
    ) {
        self.id = id
        self.timestamp = timestamp
        self.scanNumber = scanNumber
        self.dominantPeakFrequencyHz = dominantPeakFrequencyHz
        self.dominantPeakValidity = dominantPeakValidity
        self.candidateModes = candidateModes
        self.spectralCentroidHz = spectralCentroidHz
        self.midToHighBandDB = midToHighBandDB
        self.measuredDecaySlopeDBPerSec = measuredDecaySlopeDBPerSec
        self.measuredDecayValidity = measuredDecayValidity
        self.decayDisplayBand = decayDisplayBand
        self.highFreqScatterDB = highFreqScatterDB
        self.activeSNRDB = activeSNRDB
        self.tailSNRDB = tailSNRDB
        self.alignmentOffsetSamples = alignmentOffsetSamples
        self.intraScanPersistenceRatio = intraScanPersistenceRatio
        self.alignmentCorrelation = alignmentCorrelation
        self.phaseConcentration = phaseConcentration
        self.sampleRateHz = sampleRateHz
        self.acceptedBurstCount = acceptedBurstCount
        self.attemptedBurstCount = attemptedBurstCount
        self.clippedSampleCount = clippedSampleCount
        self.measurementGeometry = measurementGeometry
        self.processingVersion = processingVersion
        self.sourceSessionID = sourceSessionID
        self.overallValidity = overallValidity
        self.qualityNotes = qualityNotes
    }

    /// Builds an `AcousticResponseResult` exclusively from real on-device `ConsumerScanItem` telemetry
    /// without fabricating unavailable alignment correlation, phase concentration, or masked modal metrics.
    public static func from(
        scanItem item: ConsumerScanItem,
        batchMembers: [ConsumerScanItem] = [],
        sampleRateHz: Double = 48_000.0,
        alignmentCorrelation: Double? = nil,
        phaseConcentration: Double? = nil,
        phaseValidityPassed: Bool = false,
        processingVersion: String = AcousticResponseResult.defaultProcessingVersion
    ) -> AcousticResponseResult {
        let feat = item.measuredFeatures
        let clipped = feat?.clippedSamples ?? 0
        let activeSNR = feat?.activeSNRDB
        let tailSNR = feat?.tailSNRDB

        let lowSignalFlag: Bool = {
            if item.status == .unclearScan { return true }
            if let snr = activeSNR, (!snr.isFinite || snr < 1.8) { return true }
            return false
        }()

        let poorTailFlag: Bool = {
            if let t = tailSNR, (!t.isFinite || t < 2.2) { return true }
            return false
        }()

        var notes: [String] = []
        if clipped > 0 {
            notes.append("Clipped samples detected (\(clipped)).")
        }
        if lowSignalFlag {
            notes.append("Active signal-to-noise ratio below reliability floor.")
        }
        if poorTailFlag {
            notes.append("Late-tail SNR is low; measured decay slope may be unreliable.")
        }
        if item.isConditioningCycle {
            notes.append("Recorded during initial warm-up conditioning sweep.")
        }
        if let rej = item.rejectionReason, !rej.isEmpty {
            notes.append("Acquisition flag: \(rej).")
        }

        // Dominant peak from real telemetry
        let rawDominantHz: Double? = {
            if let f = feat, f.dominantPeakHz.isFinite, f.dominantPeakHz > 0.0 {
                return f.dominantPeakHz
            }
            if item.measuredPeakHz.isFinite, item.measuredPeakHz > 0.0 {
                return item.measuredPeakHz
            }
            return nil
        }()

        let dominantValidity: MetricValidity = {
            guard rawDominantHz != nil else { return .unavailable }
            if lowSignalFlag || clipped > 8 { return .lowSignal }
            if let prom = feat?.peakProminenceDB, prom.isFinite, prom < 3.0 {
                notes.append("Dominant peak prominence is low (\(String(format: "%.1f", prom)) dB).")
                return .ambiguousPeak
            }
            return .valid
        }()

        // Candidate modes sourced strictly from ModalVector4 validity masks (with fallback to unmasked peaks if ModalVector4 is absent)
        let candidateModes: [ModeEstimate] = buildModeEstimates(
            feat: feat,
            deltaEmpty: item.deltaEmptyBaseline,
            lowSignalFlag: lowSignalFlag,
            clipped: clipped
        )

        // Overall measured decay slope (dB/s — never labeled as linear alpha)
        let rawDecayDBPerSec: Double? = {
            if let f = feat, f.decaySlopeDBPerSec.isFinite, f.decaySlopeDBPerSec > 0.0 {
                return f.decaySlopeDBPerSec
            }
            if item.measuredDecayDBPerSec.isFinite, item.measuredDecayDBPerSec > 0.0 {
                return item.measuredDecayDBPerSec
            }
            return nil
        }()

        let decayValidity: MetricValidity = {
            guard rawDecayDBPerSec != nil else { return .unavailable }
            if lowSignalFlag || clipped > 8 { return .lowSignal }
            if poorTailFlag { return .poorDecayFit }
            if let mv = feat?.modalVector {
                let anyValidDecay = (0..<4).contains { idx in
                    idx < mv.decayValidityMask.count && mv.decayValidityMask[idx] == 1
                }
                if !anyValidDecay {
                    notes.append("Per-mode decay fit validity mask did not pass; broadband slope shown with caution.")
                    return .poorDecayFit
                }
            }
            return .valid
        }()

        let decayBand = DecayRateDisplayBand.from(
            decayDbPerSec: rawDecayDBPerSec,
            validity: decayValidity
        )

        // Burst counts computed strictly from real batch cohort if present
        let attemptedBursts: Int
        let acceptedBursts: Int
        if !batchMembers.isEmpty {
            attemptedBursts = batchMembers.count
            acceptedBursts = batchMembers.filter { member in
                guard member.status != .unclearScan else { return false }
                let mClip = member.measuredFeatures?.clippedSamples ?? 0
                let mSNR = member.measuredFeatures?.activeSNRDB ?? 0.0
                return mClip <= 8 && mSNR.isFinite && mSNR >= 1.8
            }.count
        } else {
            attemptedBursts = 1
            acceptedBursts = (lowSignalFlag || clipped > 8) ? 0 : 1
        }

        // Never present phase concentration unless conditional I/Q coherence validity explicitly passed
        let validatedPhaseConcentration: Double? = {
            guard phaseValidityPassed, let r = phaseConcentration, r.isFinite, r >= 0.0, r <= 1.0 else {
                return nil
            }
            return r
        }()

        let validatedAlignmentCorr: Double? = {
            guard let corr = alignmentCorrelation, corr.isFinite, corr >= -1.0, corr <= 1.0 else {
                return nil
            }
            return corr
        }()

        // Overall acquisition validity
        let overallValidity: MetricValidity = {
            if feat == nil && rawDominantHz == nil { return .unavailable }
            if lowSignalFlag || clipped > 8 { return .lowSignal }
            if dominantValidity == .ambiguousPeak { return .ambiguousPeak }
            if decayValidity == .poorDecayFit { return .poorDecayFit }
            return .valid
        }()

        let geometryLabel: String = {
            if let raw = item.geometryCondition, !raw.isEmpty {
                return GeometryTestCondition(rawValue: raw)?.displayLabel ?? raw
            }
            return GeometryTestCondition.handheldGeneral.displayLabel
        }()

        let sessionID: String = {
            if let batch = item.batchRunID, !batch.isEmpty {
                return batch
            }
            return "SINGLE_\(item.id.uuidString.prefix(8))"
        }()

        let centroidHz: Double? = {
            if let c = feat?.spectralCentroidHz, c.isFinite, c > 0.0 { return c }
            if item.measuredCentroidHz.isFinite, item.measuredCentroidHz > 0.0 { return item.measuredCentroidHz }
            return nil
        }()

        let midToHighDB: Double? = {
            guard let v = feat?.midToHighBandDB, v.isFinite else { return nil }
            return v
        }()

        let hfScatterDB: Double? = {
            if let v = feat?.modalVector?.bubbleScatter55to85DB, v.isFinite { return v }
            if let v = feat?.highFreqBubbleScatterDB, v.isFinite { return v }
            return nil
        }()

        return AcousticResponseResult(
            id: item.id,
            timestamp: item.scannedAt,
            scanNumber: item.scanSequenceNumber ?? item.batchScanIndex ?? 1,
            dominantPeakFrequencyHz: rawDominantHz,
            dominantPeakValidity: dominantValidity,
            candidateModes: candidateModes,
            spectralCentroidHz: centroidHz,
            midToHighBandDB: midToHighDB,
            measuredDecaySlopeDBPerSec: rawDecayDBPerSec,
            measuredDecayValidity: decayValidity,
            decayDisplayBand: decayBand,
            highFreqScatterDB: hfScatterDB,
            activeSNRDB: (activeSNR?.isFinite == true) ? activeSNR : nil,
            tailSNRDB: (tailSNR?.isFinite == true) ? tailSNR : nil,
            alignmentOffsetSamples: feat?.alignmentOffsetSamples,
            intraScanPersistenceRatio: (feat?.intraScanPersistenceRatio.isFinite == true) ? feat?.intraScanPersistenceRatio : nil,
            alignmentCorrelation: validatedAlignmentCorr,
            phaseConcentration: validatedPhaseConcentration,
            sampleRateHz: sampleRateHz,
            acceptedBurstCount: acceptedBursts,
            attemptedBurstCount: attemptedBursts,
            clippedSampleCount: clipped,
            measurementGeometry: geometryLabel,
            processingVersion: processingVersion,
            sourceSessionID: sessionID,
            overallValidity: overallValidity,
            qualityNotes: notes
        )
    }

    private static func buildModeEstimates(
        feat: ExtractedConsumerFeatures?,
        deltaEmpty: DifferentialBaselineVector?,
        lowSignalFlag: Bool,
        clipped: Int
    ) -> [ModeEstimate] {
        guard let feat else { return [] }

        if let mv = feat.modalVector {
            var estimates: [ModeEstimate] = []
            for idx in 0..<4 {
                guard idx < mv.validityMask.count,
                      mv.validityMask[idx] == 1,
                      idx < mv.frequenciesHz.count,
                      let freq = mv.frequenciesHz[idx],
                      freq.isFinite,
                      freq > 0.0 else {
                    continue
                }

                let qValid = idx < mv.qValidityMask.count && mv.qValidityMask[idx] == 1
                let qVal: Double? = {
                    guard qValid, idx < mv.qualityFactorsQ.count,
                          let q = mv.qualityFactorsQ[idx], q.isFinite, q > 0.0 else {
                        return nil
                    }
                    return q
                }()

                let dValid = idx < mv.decayValidityMask.count && mv.decayValidityMask[idx] == 1
                let dSlope: Double? = {
                    guard dValid, idx < mv.decayDBPerSec.count,
                          let d = mv.decayDBPerSec[idx], d.isFinite, d > 0.0 else {
                        return nil
                    }
                    return d
                }()
                let r2Val: Double? = {
                    guard dValid, idx < mv.decayRSquared.count,
                          let r2 = mv.decayRSquared[idx], r2.isFinite else {
                        return nil
                    }
                    return r2
                }()

                let shiftPct: Double? = {
                    guard let delta = deltaEmpty, delta.compatible,
                          idx < delta.shiftMask.count, delta.shiftMask[idx] == 1,
                          idx < delta.relativeFrequencyShifts.count,
                          let rel = delta.relativeFrequencyShifts[idx], rel.isFinite else {
                        return nil
                    }
                    return rel * 100.0
                }()

                let modeValidity: MetricValidity = {
                    if lowSignalFlag || clipped > 8 { return .lowSignal }
                    if !dValid { return .poorDecayFit }
                    if let r2 = r2Val, r2 < 0.70 { return .poorDecayFit }
                    return .valid
                }()

                estimates.append(
                    ModeEstimate(
                        slotIndex: idx + 1,
                        frequencyHz: freq,
                        qFactor: qVal,
                        decayDbPerSec: dSlope,
                        decayFitRSquared: r2Val,
                        relativeShiftFromReferencePct: shiftPct,
                        validity: modeValidity
                    )
                )
            }
            if !estimates.isEmpty {
                return estimates
            }
        }

        // Fallback when ModalVector4 is absent on legacy scans: report detected peak frequencies only, with nil Q/decay.
        var fallbackPeaks: [Double] = []
        if feat.dominantPeakHz.isFinite, feat.dominantPeakHz > 0.0 {
            fallbackPeaks.append(feat.dominantPeakHz)
        }
        for sec in feat.secondaryPeaksHz where sec.isFinite && sec > 0.0 {
            if !fallbackPeaks.contains(where: { abs($0 - sec) < 1.0 }) {
                fallbackPeaks.append(sec)
            }
        }
        return fallbackPeaks.prefix(4).enumerated().map { offset, hz in
            ModeEstimate(
                slotIndex: offset + 1,
                frequencyHz: hz,
                qFactor: nil,
                decayDbPerSec: nil,
                decayFitRSquared: nil,
                relativeShiftFromReferencePct: nil,
                validity: (lowSignalFlag || clipped > 8) ? .lowSignal : .valid
            )
        }
    }

    /// Converts a saved `CalibratedAcousticPrototype` baseline back into an `AcousticResponseResult`
    /// using its preserved `id`, `createdAt`, and real `ExtractedConsumerFeatures` telemetry.
    public static func from(
        prototype: CalibratedAcousticPrototype,
        sampleRateHz: Double = 48_000.0,
        processingVersion: String = AcousticResponseResult.defaultProcessingVersion
    ) -> AcousticResponseResult {
        let syntheticItem = ConsumerScanItem(
            id: prototype.id,
            scannedAt: prototype.createdAt,
            scanSequenceNumber: 0,
            batchRunID: prototype.sourceBatchRunID,
            geometryCondition: prototype.geometryCondition,
            status: .emptyContainer,
            title: "Saved Reference Baseline",
            formulaDisplay: "",
            statusBadgeText: "Reference Baseline",
            confidencePercent: nil,
            scientificNote: "",
            constituents: [],
            tuneProfile: ChemicalTuneProfile(
                formulaDisplay: "",
                mappingSummary: "",
                baseFrequenciesHz: [prototype.features.dominantPeakHz]
            ),
            measuredPeakHz: prototype.features.dominantPeakHz,
            measuredCentroidHz: prototype.features.spectralCentroidHz,
            measuredDecayDBPerSec: prototype.features.decaySlopeDBPerSec,
            measuredFeatures: prototype.features
        )
        return AcousticResponseResult.from(
            scanItem: syntheticItem,
            sampleRateHz: sampleRateHz,
            processingVersion: processingVersion
        )
    }
}

/// Descriptive status comparing a recording against a saved Reference Baseline or another scan.
/// Strictly describes measured acoustic similarity/shift—never claims chemical or fill-state causes.
public enum BaselineComparisonStatus: String, Codable, Equatable, Sendable {
    case sameAsReference = "SAME_AS_REFERENCE"
    case lowQualityComparison = "LOW_QUALITY_COMPARISON"
    case closeToBaseline = "CLOSE_TO_BASELINE"
    case shiftedFromBaseline = "SHIFTED_FROM_BASELINE"

    public var displayLabel: String {
        switch self {
        case .sameAsReference:
            return "Active Reference Baseline"
        case .lowQualityComparison:
            return "Caution: Low-Signal Comparison"
        case .closeToBaseline:
            return "Close to Reference Response"
        case .shiftedFromBaseline:
            return "Measured Response Shifted"
        }
    }
}

/// Paired per-peak frequency difference between a reference recording and a comparison recording.
public struct ModeComparisonDelta: Identifiable, Codable, Equatable, Sendable {
    public var id: Int { slotIndex }
    public let slotIndex: Int
    public let referenceHz: Double
    public let currentHz: Double
    public let deltaHz: Double
    public let deltaPct: Double

    public init(
        slotIndex: Int,
        referenceHz: Double,
        currentHz: Double,
        deltaHz: Double,
        deltaPct: Double
    ) {
        self.slotIndex = slotIndex
        self.referenceHz = referenceHz
        self.currentHz = currentHz
        self.deltaHz = deltaHz
        self.deltaPct = deltaPct
    }
}

/// Measured differences (`current - reference`) between two `AcousticResponseResult` recordings.
public struct BaselineComparisonSummary: Codable, Equatable, Sendable {
    public static let comparisonDisclaimer =
        "Differences reflect changes in the full coupled system (fill level, contents, container placement, hand contact, or room reflections)."

    public let referenceLabel: String
    public let currentLabel: String
    public let referenceTimestamp: Date
    public let currentTimestamp: Date
    public let deltaDominantPeakHz: Double?
    public let deltaDominantPeakPct: Double?
    public let deltaMeasuredDecayDBPerSec: Double?
    public let deltaSpectralCentroidHz: Double?
    public let deltaMidToHighBandDB: Double?
    public let deltaHighFreqScatterDB: Double?
    public let deltaActiveSNRDB: Double?
    public let modeDeltas: [ModeComparisonDelta]
    public let status: BaselineComparisonStatus

    public static func compare(
        reference: AcousticResponseResult,
        current: AcousticResponseResult,
        referenceLabel: String = "Reference Baseline",
        currentLabel: String? = nil
    ) -> BaselineComparisonSummary {
        let resolvedCurrentLabel = currentLabel ?? "Scan #\(current.scanNumber)"

        let dPeakHz: Double?
        let dPeakPct: Double?
        if let rHz = reference.dominantPeakFrequencyHz, let cHz = current.dominantPeakFrequencyHz,
           rHz.isFinite, cHz.isFinite, rHz > 0.0 {
            dPeakHz = cHz - rHz
            dPeakPct = ((cHz - rHz) / rHz) * 100.0
        } else {
            dPeakHz = nil
            dPeakPct = nil
        }

        let dDecay: Double? = {
            guard let r = reference.measuredDecaySlopeDBPerSec,
                  let c = current.measuredDecaySlopeDBPerSec,
                  r.isFinite, c.isFinite else { return nil }
            return c - r
        }()

        let dCentroid: Double? = {
            guard let r = reference.spectralCentroidHz,
                  let c = current.spectralCentroidHz,
                  r.isFinite, c.isFinite else { return nil }
            return c - r
        }()

        let dMidHigh: Double? = {
            guard let r = reference.midToHighBandDB,
                  let c = current.midToHighBandDB,
                  r.isFinite, c.isFinite else { return nil }
            return c - r
        }()

        let dHF: Double? = {
            guard let r = reference.highFreqScatterDB,
                  let c = current.highFreqScatterDB,
                  r.isFinite, c.isFinite else { return nil }
            return c - r
        }()

        let dSNR: Double? = {
            guard let r = reference.activeSNRDB,
                  let c = current.activeSNRDB,
                  r.isFinite, c.isFinite else { return nil }
            return c - r
        }()

        // Pair candidate modes by matching slotIndex where both recordings detected a peak
        let refBySlot = Dictionary(uniqueKeysWithValues: reference.candidateModes.map { ($0.slotIndex, $0) })
        var deltas: [ModeComparisonDelta] = []
        for curMode in current.candidateModes {
            if let refMode = refBySlot[curMode.slotIndex],
               refMode.frequencyHz.isFinite, refMode.frequencyHz > 0.0,
               curMode.frequencyHz.isFinite {
                let dHz = curMode.frequencyHz - refMode.frequencyHz
                let dPct = (dHz / refMode.frequencyHz) * 100.0
                deltas.append(
                    ModeComparisonDelta(
                        slotIndex: curMode.slotIndex,
                        referenceHz: refMode.frequencyHz,
                        currentHz: curMode.frequencyHz,
                        deltaHz: dHz,
                        deltaPct: dPct
                    )
                )
            }
        }

        let status: BaselineComparisonStatus = {
            if reference.id == current.id {
                return .sameAsReference
            }
            if reference.overallValidity == .lowSignal || reference.overallValidity == .unavailable ||
                current.overallValidity == .lowSignal || current.overallValidity == .unavailable {
                return .lowQualityComparison
            }
            let peakSmall = abs(dPeakPct ?? 0.0) < 1.5
            let centroidSmall = abs(dCentroid ?? 0.0) < 80.0
            if dPeakPct != nil && peakSmall && centroidSmall {
                return .closeToBaseline
            }
            return .shiftedFromBaseline
        }()

        return BaselineComparisonSummary(
            referenceLabel: referenceLabel,
            currentLabel: resolvedCurrentLabel,
            referenceTimestamp: reference.timestamp,
            currentTimestamp: current.timestamp,
            deltaDominantPeakHz: dPeakHz,
            deltaDominantPeakPct: dPeakPct,
            deltaMeasuredDecayDBPerSec: dDecay,
            deltaSpectralCentroidHz: dCentroid,
            deltaMidToHighBandDB: dMidHigh,
            deltaHighFreqScatterDB: dHF,
            deltaActiveSNRDB: dSNR,
            modeDeltas: deltas,
            status: status
        )
    }
}
