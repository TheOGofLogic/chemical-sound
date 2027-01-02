import Foundation

// LA-NARROWBAND-AUDIT-001 | Isolated Automated Audit Module for Proposed Ultrasonic-Inspired Ranging
//
// Strictly additive & isolated from live Build 62 UI, frozen CompilerValidationPolicy, Audio/, and Waveforms/.
// Evaluates the real engineering tradeoffs of:
//   - Short 0.4 ms (6–8 cycle) 15–19 kHz narrowband bursts vs. longer 3.33 ms broadband chirps
//   - Zero-phase 15–19 kHz bandpass filtering against low-frequency room rumble
//   - Transmit near-field blanking + Gate-Before-Select [294, 306] mm + Reflector Baseline Signature
//   - 5-ping median aggregation with IQR spread & outlier rejection

public struct LANarrowbandFivePingResult: Equatable, Sendable {
    public let status: LAReflectorGateStatus
    public let validPingCount: Int
    public let totalPingCount: Int
    public let medianDistanceMM: Double?
    public let iqrDistanceMM: Double?
    public let medianAirTempC: Double?
    public let outlierOrFailedPingCount: Int
    public let pingOutcomes: [LAGatedReflectorOutcome]
}

public struct LANarrowbandTradeoffRow: Equatable, Sendable {
    public let scenario: String
    public let waveformName: String
    public let trialCount: Int
    public let verifiedCount: Int
    public let medianErrorMM: Double?
    public let rmseMM: Double?
    public let overlapEnergyRatio: Double?
}

public enum LANarrowbandBurstAuditLab {

    /// Generates a short Hann-windowed narrowband linear FM burst in the near-ultrasonic 15–19 kHz band
    /// (~0.40 ms => ~19 samples at 48 kHz => ~6.8 cycles centered at 17 kHz).
    public static func makeNarrowbandBurst(
        sampleRate: Double = 48_000,
        durationMS: Double = 0.40,
        startHz: Double = 15_000,
        endHz: Double = 19_000
    ) -> [Float] {
        let count = max(12, Int((durationMS / 1_000.0 * sampleRate).rounded()))
        let dur = Double(count) / sampleRate
        return (0..<count).map { i in
            let t = Double(i) / sampleRate
            let win = 0.5 - 0.5 * cos(2.0 * .pi * Double(i) / Double(max(1, count - 1)))
            let phase = 2.0 * .pi * (startHz * t + 0.5 * (endHz - startHz) / dur * t * t)
            return Float(win * sin(phase))
        }
    }

    /// Baseline longer broadband chirp (3.33 ms, 1.8–7.2 kHz) for head-to-head tradeoff benchmarking.
    public static func makeBaselineLongChirp(
        sampleRate: Double = 48_000,
        durationMS: Double = 3.3333,
        startHz: Double = 1_800,
        endHz: Double = 7_200
    ) -> [Float] {
        let count = max(32, Int((durationMS / 1_000.0 * sampleRate).rounded()))
        let dur = Double(count) / sampleRate
        return (0..<count).map { i in
            let t = Double(i) / sampleRate
            let win = 0.5 - 0.5 * cos(2.0 * .pi * Double(i) / Double(max(1, count - 1)))
            let phase = 2.0 * .pi * (startHz * t + 0.5 * (endHz - startHz) / dur * t * t)
            return Float(win * sin(phase))
        }
    }

    /// Zero-phase (forward + backward) 2nd-order Butterworth bandpass filter (`filtfilt`)
    /// so group-delay phase shift is 0.000 ms while attenuating out-of-band room rumble by > 60 dB.
    public static func zeroPhaseBandpassFilter(
        samples: [Float],
        sampleRate: Double,
        lowCutHz: Double = 14_200,
        highCutHz: Double = 19_800
    ) -> [Float] {
        guard samples.count >= 8, sampleRate > highCutHz * 2.05, lowCutHz > 50, highCutHz > lowCutHz else {
            return samples
        }
        let hp = makeBiquadHighPass(cutoffHz: lowCutHz, sampleRate: sampleRate, q: 0.70710678)
        let lp = makeBiquadLowPass(cutoffHz: highCutHz, sampleRate: sampleRate, q: 0.70710678)

        // Two cascaded zero-phase passes (4th-order effective skirt) for sharp low-frequency room-noise rejection
        var x = samples.map { Double($0) }
        for _ in 0..<2 {
            x = filtfilt(x, coeffs: hp)
            x = filtfilt(x, coeffs: lp)
        }
        return x.map { Float($0) }
    }

    /// Evaluates a single gated reflector ping using optional zero-phase bandpass pre-filtering,
    /// supporting short 0.40 ms (~19 sample) narrowband bursts as well as longer chirps without modifying Build 62 files.
    public static func evaluateSinglePing(
        rxSamples: [Float],
        txSamples: [Float],
        sampleRate: Double,
        reflectorBaseline: LAReflectorBaselineSignature,
        applyNarrowbandFilter: Bool,
        lowCutHz: Double = 14_200,
        highCutHz: Double = 19_800,
        ambientTempC: Double = 21.0
    ) -> LAGatedReflectorOutcome {
        let processedRX = applyNarrowbandFilter
            ? zeroPhaseBandpassFilter(samples: rxSamples, sampleRate: sampleRate, lowCutHz: lowCutHz, highCutHz: highCutHz)
            : rxSamples
        let processedTX = applyNarrowbandFilter
            ? zeroPhaseBandpassFilterPadded(samples: txSamples, sampleRate: sampleRate, lowCutHz: lowCutHz, highCutHz: highCutHz)
            : txSamples

        // For long chirps (>= 64 samples), delegate directly to the Build 62 detector.
        if processedTX.count >= 64 {
            return LALinearRegressionWaveSensor.evaluateGatedReflectorMeasurement(
                rxSamples: processedRX,
                txSamples: processedTX,
                sampleRate: sampleRate,
                reflectorBaseline: reflectorBaseline,
                regressionFit: nil,
                ambientTempC: ambientTempC
            )
        }

        // For short narrowband bursts (< 64 samples, e.g. 0.40 ms = 19 samples at 48 kHz),
        // run the exact same 5-step Gate-Before-Select + direct-path cancellation + reflector signature pipeline.
        let gate = reflectorBaseline.hardTimeGateWindowMS(ambientTempC: ambientTempC)
        let minMM = reflectorBaseline.knownDistanceMM * (1.0 - reflectorBaseline.gateRelativeTolerance)
        let maxMM = reflectorBaseline.knownDistanceMM * (1.0 + reflectorBaseline.gateRelativeTolerance)
        let latMS = reflectorBaseline.hardwareLatencyMS

        let allDetected = detectShortBurstCandidates(
            rx: processedRX,
            tx: processedTX,
            sampleRate: sampleRate,
            minDelayMS: 0.02,
            maxDelayMS: max(10.0, gate.maxMS + 2.0),
            airTempC: ambientTempC,
            latencyMS: latMS,
            maxCandidates: 12
        )

        let qualifying = detectShortBurstCandidates(
            rx: processedRX,
            tx: processedTX,
            sampleRate: sampleRate,
            minDelayMS: max(reflectorBaseline.nearFieldDeadZoneMS, gate.minMS),
            maxDelayMS: gate.maxMS,
            airTempC: ambientTempC,
            latencyMS: latMS,
            maxCandidates: 6
        )
        let rejectedOutside = max(0, allDetected.count - qualifying.count)

        guard !qualifying.isEmpty,
              let outcome = LALinearRegressionWaveSensor.evaluateWaveMeasurement(
                  candidates: qualifying,
                  regressionFit: nil,
                  expectedDistanceMM: reflectorBaseline.knownDistanceMM,
                  referenceAirTempC: ambientTempC
              ) else {
            return LAGatedReflectorOutcome(
                status: .distanceUnresolved,
                reason: String(format: "DISTANCE_UNRESOLVED: No qualifying narrowband echo inside [%.3f, %.3f] ms (%.1f–%.1f mm).", gate.minMS, gate.maxMS, minMM, maxMM),
                hardGateMinMS: gate.minMS,
                hardGateMaxMS: gate.maxMS,
                hardGateMinMM: minMM,
                hardGateMaxMM: maxMM,
                allDetectedCandidates: allDetected,
                qualifyingCandidates: qualifying,
                rejectedOutsideGateCount: rejectedOutside,
                measurement: nil
            )
        }

        let selected = outcome.selectedWave
        if reflectorBaseline.baselineEchoAmplitudeRMS > 1e-6 {
            let ampRatio = selected.echoAmplitudeRMS / reflectorBaseline.baselineEchoAmplitudeRMS
            if ampRatio < 0.50 || ampRatio > 1.85 {
                return LAGatedReflectorOutcome(
                    status: .reflectorSignatureMismatch,
                    reason: String(format: "Narrowband echo failed amplitude signature (ratio %.2f×).", ampRatio),
                    hardGateMinMS: gate.minMS,
                    hardGateMaxMS: gate.maxMS,
                    hardGateMinMM: minMM,
                    hardGateMaxMM: maxMM,
                    allDetectedCandidates: allDetected,
                    qualifyingCandidates: qualifying,
                    rejectedOutsideGateCount: rejectedOutside,
                    measurement: nil
                )
            }
        }
        if reflectorBaseline.baselineCorrelationScore > 0.10 {
            let minCorr = min(0.25, reflectorBaseline.baselineCorrelationScore * 0.50)
            if selected.correlationScore < minCorr {
                return LAGatedReflectorOutcome(
                    status: .reflectorSignatureMismatch,
                    reason: String(format: "Narrowband echo failed correlation floor (%.2f < %.2f).", selected.correlationScore, minCorr),
                    hardGateMinMS: gate.minMS,
                    hardGateMaxMS: gate.maxMS,
                    hardGateMinMM: minMM,
                    hardGateMaxMM: maxMM,
                    allDetectedCandidates: allDetected,
                    qualifyingCandidates: qualifying,
                    rejectedOutsideGateCount: rejectedOutside,
                    measurement: nil
                )
            }
        }

        return LAGatedReflectorOutcome(
            status: .verifiedReflectorMatch,
            reason: String(format: "Verified narrowband reflector inside [%.3f, %.3f] ms (%d out-of-window dropped).", gate.minMS, gate.maxMS, rejectedOutside),
            hardGateMinMS: gate.minMS,
            hardGateMaxMS: gate.maxMS,
            hardGateMinMM: minMM,
            hardGateMaxMM: maxMM,
            allDetectedCandidates: allDetected,
            qualifyingCandidates: qualifying,
            rejectedOutsideGateCount: rejectedOutside,
            measurement: outcome
        )
    }

    /// Zero-padded zero-phase bandpass for short templates (`tx`) so filter impulse ringing is not asymmetrically clipped at array ends.
    public static func zeroPhaseBandpassFilterPadded(
        samples: [Float],
        sampleRate: Double,
        lowCutHz: Double = 14_200,
        highCutHz: Double = 19_800,
        padCount: Int = 64
    ) -> [Float] {
        guard samples.count >= 8 else { return samples }
        var padded = [Float](repeating: 0, count: padCount)
        padded.append(contentsOf: samples)
        padded.append(contentsOf: [Float](repeating: 0, count: padCount))
        let filtered = zeroPhaseBandpassFilter(samples: padded, sampleRate: sampleRate, lowCutHz: lowCutHz, highCutHz: highCutHz)
        return Array(filtered[padCount..<(padCount + samples.count)])
    }

    /// Exact discrete Hilbert quadrature template (`90°` phase shift) for carrier-ripple-free envelope detection.
    private static func hilbertQuadratureTemplate(_ tx: [Float]) -> [Double] {
        let m = tx.count
        var n = 64
        while n < m * 2 { n *= 2 }
        var re = [Double](repeating: 0, count: n)
        var im = [Double](repeating: 0, count: n)
        for k in 0..<n {
            var sr = 0.0
            var si = 0.0
            let w = -2.0 * Double.pi * Double(k) / Double(n)
            for idx in 0..<m {
                let a = w * Double(idx)
                let v = Double(tx[idx])
                sr += v * cos(a)
                si += v * sin(a)
            }
            re[k] = sr
            im[k] = si
        }
        var q = [Double](repeating: 0, count: m)
        let half = n / 2
        for idx in 0..<m {
            var sum = 0.0
            for k in 1..<half {
                let a = 2.0 * Double.pi * Double(k) * Double(idx) / Double(n)
                sum += 2.0 * (im[k] * cos(a) + re[k] * sin(a)) / Double(n)
            }
            q[idx] = sum
        }
        return q
    }

    public static func detectShortBurstCandidates(
        rx: [Float],
        tx: [Float],
        sampleRate: Double,
        minDelayMS: Double,
        maxDelayMS: Double,
        airTempC: Double = 21.0,
        latencyMS: Double = 0.0,
        maxCandidates: Int = 6
    ) -> [LAEchoWaveCandidate] {
        let m = tx.count
        guard m >= 12, rx.count > m + 20, sampleRate >= 8_000, maxDelayMS > minDelayMS else { return [] }
        let searchLimit = min(rx.count - m, Int((0.04 * sampleRate).rounded()) + m)
        guard searchLimit > 4 else { return [] }

        let txQ = hilbertQuadratureTemplate(tx)
        var tEnergy = 0.0
        for v in tx { tEnergy += Double(v) * Double(v) }
        guard tEnergy > 1e-12 else { return [] }
        let tNorm = sqrt(tEnergy)
        let rmsScale = 1.0 / (tNorm * sqrt(Double(m)))

        func matchedFilter(_ sig: [Float]) -> (corr: [Double], env: [Double], inPhase: [Double]) {
            var corr = [Double](repeating: 0.0, count: searchLimit)
            var env = [Double](repeating: 0.0, count: searchLimit)
            var inPhase = [Double](repeating: 0.0, count: searchLimit)
            for lag in 0..<searchLimit {
                var di = 0.0
                var dq = 0.0
                var rEnergy = 0.0
                for j in 0..<m {
                    let rv = Double(sig[lag + j])
                    di += rv * Double(tx[j])
                    dq += rv * txQ[j]
                    rEnergy += rv * rv
                }
                let mag = hypot(di, dq)
                corr[lag] = mag / (tNorm * max(1e-9, sqrt(rEnergy)))
                env[lag] = mag * rmsScale
                inPhase[lag] = di * rmsScale
            }
            return (corr, env, inPhase)
        }

        // Step 1: Earliest smooth Hilbert-envelope peak >= 0.45 * maxEnv (immune to 17 kHz carrier sidelobes AND 5 mm near-field cancellation)
        let (_, directEnv, directIP) = matchedFilter(rx)
        var maxEnv = -Double.infinity
        var bestDirect = 0
        for i in 0..<directEnv.count {
            if directEnv[i] > maxEnv { maxEnv = directEnv[i]; bestDirect = i }
        }
        var directLag = bestDirect
        if maxEnv > 1e-6 {
            let floor = maxEnv * 0.45
            for i in 1..<(directEnv.count - 1) {
                if directEnv[i] >= floor, directEnv[i] >= directEnv[i - 1], directEnv[i] >= directEnv[i + 1] {
                    var best = i
                    var bestIP = -Double.infinity
                    for k in max(1, i - 1)...min(directIP.count - 2, i + 1) {
                        if directIP[k] > bestIP, directIP[k] >= directIP[k - 1], directIP[k] >= directIP[k + 1], directIP[k] > directEnv[i] * 0.5 {
                            bestIP = directIP[k]
                            best = k
                        }
                    }
                    directLag = best
                    break
                }
            }
        }

        // Step 2: Direct-path cancellation
        var residual = rx
        if directLag >= 0 && directLag + m <= residual.count {
            var dot = 0.0
            for j in 0..<m { dot += Double(residual[directLag + j]) * Double(tx[j]) }
            let alpha = Float(dot / tEnergy)
            for j in 0..<m { residual[directLag + j] -= alpha * tx[j] }
        }

        // Step 3: Coarse Hilbert-envelope peak extraction + fine signed in-phase sub-sample refinement
        let (echoCorr, echoEnv, echoIP) = matchedFilter(residual)

        let minOff = max(2, Int((minDelayMS / 1_000.0 * sampleRate).rounded()))
        let maxOff = min(echoEnv.count - 2 - directLag, Int((maxDelayMS / 1_000.0 * sampleRate).rounded()))
        guard maxOff > minOff else { return [] }

        var rawPeaks: [(idx: Int, val: Double)] = []
        for off in minOff...maxOff {
            let idx = directLag + off
            guard idx >= 1 && idx + 1 < echoEnv.count else { continue }
            let e0 = echoEnv[idx]
            if e0 >= echoEnv[idx - 1], e0 >= echoEnv[idx + 1], echoCorr[idx] > 0.12 {
                rawPeaks.append((idx: idx, val: e0))
            }
        }
        rawPeaks.sort { $0.val > $1.val }
        var kept: [LAEchoWaveCandidate] = []
        var keptIdx: [Int] = []
        for p in rawPeaks {
            if keptIdx.contains(where: { abs($0 - p.idx) < 6 }) { continue }
            var refIdx = p.idx
            var useIP = false
            var bestIP = -Double.infinity
            for k in max(1, p.idx - 1)...min(echoIP.count - 2, p.idx + 1) {
                if echoIP[k] > bestIP, echoIP[k] >= echoIP[k - 1], echoIP[k] >= echoIP[k + 1], echoIP[k] > p.val * 0.5 {
                    bestIP = echoIP[k]
                    refIdx = k
                    useIP = true
                }
            }
            let ym = useIP ? echoIP[refIdx - 1] : echoEnv[refIdx - 1]
            let y0 = useIP ? echoIP[refIdx] : echoEnv[refIdx]
            let yp = useIP ? echoIP[refIdx + 1] : echoEnv[refIdx + 1]
            let denom = ym - 2.0 * y0 + yp
            let delta = abs(denom) > 1e-12 ? max(-0.5, min(0.5, 0.5 * (ym - yp) / denom)) : 0.0
            let echoMS = (Double(refIdx - directLag) + delta) * 1_000.0 / sampleRate
            let dMM = LALinearRegressionWaveSensor.distanceFromTemperature(echoTimeMS: echoMS, hardwareLatencyMS: latencyMS, airTempC: airTempC)
            kept.append(
                LAEchoWaveCandidate(
                    echoTimeMS: echoMS,
                    convertedRoundTripDistanceMM: dMM,
                    correlationScore: min(1.0, echoCorr[p.idx]),
                    echoAmplitudeRMS: p.val,
                    baselineResidualMS: nil,
                    baselineProbability: min(1.0, echoCorr[p.idx])
                )
            )
            keptIdx.append(p.idx)
            if kept.count >= maxCandidates { break }
        }
        return kept
    }

    /// Aggregates a 5-ping (or N-ping) burst sequence using robust median + IQR spread,
    /// requiring at least ceil(N/2) verified gated pings (e.g. >= 3 of 5) or returning DISTANCE_UNRESOLVED.
    public static func aggregateMultiPingMedian(
        outcomes: [LAGatedReflectorOutcome]
    ) -> LANarrowbandFivePingResult {
        let total = outcomes.count
        let verified = outcomes.compactMap { o -> (dist: Double, temp: Double?)? in
            guard o.status == .verifiedReflectorMatch, let m = o.measurement else { return nil }
            return (m.acousticDistanceMM, m.airPathTempGatePassed ? m.airPathAcousticTempC : nil)
        }
        let minRequired = max(1, (total + 1) / 2)
        guard verified.count >= minRequired else {
            return LANarrowbandFivePingResult(
                status: .distanceUnresolved,
                validPingCount: verified.count,
                totalPingCount: total,
                medianDistanceMM: nil,
                iqrDistanceMM: nil,
                medianAirTempC: nil,
                outlierOrFailedPingCount: total - verified.count,
                pingOutcomes: outcomes
            )
        }

        let sortedD = verified.map(\.dist).sorted()
        let medD = median(sortedD)
        let q1 = percentile(sortedD, p: 0.25)
        let q3 = percentile(sortedD, p: 0.75)
        let iqr = max(0.0, q3 - q1)

        let validTemps = verified.compactMap(\.temp).sorted()
        let medT = validTemps.isEmpty ? nil : median(validTemps)

        return LANarrowbandFivePingResult(
            status: .verifiedReflectorMatch,
            validPingCount: verified.count,
            totalPingCount: total,
            medianDistanceMM: medD,
            iqrDistanceMM: iqr,
            medianAirTempC: medT,
            outlierOrFailedPingCount: total - verified.count,
            pingOutcomes: outcomes
        )
    }

    /// Computes fraction of a foreground obstacle echo's samples that overlap in time with the target board echo window.
    public static func computeTemporalOverlapRatio(
        pulseSampleCount: Int,
        obstacleDelayMS: Double,
        targetDelayMS: Double,
        sampleRate: Double
    ) -> Double {
        let obsStart = obstacleDelayMS / 1_000.0 * sampleRate
        let obsEnd = obsStart + Double(pulseSampleCount)
        let tgtStart = targetDelayMS / 1_000.0 * sampleRate
        let tgtEnd = tgtStart + Double(pulseSampleCount)
        let overlap = max(0.0, min(obsEnd, tgtEnd) - max(obsStart, tgtStart))
        return overlap / Double(max(1, pulseSampleCount))
    }

    /// Simulates causal transducer / speaker resonant ring-down (damped sinusoid impulse response)
    /// to test how physical speaker ringing extends effective pulse duration inside short obstacle-to-board gaps.
    /// NOTE: Synthetic hardware simulation only — not a substitute for physical iPhone measurements.
    public static func applySimulatedTransducerRinging(
        samples: [Float],
        sampleRate: Double,
        decayTauMS: Double,
        centerHz: Double,
        ringGain: Double = 0.35
    ) -> [Float] {
        guard decayTauMS > 0.0, !samples.isEmpty, sampleRate >= 8_000 else { return samples }
        let kLen = min(256, max(8, Int(ceil(decayTauMS * 5.0 / 1_000.0 * sampleRate))))
        var kernel = [Double](repeating: 0.0, count: kLen)
        kernel[0] = 1.0
        let twoPi = 2.0 * Double.pi
        for k in 1..<kLen {
            let tMS = Double(k) * 1_000.0 / sampleRate
            let tSec = Double(k) / sampleRate
            let env = ringGain * exp(-tMS / decayTauMS)
            kernel[k] = env * cos(twoPi * centerHz * tSec)
        }
        var out = [Float](repeating: 0.0, count: samples.count)
        for i in 0..<samples.count {
            var sum = 0.0
            let lim = min(kLen, i + 1)
            for k in 0..<lim {
                sum += Double(samples[i - k]) * kernel[k]
            }
            out[i] = Float(sum)
        }
        return out
    }

    /// Measures effective pulse support (ms) and post-ringing / post-filter temporal overlap ratio between
    /// obstacle and target echoes where the local RMS envelope stays >= `energyThresholdRatio` of peak.
    public static func computeEffectiveEnvelopeOverlap(
        pulse: [Float],
        applyNarrowbandFilter: Bool,
        ringingTauMS: Double,
        ringingCenterHz: Double,
        obstacleDelayMS: Double,
        targetDelayMS: Double,
        sampleRate: Double,
        energyThresholdRatio: Double = 0.05
    ) -> (effectiveDurationMS: Double, overlapRatio: Double) {
        let pad = 128
        var buf = [Float](repeating: 0.0, count: pad)
        buf.append(contentsOf: pulse)
        buf.append(contentsOf: [Float](repeating: 0.0, count: pad * 2))
        var shaped = applySimulatedTransducerRinging(
            samples: buf,
            sampleRate: sampleRate,
            decayTauMS: ringingTauMS,
            centerHz: ringingCenterHz
        )
        if applyNarrowbandFilter {
            shaped = zeroPhaseBandpassFilter(samples: shaped, sampleRate: sampleRate)
        }
        var env = [Double](repeating: 0.0, count: shaped.count)
        var peak = 0.0
        for i in 0..<shaped.count {
            let lo = max(0, i - 3)
            let hi = min(shaped.count - 1, i + 3)
            var sumSq = 0.0
            for k in lo...hi {
                let v = Double(shaped[k])
                sumSq += v * v
            }
            let rms = sqrt(sumSq / Double(hi - lo + 1))
            env[i] = rms
            if rms > peak { peak = rms }
        }
        guard peak > 1e-12 else { return (0.0, 0.0) }
        let thresh = peak * energyThresholdRatio
        var first = 0
        for i in 0..<env.count {
            if env[i] >= thresh { first = i; break }
        }
        var last = env.count - 1
        for i in stride(from: env.count - 1, through: 0, by: -1) {
            if env[i] >= thresh { last = i; break }
        }
        let effSamples = max(1, last - first + 1)
        let effMS = Double(effSamples) * 1_000.0 / sampleRate
        let gapSamples = max(0.0, (targetDelayMS - obstacleDelayMS) / 1_000.0 * sampleRate)
        let ov = max(0.0, Double(effSamples) - gapSamples) / Double(effSamples)
        return (effMS, ov)
    }

    /// Linear amplitude scale corresponding to a simulated dB hardware attenuation (e.g. 6 dB -> ~0.501, 12 dB -> ~0.251).
    public static func simulatedAttenuationScale(attenuationDB: Double) -> Float {
        Float(pow(10.0, -max(0.0, attenuationDB) / 20.0))
    }

    // MARK: - Internal Biquad & Quantile Helpers

    private struct BiquadCoeffs {
        let b0, b1, b2, a1, a2: Double
    }

    private static func makeBiquadLowPass(cutoffHz: Double, sampleRate: Double, q: Double) -> BiquadCoeffs {
        let w0 = 2.0 * Double.pi * cutoffHz / sampleRate
        let cosW = cos(w0)
        let alpha = sin(w0) / (2.0 * q)
        let a0 = 1.0 + alpha
        return BiquadCoeffs(
            b0: ((1.0 - cosW) * 0.5) / a0,
            b1: (1.0 - cosW) / a0,
            b2: ((1.0 - cosW) * 0.5) / a0,
            a1: (-2.0 * cosW) / a0,
            a2: (1.0 - alpha) / a0
        )
    }

    private static func makeBiquadHighPass(cutoffHz: Double, sampleRate: Double, q: Double) -> BiquadCoeffs {
        let w0 = 2.0 * Double.pi * cutoffHz / sampleRate
        let cosW = cos(w0)
        let alpha = sin(w0) / (2.0 * q)
        let a0 = 1.0 + alpha
        return BiquadCoeffs(
            b0: ((1.0 + cosW) * 0.5) / a0,
            b1: -(1.0 + cosW) / a0,
            b2: ((1.0 + cosW) * 0.5) / a0,
            a1: (-2.0 * cosW) / a0,
            a2: (1.0 - alpha) / a0
        )
    }

    private static func applyBiquad(_ x: [Double], coeffs c: BiquadCoeffs) -> [Double] {
        var y = [Double](repeating: 0.0, count: x.count)
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        for i in 0..<x.count {
            let x0 = x[i]
            let y0 = c.b0 * x0 + c.b1 * x1 + c.b2 * x2 - c.a1 * y1 - c.a2 * y2
            y[i] = y0
            x2 = x1; x1 = x0
            y2 = y1; y1 = y0
        }
        return y
    }

    private static func filtfilt(_ x: [Double], coeffs c: BiquadCoeffs) -> [Double] {
        let fwd = applyBiquad(x, coeffs: c)
        let revIn = Array(fwd.reversed())
        let revOut = applyBiquad(revIn, coeffs: c)
        return Array(revOut.reversed())
    }

    private static func median(_ sorted: [Double]) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let mid = sorted.count / 2
        if sorted.count % 2 == 0 {
            return 0.5 * (sorted[mid - 1] + sorted[mid])
        }
        return sorted[mid]
    }

    private static func percentile(_ sorted: [Double], p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        if sorted.count == 1 { return sorted[0] }
        let pos = max(0.0, min(1.0, p)) * Double(sorted.count - 1)
        let lo = Int(floor(pos))
        let hi = Int(ceil(pos))
        let frac = pos - Double(lo)
        return sorted[lo] * (1.0 - frac) + sorted[hi] * frac
    }
}
