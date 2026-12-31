import Foundation

// LA-SELF-MEASURE-001 | Experimental, fail-closed active acoustic measuring stick.
// NOT a liquid thermometer. Does not alter Build 53/54, the classifier, or frozen gates.
// Calibration requires a known reflection path; 5 mm fixture gap is NOT that path.

public struct ProbeSignal: Equatable, Sendable {
    public let id: String
    public let samples: [Float]
    public let quadratureSamples: [Float]?
    public let sampleRate: Double
    public let startHz: Double
    public let endHz: Double

    public var bandwidthHz: Double { max(1.0, endHz - startHz) }

    public init(
        samples: [Float],
        sampleRate: Double,
        id: String = "CUSTOM_PROBE",
        startHz: Double = 2_000,
        endHz: Double = 8_000,
        quadratureSamples: [Float]? = nil
    ) {
        self.id = id
        self.samples = samples
        self.quadratureSamples = quadratureSamples
        self.sampleRate = sampleRate
        self.startHz = startHz
        self.endHz = endHz
    }

    /// Diagnostic 18 ms chirp (preserved for hardware comparison against short probe).
    public static func chirp(
        sampleRate: Double = 48_000,
        duration: Double = 0.018,
        startHz: Double = 2_000,
        endHz: Double = 8_000
    ) -> ProbeSignal {
        precondition(sampleRate > 2 * endHz && duration > 0 && endHz > startHz)
        let count = Int((sampleRate * duration).rounded())
        var data = [Float](repeating: 0, count: count)
        var quad = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let t = Double(i) / sampleRate
            let phase = 2 * Double.pi * (startHz * t + (endHz - startHz) * t * t / (2 * duration))
            let taper = pow(sin(Double.pi * Double(i) / Double(max(1, count - 1))), 2)
            data[i] = Float(0.20 * taper * sin(phase))
            quad[i] = Float(0.20 * taper * cos(phase))
        }
        return ProbeSignal(
            samples: data,
            sampleRate: sampleRate,
            id: "CHIRP_\(Int((duration * 1000.0).rounded()))MS_\(Int(startHz))_\(Int(endHz))HZ",
            startHz: startHz,
            endHz: endHz,
            quadratureSamples: quad
        )
    }

    /// Leading experimental short-pulse candidate (LA-SELF-MEASURE-WAVEFORM-001):
    /// 1.0 ms (48 samples @ 48 kHz, 2–10 kHz) finishes before 300 mm (~1.75 ms) echo arrival.
    /// Candidate waveform only — requires physical iPhone hardware verification before freeze.
    public static func shortChirp(
        sampleRate: Double = 48_000,
        duration: Double = 0.001,
        startHz: Double = 2_000,
        endHz: Double = 10_000
    ) -> ProbeSignal {
        chirp(sampleRate: sampleRate, duration: duration, startHz: startHz, endHz: endHz)
    }
}

public struct ProbeCapture: Equatable, Sendable {
    public let samples: [Float]
    public let sampleRate: Double
    public let routeID: String
    public let timestamp: Date

    public init(samples: [Float], sampleRate: Double, routeID: String, timestamp: Date = Date()) {
        self.samples = samples
        self.sampleRate = sampleRate
        self.routeID = routeID
        self.timestamp = timestamp
    }
}

public struct EchoCandidate: Equatable, Sendable {
    public let sampleIndex: Int
    public let correlation: Double

    public init(sampleIndex: Int, correlation: Double) {
        self.sampleIndex = sampleIndex
        self.correlation = correlation
    }
}

public enum ProbeError: Error, Equatable, Sendable {
    case invalidSignal
    case invalidCapture
    case directPathNotFound
    case echoNotFound
    case ambiguousEcho
    case invalidCalibration
    case incompatibleRoute
    case thermallyConstrained
}

/// Peak-selection mode for LA-ENVELOPE-DETECT-001 isolated evaluation.
/// Default remains `.positiveCorrelationM0` so all Build 53–56 M0 behavior reproduces bit-for-bit.
public enum EchoDetectionMode: String, Codable, Equatable, Sendable {
    case positiveCorrelationM0 = "M0_POSITIVE_CORR"
    case analyticEnvelopeM2 = "M2_ANALYTIC_ENVELOPE"
}

public enum ProbeMath {
    public static func airSpeed(_ temperatureC: Double) -> Double? {
        guard temperatureC.isFinite, (-20...50).contains(temperatureC) else { return nil }
        return 331.3 + 0.606 * temperatureC
    }

    /// Compressed-pulse main-lobe width in samples (~sampleRate / bandwidthHz).
    /// Prevents long chirps (e.g., 18 ms) from inflating multipath suppression windows.
    public static func compressedPulseWidthSamples(sampleRate: Double, bandwidthHz: Double) -> Int {
        guard sampleRate.isFinite, sampleRate > 0, bandwidthHz.isFinite, bandwidthHz > 0 else { return 8 }
        return max(4, Int(ceil(sampleRate / bandwidthHz)))
    }

    /// Main-lobe exclusion window for quadrature analytic-envelope peak selection (LA-ENVELOPE-DETECT-001).
    /// Uses at least 10 samples (0.208 ms @ 48 kHz, where the 1 ms 2–10 kHz template envelope drops below 0.30)
    /// to suppress envelope main-lobe shoulders while keeping distinct multipath arrivals separable.
    public static func envelopeExclusionSamples(sampleRate: Double, bandwidthHz: Double) -> Int {
        max(10, compressedPulseWidthSamples(sampleRate: sampleRate, bandwidthHz: bandwidthHz))
    }

    /// Quadrature analytic-envelope correlation E(t) = sqrt(r_I(t)^2 + r_Q(t)^2) (LA-ENVELOPE-DETECT-001).
    /// Reduces carrier-phase inversion sensitivity while leaving M0 `correlations(capture:template:)` untouched.
    public static func analyticEnvelopeCorrelations(
        capture: [Float],
        inPhaseTemplate: [Float],
        quadratureTemplate: [Float]
    ) -> [Double] {
        guard inPhaseTemplate.count == quadratureTemplate.count else { return [] }
        let rI = correlations(capture: capture, template: inPhaseTemplate)
        let rQ = correlations(capture: capture, template: quadratureTemplate)
        guard !rI.isEmpty, rI.count == rQ.count else { return [] }
        var env = [Double](repeating: 0, count: rI.count)
        for i in rI.indices {
            env[i] = sqrt(rI[i] * rI[i] + rQ[i] * rQ[i])
        }
        return env
    }

    /// Pearson-like normalized template correlation. Computed offline, never in the audio callback.
    public static func correlations(capture: [Float], template: [Float]) -> [Double] {
        let m = template.count
        guard m >= 32, capture.count >= m, template.allSatisfy({ $0.isFinite }),
              capture.allSatisfy({ $0.isFinite }) else { return [] }
        let tMean = template.reduce(0.0) { $0 + Double($1) } / Double(m)
        let t = template.map { Double($0) - tMean }
        let tEnergy = t.reduce(0.0) { $0 + $1 * $1 }
        guard tEnergy > 1e-12 else { return [] }
        var output = [Double](repeating: 0, count: capture.count - m + 1)
        for offset in output.indices {
            var mean = 0.0
            for j in 0..<m { mean += Double(capture[offset + j]) }
            mean /= Double(m)
            var dot = 0.0, energy = 0.0
            for j in 0..<m {
                let v = Double(capture[offset + j]) - mean
                dot += v * t[j]
                energy += v * v
            }
            output[offset] = energy > 1e-12 ? dot / sqrt(energy * tEnergy) : 0
        }
        return output
    }

    public static func candidates(
        _ values: [Double],
        in window: ClosedRange<Int>,
        minCorrelation: Double = 0.55,
        exclusionSamples: Int = 8
    ) -> [EchoCandidate] {
        guard !values.isEmpty else { return [] }
        let lo = max(1, window.lowerBound), hi = min(values.count - 2, window.upperBound)
        guard lo <= hi else { return [] }
        var found: [EchoCandidate] = []
        for i in lo...hi where values[i] >= minCorrelation && values[i] >= values[i - 1] && values[i] >= values[i + 1] {
            found.append(EchoCandidate(sampleIndex: i, correlation: values[i]))
        }
        found.sort { $0.correlation > $1.correlation }
        var selected: [EchoCandidate] = []
        for c in found where !selected.contains(where: { abs($0.sampleIndex - c.sampleIndex) <= exclusionSamples }) {
            selected.append(c)
        }
        return selected
    }

    /// Selects the physical direct speaker-to-microphone coupling pulse from high-correlation candidates.
    /// Because Pearson correlation is amplitude-invariant, a weak non-overlapping echo can have correlation
    /// equal to or higher than the direct pulse; the direct path is therefore the earliest-arriving candidate
    /// whose local RMS energy is at least 25% of the strongest candidate's RMS energy.
    public static func selectDirectCandidate(
        from candidates: [EchoCandidate],
        capture: [Float],
        templateLength: Int
    ) -> EchoCandidate? {
        guard !candidates.isEmpty, templateLength > 0 else { return nil }
        func rms(at start: Int) -> Double {
            let end = min(capture.count, start + templateLength)
            guard start >= 0, end > start else { return 0.0 }
            let sumSq = capture[start..<end].reduce(0.0) { $0 + Double($1) * Double($1) }
            return sqrt(sumSq / Double(end - start))
        }
        let scored = candidates.map { (cand: $0, rms: rms(at: $0.sampleIndex)) }
        guard let maxRMS = scored.map(\.rms).max(), maxRMS > 1e-12 else {
            return candidates.min(by: { $0.sampleIndex < $1.sampleIndex })
        }
        let strong = scored.filter { $0.rms >= 0.25 * maxRMS }
        return strong.min(by: { $0.cand.sampleIndex < $1.cand.sampleIndex })?.cand ?? candidates.first
    }
}

public struct ProbeCalibration: Codable, Equatable, Sendable {
    public let id: UUID
    public let routeID: String
    public let sampleRate: Double
    public let knownDistance1MM: Double
    public let knownDistance2MM: Double
    public let calibratedLatencyMS: Double
    public let referenceRoomTempC: Double
    public let maximumPathResidualMS: Double
    public let createdAt: Date

    public init(
        id: UUID,
        routeID: String,
        sampleRate: Double,
        knownDistance1MM: Double,
        knownDistance2MM: Double,
        calibratedLatencyMS: Double,
        referenceRoomTempC: Double,
        maximumPathResidualMS: Double,
        createdAt: Date
    ) {
        self.id = id
        self.routeID = routeID
        self.sampleRate = sampleRate
        self.knownDistance1MM = knownDistance1MM
        self.knownDistance2MM = knownDistance2MM
        self.calibratedLatencyMS = calibratedLatencyMS
        self.referenceRoomTempC = referenceRoomTempC
        self.maximumPathResidualMS = maximumPathResidualMS
        self.createdAt = createdAt
    }
}

public struct CalibrationAnchor: Equatable, Sendable {
    public let knownDistanceMM: Double
    public let roomTemperatureC: Double
    public let measuredDirectToEchoMS: Double

    public init(knownDistanceMM: Double, roomTemperatureC: Double, measuredDirectToEchoMS: Double) {
        self.knownDistanceMM = knownDistanceMM
        self.roomTemperatureC = roomTemperatureC
        self.measuredDirectToEchoMS = measuredDirectToEchoMS
    }
}

public enum CalibrationBuilder {
    /// Two distances identify latency and check the expected sound-speed slope.
    /// This uses an independently measured physical path, not acoustic distance as its own truth.
    public static func create(
        _ a: CalibrationAnchor,
        _ b: CalibrationAnchor,
        routeID: String,
        sampleRate: Double,
        allowedSlopeRelativeError: Double = 0.08,
        residualToleranceMS: Double = 0.12
    ) throws -> ProbeCalibration {
        guard a.knownDistanceMM.isFinite, b.knownDistanceMM.isFinite,
              a.knownDistanceMM > 0, b.knownDistanceMM > 0,
              abs(a.knownDistanceMM - b.knownDistanceMM) >= 100,
              abs(a.roomTemperatureC - b.roomTemperatureC) <= 0.5,
              let ca = ProbeMath.airSpeed(a.roomTemperatureC),
              let cb = ProbeMath.airSpeed(b.roomTemperatureC),
              a.measuredDirectToEchoMS.isFinite, b.measuredDirectToEchoMS.isFinite,
              a.measuredDirectToEchoMS > 0, b.measuredDirectToEchoMS > 0,
              sampleRate.isFinite, sampleRate >= 16_000, !routeID.isEmpty else {
            throw ProbeError.invalidCalibration
        }
        let predictedA = 2 * a.knownDistanceMM / ca // mm / (m/s) = ms
        let predictedB = 2 * b.knownDistanceMM / cb
        let observedDelta = b.measuredDirectToEchoMS - a.measuredDirectToEchoMS
        let expectedDelta = predictedB - predictedA
        guard abs(expectedDelta) > 0.1,
              abs(observedDelta - expectedDelta) / abs(expectedDelta) <= allowedSlopeRelativeError else {
            throw ProbeError.invalidCalibration
        }
        let latencyA = a.measuredDirectToEchoMS - predictedA
        let latencyB = b.measuredDirectToEchoMS - predictedB
        let latency = (latencyA + latencyB) / 2
        guard latency >= 0, abs(latencyA - latencyB) / 2 <= residualToleranceMS else {
            throw ProbeError.invalidCalibration
        }
        return ProbeCalibration(
            id: UUID(),
            routeID: routeID,
            sampleRate: sampleRate,
            knownDistance1MM: a.knownDistanceMM,
            knownDistance2MM: b.knownDistanceMM,
            calibratedLatencyMS: latency,
            referenceRoomTempC: (a.roomTemperatureC + b.roomTemperatureC) / 2,
            maximumPathResidualMS: residualToleranceMS,
            createdAt: Date()
        )
    }
}

public enum ProbeStatus: String, Codable, Equatable, Sendable {
    case consistent
    case disagreement
    case insufficientEvidence
    case requestVision
}

public struct RingingDiagnostic: Codable, Equatable, Sendable {
    public let ringingDetected: Bool
    public let ringingTailDB: Double?

    public init(ringingDetected: Bool, ringingTailDB: Double?) {
        self.ringingDetected = ringingDetected
        self.ringingTailDB = ringingTailDB
    }
}

public struct DirectSubtractionResult: Equatable, Sendable {
    public let cleanedCapture: ProbeCapture
    public let directPeakShiftSamples: Int
    public let residualEnergyRatioDB: Double
    public let subtractionQualityAcceptable: Bool
}

/// Known-signal direct-path filtering & transducer ringing diagnostics (LA-SELF-MEASURE-WAVEFORM-001).
/// Never overwrites original raw captures; always returns derived outputs with explicit diagnostics.
public enum DirectPathFilter {
    /// Inspects post-pulse tail energy (0.2–1.2 ms after direct pulse end) relative to the direct pulse RMS.
    /// Flags speaker/mic ringing when tail energy exceeds `thresholdDB` (provisional -22 dB).
    public static func detectSpeakerRinging(
        capture: ProbeCapture,
        signal: ProbeSignal,
        directIndex: Int,
        thresholdDB: Double = -22.0
    ) -> RingingDiagnostic {
        let m = signal.samples.count
        let directEnd = directIndex + m
        let tailStart = directEnd + max(2, Int((0.0002 * capture.sampleRate).rounded()))
        let tailEnd = directEnd + max(16, Int((0.0012 * capture.sampleRate).rounded()))
        guard directIndex >= 0, tailEnd <= capture.samples.count, tailStart < tailEnd, m > 0 else {
            return RingingDiagnostic(ringingDetected: false, ringingTailDB: nil)
        }
        let dirEnergy = capture.samples[directIndex..<directEnd].reduce(0.0) { $0 + Double($1) * Double($1) } / Double(m)
        let tailCount = tailEnd - tailStart
        let tailEnergy = capture.samples[tailStart..<tailEnd].reduce(0.0) { $0 + Double($1) * Double($1) } / Double(tailCount)
        guard dirEnergy > 1e-12 else {
            return RingingDiagnostic(ringingDetected: false, ringingTailDB: nil)
        }
        let ratioDB = 10.0 * log10(max(tailEnergy / dirEnergy, 1e-12))
        return RingingDiagnostic(
            ringingDetected: ratioDB > thresholdDB,
            ringingTailDB: ratioDB.isFinite ? ratioDB : nil
        )
    }

    /// Subtracts an aligned open-air (no-reflector) reference capture from `capture` to suppress direct bleed
    /// and speaker ringing. Checks residual energy in the direct window so timing jitter or gain drift is flagged.
    public static func subtractOpenAirReference(
        capture: ProbeCapture,
        openAirReference: ProbeCapture,
        signal: ProbeSignal,
        maxResidualDB: Double = -14.0
    ) -> DirectSubtractionResult? {
        guard capture.routeID == openAirReference.routeID,
              abs(capture.sampleRate - openAirReference.sampleRate) < 1,
              abs(capture.sampleRate - signal.sampleRate) < 1 else {
            return nil
        }
        let capCorr = ProbeMath.correlations(capture: capture.samples, template: signal.samples)
        let refCorr = ProbeMath.correlations(capture: openAirReference.samples, template: signal.samples)
        guard !capCorr.isEmpty, !refCorr.isEmpty else { return nil }
        let searchLimitCap = min(capCorr.count - 1, Int(capture.sampleRate * 0.25))
        let searchLimitRef = min(refCorr.count - 1, Int(openAirReference.sampleRate * 0.25))
        let capCands = ProbeMath.candidates(capCorr, in: 0...searchLimitCap, minCorrelation: 0.60)
        let refCands = ProbeMath.candidates(refCorr, in: 0...searchLimitRef, minCorrelation: 0.60)
        guard let dCap = ProbeMath.selectDirectCandidate(from: capCands, capture: capture.samples, templateLength: signal.samples.count),
              let dRef = ProbeMath.selectDirectCandidate(from: refCands, capture: openAirReference.samples, templateLength: signal.samples.count) else {
            return nil
        }
        let shift = dCap.sampleIndex - dRef.sampleIndex
        var cleaned = [Float](repeating: 0, count: capture.samples.count)
        for i in capture.samples.indices {
            let ri = i - shift
            let refVal: Float = (ri >= 0 && ri < openAirReference.samples.count) ? openAirReference.samples[ri] : 0
            cleaned[i] = capture.samples[i] - refVal
        }
        let m = signal.samples.count
        let dirEnd = min(capture.samples.count, dCap.sampleIndex + m)
        let origE = capture.samples[dCap.sampleIndex..<dirEnd].reduce(0.0) { $0 + Double($1) * Double($1) }
        let resE = cleaned[dCap.sampleIndex..<dirEnd].reduce(0.0) { $0 + Double($1) * Double($1) }
        let resDB = origE > 1e-12 ? 10.0 * log10(max(resE / origE, 1e-12)) : 0.0
        return DirectSubtractionResult(
            cleanedCapture: ProbeCapture(
                samples: cleaned,
                sampleRate: capture.sampleRate,
                routeID: capture.routeID,
                timestamp: capture.timestamp
            ),
            directPeakShiftSamples: shift,
            residualEnergyRatioDB: resDB,
            subtractionQualityAcceptable: resDB <= maxResidualDB
        )
    }
}

public struct SelfMeasurement: Equatable, Sendable {
    public let status: ProbeStatus
    public let acousticDistanceMM: Double?
    public let operatorDistanceMM: Double?
    public let estimatedAirTemperatureC: Double?
    public let predictedEchoMS: Double?
    public let observedEchoMS: Double?
    public let residualMS: Double?
    public let directCorrelation: Double?
    public let echoCorrelation: Double?
    public let phoneThermalState: String
    public let reason: String
    public let waveformID: String
    public let echoCandidates: [EchoCandidate]
    public let ringingDetected: Bool
    public let ringingTailDB: Double?
    public let usedDirectSubtraction: Bool
    public let detectionMode: EchoDetectionMode
    public var userPrompt: String? { status == .requestVision ? "Can I see it?" : nil }

    public init(
        status: ProbeStatus,
        acousticDistanceMM: Double?,
        operatorDistanceMM: Double?,
        estimatedAirTemperatureC: Double?,
        predictedEchoMS: Double?,
        observedEchoMS: Double?,
        residualMS: Double?,
        directCorrelation: Double?,
        echoCorrelation: Double?,
        phoneThermalState: String,
        reason: String,
        waveformID: String = "CUSTOM_PROBE",
        echoCandidates: [EchoCandidate] = [],
        ringingDetected: Bool = false,
        ringingTailDB: Double? = nil,
        usedDirectSubtraction: Bool = false,
        detectionMode: EchoDetectionMode = .positiveCorrelationM0
    ) {
        self.status = status
        self.acousticDistanceMM = acousticDistanceMM
        self.operatorDistanceMM = operatorDistanceMM
        self.estimatedAirTemperatureC = estimatedAirTemperatureC
        self.predictedEchoMS = predictedEchoMS
        self.observedEchoMS = observedEchoMS
        self.residualMS = residualMS
        self.directCorrelation = directCorrelation
        self.echoCorrelation = echoCorrelation
        self.phoneThermalState = phoneThermalState
        self.reason = reason
        self.waveformID = waveformID
        self.echoCandidates = echoCandidates
        self.ringingDetected = ringingDetected
        self.ringingTailDB = ringingTailDB
        self.usedDirectSubtraction = usedDirectSubtraction
        self.detectionMode = detectionMode
    }
}

/// Side-by-side audit record comparing M0 (positive Pearson) and M2 (analytic envelope)
/// on the exact same unchanged recording (LA-ENVELOPE-DETECT-001).
public struct EnvelopeComparisonResult: Equatable, Sendable {
    public let m0: SelfMeasurement
    public let m2: SelfMeasurement
    public let decisionChanged: Bool
    public let m0WasAmbiguous: Bool
    public let convertedAmbiguousToConsistent: Bool
    public let delayDeltaMS: Double?
    public let distanceDeltaMM: Double?
    public let auditNote: String
}

public enum ActiveMeasuringStick {
    public static func evaluate(
        capture: ProbeCapture,
        signal: ProbeSignal,
        calibration: ProbeCalibration,
        roomTempC: Double?,
        operatorDistanceMM: Double?,
        phoneThermalState: String,
        distanceToleranceMM: Double = 30,
        openAirReference: ProbeCapture? = nil,
        detectionMode: EchoDetectionMode = .positiveCorrelationM0
    ) -> SelfMeasurement {
        func fail(
            _ reason: String,
            vision: Bool = false,
            directCorr: Double? = nil,
            candidates: [EchoCandidate] = [],
            ringing: RingingDiagnostic = RingingDiagnostic(ringingDetected: false, ringingTailDB: nil),
            usedSub: Bool = false
        ) -> SelfMeasurement {
            SelfMeasurement(
                status: vision ? .requestVision : .insufficientEvidence,
                acousticDistanceMM: nil,
                operatorDistanceMM: operatorDistanceMM,
                estimatedAirTemperatureC: nil,
                predictedEchoMS: nil,
                observedEchoMS: nil,
                residualMS: nil,
                directCorrelation: directCorr,
                echoCorrelation: candidates.first?.correlation,
                phoneThermalState: phoneThermalState,
                reason: reason,
                waveformID: signal.id,
                echoCandidates: candidates,
                ringingDetected: ringing.ringingDetected,
                ringingTailDB: ringing.ringingTailDB,
                usedDirectSubtraction: usedSub,
                detectionMode: detectionMode
            )
        }
        guard phoneThermalState != "serious", phoneThermalState != "critical" else {
            return fail("DEVICE_THERMAL_CONSTRAINT")
        }
        guard capture.routeID == calibration.routeID,
              abs(capture.sampleRate - calibration.sampleRate) < 1,
              abs(signal.sampleRate - capture.sampleRate) < 1 else {
            return fail("ROUTE_OR_SAMPLE_RATE_CHANGED")
        }
        guard let temp = roomTempC, let speed = ProbeMath.airSpeed(temp),
              let d = operatorDistanceMM, d.isFinite, d > 0, d < 5000,
              distanceToleranceMM.isFinite, distanceToleranceMM > 0 else {
            return fail("TEMPERATURE_OR_DISTANCE_REFERENCE_MISSING")
        }

        let rawCorrelations: [Double]
        switch detectionMode {
        case .positiveCorrelationM0:
            rawCorrelations = ProbeMath.correlations(capture: capture.samples, template: signal.samples)
        case .analyticEnvelopeM2:
            guard let quad = signal.quadratureSamples, quad.count == signal.samples.count else {
                return fail("QUADRATURE_TEMPLATE_MISSING")
            }
            rawCorrelations = ProbeMath.analyticEnvelopeCorrelations(
                capture: capture.samples,
                inPhaseTemplate: signal.samples,
                quadratureTemplate: quad
            )
        }
        guard !rawCorrelations.isEmpty else { return fail("INVALID_CAPTURE") }
        let sr = capture.sampleRate
        // Direct coupling search is restricted to the beginning of the capture after preroll.
        // Production integration should align AVAudioTime host timestamps and verify this window.
        let directWindow = 0...min(rawCorrelations.count - 1, Int(sr * 0.25))
        let directs = ProbeMath.candidates(rawCorrelations, in: directWindow, minCorrelation: 0.60)
        guard let direct = ProbeMath.selectDirectCandidate(
            from: directs,
            capture: capture.samples,
            templateLength: signal.samples.count
        ) else { return fail("DIRECT_REFERENCE_MISSING", vision: true) }

        let ringing = DirectPathFilter.detectSpeakerRinging(
            capture: capture,
            signal: signal,
            directIndex: direct.sampleIndex
        )

        var echoCorrelations = rawCorrelations
        var usedSub = false
        if let ref = openAirReference {
            guard let sub = DirectPathFilter.subtractOpenAirReference(
                capture: capture,
                openAirReference: ref,
                signal: signal
            ) else {
                return fail("DIRECT_SUBTRACTION_FAILED", directCorr: direct.correlation, ringing: ringing)
            }
            switch detectionMode {
            case .positiveCorrelationM0:
                echoCorrelations = ProbeMath.correlations(capture: sub.cleanedCapture.samples, template: signal.samples)
            case .analyticEnvelopeM2:
                guard let quad = signal.quadratureSamples, quad.count == signal.samples.count else {
                    return fail("QUADRATURE_TEMPLATE_MISSING", directCorr: direct.correlation, ringing: ringing)
                }
                echoCorrelations = ProbeMath.analyticEnvelopeCorrelations(
                    capture: sub.cleanedCapture.samples,
                    inPhaseTemplate: signal.samples,
                    quadratureTemplate: quad
                )
            }
            usedSub = true
        }

        let predictedDelayMS = 2 * d / speed + calibration.calibratedLatencyMS
        let center = direct.sampleIndex + Int((predictedDelayMS / 1000 * sr).rounded())
        let timingToleranceMS = max(calibration.maximumPathResidualMS, 2 * distanceToleranceMM / speed)
        let radius = max(3, Int(ceil(timingToleranceMS / 1000 * sr)))
        let lower = max(direct.sampleIndex + 2, center - radius)
        let upper = min(echoCorrelations.count - 1, center + radius)
        guard lower <= upper else {
            return fail("ECHO_OUTSIDE_CAPTURE", vision: true, directCorr: direct.correlation, ringing: ringing, usedSub: usedSub)
        }
        // M0 keeps compressedPulseWidthSamples (~sr/BW) bit-for-bit; M2 uses envelopeExclusionSamples (>=10).
        let pulseExclusion: Int
        switch detectionMode {
        case .positiveCorrelationM0:
            pulseExclusion = ProbeMath.compressedPulseWidthSamples(sampleRate: sr, bandwidthHz: signal.bandwidthHz)
        case .analyticEnvelopeM2:
            pulseExclusion = ProbeMath.envelopeExclusionSamples(sampleRate: sr, bandwidthHz: signal.bandwidthHz)
        }
        let echoes = ProbeMath.candidates(
            echoCorrelations,
            in: lower...upper,
            minCorrelation: 0.55,
            exclusionSamples: pulseExclusion
        ).filter { $0.sampleIndex > direct.sampleIndex }
        guard let echo = echoes.first else {
            return fail("NO_TIMING_CONSISTENT_ECHO", vision: true, directCorr: direct.correlation, ringing: ringing, usedSub: usedSub)
        }
        if echoes.count > 1 && echoes[1].correlation >= 0.85 * echo.correlation {
            return fail(
                "AMBIGUOUS_MULTIPATH_ECHO",
                vision: true,
                directCorr: direct.correlation,
                candidates: echoes,
                ringing: ringing,
                usedSub: usedSub
            )
        }
        let observedMS = Double(echo.sampleIndex - direct.sampleIndex) / sr * 1000
        let propagationMS = observedMS - calibration.calibratedLatencyMS
        guard propagationMS > 0 else {
            return fail("INVALID_PROPAGATION_TIME", vision: true, directCorr: direct.correlation, candidates: echoes, ringing: ringing, usedSub: usedSub)
        }
        let acousticDistance = propagationMS * speed / 2
        let residual = observedMS - predictedDelayMS
        // Temperature inversion uses an independent geometric distance and calibrated latency.
        let inferredSpeed = 2 * d / propagationMS
        let inferredTemperature = (inferredSpeed - 331.3) / 0.606
        let plausibleTemp = inferredTemperature.isFinite && (-20...50).contains(inferredTemperature)
        let withinDistance = abs(acousticDistance - d) <= distanceToleranceMM
        return SelfMeasurement(
            status: withinDistance ? .consistent : .disagreement,
            acousticDistanceMM: acousticDistance,
            operatorDistanceMM: d,
            estimatedAirTemperatureC: plausibleTemp ? inferredTemperature : nil,
            predictedEchoMS: predictedDelayMS,
            observedEchoMS: observedMS,
            residualMS: residual,
            directCorrelation: direct.correlation,
            echoCorrelation: echo.correlation,
            phoneThermalState: phoneThermalState,
            reason: withinDistance ? "CALIBRATED_AIR_PATH_CONSISTENT" : "GEOMETRY_TEMPERATURE_DISAGREEMENT",
            waveformID: signal.id,
            echoCandidates: echoes,
            ringingDetected: ringing.ringingDetected,
            ringingTailDB: ringing.ringingTailDB,
            usedDirectSubtraction: usedSub,
            detectionMode: detectionMode
        )
    }

    /// Runs M0 and M2 side-by-side on the exact same unchanged recording, explicitly auditing
    /// any decision change and flagging if an ambiguous M0 multipath case was converted to consistent.
    public static func evaluateComparison(
        capture: ProbeCapture,
        signal: ProbeSignal,
        calibration: ProbeCalibration,
        roomTempC: Double?,
        operatorDistanceMM: Double?,
        phoneThermalState: String,
        distanceToleranceMM: Double = 30,
        openAirReference: ProbeCapture? = nil
    ) -> EnvelopeComparisonResult {
        let m0 = evaluate(
            capture: capture,
            signal: signal,
            calibration: calibration,
            roomTempC: roomTempC,
            operatorDistanceMM: operatorDistanceMM,
            phoneThermalState: phoneThermalState,
            distanceToleranceMM: distanceToleranceMM,
            openAirReference: openAirReference,
            detectionMode: .positiveCorrelationM0
        )
        let m2 = evaluate(
            capture: capture,
            signal: signal,
            calibration: calibration,
            roomTempC: roomTempC,
            operatorDistanceMM: operatorDistanceMM,
            phoneThermalState: phoneThermalState,
            distanceToleranceMM: distanceToleranceMM,
            openAirReference: openAirReference,
            detectionMode: .analyticEnvelopeM2
        )
        let changed = (m0.status != m2.status) || (m0.reason != m2.reason)
        let m0Ambig = (m0.reason == "AMBIGUOUS_MULTIPATH_ECHO")
        let convertedAmbig = m0Ambig && (m2.status == .consistent)
        let delayDelta: Double? = {
            guard let t0 = m0.observedEchoMS, let t2 = m2.observedEchoMS else { return nil }
            return t2 - t0
        }()
        let distDelta: Double? = {
            guard let d0 = m0.acousticDistanceMM, let d2 = m2.acousticDistanceMM else { return nil }
            return d2 - d0
        }()
        let note: String
        if convertedAmbig {
            note = "AMBIGUOUS_M0_CONVERTED_TO_CONSISTENT_REQUIRES_REVIEW: M0=\(m0.reason) -> M2=\(m2.reason)"
        } else if changed {
            note = "DECISION_CHANGED: M0=\(m0.status.rawValue)(\(m0.reason)) -> M2=\(m2.status.rawValue)(\(m2.reason))"
        } else {
            note = "DECISION_UNCHANGED: \(m2.status.rawValue)(\(m2.reason))"
        }
        return EnvelopeComparisonResult(
            m0: m0,
            m2: m2,
            decisionChanged: changed,
            m0WasAmbiguous: m0Ambig,
            convertedAmbiguousToConsistent: convertedAmbig,
            delayDeltaMS: delayDelta,
            distanceDeltaMM: distDelta,
            auditNote: note
        )
    }
}

public struct SelfMeasureBaselineRecord: Codable, Equatable, Sendable {
    public let calibration: ProbeCalibration
    public let operatorDistanceMM: Double
    public let ambientTempC: Double
    public let acousticDistanceMM: Double
    public let echoDelayMS: Double
    public let residualMS: Double
    public let phoneThermalState: String
    public let capturedAt: Date

    public init(
        calibration: ProbeCalibration,
        operatorDistanceMM: Double,
        ambientTempC: Double,
        acousticDistanceMM: Double,
        echoDelayMS: Double,
        residualMS: Double,
        phoneThermalState: String,
        capturedAt: Date = Date()
    ) {
        self.calibration = calibration
        self.operatorDistanceMM = operatorDistanceMM
        self.ambientTempC = ambientTempC
        self.acousticDistanceMM = acousticDistanceMM
        self.echoDelayMS = echoDelayMS
        self.residualMS = residualMS
        self.phoneThermalState = phoneThermalState
        self.capturedAt = capturedAt
    }
}

public enum SelfMeasureBaselineStore {
    public static func save(_ records: [SelfMeasureBaselineRecord], to url: URL) throws {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(records).write(to: url, options: .atomic)
    }

    public static func load(from url: URL) throws -> [SelfMeasureBaselineRecord] {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try d.decode([SelfMeasureBaselineRecord].self, from: Data(contentsOf: url))
    }
}
