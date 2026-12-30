import Foundation

// Bridge connecting LA-SELF-MEASURE-001, LA-BRAIN-UNIFIED-001, LA-OPTICAL-ESCALATION,
// and existing Liquid Analyzer extracted acoustic features.
// Does NOT modify the frozen Build 54 compiler, feature weights, variance floors, or thresholds.

public struct SelfMeasureBrainDecision: Equatable, Sendable {
    public let result: BrainResult
    public let askToSee: Bool
    public let prompt: String?
    public let measurement: SelfMeasurement

    public init(result: BrainResult, askToSee: Bool, prompt: String?, measurement: SelfMeasurement) {
        self.result = result
        self.askToSee = askToSee
        self.prompt = prompt
        self.measurement = measurement
    }
}

public enum SelfMeasureBrainBridge {
    public static func decide(
        scan: AcousticScan,
        library: [Identity],
        fusion: FusionEvidence,
        measurement: SelfMeasurement,
        calibratedMultibandGate: Double?
    ) -> SelfMeasureBrainDecision {
        // An uncertain acoustic distance cannot be treated as a substance identity.
        guard measurement.status == .consistent else {
            let prompt = measurement.status == .requestVision || measurement.status == .disagreement
                ? "Can I see it?" : nil
            let result = BrainResult(
                verdict: .insufficientEvidence,
                label: nil,
                soundFile: nil,
                reason: measurement.reason,
                distance: nil
            )
            return SelfMeasureBrainDecision(
                result: result,
                askToSee: prompt != nil,
                prompt: prompt,
                measurement: measurement
            )
        }
        // Existing multiband library recognition remains separately calibrated and validated.
        let result = UnifiedBrain.evaluate(
            scan,
            library: library,
            fusion: fusion,
            calibratedDistanceGate: calibratedMultibandGate
        )
        let unresolved = result.verdict != .recognized
        return SelfMeasureBrainDecision(
            result: result,
            askToSee: unresolved,
            prompt: unresolved ? "Can I see it?" : nil,
            measurement: measurement
        )
    }
}

/// Non-destructive adapter converting existing Liquid Analyzer extracted DSP features into
/// `AcousticScan` records for offline/shadow evaluation without altering frozen Build 54 scoring.
public enum LiquidAnalyzerUnifiedBrainAdapter {
    public static func makeAcousticScan(
        scanID: String,
        features: ExtractedConsumerFeatures,
        vesselID: String,
        nominalFillML: Double? = nil,
        roomTempC: Double? = nil,
        liquidTempC: Double? = nil,
        operatorDistanceMM: Double? = nil,
        pathDistanceMM: Double? = nil,
        pathCalibrationLatencyMS: Double? = nil,
        elapsedSinceFillS: Double? = nil,
        baselineID: UUID? = nil,
        rawRecordingID: String? = nil,
        phoneThermalState: String = IOSThermalContext.currentState(),
        timestamp: Date = Date()
    ) -> AcousticScan {
        // Build multi-resonance peak list from primary + secondary peaks, attaching nearest
        // band-anchored modal decay when available within 250 Hz (or primary decay for primary peak).
        var modalEntries: [(hz: Double, decayDBPerS: Double)] = []
        if let mv = features.modalVector {
            for idx in 0..<min(mv.frequenciesHz.count, mv.validityMask.count) where mv.validityMask[idx] == 1 {
                if let hz = mv.frequenciesHz[idx], hz.isFinite, hz > 0,
                   idx < mv.decayDBPerSec.count, let dec = mv.decayDBPerSec[idx], dec.isFinite, dec >= 0 {
                    modalEntries.append((hz: hz, decayDBPerS: dec))
                }
            }
        }

        func nearestModalDecay(for peakHz: Double, fallback: Double?) -> Double? {
            if let best = modalEntries
                .filter({ abs($0.hz - peakHz) <= 250.0 })
                .min(by: { abs($0.hz - peakHz) < abs($1.hz - peakHz) }) {
                return best.decayDBPerS
            }
            if let fb = fallback, fb.isFinite, fb >= 0 {
                return fb
            }
            return nil
        }

        var peaks: [Resonance] = [
            Resonance(
                hz: features.dominantPeakHz,
                db: features.primaryPeakAmplitudeDB,
                decayDBPerS: nearestModalDecay(for: features.dominantPeakHz, fallback: features.decaySlopeDBPerSec)
            )
        ]
        for idx in 0..<min(features.secondaryPeaksHz.count, features.secondaryPeakAmplitudesDB.count) {
            let hz = features.secondaryPeaksHz[idx]
            let db = features.secondaryPeakAmplitudesDB[idx]
            peaks.append(
                Resonance(
                    hz: hz,
                    db: db,
                    decayDBPerS: nearestModalDecay(for: hz, fallback: nil)
                )
            )
        }

        let subbands = (0..<6).map { idx in
            idx < features.subBandShapeDB.count ? features.subBandShapeDB[idx] : Double.nan
        }

        let ctx = UnifiedBrainContext(
            vesselID: vesselID,
            nominalFillML: nominalFillML,
            roomTempC: roomTempC,
            liquidTempC: liquidTempC,
            phoneThermalState: phoneThermalState,
            operatorDistanceMM: operatorDistanceMM,
            pathDistanceMM: pathDistanceMM,
            pathCalibrationLatencyMS: pathCalibrationLatencyMS,
            echoDelayMS: features.echoArrivalDelayMs,
            elapsedSinceFillS: elapsedSinceFillS,
            baselineID: baselineID,
            timestamp: timestamp
        )

        return AcousticScan(
            scanID: scanID,
            peaks: peaks,
            centroidHz: features.spectralCentroidHz,
            hfScatterDB: features.modalVector?.bubbleScatter55to85DB ?? features.highFreqBubbleScatterDB,
            subbandsDB: subbands,
            context: ctx,
            rawRecordingID: rawRecordingID
        )
    }
}

// MARK: - Pre-Scan Environmental Baseline Workflow (PRE-SCAN -> 20x -> MULTIBAND -> SIGNIA / "Can I see it?")

/// Immutable pre-scan baseline snapshot established prior to 20x liquid capture.
/// Preserves raw measurement diagnostics without altering liquid resonance features or frozen thresholds.
public struct PreScanBaselineReport: Equatable, Sendable {
    public let baselineID: UUID
    public let calibrationID: UUID
    public let measurement: SelfMeasurement
    public let roomTempC: Double?
    public let operatorDistanceMM: Double?
    public let establishedAt: Date

    public var isQualified: Bool {
        measurement.status == .consistent
    }

    public init(
        baselineID: UUID = UUID(),
        calibrationID: UUID,
        measurement: SelfMeasurement,
        roomTempC: Double?,
        operatorDistanceMM: Double?,
        establishedAt: Date = Date()
    ) {
        self.baselineID = baselineID
        self.calibrationID = calibrationID
        self.measurement = measurement
        self.roomTempC = roomTempC
        self.operatorDistanceMM = operatorDistanceMM
        self.establishedAt = establishedAt
    }
}

public enum PreScanBaselineStage: String, Codable, Equatable, Sendable {
    case baselineQualifiedForCapture = "BASELINE_QUALIFIED_FOR_CAPTURE"
    case baselineFailedAbstain = "BASELINE_FAILED_ABSTAIN"
    case baselineFailedRequestVision = "BASELINE_FAILED_REQUEST_VISION"
}

public struct PreScanWorkflowOutcome: Equatable, Sendable {
    public let stage: PreScanBaselineStage
    public let baseline: PreScanBaselineReport
    public let linkedScans: [AcousticScan]
    public let askToSee: Bool
    public let prompt: String?
}

public enum PreScanBaselineWorkflow {
    /// Stage 1: Establish calibrated environmental baseline before 20x liquid acquisition.
    public static func establishBaseline(
        capture: ProbeCapture,
        signal: ProbeSignal = .shortChirp(),
        calibration: ProbeCalibration,
        roomTempC: Double?,
        operatorDistanceMM: Double?,
        phoneThermalState: String = IOSThermalContext.currentState(),
        distanceToleranceMM: Double = 30.0,
        openAirReference: ProbeCapture? = nil,
        establishedAt: Date = Date()
    ) -> PreScanBaselineReport {
        let m = ActiveMeasuringStick.evaluate(
            capture: capture,
            signal: signal,
            calibration: calibration,
            roomTempC: roomTempC,
            operatorDistanceMM: operatorDistanceMM,
            phoneThermalState: phoneThermalState,
            distanceToleranceMM: distanceToleranceMM,
            openAirReference: openAirReference
        )
        return PreScanBaselineReport(
            calibrationID: calibration.id,
            measurement: m,
            roomTempC: roomTempC,
            operatorDistanceMM: operatorDistanceMM,
            establishedAt: establishedAt
        )
    }

    /// Stage 2: Link every captured liquid scan to its pre-scan baseline ID without modifying raw features.
    /// Fails closed if the pre-scan baseline is not `.consistent` (never pretends to have a calibrated reference).
    public static func attachBaseline(
        _ baseline: PreScanBaselineReport,
        to scans: [AcousticScan]
    ) -> PreScanWorkflowOutcome {
        guard baseline.isQualified else {
            let askVision = baseline.measurement.status == .requestVision || baseline.measurement.status == .disagreement
            return PreScanWorkflowOutcome(
                stage: askVision ? .baselineFailedRequestVision : .baselineFailedAbstain,
                baseline: baseline,
                linkedScans: [],
                askToSee: askVision,
                prompt: askVision ? "Can I see it?" : nil
            )
        }
        let linked = scans.map { sc in
            let c = sc.context
            let newCtx = UnifiedBrainContext(
                vesselID: c.vesselID,
                nominalFillML: c.nominalFillML,
                roomTempC: c.roomTempC ?? baseline.roomTempC,
                liquidTempC: c.liquidTempC,
                phoneThermalState: c.phoneThermalState ?? baseline.measurement.phoneThermalState,
                operatorDistanceMM: c.operatorDistanceMM ?? baseline.operatorDistanceMM,
                pathDistanceMM: c.pathDistanceMM,
                pathCalibrationLatencyMS: c.pathCalibrationLatencyMS,
                echoDelayMS: c.echoDelayMS,
                elapsedSinceFillS: c.elapsedSinceFillS,
                baselineID: baseline.baselineID,
                timestamp: c.timestamp
            )
            return AcousticScan(
                scanID: sc.scanID,
                peaks: sc.peaks,
                centroidHz: sc.centroidHz,
                hfScatterDB: sc.hfScatterDB,
                subbandsDB: sc.subbandsDB,
                context: newCtx,
                rawRecordingID: sc.rawRecordingID
            )
        }
        return PreScanWorkflowOutcome(
            stage: .baselineQualifiedForCapture,
            baseline: baseline,
            linkedScans: linked,
            askToSee: false,
            prompt: nil
        )
    }
}
