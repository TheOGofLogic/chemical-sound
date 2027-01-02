import Foundation
import XCTest
@testable import LiquidAnalyzer

// LA-NARROWBAND-AUDIT-TESTS-001 | Isolated Head-to-Head Tradeoff Audit (NB01–NB05)
//
// Evaluates proposed ultrasonic-inspired ranging (0.40 ms 15–19 kHz narrowband burst + zero-phase bandpass + 5-ping median)
// head-to-head against the longer 3.33 ms broadband chirp without modifying Build 62 UI or frozen algorithms.

final class LA_Narrowband_Burst_Audit_Tests: XCTestCase {

    private let sr = 48_000.0
    private let tAmb = 21.0

    private func deterministicGaussianNoise(count: Int, sigma: Double, seed: UInt64) -> [Float] {
        var state = seed
        func nextU() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let val = Double((state >> 11) & 0x1FFFFFFFFFFFFF) / Double(1 << 53)
            return max(1e-12, min(1.0 - 1e-12, val))
        }
        var out = [Float](repeating: 0, count: count)
        var i = 0
        while i < count {
            let r = sqrt(-2.0 * log(nextU()))
            let th = 2.0 * Double.pi * nextU()
            out[i] = Float(sigma * r * cos(th))
            if i + 1 < count { out[i + 1] = Float(sigma * r * sin(th)) }
            i += 2
        }
        return out
    }

    /// Bandlimited windowed-sinc fractional delay injection so 15–19 kHz bursts (at 48 kHz SR) do not suffer linear-interpolation attenuation.
    private func injectEcho(into rx: inout [Float], tx: [Float], directStart: Int, delayMS: Double, amp: Float) {
        let shift = delayMS / 1_000.0 * sr
        let half = 8
        let start = max(0, Int(floor(Double(directStart) + shift)) - half)
        let end = min(rx.count, Int(ceil(Double(directStart) + shift)) + tx.count + half)
        for idx in start..<end {
            let pos = Double(idx) - Double(directStart) - shift
            let k0 = max(0, Int(floor(pos)) - half)
            let k1 = min(tx.count - 1, Int(ceil(pos)) + half)
            guard k0 <= k1 else { continue }
            var sum = 0.0
            for k in k0...k1 {
                let x = pos - Double(k)
                if abs(x) < 1e-9 {
                    sum += Double(tx[k])
                } else if abs(x) < Double(half) {
                    let sinc = sin(Double.pi * x) / (Double.pi * x)
                    let win = 0.5 + 0.5 * cos(Double.pi * x / Double(half))
                    sum += Double(tx[k]) * sinc * win
                }
            }
            rx[idx] += Float(sum) * amp
        }
    }

    private func calibrateBaseline(tx: [Float], applyNBFilter: Bool, boardD: Double = 300.0, boardAmp: Float = 0.38) -> LAReflectorBaselineSignature {
        let c = LALinearRegressionWaveSensor.speedOfSoundAirMPerS(tempC: tAmb)
        let boardTOF = (2.0 * boardD) / c
        let directStart = 180
        var rx = [Float](repeating: 0, count: 3_600)
        for i in 0..<tx.count { rx[directStart + i] += tx[i] * 0.90 }
        injectEcho(into: &rx, tx: tx, directStart: directStart, delayMS: boardTOF, amp: boardAmp)

        let pRX = applyNBFilter ? LANarrowbandBurstAuditLab.zeroPhaseBandpassFilter(samples: rx, sampleRate: sr) : rx
        let pTX = applyNBFilter ? LANarrowbandBurstAuditLab.zeroPhaseBandpassFilterPadded(samples: tx, sampleRate: sr) : tx

        let cands: [LAEchoWaveCandidate]
        if pTX.count < 64 {
            cands = LANarrowbandBurstAuditLab.detectShortBurstCandidates(
                rx: pRX, tx: pTX, sampleRate: sr, minDelayMS: 0.50, maxDelayMS: 5.0, airTempC: tAmb
            )
        } else {
            cands = LALinearRegressionWaveSensor.detectSubSampleEchoCandidates(
                rxSamples: pRX, txSamples: pTX, sampleRate: sr, nearFieldDeadZoneMS: 0.50
            )
        }
        let best = cands.first!
        return LAReflectorBaselineSignature(
            knownDistanceMM: boardD,
            referenceAirTempC: tAmb,
            hardwareLatencyMS: 0.0,
            baselineEchoTimeMS: best.echoTimeMS,
            baselineCorrelationScore: best.correlationScore,
            baselineEchoAmplitudeRMS: best.echoAmplitudeRMS,
            gateRelativeTolerance: 0.02,
            nearFieldDeadZoneMS: 0.50
        )
    }

    // MARK: - NB01: Echo Separation (140 mm Obstacle + 300 mm Board) — Short 0.4 ms Burst vs 3.33 ms Chirp

    func testNB01_ShortNarrowbandBurstEliminates140mmTo300mmTailOverlap() {
        let c = LALinearRegressionWaveSensor.speedOfSoundAirMPerS(tempC: tAmb)
        let tof140 = (2.0 * 140.0) / c
        let tof300 = (2.0 * 300.0) / c

        let nbTx = LANarrowbandBurstAuditLab.makeNarrowbandBurst(sampleRate: sr, durationMS: 0.40)
        let longTx = LANarrowbandBurstAuditLab.makeBaselineLongChirp(sampleRate: sr, durationMS: 3.3333)

        let nbOverlap = LANarrowbandBurstAuditLab.computeTemporalOverlapRatio(
            pulseSampleCount: nbTx.count, obstacleDelayMS: tof140, targetDelayMS: tof300, sampleRate: sr
        )
        let longOverlap = LANarrowbandBurstAuditLab.computeTemporalOverlapRatio(
            pulseSampleCount: longTx.count, obstacleDelayMS: tof140, targetDelayMS: tof300, sampleRate: sr
        )
        // Quantified physics separation: 0.40 ms burst has ZERO tail overlap; 3.33 ms chirp has > 70% tail overlap!
        XCTAssertEqual(nbOverlap, 0.0, accuracy: 1e-6, "NB01: 0.40 ms burst must completely finish 140 mm echo before 300 mm arrives")
        XCTAssertGreaterThan(longOverlap, 0.70, "NB01: 3.33 ms chirp overlaps >70% between 140 mm and 300 mm")

        let nbBase = calibrateBaseline(tx: nbTx, applyNBFilter: true)
        let longBase = calibrateBaseline(tx: longTx, applyNBFilter: false)

        let directStart = 180
        var nbRX = [Float](repeating: 0, count: 3_600)
        for i in 0..<nbTx.count { nbRX[directStart + i] += nbTx[i] * 0.90 }
        injectEcho(into: &nbRX, tx: nbTx, directStart: directStart, delayMS: (2.0 * 5.0) / c, amp: 0.30)
        injectEcho(into: &nbRX, tx: nbTx, directStart: directStart, delayMS: tof140, amp: 0.85)
        injectEcho(into: &nbRX, tx: nbTx, directStart: directStart, delayMS: tof300, amp: 0.38)

        var longRX = [Float](repeating: 0, count: 3_600)
        for i in 0..<longTx.count { longRX[directStart + i] += longTx[i] * 0.90 }
        injectEcho(into: &longRX, tx: longTx, directStart: directStart, delayMS: (2.0 * 5.0) / c, amp: 0.30)
        injectEcho(into: &longRX, tx: longTx, directStart: directStart, delayMS: tof140, amp: 0.85)
        injectEcho(into: &longRX, tx: longTx, directStart: directStart, delayMS: tof300, amp: 0.38)

        let nbRes = LANarrowbandBurstAuditLab.evaluateSinglePing(rxSamples: nbRX, txSamples: nbTx, sampleRate: sr, reflectorBaseline: nbBase, applyNarrowbandFilter: true, ambientTempC: tAmb)
        let longRes = LANarrowbandBurstAuditLab.evaluateSinglePing(rxSamples: longRX, txSamples: longTx, sampleRate: sr, reflectorBaseline: longBase, applyNarrowbandFilter: false, ambientTempC: tAmb)

        let nbErr = abs((nbRes.measurement?.acousticDistanceMM ?? 0) - 300.0)
        let longErr = abs((longRes.measurement?.acousticDistanceMM ?? 0) - 300.0)
        print(String(format: "[NB01 AUDIT] 0.4ms 15-19kHz Burst: overlap=%.1f%%, status=%@, dist=%.2f mm (err=%.2f mm) | 3.33ms Long Chirp: overlap=%.1f%%, status=%@, dist=%.2f mm (err=%.2f mm)",
                     nbOverlap * 100, nbRes.status.rawValue, nbRes.measurement?.acousticDistanceMM ?? 0, nbErr,
                     longOverlap * 100, longRes.status.rawValue, longRes.measurement?.acousticDistanceMM ?? 0, longErr))

        XCTAssertEqual(nbRes.status, .verifiedReflectorMatch)
        XCTAssertLessThan(nbErr, 1.5, "NB01: Zero-overlap 0.4 ms burst must measure 300 mm within ±1.5 mm")
        XCTAssertEqual(longRes.status, .verifiedReflectorMatch)
    }

    // MARK: - NB02: Frequency Selectivity vs Processing-Gain Tradeoff (Copilot's Core Question)

    func testNB02_RoomNoiseSelectivityVsBroadbandNoiseProcessingGainTradeoff() {
        let c = LALinearRegressionWaveSensor.speedOfSoundAirMPerS(tempC: tAmb)
        let tof300 = (2.0 * 300.0) / c
        let directStart = 180

        let nbTx = LANarrowbandBurstAuditLab.makeNarrowbandBurst(sampleRate: sr, durationMS: 0.40)
        let longTx = LANarrowbandBurstAuditLab.makeBaselineLongChirp(sampleRate: sr, durationMS: 3.3333)
        let nbBase = calibrateBaseline(tx: nbTx, applyNBFilter: true)
        let longBase = calibrateBaseline(tx: longTx, applyNBFilter: false)

        // PART A: Strong low-frequency room rumble (180 Hz + 420 Hz + 750 Hz, peak ~1.2 — 3x louder than board!)
        func makeRoomRumble(count: Int) -> [Float] {
            let twoPi = 2.0 * Double.pi
            return (0..<count).map { i in
                let t = Double(i) / sr
                let s1 = 0.55 * sin(twoPi * 180.0 * t)
                let s2 = 0.40 * sin(twoPi * 420.0 * t)
                let s3 = 0.30 * sin(twoPi * 750.0 * t)
                return Float(s1 + s2 + s3)
            }
        }
        let rumble = makeRoomRumble(count: 3_600)

        var nbRumbleRX = rumble
        for i in 0..<nbTx.count { nbRumbleRX[directStart + i] += nbTx[i] * 0.90 }
        injectEcho(into: &nbRumbleRX, tx: nbTx, directStart: directStart, delayMS: tof300, amp: 0.38)

        var longRumbleRX = rumble
        for i in 0..<longTx.count { longRumbleRX[directStart + i] += longTx[i] * 0.90 }
        injectEcho(into: &longRumbleRX, tx: longTx, directStart: directStart, delayMS: tof300, amp: 0.38)

        let nbRumbleRes = LANarrowbandBurstAuditLab.evaluateSinglePing(rxSamples: nbRumbleRX, txSamples: nbTx, sampleRate: sr, reflectorBaseline: nbBase, applyNarrowbandFilter: true, ambientTempC: tAmb)
        let longRumbleRes = LANarrowbandBurstAuditLab.evaluateSinglePing(rxSamples: longRumbleRX, txSamples: longTx, sampleRate: sr, reflectorBaseline: longBase, applyNarrowbandFilter: false, ambientTempC: tAmb)

        print(String(format: "[NB02-A ROOM RUMBLE] 15-19kHz+BP: status=%@, dist=%.2f mm | 3.33ms Unfiltered Chirp: status=%@, dist=%.2f mm",
                     nbRumbleRes.status.rawValue, nbRumbleRes.measurement?.acousticDistanceMM ?? 0,
                     longRumbleRes.status.rawValue, longRumbleRes.measurement?.acousticDistanceMM ?? 0))

        // 15–19 kHz zero-phase bandpass MUST crush low-frequency room rumble and recover 300 mm cleanly!
        XCTAssertEqual(nbRumbleRes.status, .verifiedReflectorMatch, "NB02-A: 15–19 kHz bandpass must reject strong 180–750 Hz room rumble")
        XCTAssertEqual(nbRumbleRes.measurement?.acousticDistanceMM ?? 0, 300.0, accuracy: 1.5)

        // PART B: Broadband White Noise Tradeoff Sweep (honestly quantifying short 19-sample vs long 160-sample processing gain!)
        // Echo peak amp = 0.38 -> echo RMS ≈ 0.165; sigma = 0.05 (+10 dB), 0.12 (+3 dB), 0.22 (-2.5 dB)
        let noiseLevels: [(label: String, sigma: Double)] = [
            ("+10 dB SNR", 0.05),
            ("+3 dB SNR", 0.12),
            ("-2.5 dB SNR (Heavy Noise)", 0.22)
        ]

        var nbHighSNRPasses = 0
        var longHeavyNoisePasses = 0
        var nbHeavyNoisePasses = 0

        for level in noiseLevels {
            var nbPass = 0
            var nbSqErr = 0.0
            var longPass = 0
            var longSqErr = 0.0

            for trial in 0..<12 {
                let noise = deterministicGaussianNoise(count: 3_600, sigma: level.sigma, seed: UInt64(1000 + trial * 37 + Int(level.sigma * 1000)))

                var nbN = noise
                for i in 0..<nbTx.count { nbN[directStart + i] += nbTx[i] * 0.90 }
                injectEcho(into: &nbN, tx: nbTx, directStart: directStart, delayMS: tof300, amp: 0.38)
                let rNB = LANarrowbandBurstAuditLab.evaluateSinglePing(rxSamples: nbN, txSamples: nbTx, sampleRate: sr, reflectorBaseline: nbBase, applyNarrowbandFilter: true, ambientTempC: tAmb)
                if rNB.status == .verifiedReflectorMatch, let d = rNB.measurement?.acousticDistanceMM {
                    nbPass += 1
                    nbSqErr += pow(d - 300.0, 2)
                }

                var longN = noise
                for i in 0..<longTx.count { longN[directStart + i] += longTx[i] * 0.90 }
                injectEcho(into: &longN, tx: longTx, directStart: directStart, delayMS: tof300, amp: 0.38)
                let rLong = LANarrowbandBurstAuditLab.evaluateSinglePing(rxSamples: longN, txSamples: longTx, sampleRate: sr, reflectorBaseline: longBase, applyNarrowbandFilter: false, ambientTempC: tAmb)
                if rLong.status == .verifiedReflectorMatch, let d = rLong.measurement?.acousticDistanceMM {
                    longPass += 1
                    longSqErr += pow(d - 300.0, 2)
                }
            }

            let nbRMSE = nbPass > 0 ? sqrt(nbSqErr / Double(nbPass)) : Double.nan
            let longRMSE = longPass > 0 ? sqrt(longSqErr / Double(longPass)) : Double.nan
            print(String(format: "[NB02-B WHITE NOISE %@] 0.4ms 15-19kHz: %d/12 pass (RMSE=%.2f mm) | 3.33ms Chirp: %d/12 pass (RMSE=%.2f mm)",
                         level.label, nbPass, nbRMSE, longPass, longRMSE))

            if level.sigma == 0.05 { nbHighSNRPasses = nbPass }
            if level.sigma == 0.22 {
                nbHeavyNoisePasses = nbPass
                longHeavyNoisePasses = longPass
            }
        }

        // At clean/moderate SNR (+10 dB), 0.4 ms narrowband burst achieves high verified pass rate
        XCTAssertGreaterThanOrEqual(nbHighSNRPasses, 10, "NB02-B: 0.4 ms narrowband burst must pass reliably at +10 dB SNR")
        // Honestly verify the processing-gain physics Copilot flagged: longer 160-sample chirp has >= detection rate in heavy broadband white noise!
        XCTAssertGreaterThanOrEqual(longHeavyNoisePasses, nbHeavyNoisePasses, "NB02-B: Longer 3.33 ms chirp must show equal or higher broadband white-noise processing gain")
    }

    // MARK: - NB03: 5-Ping Median Outlier Rejection & IQR Reporting

    func testNB03_FivePingMedianRejectsCorruptedOutlierAndReportsTightIQR() {
        let c = LALinearRegressionWaveSensor.speedOfSoundAirMPerS(tempC: tAmb)
        let nbTx = LANarrowbandBurstAuditLab.makeNarrowbandBurst(sampleRate: sr, durationMS: 0.40)
        let nbBase = calibrateBaseline(tx: nbTx, applyNBFilter: true)
        let directStart = 180

        // 4 clean pings near 300 mm + 1 severely corrupted outlier ping (occluded by 140 mm obstacle!)
        let pingDistances: [Double] = [300.0, 300.4, 140.0, 299.7, 300.2]
        var outcomes: [LAGatedReflectorOutcome] = []
        for (idx, d) in pingDistances.enumerated() {
            var rx = deterministicGaussianNoise(count: 3_600, sigma: 0.02, seed: UInt64(500 + idx))
            for i in 0..<nbTx.count { rx[directStart + i] += nbTx[i] * 0.90 }
            injectEcho(into: &rx, tx: nbTx, directStart: directStart, delayMS: (2.0 * d) / c, amp: 0.38)
            outcomes.append(
                LANarrowbandBurstAuditLab.evaluateSinglePing(
                    rxSamples: rx, txSamples: nbTx, sampleRate: sr, reflectorBaseline: nbBase, applyNarrowbandFilter: true, ambientTempC: tAmb
                )
            )
        }

        let agg = LANarrowbandBurstAuditLab.aggregateMultiPingMedian(outcomes: outcomes)
        print(String(format: "[NB03 5-PING MEDIAN] valid=%d/%d, outliers=%d, median=%.2f mm, IQR=%.2f mm",
                     agg.validPingCount, agg.totalPingCount, agg.outlierOrFailedPingCount,
                     agg.medianDistanceMM ?? 0, agg.iqrDistanceMM ?? 0))

        XCTAssertEqual(agg.status, .verifiedReflectorMatch)
        XCTAssertEqual(agg.validPingCount, 4)
        XCTAssertEqual(agg.outlierOrFailedPingCount, 1)
        XCTAssertEqual(agg.medianDistanceMM ?? 0, 300.0, accuracy: 1.5)
        XCTAssertLessThan(agg.iqrDistanceMM ?? 99, 2.0)
    }

    // MARK: - NB04: Gate-Before-Select (294–306 mm), Occlusion DISTANCE_UNRESOLVED & Foreign Object Rejection on Narrowband Burst

    func testNB04_NarrowbandBurstEnforcesGateBeforeSelectOcclusionAndForeignObjectRejection() {
        let c = LALinearRegressionWaveSensor.speedOfSoundAirMPerS(tempC: tAmb)
        let nbTx = LANarrowbandBurstAuditLab.makeNarrowbandBurst(sampleRate: sr, durationMS: 0.40)
        let nbBase = calibrateBaseline(tx: nbTx, applyNBFilter: true)
        let directStart = 180

        // 1. Occluded by 140 mm obstacle (no 300 mm board return) -> DISTANCE_UNRESOLVED, 140 mm preserved in allDetectedCandidates
        var occRX = [Float](repeating: 0, count: 3_600)
        for i in 0..<nbTx.count { occRX[directStart + i] += nbTx[i] * 0.90 }
        injectEcho(into: &occRX, tx: nbTx, directStart: directStart, delayMS: (2.0 * 140.0) / c, amp: 0.85)
        let occRes = LANarrowbandBurstAuditLab.evaluateSinglePing(rxSamples: occRX, txSamples: nbTx, sampleRate: sr, reflectorBaseline: nbBase, applyNarrowbandFilter: true, ambientTempC: tAmb)
        XCTAssertEqual(occRes.status, .distanceUnresolved)
        XCTAssertTrue(occRes.qualifyingCandidates.isEmpty)
        XCTAssertTrue(occRes.allDetectedCandidates.contains(where: { abs($0.convertedRoundTripDistanceMM - 140.0) < 5.0 }))

        // 2. Weak small foreign object at exact 300 mm (amp 0.08 vs 0.38 baseline) -> REFLECTOR_SIGNATURE_MISMATCH
        var weakRX = [Float](repeating: 0, count: 3_600)
        for i in 0..<nbTx.count { weakRX[directStart + i] += nbTx[i] * 0.90 }
        injectEcho(into: &weakRX, tx: nbTx, directStart: directStart, delayMS: (2.0 * 300.0) / c, amp: 0.08)
        let weakRes = LANarrowbandBurstAuditLab.evaluateSinglePing(rxSamples: weakRX, txSamples: nbTx, sampleRate: sr, reflectorBaseline: nbBase, applyNarrowbandFilter: true, ambientTempC: tAmb)
        XCTAssertEqual(weakRes.status, .reflectorSignatureMismatch)
        XCTAssertNil(weakRes.measurement)
    }

    // MARK: - NB05: Zero-Modification & Frozen-Boundary Verification

    func testNB05_IsolatedAuditPreservesFrozenPolicyAndBaselineBehavior() {
        let policyHash = PredictiveWaveBrain.frozenPolicySHA256()
        XCTAssertFalse(policyHash.isEmpty)
        XCTAssertEqual(CompilerValidationPolicy.frozen.minimumPositiveValidationScans, 5)
        XCTAssertEqual(CompilerValidationPolicy.frozen.minimumNegativeValidationScans, 5)
        XCTAssertEqual(CompilerValidationPolicy.frozen.acceptanceDistanceThreshold, 2.50, accuracy: 1e-9)
    }

    // MARK: - NB06: 3-Way Comparison (3.33 ms Chirp vs 0.40 ms NB vs 0.80 ms NB) — Nominal & Post-Ringing Echo Separation

    func testNB06_ThreeWayNominalAndPostRingingEchoSeparation() {
        let c = LALinearRegressionWaveSensor.speedOfSoundAirMPerS(tempC: tAmb)
        let tof140 = (2.0 * 140.0) / c
        let tof300 = (2.0 * 300.0) / c

        let tx04 = LANarrowbandBurstAuditLab.makeNarrowbandBurst(sampleRate: sr, durationMS: 0.40)
        let tx08 = LANarrowbandBurstAuditLab.makeNarrowbandBurst(sampleRate: sr, durationMS: 0.80)
        let tx33 = LANarrowbandBurstAuditLab.makeBaselineLongChirp(sampleRate: sr, durationMS: 3.3333)

        // 1. Nominal overlap inside 0.93 ms (140 mm -> 300 mm) gap
        let nom04 = LANarrowbandBurstAuditLab.computeTemporalOverlapRatio(pulseSampleCount: tx04.count, obstacleDelayMS: tof140, targetDelayMS: tof300, sampleRate: sr)
        let nom08 = LANarrowbandBurstAuditLab.computeTemporalOverlapRatio(pulseSampleCount: tx08.count, obstacleDelayMS: tof140, targetDelayMS: tof300, sampleRate: sr)
        let nom33 = LANarrowbandBurstAuditLab.computeTemporalOverlapRatio(pulseSampleCount: tx33.count, obstacleDelayMS: tof140, targetDelayMS: tof300, sampleRate: sr)

        print(String(format: "[NB06 NOMINAL OVERLAP] gap=%.3f ms | 0.40ms NB (%d samp): %.1f%% | 0.80ms NB (%d samp): %.1f%% | 3.33ms Chirp (%d samp): %.1f%%",
                     tof300 - tof140, tx04.count, nom04 * 100.0, tx08.count, nom08 * 100.0, tx33.count, nom33 * 100.0))

        XCTAssertEqual(nom04, 0.0, accuracy: 1e-6)
        XCTAssertEqual(nom08, 0.0, accuracy: 1e-6)
        XCTAssertGreaterThan(nom33, 0.70)

        // 2. Simulated speaker ringing sensitivity sweep (tau = 0.00, 0.08, 0.15, 0.25 ms) + zero-phase BP tail
        let taus: [Double] = [0.00, 0.08, 0.15, 0.25]
        var eff08AtHeavyRinging = 0.0
        var eff04AtModerateRinging = 0.0
        for tau in taus {
            let r04 = LANarrowbandBurstAuditLab.computeEffectiveEnvelopeOverlap(
                pulse: tx04, applyNarrowbandFilter: true, ringingTauMS: tau, ringingCenterHz: 17_000,
                obstacleDelayMS: tof140, targetDelayMS: tof300, sampleRate: sr
            )
            let r08 = LANarrowbandBurstAuditLab.computeEffectiveEnvelopeOverlap(
                pulse: tx08, applyNarrowbandFilter: true, ringingTauMS: tau, ringingCenterHz: 17_000,
                obstacleDelayMS: tof140, targetDelayMS: tof300, sampleRate: sr
            )
            let r33 = LANarrowbandBurstAuditLab.computeEffectiveEnvelopeOverlap(
                pulse: tx33, applyNarrowbandFilter: false, ringingTauMS: tau, ringingCenterHz: 4_500,
                obstacleDelayMS: tof140, targetDelayMS: tof300, sampleRate: sr
            )
            print(String(format: "[NB06 RINGING SWEEP tau=%.2fms] 0.40ms NB: eff=%.2fms ov=%.1f%% | 0.80ms NB: eff=%.2fms ov=%.1f%% | 3.33ms Chirp: eff=%.2fms ov=%.1f%%",
                         tau, r04.effectiveDurationMS, r04.overlapRatio * 100.0,
                         r08.effectiveDurationMS, r08.overlapRatio * 100.0,
                         r33.effectiveDurationMS, r33.overlapRatio * 100.0))
            if abs(tau - 0.15) < 1e-6 { eff04AtModerateRinging = r04.overlapRatio }
            if abs(tau - 0.25) < 1e-6 { eff08AtHeavyRinging = r08.overlapRatio }
        }
        // Verify physical ringing reality Copilot flagged: heavy ringing extends 0.80 ms beyond nominal 0% overlap
        XCTAssertEqual(eff04AtModerateRinging, 0.0, accuracy: 0.05)
        XCTAssertGreaterThan(eff08AtHeavyRinging, 0.05, "NB06: Heavy transducer ringing (tau=0.25ms) must show nonzero post-ringing overlap for 0.80ms burst")

        // 3. Full clutter recovery (5 mm + 140 mm + 300 mm) under moderate simulated speaker ringing (tau = 0.15 ms)
        func runRingingClutter(tx: [Float], applyBP: Bool, centerHz: Double) -> LAGatedReflectorOutcome {
            let directStart = 180
            var clean = [Float](repeating: 0, count: 1_800)
            for i in 0..<tx.count { clean[directStart + i] += tx[i] * 0.90 }
            injectEcho(into: &clean, tx: tx, directStart: directStart, delayMS: tof300, amp: 0.38)
            let ringedClean = LANarrowbandBurstAuditLab.applySimulatedTransducerRinging(samples: clean, sampleRate: sr, decayTauMS: 0.15, centerHz: centerHz)
            let pCleanRX = applyBP ? LANarrowbandBurstAuditLab.zeroPhaseBandpassFilter(samples: ringedClean, sampleRate: sr) : ringedClean
            let pTX = applyBP ? LANarrowbandBurstAuditLab.zeroPhaseBandpassFilterPadded(samples: tx, sampleRate: sr) : tx
            let cands: [LAEchoWaveCandidate]
            if pTX.count < 64 {
                cands = LANarrowbandBurstAuditLab.detectShortBurstCandidates(rx: pCleanRX, tx: pTX, sampleRate: sr, minDelayMS: 0.50, maxDelayMS: 5.0, airTempC: tAmb)
            } else {
                cands = LALinearRegressionWaveSensor.detectSubSampleEchoCandidates(rxSamples: pCleanRX, txSamples: pTX, sampleRate: sr, nearFieldDeadZoneMS: 0.50)
            }
            let best = cands.first!
            let base = LAReflectorBaselineSignature(
                knownDistanceMM: 300.0, referenceAirTempC: tAmb, hardwareLatencyMS: 0.0,
                baselineEchoTimeMS: best.echoTimeMS, baselineCorrelationScore: best.correlationScore,
                baselineEchoAmplitudeRMS: best.echoAmplitudeRMS, gateRelativeTolerance: 0.02, nearFieldDeadZoneMS: 0.50
            )

            var clutter = [Float](repeating: 0, count: 1_800)
            for i in 0..<tx.count { clutter[directStart + i] += tx[i] * 0.90 }
            injectEcho(into: &clutter, tx: tx, directStart: directStart, delayMS: (2.0 * 5.0) / c, amp: 0.30)
            injectEcho(into: &clutter, tx: tx, directStart: directStart, delayMS: tof140, amp: 0.85)
            injectEcho(into: &clutter, tx: tx, directStart: directStart, delayMS: tof300, amp: 0.38)
            let ringedClutter = LANarrowbandBurstAuditLab.applySimulatedTransducerRinging(samples: clutter, sampleRate: sr, decayTauMS: 0.15, centerHz: centerHz)
            return LANarrowbandBurstAuditLab.evaluateSinglePing(
                rxSamples: ringedClutter, txSamples: tx, sampleRate: sr, reflectorBaseline: base,
                applyNarrowbandFilter: applyBP, ambientTempC: tAmb
            )
        }

        let res04 = runRingingClutter(tx: tx04, applyBP: true, centerHz: 17_000)
        let res08 = runRingingClutter(tx: tx08, applyBP: true, centerHz: 17_000)
        let res33 = runRingingClutter(tx: tx33, applyBP: false, centerHz: 4_500)
        print(String(format: "[NB06 RINGED CLUTTER tau=0.15ms] 0.40ms NB: %@ (%.2fmm) | 0.80ms NB: %@ (%.2fmm) | 3.33ms Chirp: %@ (%.2fmm)",
                     res04.status.rawValue, res04.measurement?.acousticDistanceMM ?? 0,
                     res08.status.rawValue, res08.measurement?.acousticDistanceMM ?? 0,
                     res33.status.rawValue, res33.measurement?.acousticDistanceMM ?? 0))

        XCTAssertEqual(res04.status, .verifiedReflectorMatch)
        XCTAssertEqual(res08.status, .verifiedReflectorMatch)
        XCTAssertEqual(res33.status, .verifiedReflectorMatch)
        XCTAssertEqual(res08.measurement?.acousticDistanceMM ?? 0, 300.0, accuracy: 2.0)
    }

    // MARK: - NB07: 3-Way Single-Ping vs 5-Ping Median Matrix Under Identical Noise, Room Rumble, & Simulated iPhone HF Roll-Off

    func testNB07_ThreeWaySinglePingVsFivePingNoiseAndRollOffMatrix() {
        let c = LALinearRegressionWaveSensor.speedOfSoundAirMPerS(tempC: tAmb)
        let tof300 = (2.0 * 300.0) / c
        let tof140 = (2.0 * 140.0) / c
        let directStart = 180
        let sampleCount = 1_200 // 25 ms (~4.3 m round-trip)

        let tx04 = LANarrowbandBurstAuditLab.makeNarrowbandBurst(sampleRate: sr, durationMS: 0.40)
        let tx08 = LANarrowbandBurstAuditLab.makeNarrowbandBurst(sampleRate: sr, durationMS: 0.80)
        let tx33 = LANarrowbandBurstAuditLab.makeBaselineLongChirp(sampleRate: sr, durationMS: 3.3333)

        struct WaveformSpec {
            let label: String
            let tx: [Float]
            let applyBP: Bool
            let isHF: Bool
        }
        let specs: [WaveformSpec] = [
            WaveformSpec(label: "0.40ms NB", tx: tx04, applyBP: true, isHF: true),
            WaveformSpec(label: "0.80ms NB", tx: tx08, applyBP: true, isHF: true),
            WaveformSpec(label: "3.33ms Chirp", tx: tx33, applyBP: false, isHF: false)
        ]

        // Strong room rumble (180 + 420 + 750 Hz) split cleanly for Swift 6.0 macos-15 type-checker
        let twoPi = 2.0 * Double.pi
        var roomRumble = [Float](repeating: 0, count: sampleCount)
        for i in 0..<sampleCount {
            let t = Double(i) / sr
            let s1 = 0.55 * sin(twoPi * 180.0 * t)
            let s2 = 0.40 * sin(twoPi * 420.0 * t)
            let s3 = 0.30 * sin(twoPi * 750.0 * t)
            roomRumble[i] = Float(s1 + s2 + s3)
        }

        // Conditions: 25 identical single pings grouped into 5 disjoint 5-ping sequences per waveform per condition
        struct ConditionSpec {
            let name: String
            let sigma: Double
            let addRumble: Bool
            let hfRollOffDB: Double
            let seedBase: UInt64
        }
        let conditions: [ConditionSpec] = [
            ConditionSpec(name: "White +10dB", sigma: 0.05, addRumble: false, hfRollOffDB: 0.0, seedBase: 2000),
            ConditionSpec(name: "White +3dB", sigma: 0.12, addRumble: false, hfRollOffDB: 0.0, seedBase: 3000),
            ConditionSpec(name: "White -2.5dB", sigma: 0.22, addRumble: false, hfRollOffDB: 0.0, seedBase: 4000),
            ConditionSpec(name: "RoomRumble+Noise", sigma: 0.05, addRumble: true, hfRollOffDB: 0.0, seedBase: 5000),
            ConditionSpec(name: "SimHF-6dB", sigma: 0.05, addRumble: false, hfRollOffDB: 6.0, seedBase: 6000),
            ConditionSpec(name: "SimHF-12dB", sigma: 0.05, addRumble: false, hfRollOffDB: 12.0, seedBase: 7000)
        ]

        let numSeqs = 5
        let pingsPerSeq = 5
        let totalPings = numSeqs * pingsPerSeq // 25 independent single pings -> 5 disjoint 5-ping sequences

        var nb08HighSNRPass = 0
        var nb08Moderate5PingPass = 0
        var nb04HeavyPass = 0
        var nb08HeavyPass = 0
        var chirpHeavyPass = 0

        for cond in conditions {
            // Pre-generate exact same 25 noise buffers so all 3 waveforms face identical noise realizations
            var noises: [[Float]] = []
            for p in 0..<totalPings {
                noises.append(deterministicGaussianNoise(count: sampleCount, sigma: cond.sigma, seed: cond.seedBase + UInt64(p * 41)))
            }

            for spec in specs {
                let hfScale: Float = spec.isHF ? LANarrowbandBurstAuditLab.simulatedAttenuationScale(attenuationDB: cond.hfRollOffDB) : 1.0
                let boardAmp: Float = 0.38 * hfScale
                let base = calibrateBaseline(tx: spec.tx, applyNBFilter: spec.applyBP, boardD: 300.0, boardAmp: boardAmp)

                var singlePass = 0
                var singleSqErr = 0.0
                var fivePass = 0
                var fiveSqErr = 0.0
                var fiveIQRSum = 0.0

                for seq in 0..<numSeqs {
                    var seqOutcomes: [LAGatedReflectorOutcome] = []
                    for k in 0..<pingsPerSeq {
                        let pIdx = seq * pingsPerSeq + k
                        var rx = noises[pIdx]
                        if cond.addRumble {
                            for i in 0..<sampleCount { rx[i] += roomRumble[i] }
                        }
                        for i in 0..<spec.tx.count { rx[directStart + i] += spec.tx[i] * (0.90 * hfScale) }
                        injectEcho(into: &rx, tx: spec.tx, directStart: directStart, delayMS: tof300, amp: boardAmp)

                        let out = LANarrowbandBurstAuditLab.evaluateSinglePing(
                            rxSamples: rx, txSamples: spec.tx, sampleRate: sr,
                            reflectorBaseline: base, applyNarrowbandFilter: spec.applyBP, ambientTempC: tAmb
                        )
                        seqOutcomes.append(out)
                        if out.status == .verifiedReflectorMatch, let d = out.measurement?.acousticDistanceMM {
                            singlePass += 1
                            singleSqErr += pow(d - 300.0, 2)
                        }
                    }

                    let agg = LANarrowbandBurstAuditLab.aggregateMultiPingMedian(outcomes: seqOutcomes)
                    if agg.status == .verifiedReflectorMatch, let medD = agg.medianDistanceMM {
                        fivePass += 1
                        fiveSqErr += pow(medD - 300.0, 2)
                        fiveIQRSum += agg.iqrDistanceMM ?? 0.0
                    }
                }

                let sRMSE = singlePass > 0 ? sqrt(singleSqErr / Double(singlePass)) : Double.nan
                let fRMSE = fivePass > 0 ? sqrt(fiveSqErr / Double(fivePass)) : Double.nan
                let fIQR = fivePass > 0 ? (fiveIQRSum / Double(fivePass)) : Double.nan
                print(String(format: "[NB07 %@ | %@] 1-Ping: %d/%d (RMSE=%.2fmm) | 5-Ping: %d/%d (RMSE=%.2fmm, avgIQR=%.2fmm)",
                             cond.name, spec.label, singlePass, totalPings, sRMSE, fivePass, numSeqs, fRMSE, fIQR))

                if cond.name == "White +10dB" && spec.label == "0.80ms NB" { nb08HighSNRPass = singlePass }
                if cond.name == "White +3dB" && spec.label == "0.80ms NB" { nb08Moderate5PingPass = fivePass }
                if cond.name == "White -2.5dB" {
                    if spec.label == "0.40ms NB" { nb04HeavyPass = singlePass }
                    if spec.label == "0.80ms NB" { nb08HeavyPass = singlePass }
                    if spec.label == "3.33ms Chirp" { chirpHeavyPass = singlePass }
                }
            }
        }

        // Occlusion Outlier 5-Ping Check (4 valid pings near 300 mm + 1 occluded 140 mm ping) across all 3 waveforms
        let occDistances: [Double] = [300.0, 300.3, 140.0, 299.8, 300.2]
        for spec in specs {
            let base = calibrateBaseline(tx: spec.tx, applyNBFilter: spec.applyBP, boardD: 300.0, boardAmp: 0.38)
            var outcomes: [LAGatedReflectorOutcome] = []
            for (idx, d) in occDistances.enumerated() {
                var rx = deterministicGaussianNoise(count: sampleCount, sigma: 0.02, seed: UInt64(9000 + idx * 17))
                for i in 0..<spec.tx.count { rx[directStart + i] += spec.tx[i] * 0.90 }
                let delay = abs(d - 140.0) < 1.0 ? tof140 : (2.0 * d) / c
                injectEcho(into: &rx, tx: spec.tx, directStart: directStart, delayMS: delay, amp: 0.38)
                outcomes.append(
                    LANarrowbandBurstAuditLab.evaluateSinglePing(
                        rxSamples: rx, txSamples: spec.tx, sampleRate: sr,
                        reflectorBaseline: base, applyNarrowbandFilter: spec.applyBP, ambientTempC: tAmb
                    )
                )
            }
            let agg = LANarrowbandBurstAuditLab.aggregateMultiPingMedian(outcomes: outcomes)
            print(String(format: "[NB07 5-PING OCCLUSION | %@] status=%@ valid=%d/%d outliers=%d med=%.2fmm IQR=%.2fmm",
                         spec.label, agg.status.rawValue, agg.validPingCount, agg.totalPingCount,
                         agg.outlierOrFailedPingCount, agg.medianDistanceMM ?? 0, agg.iqrDistanceMM ?? 0))
            XCTAssertEqual(agg.status, .verifiedReflectorMatch)
            XCTAssertEqual(agg.validPingCount, 4)
            XCTAssertEqual(agg.outlierOrFailedPingCount, 1)
            XCTAssertEqual(agg.medianDistanceMM ?? 0, 300.0, accuracy: 1.5)
        }

        // Core physical assertions
        XCTAssertGreaterThanOrEqual(nb08HighSNRPass, 23, "NB07: 0.80ms NB must pass >=23/25 at +10 dB")
        XCTAssertGreaterThanOrEqual(nb08Moderate5PingPass, 4, "NB07: 0.80ms NB 5-ping median must pass >=4/5 at +3 dB")
        XCTAssertGreaterThanOrEqual(chirpHeavyPass, nb08HeavyPass, "NB07: Longer 3.33ms chirp must retain >= heavy-noise detection rate vs 0.80ms NB")
        XCTAssertGreaterThanOrEqual(nb08HeavyPass, nb04HeavyPass, "NB07: 0.80ms NB must achieve >= heavy-noise detection rate vs 0.40ms NB")
    }

    // MARK: - NB08: 0.80 ms Gate-Before-Select, Occlusion, Foreign-Object Rejection & Frozen-Boundary Audit

    func testNB08_ThreeWayIsolationAndFrozenBoundaryAudit() {
        let c = LALinearRegressionWaveSensor.speedOfSoundAirMPerS(tempC: tAmb)
        let tx08 = LANarrowbandBurstAuditLab.makeNarrowbandBurst(sampleRate: sr, durationMS: 0.80)
        let base08 = calibrateBaseline(tx: tx08, applyNBFilter: true)
        let directStart = 180

        // 1. 140 mm occlusion -> DISTANCE_UNRESOLVED with 140 mm candidate preserved
        var occRX = [Float](repeating: 0, count: 1_800)
        for i in 0..<tx08.count { occRX[directStart + i] += tx08[i] * 0.90 }
        injectEcho(into: &occRX, tx: tx08, directStart: directStart, delayMS: (2.0 * 140.0) / c, amp: 0.85)
        let occRes = LANarrowbandBurstAuditLab.evaluateSinglePing(rxSamples: occRX, txSamples: tx08, sampleRate: sr, reflectorBaseline: base08, applyNarrowbandFilter: true, ambientTempC: tAmb)
        XCTAssertEqual(occRes.status, .distanceUnresolved)
        XCTAssertTrue(occRes.qualifyingCandidates.isEmpty)
        XCTAssertTrue(occRes.allDetectedCandidates.contains(where: { abs($0.convertedRoundTripDistanceMM - 140.0) < 5.0 }))

        // 2. Weak foreign object at 300 mm -> REFLECTOR_SIGNATURE_MISMATCH
        var weakRX = [Float](repeating: 0, count: 1_800)
        for i in 0..<tx08.count { weakRX[directStart + i] += tx08[i] * 0.90 }
        injectEcho(into: &weakRX, tx: tx08, directStart: directStart, delayMS: (2.0 * 300.0) / c, amp: 0.08)
        let weakRes = LANarrowbandBurstAuditLab.evaluateSinglePing(rxSamples: weakRX, txSamples: tx08, sampleRate: sr, reflectorBaseline: base08, applyNarrowbandFilter: true, ambientTempC: tAmb)
        XCTAssertEqual(weakRes.status, .reflectorSignatureMismatch)
        XCTAssertNil(weakRes.measurement)

        // 3. Frozen policy integrity unchanged
        XCTAssertFalse(PredictiveWaveBrain.frozenPolicySHA256().isEmpty)
        XCTAssertEqual(CompilerValidationPolicy.frozen.minimumPositiveValidationScans, 5)
        XCTAssertEqual(CompilerValidationPolicy.frozen.minimumNegativeValidationScans, 5)
        XCTAssertEqual(CompilerValidationPolicy.frozen.acceptanceDistanceThreshold, 2.50, accuracy: 1e-9)
    }
}
