import Foundation

// LA-REGRESSION-WAVE-001 | Matched-Filter Sub-Sample Echo Finder + OLS Linear Regression Distance <-> Temperature Model
//
// Tightens acoustic distance & air-path acoustic thermometer precision by:
//   1. Cross-correlating RX against exact TX reference (or direct-burst template) with 3-point parabolic sub-sample interpolation.
//   2. Fitting an OLS Linear Regression baseline d_hat(t) = beta0 + beta1 * t (with R^2 and residual standard error s_e).
//   3. Selecting the echo wave with the highest Gaussian probability next to the regression baseline (rejecting stray table/wall hops).
//   4. Solving coupled Distance <-> Air-Path Acoustic Temperature from the same echo timing (strictly separate from Liquid Temp).
//
// Preserves all frozen scientific boundaries: CompilerValidationPolicy.frozen, LiquidAnalyzer/Compiler/, Audio/, and Waveforms/ are untouched.

public struct LAEchoWaveCandidate: Codable, Equatable, Sendable {
    public let echoTimeMS: Double
    public let convertedRoundTripDistanceMM: Double
    public let correlationScore: Double
    public let echoAmplitudeRMS: Double
    public let baselineResidualMS: Double?
    public let baselineProbability: Double

    public init(
        echoTimeMS: Double,
        convertedRoundTripDistanceMM: Double = 0.0,
        correlationScore: Double,
        echoAmplitudeRMS: Double = 0.0,
        baselineResidualMS: Double?,
        baselineProbability: Double
    ) {
        self.echoTimeMS = echoTimeMS
        self.convertedRoundTripDistanceMM = convertedRoundTripDistanceMM
        self.correlationScore = correlationScore
        self.echoAmplitudeRMS = echoAmplitudeRMS
        self.baselineResidualMS = baselineResidualMS
        self.baselineProbability = baselineProbability
    }
}

/// Calibrated empty-path reflector signature (e.g., 8.5" x 11" board at 300 mm).
/// Enables Gate-Before-Select hard ToF masking [t_0*(1-tol), t_0*(1+tol)], near-field dead-zone blanking,
/// occlusion detection, and specular amplitude/SNR verification so a random object at 300 mm cannot masquerade as the board.
public struct LAReflectorBaselineSignature: Codable, Equatable, Sendable {
    public let knownDistanceMM: Double
    public let referenceAirTempC: Double
    public let hardwareLatencyMS: Double
    public let baselineEchoTimeMS: Double
    public let baselineCorrelationScore: Double
    public let baselineEchoAmplitudeRMS: Double
    public let gateRelativeTolerance: Double
    public let nearFieldDeadZoneMS: Double
    public let recordedAt: Date

    public init(
        knownDistanceMM: Double,
        referenceAirTempC: Double,
        hardwareLatencyMS: Double = 0.0,
        baselineEchoTimeMS: Double,
        baselineCorrelationScore: Double,
        baselineEchoAmplitudeRMS: Double,
        gateRelativeTolerance: Double = 0.02,
        nearFieldDeadZoneMS: Double = 0.35,
        recordedAt: Date = Date()
    ) {
        self.knownDistanceMM = knownDistanceMM
        self.referenceAirTempC = referenceAirTempC
        self.hardwareLatencyMS = hardwareLatencyMS
        self.baselineEchoTimeMS = baselineEchoTimeMS
        self.baselineCorrelationScore = baselineCorrelationScore
        self.baselineEchoAmplitudeRMS = baselineEchoAmplitudeRMS
        self.gateRelativeTolerance = max(0.005, min(0.15, gateRelativeTolerance))
        self.nearFieldDeadZoneMS = max(0.25, nearFieldDeadZoneMS)
        self.recordedAt = recordedAt
    }

    /// Expected round-trip time window [t_min, t_max] from dry-air ambient speed c(T_amb) and known board distance d.
    public func hardTimeGateWindowMS(ambientTempC: Double? = nil) -> (expectedMS: Double, minMS: Double, maxMS: Double) {
        let tAmb = ambientTempC ?? referenceAirTempC
        let c = LALinearRegressionWaveSensor.speedOfSoundAirMPerS(tempC: tAmb)
        let roundTripMS = (2.0 * knownDistanceMM) / c
        let expected = hardwareLatencyMS + roundTripMS
        let minMS = hardwareLatencyMS + roundTripMS * (1.0 - gateRelativeTolerance)
        let maxMS = hardwareLatencyMS + roundTripMS * (1.0 + gateRelativeTolerance)
        return (expected, minMS, maxMS)
    }
}

public enum LAReflectorGateStatus: String, Codable, Equatable, Sendable {
    case verifiedReflectorMatch = "VERIFIED_REFLECTOR_MATCH"
    case ungatedMeasurement = "UNGATED_MEASUREMENT"
    case distanceUnresolved = "DISTANCE_UNRESOLVED"
    case reflectorSignatureMismatch = "REFLECTOR_SIGNATURE_MISMATCH"
}

public struct LAGatedReflectorOutcome: Equatable, Sendable {
    public let status: LAReflectorGateStatus
    public let reason: String
    public let hardGateMinMS: Double
    public let hardGateMaxMS: Double
    public let hardGateMinMM: Double
    public let hardGateMaxMM: Double
    /// All raw detected echo candidates preserved for Priority 2 diagnostics (including out-of-window near-field/obstacle arrivals).
    public let allDetectedCandidates: [LAEchoWaveCandidate]
    /// Only candidates qualifying inside the predefined reference window [hardGateMinMS, hardGateMaxMS] BEFORE selection.
    public let qualifyingCandidates: [LAEchoWaveCandidate]
    public let rejectedOutsideGateCount: Int
    public let measurement: LARegressionMeasurementOutcome?
}

public struct LARegressionAnchorPoint: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let echoTimeMS: Double
    public let knownDistanceMM: Double
    public let referenceAirTempC: Double?
    public let recordedAt: Date

    public init(
        id: UUID = UUID(),
        echoTimeMS: Double,
        knownDistanceMM: Double,
        referenceAirTempC: Double? = nil,
        recordedAt: Date = Date()
    ) {
        self.id = id
        self.echoTimeMS = echoTimeMS
        self.knownDistanceMM = knownDistanceMM
        self.referenceAirTempC = referenceAirTempC
        self.recordedAt = recordedAt
    }
}

public struct LALinearRegressionFit: Codable, Equatable, Sendable {
    /// d_hat(t) = interceptMM + slopeMMPerMS * t_ms  (where slopeMMPerMS == c_air / 2 in m/s == mm/ms).
    public let interceptMM: Double
    public let slopeMMPerMS: Double
    /// Implied hardware + acoustic path latency offset t0 (ms) where d_hat(t0) = 0.
    public let hardwareLatencyMS: Double
    /// Effective speed of sound c_eff = 2 * slopeMMPerMS (m/s).
    public let effectiveSpeedOfSoundMPerS: Double
    /// Implied air-path acoustic temperature from fitted slope: T = (c_eff - 331.3) / 0.606.
    public let impliedAirTempC: Double
    public let rSquared: Double
    public let residualStdErrorMM: Double
    public let residualStdErrorMS: Double
    public let anchorCount: Int

    public init(
        interceptMM: Double,
        slopeMMPerMS: Double,
        hardwareLatencyMS: Double,
        effectiveSpeedOfSoundMPerS: Double,
        impliedAirTempC: Double,
        rSquared: Double,
        residualStdErrorMM: Double,
        residualStdErrorMS: Double,
        anchorCount: Int
    ) {
        self.interceptMM = interceptMM
        self.slopeMMPerMS = slopeMMPerMS
        self.hardwareLatencyMS = hardwareLatencyMS
        self.effectiveSpeedOfSoundMPerS = effectiveSpeedOfSoundMPerS
        self.impliedAirTempC = impliedAirTempC
        self.rSquared = rSquared
        self.residualStdErrorMM = residualStdErrorMM
        self.residualStdErrorMS = residualStdErrorMS
        self.anchorCount = anchorCount
    }

    public func predictDistanceMM(forEchoTimeMS tMS: Double) -> Double {
        interceptMM + slopeMMPerMS * tMS
    }

    public func predictEchoTimeMS(forDistanceMM dMM: Double) -> Double {
        guard abs(slopeMMPerMS) > 1e-6 else { return 0 }
        return (dMM - interceptMM) / slopeMMPerMS
    }
}

public struct LARegressionMeasurementOutcome: Equatable, Sendable {
    public let selectedWave: LAEchoWaveCandidate
    public let candidateCount: Int
    public let acousticDistanceMM: Double
    public let distanceUncertaintyMM: Double
    public let airPathAcousticTempC: Double?
    public let airPathTempUncertaintyC: Double?
    public let airPathTempGatePassed: Bool
    public let airPathTempStatusNote: String
    public let regressionFit: LALinearRegressionFit?
    public let provenanceLabel: String
}

public enum LALinearRegressionWaveSensor {
    public static func speedOfSoundAirMPerS(tempC: Double) -> Double {
        331.3 + 0.606 * tempC
    }

    public static func airTempFromSpeedOfSound(cMPerS: Double) -> Double {
        (cMPerS - 331.3) / 0.606
    }

    /// Coupled Distance -> Air-Path Temperature and Temperature -> Distance helpers (same echo timing t).
    public static func distanceFromTemperature(
        echoTimeMS: Double,
        hardwareLatencyMS: Double = 0.0,
        airTempC: Double
    ) -> Double {
        let netTOF = max(0.0, echoTimeMS - hardwareLatencyMS)
        return 0.5 * speedOfSoundAirMPerS(tempC: airTempC) * netTOF
    }

    public static func airTempFromKnownDistance(
        echoTimeMS: Double,
        hardwareLatencyMS: Double = 0.0,
        knownDistanceMM: Double
    ) -> Double? {
        let netTOF = echoTimeMS - hardwareLatencyMS
        guard netTOF > 0.08, knownDistanceMM > 10.0 else { return nil }
        // mm / ms == m / s
        let c = (2.0 * knownDistanceMM) / netTOF
        let tempC = airTempFromSpeedOfSound(cMPerS: c)
        guard tempC.isFinite, tempC >= -15.0, tempC <= 60.0 else { return nil }
        return tempC
    }

    /// Fits an Ordinary Least Squares (OLS) linear regression d_hat(t) = beta0 + beta1 * t across anchor points.
    /// Requires at least 2 distinct distances (or falls back to physical slope at reference temp if single-distance anchor).
    public static func fitLinearRegression(
        anchors: [LARegressionAnchorPoint],
        defaultAirTempC: Double = 21.0
    ) -> LALinearRegressionFit? {
        guard !anchors.isEmpty else { return nil }

        // Single-distance calibration: fix physical slope c(T)/2 and solve intercept (hardware latency t0) via median/mean!
        let distinctDistances = Set(anchors.map { Int(($0.knownDistanceMM * 10.0).rounded()) })
        if anchors.count < 2 || distinctDistances.count < 2 {
            let refT = anchors.compactMap(\.referenceAirTempC).first ?? defaultAirTempC
            let c = speedOfSoundAirMPerS(tempC: refT)
            let slope = 0.5 * c
            let residualsT = anchors.map { $0.echoTimeMS - ($0.knownDistanceMM / slope) }
            let meanT0 = residualsT.reduce(0.0, +) / Double(residualsT.count)
            let intercept = -slope * meanT0
            let sqErrMM = anchors.map { pow($0.knownDistanceMM - (intercept + slope * $0.echoTimeMS), 2) }
            let seMM = anchors.count > 1 ? sqrt(sqErrMM.reduce(0.0, +) / Double(anchors.count - 1)) : 1.0
            let seMS = seMM / max(1.0, slope)
            return LALinearRegressionFit(
                interceptMM: intercept,
                slopeMMPerMS: slope,
                hardwareLatencyMS: meanT0,
                effectiveSpeedOfSoundMPerS: c,
                impliedAirTempC: refT,
                rSquared: 1.0,
                residualStdErrorMM: max(0.5, seMM),
                residualStdErrorMS: max(0.003, seMS),
                anchorCount: anchors.count
            )
        }

        let n = Double(anchors.count)
        let meanT = anchors.map(\.echoTimeMS).reduce(0.0, +) / n
        let meanD = anchors.map(\.knownDistanceMM).reduce(0.0, +) / n

        var sTT = 0.0
        var sTD = 0.0
        var sDD = 0.0
        for a in anchors {
            let dt = a.echoTimeMS - meanT
            let dd = a.knownDistanceMM - meanD
            sTT += dt * dt
            sTD += dt * dd
            sDD += dd * dd
        }
        guard sTT > 1e-10 else { return nil }

        let slope = sTD / sTT
        guard slope > 100.0, slope < 250.0 else { return nil } // physical sanity bounds for air speed of sound (200..500 m/s)
        let intercept = meanD - slope * meanT
        let latencyMS = -intercept / slope
        let cEff = 2.0 * slope
        let impliedT = airTempFromSpeedOfSound(cMPerS: cEff)

        var sse = 0.0
        for a in anchors {
            let pred = intercept + slope * a.echoTimeMS
            let r = a.knownDistanceMM - pred
            sse += r * r
        }
        let r2 = sDD > 1e-10 ? max(0.0, min(1.0, 1.0 - (sse / sDD))) : 1.0
        let dof = max(1.0, n - 2.0)
        let seMM = sqrt(sse / dof)
        let seMS = seMM / slope

        return LALinearRegressionFit(
            interceptMM: intercept,
            slopeMMPerMS: slope,
            hardwareLatencyMS: latencyMS,
            effectiveSpeedOfSoundMPerS: cEff,
            impliedAirTempC: impliedT,
            rSquared: r2,
            residualStdErrorMM: max(0.3, seMM),
            residualStdErrorMS: max(0.002, seMS),
            anchorCount: anchors.count
        )
    }

    /// Finds top echo wave candidates using direct-path cancellation + matched-filter cross-correlation
    /// refined to sub-sample precision via 3-point parabolic peak interpolation.
    /// Applies explicit near-field dead-zone blanking (`nearFieldDeadZoneMS`) BEFORE peak search so
    /// speaker-to-mic bleed (~5 mm) and close casing ringing are completely ignored.
    public static func detectSubSampleEchoCandidates(
        rxSamples: [Float],
        txSamples: [Float]? = nil,
        sampleRate: Double,
        minDelayMS: Double = 0.25,
        maxDelayMS: Double = 10.0,
        nearFieldDeadZoneMS: Double = 0.35,
        hardTimeGateMS: (minMS: Double, maxMS: Double)? = nil,
        maxCandidates: Int = 6
    ) -> [LAEchoWaveCandidate] {
        guard rxSamples.count >= 256, sampleRate >= 8_000 else { return [] }

        // Gate-before-select: enforce near-field dead-zone blanking AND optional hard [t_min, t_max] window BEFORE searching!
        let effectiveMinDelayMS = max(minDelayMS, nearFieldDeadZoneMS, hardTimeGateMS?.minMS ?? 0.0)
        let effectiveMaxDelayMS = min(maxDelayMS, hardTimeGateMS?.maxMS ?? maxDelayMS)
        guard effectiveMaxDelayMS > effectiveMinDelayMS else { return [] }

        // Build matched-filter template: use short prefix of TX chirp if supplied, else direct-path burst around RX peak.
        let templateLen = min(256, rxSamples.count / 4)
        let template: [Float]
        let directLagIndex: Int

        if let tx = txSamples, tx.count >= 64 {
            let usable = min(templateLen, tx.count)
            var txStart = 0
            let txMax = tx.map { abs($0) }.max() ?? 0
            if txMax > 1e-5 {
                let thresh = txMax * 0.10
                if let firstActive = tx.firstIndex(where: { abs($0) >= thresh }) {
                    txStart = min(firstActive, max(0, tx.count - usable))
                }
            }
            template = Array(tx[txStart..<(txStart + usable)])
            let searchLimit = min(rxSamples.count - usable, Int((0.06 * sampleRate).rounded()) + usable)
            // Step 1: Locate LEADING-EDGE direct-path launch using LINEAR signed matched filter (dot / ||tx||)
            // so trailing echoes entering the window never distort launch lag via 1/sqrt(rEnergy).
            let (directCorr, directSignedProj) = signedCrossCorrelationAndProjectedRMS(rx: rxSamples, template: template, maxLag: max(1, searchLimit))
            _ = directCorr
            directLagIndex = earliestLeadingPeakIndex(directSignedProj, relativeThreshold: 0.75)

            // Step 2: Direct-path cancellation + near-field dead-zone blanking (zeroes speaker-mic bleed & close obstacles)
            var residualRX = rxSamples
            if directLagIndex >= 0 && directLagIndex + usable <= residualRX.count {
                var dot = 0.0
                var tEnergy = 0.0
                for j in 0..<usable {
                    let tv = Double(template[j])
                    dot += Double(residualRX[directLagIndex + j]) * tv
                    tEnergy += tv * tv
                }
                if tEnergy > 1e-12 {
                    let alpha = Float(dot / tEnergy)
                    for j in 0..<usable {
                        residualRX[directLagIndex + j] -= alpha * template[j]
                    }
                }
            }

            // Step 3: Matched-filter peak timing on LINEAR projected amplitude (zero denominator shift)
            // while preserving normalized correlationScore for quality gating.
            let (echoCorr, echoSignedProj) = signedCrossCorrelationAndProjectedRMS(rx: residualRX, template: template, maxLag: max(1, searchLimit))
            return extractEchoPeaks(
                corr: echoCorr.map { abs($0) },
                projectedRMS: echoSignedProj.map { abs($0) },
                directLag: directLagIndex,
                sampleRate: sampleRate,
                minDelayMS: effectiveMinDelayMS,
                maxDelayMS: effectiveMaxDelayMS,
                maxCandidates: maxCandidates
            )
        } else {
            var peakIdx = 0
            var peakVal: Float = 0
            for i in 0..<rxSamples.count {
                let a = abs(rxSamples[i])
                if a > peakVal { peakVal = a; peakIdx = i }
            }
            let half = min(32, peakIdx, rxSamples.count - 1 - peakIdx)
            let start = max(0, peakIdx - half)
            let end = min(rxSamples.count, start + max(32, half * 2))
            guard end - start >= 16 else { return [] }
            template = Array(rxSamples[start..<end])
            let maxLag = min(rxSamples.count - template.count, peakIdx + Int(((effectiveMaxDelayMS + 1.0) / 1_000.0 * sampleRate).rounded()))
            let (signedCorr, signedProj) = signedCrossCorrelationAndProjectedRMS(rx: rxSamples, template: template, startLag: start, maxLag: max(start + 1, maxLag))
            return extractEchoPeaks(
                corr: signedCorr.map { abs($0) },
                projectedRMS: signedProj.map { abs($0) },
                directLag: 0,
                sampleRate: sampleRate,
                minDelayMS: effectiveMinDelayMS,
                maxDelayMS: effectiveMaxDelayMS,
                maxCandidates: maxCandidates
            )
        }
    }

    /// Strict Gate-Before-Select reflector evaluation for a known empty-path board baseline (e.g. 8.5" x 11" board at 300 mm):
    ///   1. Blanks out the near-field dead zone (speaker-mic bleed / ~5 mm ringing).
    ///   2. Hard-masks ALL echo candidates outside [t_0*(1-tol), t_0*(1+tol)] BEFORE selection or regression (drops ~140 mm obstacles).
    ///   3. Detects shadowing/occlusion if no clean return survives inside the hard time gate.
    ///   4. Verifies amplitude & correlation stability against the calibrated reflector baseline so a random small object at 300 mm cannot masquerade as the board.
    public static func evaluateGatedReflectorMeasurement(
        rxSamples: [Float],
        txSamples: [Float]?,
        sampleRate: Double,
        reflectorBaseline: LAReflectorBaselineSignature,
        regressionFit: LALinearRegressionFit? = nil,
        ambientTempC: Double? = nil
    ) -> LAGatedReflectorOutcome {
        let tAmb = ambientTempC ?? reflectorBaseline.referenceAirTempC
        let gate = reflectorBaseline.hardTimeGateWindowMS(ambientTempC: tAmb)
        let minMM = reflectorBaseline.knownDistanceMM * (1.0 - reflectorBaseline.gateRelativeTolerance)
        let maxMM = reflectorBaseline.knownDistanceMM * (1.0 + reflectorBaseline.gateRelativeTolerance)
        let latMS = regressionFit?.hardwareLatencyMS ?? reflectorBaseline.hardwareLatencyMS

        func annotateDistance(_ cand: LAEchoWaveCandidate) -> LAEchoWaveCandidate {
            let dMM = distanceFromTemperature(echoTimeMS: cand.echoTimeMS, hardwareLatencyMS: latMS, airTempC: tAmb)
            return LAEchoWaveCandidate(
                echoTimeMS: cand.echoTimeMS,
                convertedRoundTripDistanceMM: dMM,
                correlationScore: cand.correlationScore,
                echoAmplitudeRMS: cand.echoAmplitudeRMS,
                baselineResidualMS: cand.baselineResidualMS,
                baselineProbability: cand.baselineProbability
            )
        }

        // Step 1 & 2: Preserve ALL detected echo candidates and convert their arrival times via round-trip geometry.
        let allDetected = detectSubSampleEchoCandidates(
            rxSamples: rxSamples,
            txSamples: txSamples,
            sampleRate: sampleRate,
            minDelayMS: 0.02,
            maxDelayMS: max(10.0, gate.maxMS + 2.0),
            nearFieldDeadZoneMS: 0.02,
            hardTimeGateMS: nil,
            maxCandidates: 12
        ).map(annotateDistance)

        // Step 3 & 4 (TRUE GATE-BEFORE-SELECT): Blank near-field dead zone AND hard-mask [gate.minMS, gate.maxMS] BEFORE selection!
        let qualifying = detectSubSampleEchoCandidates(
            rxSamples: rxSamples,
            txSamples: txSamples,
            sampleRate: sampleRate,
            minDelayMS: gate.minMS,
            maxDelayMS: gate.maxMS,
            nearFieldDeadZoneMS: max(reflectorBaseline.nearFieldDeadZoneMS, gate.minMS),
            hardTimeGateMS: (minMS: gate.minMS, maxMS: gate.maxMS),
            maxCandidates: 6
        ).map(annotateDistance)
        let rejectedOutside = max(0, allDetected.count - qualifying.count)

        // Step 5: Return DISTANCE_UNRESOLVED if no candidate qualifies inside [294, 306] mm (never substitute 5 mm or 140 mm!).
        guard !qualifying.isEmpty,
              let outcome = evaluateWaveMeasurement(
                  candidates: qualifying,
                  regressionFit: regressionFit,
                  expectedDistanceMM: reflectorBaseline.knownDistanceMM,
                  referenceAirTempC: tAmb
              ) else {
            return LAGatedReflectorOutcome(
                status: .distanceUnresolved,
                reason: String(
                    format: "DISTANCE_UNRESOLVED: No qualifying echo inside reference window [%.3f, %.3f] ms (%.1f–%.1f mm). Preserved %d out-of-window candidate(s) for diagnostics without substitution.",
                    gate.minMS,
                    gate.maxMS,
                    minMM,
                    maxMM,
                    rejectedOutside
                ),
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

        // Baseline Signature Verification (amplitude & correlation stability vs empty-path board capture)
        let selected = outcome.selectedWave
        if reflectorBaseline.baselineEchoAmplitudeRMS > 1e-6 {
            let ampRatio = selected.echoAmplitudeRMS / reflectorBaseline.baselineEchoAmplitudeRMS
            if ampRatio < 0.50 || ampRatio > 1.85 {
                return LAGatedReflectorOutcome(
                    status: .reflectorSignatureMismatch,
                    reason: String(
                        format: "Echo inside gate [%.3f, %.3f] ms failed reflector amplitude signature check (ratio %.2f× vs calibrated board baseline; expected 0.50–1.85×). Small/foreign object or partial occlusion suspected.",
                        gate.minMS,
                        gate.maxMS,
                        ampRatio
                    ),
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
            let minRequiredCorr = min(0.25, reflectorBaseline.baselineCorrelationScore * 0.50)
            if selected.correlationScore < minRequiredCorr {
                return LAGatedReflectorOutcome(
                    status: .reflectorSignatureMismatch,
                    reason: String(
                        format: "Echo inside gate failed reflector waveform correlation floor (%.2f < %.2f).",
                        selected.correlationScore,
                        minRequiredCorr
                    ),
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
            reason: String(
                format: "Verified reflector return inside [%.3f, %.3f] ms (%.1f–%.1f mm; %d out-of-window candidate(s) preserved and excluded before selection).",
                gate.minMS,
                gate.maxMS,
                minMM,
                maxMM,
                rejectedOutside
            ),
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

    /// Selects the candidate wave with highest Gaussian statistical probability next to the regression baseline
    /// and computes coupled Acoustic Distance & Air-Path Acoustic Temperature with honest jitter gating.
    public static func evaluateWaveMeasurement(
        candidates: [LAEchoWaveCandidate],
        regressionFit: LALinearRegressionFit?,
        expectedDistanceMM: Double?,
        referenceAirTempC: Double = 21.0
    ) -> LARegressionMeasurementOutcome? {
        guard !candidates.isEmpty else { return nil }

        let baselineEchoMS: Double? = {
            if let fit = regressionFit, let expD = expectedDistanceMM, expD > 0 {
                return fit.predictEchoTimeMS(forDistanceMM: expD)
            }
            if let expD = expectedDistanceMM, expD > 0 {
                let c = speedOfSoundAirMPerS(tempC: referenceAirTempC)
                return (2.0 * expD) / c
            }
            return nil
        }()

        // Residual standard deviation sigma (ms) for Gaussian probability around the regression baseline.
        let sigmaMS = max(0.035, (regressionFit?.residualStdErrorMS ?? 0.045) * 2.5)

        let scored: [LAEchoWaveCandidate] = candidates.map { cand in
            if let baseMS = baselineEchoMS {
                let resid = cand.echoTimeMS - baseMS
                let prob = exp(-0.5 * pow(resid / sigmaMS, 2))
                return LAEchoWaveCandidate(
                    echoTimeMS: cand.echoTimeMS,
                    convertedRoundTripDistanceMM: cand.convertedRoundTripDistanceMM,
                    correlationScore: cand.correlationScore,
                    echoAmplitudeRMS: cand.echoAmplitudeRMS,
                    baselineResidualMS: resid,
                    baselineProbability: prob
                )
            } else {
                return LAEchoWaveCandidate(
                    echoTimeMS: cand.echoTimeMS,
                    convertedRoundTripDistanceMM: cand.convertedRoundTripDistanceMM,
                    correlationScore: cand.correlationScore,
                    echoAmplitudeRMS: cand.echoAmplitudeRMS,
                    baselineResidualMS: nil,
                    baselineProbability: min(1.0, max(0.0, cand.correlationScore))
                )
            }
        }

        // Combined selection score: strongly favors waves statistically aligned with the regression baseline
        // while requiring real matched-filter correlation strength.
        guard let best = scored.max(by: { lhs, rhs in
            let scoreL = baselineEchoMS != nil
                ? (lhs.baselineProbability * (0.45 + 0.55 * lhs.correlationScore))
                : lhs.correlationScore
            let scoreR = baselineEchoMS != nil
                ? (rhs.baselineProbability * (0.45 + 0.55 * rhs.correlationScore))
                : rhs.correlationScore
            return scoreL < scoreR
        }) else {
            return nil
        }

        let distMM: Double
        let distUncMM: Double
        if let fit = regressionFit {
            distMM = max(5.0, fit.predictDistanceMM(forEchoTimeMS: best.echoTimeMS))
            distUncMM = max(0.5, fit.residualStdErrorMM)
        } else {
            distMM = max(5.0, distanceFromTemperature(echoTimeMS: best.echoTimeMS, hardwareLatencyMS: 0.0, airTempC: referenceAirTempC))
            distUncMM = max(1.0, distMM * 0.015)
        }

        // Coupled Air-Path Acoustic Temperature: requires a known/calibrated distance AND tight timing residual.
        let latencyMS = regressionFit?.hardwareLatencyMS ?? 0.0
        var airTempC: Double? = nil
        var airTempUncC: Double? = nil
        var tempGatePassed = false
        var tempNote = "Set a fixed bench distance (mm) to compute Air-Path Acoustic Temp."

        if let knownD = expectedDistanceMM, knownD >= 20.0 {
            let residMS = abs(best.baselineResidualMS ?? 0.0)
            // Tight physical jitter check: if echo wave is within 0.08 ms of regression baseline, solve T_air = (2d/t - 331.3)/0.606.
            if let solvedT = airTempFromKnownDistance(echoTimeMS: best.echoTimeMS, hardwareLatencyMS: latencyMS, knownDistanceMM: knownD) {
                let cRef = speedOfSoundAirMPerS(tempC: solvedT)
                let netTOF = max(0.1, best.echoTimeMS - latencyMS)
                let dtForUnc = max(0.002, regressionFit?.residualStdErrorMS ?? 0.005)
                let dc = (2.0 * knownD * dtForUnc) / (netTOF * netTOF)
                let uncT = dc / 0.606
                if residMS <= 0.08, uncT <= 8.0, best.baselineProbability >= 0.20 {
                    airTempC = solvedT
                    airTempUncC = max(0.2, min(8.0, uncT))
                    tempGatePassed = true
                    tempNote = String(format: "Air-Path Acoustic Temp from d=%.1f mm (c=%.1f m/s, p=%.0f%%)", knownD, cRef, best.baselineProbability * 100.0)
                } else {
                    tempNote = String(format: "Timing jitter too high for acoustic temp (residual %.3f ms, wave p=%.0f%%).", residMS, best.baselineProbability * 100.0)
                }
            } else {
                tempNote = "Echo timing outside valid air-path temperature range (-15..60 °C)."
            }
        }

        let prov: String
        if let fit = regressionFit {
            prov = String(format: "Matched-Filter Regression (TOF %.3f ms • R²=%.3f • Wave p=%.0f%%)", best.echoTimeMS, fit.rSquared, best.baselineProbability * 100.0)
        } else {
            prov = String(format: "Matched-Filter Sub-Sample Echo (TOF %.3f ms • Wave p=%.0f%%)", best.echoTimeMS, best.baselineProbability * 100.0)
        }

        return LARegressionMeasurementOutcome(
            selectedWave: best,
            candidateCount: scored.count,
            acousticDistanceMM: distMM,
            distanceUncertaintyMM: distUncMM,
            airPathAcousticTempC: airTempC,
            airPathTempUncertaintyC: airTempUncC,
            airPathTempGatePassed: tempGatePassed,
            airPathTempStatusNote: tempNote,
            regressionFit: regressionFit,
            provenanceLabel: prov
        )
    }

    // MARK: - Internal DSP Helpers

    private static func signedCrossCorrelationAndProjectedRMS(
        rx: [Float],
        template: [Float],
        startLag: Int = 0,
        maxLag: Int
    ) -> (corr: [Double], projectedRMS: [Double]) {
        let m = template.count
        guard m > 0, maxLag > startLag, startLag + m <= rx.count else { return ([], []) }
        let safeMax = min(maxLag, rx.count - m)
        guard safeMax > startLag else { return ([], []) }

        var tEnergy = 0.0
        for v in template { tEnergy += Double(v) * Double(v) }
        guard tEnergy > 1e-12 else { return ([], []) }
        let tNorm = sqrt(tEnergy)
        let rmsScale = 1.0 / (tNorm * sqrt(Double(m)))

        var corr = [Double](repeating: 0.0, count: safeMax - startLag)
        var proj = [Double](repeating: 0.0, count: safeMax - startLag)
        for lag in startLag..<safeMax {
            var dot = 0.0
            var rEnergy = 0.0
            for j in 0..<m {
                let rv = Double(rx[lag + j])
                let tv = Double(template[j])
                dot += rv * tv
                rEnergy += rv * rv
            }
            let denom = tNorm * max(1e-9, sqrt(rEnergy))
            corr[lag - startLag] = dot / denom
            proj[lag - startLag] = dot * rmsScale
        }
        return (corr, proj)
    }

    private static func signedNormalizedCrossCorrelation(
        rx: [Float],
        template: [Float],
        startLag: Int = 0,
        maxLag: Int
    ) -> [Double] {
        signedCrossCorrelationAndProjectedRMS(rx: rx, template: template, startLag: startLag, maxLag: maxLag).corr
    }

    private static func normalizedCrossCorrelation(
        rx: [Float],
        template: [Float],
        startLag: Int = 0,
        maxLag: Int
    ) -> [Double] {
        signedNormalizedCrossCorrelation(rx: rx, template: template, startLag: startLag, maxLag: maxLag).map { abs($0) }
    }

    private static func argmaxAbs(_ arr: [Double]) -> Int {
        var bestIdx = 0
        var bestVal = -1.0
        for i in 0..<arr.count {
            let a = abs(arr[i])
            if a > bestVal {
                bestVal = a
                bestIdx = i
            }
        }
        return bestIdx
    }

    /// Finds the earliest POSITIVE local maximum whose value is at least `relativeThreshold` of the global positive max,
    /// ignoring negative half-cycle sidelobes while locking onto the true direct-path launch instead of a stronger later bounce.
    private static func earliestLeadingPeakIndex(_ arr: [Double], relativeThreshold: Double = 0.75) -> Int {
        guard !arr.isEmpty else { return 0 }
        var peakIdx = 0
        var globalMax = -Double.infinity
        for i in 0..<arr.count {
            if arr[i] > globalMax {
                globalMax = arr[i]
                peakIdx = i
            }
        }
        guard globalMax > 1e-6 else { return argmaxAbs(arr) }
        let floor = globalMax * relativeThreshold
        for i in 0..<arr.count {
            let v = arr[i]
            if v >= floor {
                let left = i > 0 ? arr[i - 1] : -Double.infinity
                let right = (i + 1) < arr.count ? arr[i + 1] : -Double.infinity
                if v >= left && v >= right {
                    return i
                }
            }
        }
        return peakIdx
    }

    private static func extractEchoPeaks(
        corr: [Double],
        projectedRMS: [Double],
        directLag: Int,
        sampleRate: Double,
        minDelayMS: Double,
        maxDelayMS: Double,
        maxCandidates: Int
    ) -> [LAEchoWaveCandidate] {
        let minOff = max(2, Int((minDelayMS / 1_000.0 * sampleRate).rounded()))
        let maxOff = min(corr.count - 2 - directLag, Int((maxDelayMS / 1_000.0 * sampleRate).rounded()))
        guard maxOff > minOff else { return [] }

        var rawPeaks: [(idx: Int, val: Double)] = []
        for off in minOff...maxOff {
            let idx = directLag + off
            guard idx >= 1 && idx + 1 < corr.count && idx + 1 < projectedRMS.count else { continue }
            let p0 = projectedRMS[idx]
            if p0 >= projectedRMS[idx - 1], p0 >= projectedRMS[idx + 1], corr[idx] > 0.08 {
                rawPeaks.append((idx: idx, val: p0))
            }
        }
        // Sort strongest first and apply non-maximum suppression (minimum 6-sample spacing ~0.125 ms)
        rawPeaks.sort { $0.val > $1.val }
        var kept: [LAEchoWaveCandidate] = []
        var keptIndices: [Int] = []
        for p in rawPeaks {
            if keptIndices.contains(where: { abs($0 - p.idx) < 6 }) { continue }
            // 3-point parabolic sub-sample interpolation on LINEAR matched-filter magnitude (zero rEnergy edge bias)
            let ym = projectedRMS[p.idx - 1]
            let y0 = projectedRMS[p.idx]
            let yp = projectedRMS[p.idx + 1]
            let denom = (ym - 2.0 * y0 + yp)
            let delta = abs(denom) > 1e-12 ? max(-0.5, min(0.5, 0.5 * (ym - yp) / denom)) : 0.0
            let refinedOffset = Double(p.idx - directLag) + delta
            let echoMS = refinedOffset * 1_000.0 / sampleRate
            kept.append(
                LAEchoWaveCandidate(
                    echoTimeMS: echoMS,
                    correlationScore: min(1.0, corr[p.idx]),
                    echoAmplitudeRMS: y0,
                    baselineResidualMS: nil,
                    baselineProbability: min(1.0, corr[p.idx])
                )
            )
            keptIndices.append(p.idx)
            if kept.count >= maxCandidates { break }
        }
        return kept
    }
}

// MARK: - Persistent Bench Linear Regression Store

public final class LABenchRegressionStore: @unchecked Sendable {
    private let lock = NSLock()
    private let fileURL: URL

    public struct State: Codable, Equatable, Sendable {
        public var anchors: [LARegressionAnchorPoint]
        public var fixedBenchDistanceMM: Double?
        public var reflectorBaseline: LAReflectorBaselineSignature?

        public init(
            anchors: [LARegressionAnchorPoint] = [],
            fixedBenchDistanceMM: Double? = nil,
            reflectorBaseline: LAReflectorBaselineSignature? = nil
        ) {
            self.anchors = anchors
            self.fixedBenchDistanceMM = fixedBenchDistanceMM
            self.reflectorBaseline = reflectorBaseline
        }
    }

    public init(directoryURL: URL? = nil) {
        let base = directoryURL ?? {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            return docs.appendingPathComponent("UnifiedBrain", isDirectory: true)
        }()
        self.fileURL = base.appendingPathComponent("bench_linear_regression.json")
    }

    public func load() -> State {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: fileURL) else { return State() }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(State.self, from: data)) ?? State()
    }

    public func save(_ state: State) {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(state) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    public func addAnchor(_ anchor: LARegressionAnchorPoint) -> State {
        var st = load()
        st.anchors.append(anchor)
        if st.anchors.count > 24 {
            st.anchors = Array(st.anchors.suffix(24))
        }
        st.fixedBenchDistanceMM = anchor.knownDistanceMM
        save(st)
        return st
    }

    public func clear() {
        save(State())
    }
}
