import Foundation
import XCTest
@testable import LiquidAnalyzer

// LA-WAVE-REGRESSION-TEST-001 | Complete Internal Verification Plan Suite.
// Stage 1: Component Tests C01–C13
// Stage 2: Model Training & Validation Tests PWB_T01–PWB_T06
// Stage 3: Final Integrated System Test E2E-PWB-001 (10 substeps + positive + 7 negative controls + replay)
// Synthetic software verification only; does NOT establish real-world liquid chemical accuracy.
final class LAPredictiveWaveBrainVerificationTests: XCTestCase {
    private let sr = 48_000.0
    private let setupID = "CUP_01_5MM_W1_48K"
    private let routeID = "iPhone Microphone|Speaker"

    /// Synthesizes a deterministic multiband decaying acoustic waveform with controlled
    /// low (700 Hz), mid (2500 Hz — shared dominant peak), and upper (5200 Hz) band amplitudes.
    private func synthMultibandSamples(
        sampleCount: Int = 4_096,
        lowAmp: Double,
        midAmp: Double,
        upperAmp: Double,
        decayRatePerSec: Double = 18.0,
        gain: Double = 1.0,
        noiseAmp: Double = 0.0,
        seed: UInt64 = 1
    ) -> [Float] {
        var state = seed &+ 0x9E37_79B9_7F4A_7C15
        var out = [Float](repeating: 0, count: sampleCount)
        for i in 0..<sampleCount {
            let t = Double(i) / sr
            let env = exp(-decayRatePerSec * t)
            let sig = lowAmp * sin(2.0 * Double.pi * 700.0 * t)
                + midAmp * sin(2.0 * Double.pi * 2_500.0 * t)
                + upperAmp * sin(2.0 * Double.pi * 5_200.0 * t)
            var noise = 0.0
            if noiseAmp > 0 {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let u = Double((state >> 33) & 0x7FFF_FFFF) / Double(0x7FFF_FFFF) - 0.5
                noise = u * 2.0 * noiseAmp
            }
            out[i] = Float(gain * (env * sig + noise))
        }
        return out
    }

    private func synthWAV(
        lowAmp: Double,
        midAmp: Double,
        upperAmp: Double,
        decayRatePerSec: Double = 18.0,
        gain: Double = 1.0,
        noiseAmp: Double = 0.0,
        seed: UInt64 = 1
    ) -> Data {
        let samples = synthMultibandSamples(
            lowAmp: lowAmp,
            midAmp: midAmp,
            upperAmp: upperAmp,
            decayRatePerSec: decayRatePerSec,
            gain: gain,
            noiseAmp: noiseAmp,
            seed: seed
        )
        return WaveAudioIngestion.encodePCM16WAV(samples: samples, sampleRate: Int(sr))
    }

    /// Generates temperature-dependent synthetic training/holdout records for two liquids that share
    /// the EXACT same dominant peak (2500 Hz mid band) but differ distinctly in their lower band (700 Hz).
    private func makeSyntheticWaveDataset(
        liquidID: String,
        baseLowAmp: Double,
        lowTempSlope: Double,
        baseUpperAmp: Double,
        decayBase: Double,
        decayTempSlope: Double,
        temps: [Double],
        sessionPrefix: String,
        dayID: String
    ) -> [LabeledWaveTrainingRecord] {
        var recs: [LabeledWaveTrainingRecord] = []
        for (idx, tempC) in temps.enumerated() {
            let dt = tempC - 20.0
            let lowAmp = max(0.01, baseLowAmp + lowTempSlope * dt)
            let decay = max(4.0, decayBase + decayTempSlope * dt)
            let wav = synthWAV(
                lowAmp: lowAmp,
                midAmp: 0.40, // IDENTICAL dominant peak across both liquids!
                upperAmp: baseUpperAmp,
                decayRatePerSec: decay,
                noiseAmp: 0.0005,
                seed: UInt64(idx + 101)
            )
            let capID = "\(sessionPrefix)_\(liquidID)_\(idx)"
            guard case .success(let cap) = WaveAudioIngestion.ingestWAV(
                data: wav, captureID: capID, setupID: setupID, routeID: routeID
            ) else { continue }
            let ext = PredictiveWaveFeatureExtractor.extract(from: cap)
            let obs = WaveObservation(
                featureNames: ext.featureNames,
                values: ext.values,
                variances: ext.variances,
                validMask: ext.validMask,
                temperatureC: tempC,
                temperatureVarianceC2: 0.04,
                thermalProvenance: "qualifiedLiquidTemperature",
                setupID: setupID,
                captureID: capID
            )
            recs.append(LabeledWaveTrainingRecord(
                sampleID: "\(sessionPrefix)_S\(idx)_\(liquidID)",
                sessionID: "\(sessionPrefix)_SES",
                dayID: dayID,
                liquidID: liquidID,
                setupID: setupID,
                observation: obs
            ))
        }
        return recs
    }

    // MARK: - Stage 1: Component Tests (C01–C13)

    func testC01WaveformIngestionValidZeroTruncatedCorruptAndNonFinite() {
        // 1. Valid 48 kHz WAV.
        let validWAV = synthWAV(lowAmp: 0.15, midAmp: 0.40, upperAmp: 0.10)
        let ok = WaveAudioIngestion.ingestWAV(data: validWAV, captureID: "C01-OK", setupID: setupID, routeID: routeID)
        guard case .success(let cap) = ok else { return XCTFail("Valid 48 kHz WAV should ingest") }
        XCTAssertEqual(cap.sampleCount, 4_096)
        XCTAssertEqual(cap.sampleRate, 48_000.0, accuracy: 1e-9)
        XCTAssertEqual(cap.rawSHA256.count, 64)

        // 2. Zero-byte WAV.
        XCTAssertEqual(
            WaveAudioIngestion.ingestWAV(data: Data(), captureID: "C01-0", setupID: setupID, routeID: routeID),
            .failure(.emptyInput)
        )

        // 3. Truncated WAV (cuts declared payload short).
        let trunc = validWAV.prefix(100)
        if case .failure(.truncatedData) = WaveAudioIngestion.ingestWAV(data: Data(trunc), captureID: "C01-T", setupID: setupID, routeID: routeID) {
            // expected
        } else {
            XCTFail("Truncated WAV must fail closed with truncatedData")
        }

        // 4. Corrupt header WAV.
        let corrupt = Data(repeating: 0x5A, count: 128)
        XCTAssertEqual(
            WaveAudioIngestion.ingestWAV(data: corrupt, captureID: "C01-C", setupID: setupID, routeID: routeID),
            .failure(.invalidWAVHeader)
        )

        // 5. Non-finite float samples.
        var badFloats = synthMultibandSamples(lowAmp: 0.15, midAmp: 0.40, upperAmp: 0.10)
        badFloats[100] = .nan
        XCTAssertEqual(
            WaveAudioIngestion.ingestFloatSamples(badFloats, sampleRate: sr, captureID: "C01-NF", setupID: setupID, routeID: routeID),
            .failure(.nonFiniteSamples(count: 1))
        )
    }

    func testC02LowerMiddleUpperBandFeatureExtractionMatchesSyntheticOracle() throws {
        // Pure low-band tone (700 Hz) should place ~100% energy in lowBandRatioDB (~0 dB) and leave mid/upper tiny.
        let lowWAV = synthWAV(lowAmp: 0.40, midAmp: 0.0, upperAmp: 0.0, decayRatePerSec: 0.0)
        guard case .success(let lowCap) = WaveAudioIngestion.ingestWAV(data: lowWAV, captureID: "C02-L", setupID: setupID, routeID: routeID) else {
            return XCTFail("Low tone ingest failed")
        }
        let lowExt = PredictiveWaveFeatureExtractor.extract(from: lowCap)
        XCTAssertEqual(lowExt.dominantBandIndex, 0, "700 Hz tone must peak in low band")
        XCTAssertTrue(lowExt.validMask[0])
        XCTAssertGreaterThan(lowExt.values[0], -1.0, "Pure low-band tone should have ~0 dB lowBandRatioDB")

        // Mixed 3-band signal: mid > low > upper.
        let mixWAV = synthWAV(lowAmp: 0.20, midAmp: 0.40, upperAmp: 0.05, decayRatePerSec: 12.0)
        guard case .success(let mixCap) = WaveAudioIngestion.ingestWAV(data: mixWAV, captureID: "C02-M", setupID: setupID, routeID: routeID) else {
            return XCTFail("Mix tone ingest failed")
        }
        let mixExt = PredictiveWaveFeatureExtractor.extract(from: mixCap)
        XCTAssertEqual(mixExt.dominantBandIndex, 1, "2500 Hz should dominate mid band")
        XCTAssertTrue(mixExt.validMask.allSatisfy { $0 })
        // Low amp (0.20) vs upper amp (0.05) -> 4x amplitude -> +12.04 dB power contrast.
        XCTAssertEqual(mixExt.values[3], 12.04, accuracy: 0.8, "Low-to-upper contrast should match theoretical +12.04 dB")
    }

    func testC03GainInvarianceClippingNoiseFloorRejectionAndMissingBandMasking() throws {
        // 1. Gain scaling invariance (0.5x vs 1.5x).
        let w1 = synthWAV(lowAmp: 0.15, midAmp: 0.30, upperAmp: 0.08, gain: 0.5)
        let w2 = synthWAV(lowAmp: 0.15, midAmp: 0.30, upperAmp: 0.08, gain: 1.5)
        guard case .success(let c1) = WaveAudioIngestion.ingestWAV(data: w1, captureID: "C03-G1", setupID: setupID, routeID: routeID),
              case .success(let c2) = WaveAudioIngestion.ingestWAV(data: w2, captureID: "C03-G2", setupID: setupID, routeID: routeID) else {
            return XCTFail("Gain captures failed")
        }
        let e1 = PredictiveWaveFeatureExtractor.extract(from: c1)
        let e2 = PredictiveWaveFeatureExtractor.extract(from: c2)
        for j in 0..<e1.values.count {
            XCTAssertEqual(e1.values[j], e2.values[j], accuracy: 0.15, "Feature \(j) must be scale-invariant across 3x gain change")
        }

        // 2. Clipped signal rejected fail-closed.
        var clipped = synthMultibandSamples(lowAmp: 0.15, midAmp: 0.30, upperAmp: 0.08)
        clipped[50] = 1.0
        guard case .success(let clipCap) = WaveAudioIngestion.ingestFloatSamples(clipped, sampleRate: sr, captureID: "C03-CL", setupID: setupID, routeID: routeID) else {
            return XCTFail("Clip ingest failed")
        }
        let clipExt = PredictiveWaveFeatureExtractor.extract(from: clipCap)
        XCTAssertTrue(clipExt.isRejectedForQuality)
        XCTAssertTrue(clipExt.validMask.allSatisfy { !$0 })

        // 3. Noise-floor-only signal rejected fail-closed.
        let silent = [Float](repeating: 0.0, count: 4_096)
        guard case .success(let silCap) = WaveAudioIngestion.ingestFloatSamples(silent, sampleRate: sr, captureID: "C03-NF", setupID: setupID, routeID: routeID) else {
            return XCTFail("Silent ingest failed")
        }
        let silExt = PredictiveWaveFeatureExtractor.extract(from: silCap)
        XCTAssertTrue(silExt.isRejectedForQuality)
        XCTAssertTrue(silExt.validMask.allSatisfy { !$0 })

        // 4. Missing lower band (zero energy at 700 Hz) sets validMask[0] == false (never zero evidence).
        let noLow = synthWAV(lowAmp: 0.0, midAmp: 0.40, upperAmp: 0.15)
        guard case .success(let nlCap) = WaveAudioIngestion.ingestWAV(data: noLow, captureID: "C03-NL", setupID: setupID, routeID: routeID) else {
            return XCTFail("No-low ingest failed")
        }
        let nlExt = PredictiveWaveFeatureExtractor.extract(from: nlCap)
        XCTAssertFalse(nlExt.validMask[0], "Missing low band must be masked out, not treated as zero evidence")
        XCTAssertTrue(nlExt.qualityFlags.contains("LOW_BAND_MISSING"))
    }

    func testC04TemperatureProvenanceKeepsAirPathAndLiquidDistinct() throws {
        let taylor = TemperatureObservation(valueC: 20.3, standardUncertaintyC: 0.3, source: "TaylorProbe")
        let wall = TemperatureObservation(valueC: 21.7, standardUncertaintyC: 0.6, source: "WallThermostat")

        // Room air present, liquid temp unknown -> qualifiedLiquidTempC MUST remain nil!
        let airOnly = ThermalContextResolver.resolve(ThermalContextInput(
            taylorAirTemp: taylor,
            wallAirTemp: wall,
            liquidTempC: nil,
            liquidTempVarianceC2: nil,
            liquidThermalProvenance: "ambientRoomProxy"
        ))
        XCTAssertEqual(airOnly.airPathEstimate.basis, .referenceOnly)
        XCTAssertNotNil(airOnly.airPathEstimate.estimatedTempC)
        XCTAssertNil(airOnly.qualifiedLiquidTempC, "Ambient room temperature must never silently replace unknown liquid temperature")
        XCTAssertTrue(airOnly.airAndLiquidKeptDistinct)

        // Qualified liquid temp supplied separately -> preserved distinct from air-path estimate.
        let withLiquid = ThermalContextResolver.resolve(ThermalContextInput(
            taylorAirTemp: taylor,
            wallAirTemp: wall,
            liquidTempC: 18.5,
            liquidTempVarianceC2: 0.04,
            liquidThermalProvenance: "qualifiedLiquidTemperature"
        ))
        XCTAssertEqual(try XCTUnwrap(withLiquid.qualifiedLiquidTempC), 18.5, accuracy: 1e-12)
        XCTAssertNotEqual(try XCTUnwrap(withLiquid.airPathEstimate.estimatedTempC), 18.5)
    }

    func testC05LinearWavePredictorExactAtTwoTemperaturesAndRejectsOutOfRange() throws {
        let feats = PredictiveWaveFeatureExtractor.standardFeatureNames
        let prof = LiquidWaveLinearProfile(
            liquidID: "WATER",
            setupID: setupID,
            featureNames: feats,
            referenceTempC: 20.0,
            minTempC: 15.0,
            maxTempC: 30.0,
            intercepts: [-8.0, -1.0, -12.0, 4.0, 150.0],
            slopesPerC: [0.2, -0.05, 0.1, 0.1, -2.0],
            residualVariances: [0.25, 0.25, 0.25, 0.25, 9.0],
            validated: true,
            modelVersion: "V1"
        )

        // Exact match at T = 18 C (-2 C) and T = 26 C (+6 C) -> score == 0.0.
        for t in [18.0, 26.0] {
            let dt = t - 20.0
            let expected = zip(prof.intercepts, prof.slopesPerC).map { $0 + $1 * dt }
            let obs = WaveObservation(
                featureNames: feats, values: expected, variances: [0.04, 0.04, 0.04, 0.04, 1.0],
                validMask: [true, true, true, true, true], temperatureC: t, temperatureVarianceC2: 0.01,
                thermalProvenance: "qualifiedLiquidTemperature", setupID: setupID, captureID: "C05-\(t)"
            )
            guard case .ranked(let cands) = WaveThermalRegression.rank(obs, profiles: [prof], minimumValidFeatures: 4) else {
                return XCTFail("Expected ranked at \(t) C")
            }
            XCTAssertEqual(cands[0].score, 0.0, accuracy: 1e-12)
        }

        // Out-of-range temperature (40 C > max 30 C) rejected fail-closed.
        let oodObs = WaveObservation(
            featureNames: feats, values: prof.intercepts, variances: [0.04, 0.04, 0.04, 0.04, 1.0],
            validMask: [true, true, true, true, true], temperatureC: 40.0, temperatureVarianceC2: 0.01,
            thermalProvenance: "qualifiedLiquidTemperature", setupID: setupID, captureID: "C05-OOD"
        )
        guard case .insufficientEvidence = WaveThermalRegression.rank(oodObs, profiles: [prof], minimumValidFeatures: 4) else {
            return XCTFail("Out-of-range temperature must be rejected")
        }
    }

    func testC06UncertaintyPropagationBroadensMonotonicallyWithoutNaNOrInf() throws {
        let feats = PredictiveWaveFeatureExtractor.standardFeatureNames
        let prof = LiquidWaveLinearProfile(
            liquidID: "WATER", setupID: setupID, featureNames: feats,
            referenceTempC: 20.0, minTempC: 10.0, maxTempC: 35.0,
            intercepts: [-8.0, -1.0, -12.0, 4.0, 150.0],
            slopesPerC: [0.5, 0.5, 0.5, 0.5, 5.0],
            residualVariances: [0.25, 0.25, 0.25, 0.25, 4.0],
            validated: true, modelVersion: "V1"
        )
        // Larger temperature variance -> strictly smaller standardized z^2 (broader denominator), always finite.
        var prevScore = Double.infinity
        for tv in [0.0, 0.25, 1.0, 4.0] {
            let obs = WaveObservation(
                featureNames: feats, values: [-7.0, 0.0, -11.0, 5.0, 160.0],
                variances: [0.1, 0.1, 0.1, 0.1, 1.0], validMask: [true, true, true, true, true],
                temperatureC: 20.0, temperatureVarianceC2: tv,
                thermalProvenance: "qualifiedLiquidTemperature", setupID: setupID, captureID: "C06-\(tv)"
            )
            guard case .ranked(let cands) = WaveThermalRegression.rank(obs, profiles: [prof], minimumValidFeatures: 4) else {
                return XCTFail("Expected ranked for tv=\(tv)")
            }
            XCTAssertTrue(cands[0].score.isFinite)
            XCTAssertLessThan(cands[0].score, prevScore)
            prevScore = cands[0].score
        }
    }

    func testC07FullBandRankingUsesLowerBandWhenDominantPeakIsIdentical() throws {
        let trainA = makeSyntheticWaveDataset(
            liquidID: "LIQ_LOW_STRONG", baseLowAmp: 0.24, lowTempSlope: 0.005,
            baseUpperAmp: 0.08, decayBase: 16.0, decayTempSlope: -0.2,
            temps: [16, 19, 22, 25, 28], sessionPrefix: "TR", dayID: "D1"
        )
        let trainB = makeSyntheticWaveDataset(
            liquidID: "LIQ_LOW_WEAK", baseLowAmp: 0.04, lowTempSlope: -0.001,
            baseUpperAmp: 0.08, decayBase: 16.0, decayTempSlope: -0.2,
            temps: [16, 19, 22, 25, 28], sessionPrefix: "TR", dayID: "D1"
        )
        let profA = try WaveLinearModelTrainer.fitProfile(liquidID: "LIQ_LOW_STRONG", setupID: setupID, records: trainA, modelVersion: "V1", validated: true)
        let profB = try WaveLinearModelTrainer.fitProfile(liquidID: "LIQ_LOW_WEAK", setupID: setupID, records: trainB, modelVersion: "V1", validated: true)

        let holdA = makeSyntheticWaveDataset(
            liquidID: "LIQ_LOW_STRONG", baseLowAmp: 0.24, lowTempSlope: 0.005,
            baseUpperAmp: 0.08, decayBase: 16.0, decayTempSlope: -0.2,
            temps: [21.0, 24.0], sessionPrefix: "HO", dayID: "D2"
        )
        for rec in holdA {
            guard case .ranked(let cands) = WaveThermalRegression.rank(rec.observation, profiles: [profA, profB], minimumValidFeatures: 4) else {
                return XCTFail("Expected ranked on held-out lower-band liquid")
            }
            XCTAssertEqual(cands[0].liquidID, "LIQ_LOW_STRONG")
            XCTAssertLessThan(cands[0].score, cands[1].score * 0.2)
        }
    }

    func testC08RedundantDuplicateFeaturesCannotDoubleCountEvidence() throws {
        // Base 4 features vs duplicating feature 0 three times (6 features, 4 semantic groups).
        let baseNames = ["low", "mid", "upper", "decay"]
        let dupNames = ["low", "low_copy1", "low_copy2", "mid", "upper", "decay"]
        let baseGroups = ["low", "mid", "upper", "decay"]
        let dupGroups = ["low", "low", "low", "mid", "upper", "decay"]

        let pBase = LiquidWaveLinearProfile(
            liquidID: "A", setupID: setupID, featureNames: baseNames,
            referenceTempC: 20, minTempC: 10, maxTempC: 35,
            intercepts: [-10, -2, -14, 100], slopesPerC: [0, 0, 0, 0],
            residualVariances: [1, 1, 1, 1], validated: true, modelVersion: "V1"
        )
        let pDup = LiquidWaveLinearProfile(
            liquidID: "A", setupID: setupID, featureNames: dupNames,
            referenceTempC: 20, minTempC: 10, maxTempC: 35,
            intercepts: [-10, -10, -10, -2, -14, 100], slopesPerC: [0, 0, 0, 0, 0, 0],
            residualVariances: [1, 1, 1, 1, 1, 1], validated: true, modelVersion: "V1"
        )

        let obsBase = WaveObservation(
            featureNames: baseNames, values: [-9, -2, -12, 100], variances: [0, 0, 0, 0],
            validMask: [true, true, true, true], temperatureC: 20, temperatureVarianceC2: 0,
            thermalProvenance: "qualifiedLiquidTemperature", setupID: setupID, captureID: "B"
        )
        let obsDup = WaveObservation(
            featureNames: dupNames, values: [-9, -9, -9, -2, -12, 100], variances: [0, 0, 0, 0, 0, 0],
            validMask: [true, true, true, true, true, true], temperatureC: 20, temperatureVarianceC2: 0,
            thermalProvenance: "qualifiedLiquidTemperature", setupID: setupID, captureID: "D"
        )

        guard case .ranked(let rBase) = RedundancyGuardedWaveScorer.rankWithRedundancyWeights(obsBase, profiles: [pBase], featureGroups: baseGroups, minimumEffectiveFeatures: 4),
              case .ranked(let rDup) = RedundancyGuardedWaveScorer.rankWithRedundancyWeights(obsDup, profiles: [pDup], featureGroups: dupGroups, minimumEffectiveFeatures: 4) else {
            return XCTFail("Redundancy scorer failed")
        }
        XCTAssertEqual(rBase[0].score, rDup[0].score, accuracy: 1e-12, "Duplicating a feature column must not alter effective score")
        XCTAssertEqual(rBase[0].featureCount, rDup[0].featureCount)
    }

    func testC09UnknownAndCloseCandidatesAbstainNotArbitraryWinner() {
        let feats = PredictiveWaveFeatureExtractor.standardFeatureNames
        let p1 = LiquidWaveLinearProfile(
            liquidID: "A", setupID: setupID, featureNames: feats,
            referenceTempC: 20, minTempC: 10, maxTempC: 35,
            intercepts: [-10, -2, -14, 4, 100], slopesPerC: [0, 0, 0, 0, 0],
            residualVariances: [1, 1, 1, 1, 4], validated: true, modelVersion: "V1"
        )
        let p2 = LiquidWaveLinearProfile(
            liquidID: "B", setupID: setupID, featureNames: feats,
            referenceTempC: 20, minTempC: 10, maxTempC: 35,
            intercepts: [-10.2, -2.1, -14.1, 3.9, 101], slopesPerC: [0, 0, 0, 0, 0],
            residualVariances: [1, 1, 1, 1, 4], validated: true, modelVersion: "V1"
        )
        let closeObs = WaveObservation(
            featureNames: feats, values: [-10.1, -2.05, -14.05, 3.95, 100.5], variances: [0.1, 0.1, 0.1, 0.1, 1],
            validMask: [true, true, true, true, true], temperatureC: 20, temperatureVarianceC2: 0.01,
            thermalProvenance: "qualifiedLiquidTemperature", setupID: setupID, captureID: "C09-CLOSE"
        )
        let rankClose = WaveThermalRegression.rank(closeObs, profiles: [p1, p2], minimumValidFeatures: 4)
        let decClose = WaveThermalRegression.evaluateDecision(rankClose, maxAcceptedScore: 2.5, minimumSeparationRatio: 1.5)
        guard case .abstain(let r1, _) = decClose else { return XCTFail("Close candidates must abstain") }
        XCTAssertEqual(r1, "OVERLAPPING_CANDIDATE_DISTRIBUTIONS")

        let unkObs = WaveObservation(
            featureNames: feats, values: [-1, -20, -1, -20, 400], variances: [0.1, 0.1, 0.1, 0.1, 1],
            validMask: [true, true, true, true, true], temperatureC: 20, temperatureVarianceC2: 0.01,
            thermalProvenance: "qualifiedLiquidTemperature", setupID: setupID, captureID: "C09-UNK"
        )
        let rankUnk = WaveThermalRegression.rank(unkObs, profiles: [p1, p2], minimumValidFeatures: 4)
        let decUnk = WaveThermalRegression.evaluateDecision(rankUnk, maxAcceptedScore: 2.5, minimumSeparationRatio: 1.5)
        guard case .abstain(let r2, _) = decUnk else { return XCTFail("Unknown class must abstain") }
        XCTAssertEqual(r2, "OUTSIDE_VALIDATED_DISTRIBUTION_UNKNOWN")
    }

    func testC10OpticalEscalationRespectsConsentAndRemainsAbstainedOnUnavailableDeniedOrInconclusive() {
        let wav = synthWAV(lowAmp: 0.30, midAmp: 0.30, upperAmp: 0.30)
        var queue = QuarantinedEvidenceQueue()
        let thermal = ThermalContextInput(liquidTempC: 20.0, liquidTempVarianceC2: 0.04, liquidThermalProvenance: "qualifiedLiquidTemperature")

        for state in [OpticalCameraPermissionState.unavailable, .denied, .grantedInconclusive] {
            let trace = PredictiveWaveBrain.run(
                wavData: wav,
                captureID: "C10-\(state.rawValue)",
                setupID: setupID,
                routeID: routeID,
                thermalInput: thermal,
                profiles: [], // no eligible profiles -> triggers abstention + optical branch
                cameraStateOnAmbiguity: state,
                visualNoteOnAmbiguity: "Clear colorless liquid",
                quarantineQueue: &queue
            )
            XCTAssertTrue(trace.opticalOutcome.triggered)
            XCTAssertFalse(trace.opticalOutcome.forcesIdentity)
            XCTAssertEqual(trace.opticalOutcome.cameraState, state)
            guard case .abstain = trace.decisionOutcome else {
                return XCTFail("Must remain abstained for camera state \(state.rawValue)")
            }
        }
    }

    func testC11QuarantinedEvidenceQueueBlocksDuplicatesHandlesRevocationAndNeverAutoEnrolls() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LA_PWB_C11_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let store = AcousticCompilerStore(directoryURL: tempDir, preloadBundledSignatures: false)

        var q = QuarantinedEvidenceQueue()
        let t0 = Date(timeIntervalSince1970: 1_798_725_000)
        XCTAssertTrue(q.enqueue(QuarantinedLabelEntry(captureID: "CAP1", proposedLabel: "Water?", provenance: "user", status: .provisional, recordedAt: t0)))
        XCTAssertFalse(q.enqueue(QuarantinedLabelEntry(captureID: "CAP1", proposedLabel: "Water?", provenance: "user", status: .provisional, recordedAt: t0)), "Duplicate active captureID must be rejected")
        XCTAssertTrue(q.revoke(captureID: "CAP1"))
        XCTAssertEqual(q.entries[0].status, .revoked)
        XCTAssertFalse(q.entries[0].enrolledInClassifier)
        XCTAssertTrue(store.loadAllSignatures().isEmpty, "Quarantined queue must never enroll into AcousticCompilerStore")
    }

    func testC12ExportAndReplayProducesDeterministicDigestsAndPreservesFailedScans() throws {
        let wav = synthWAV(lowAmp: 0.22, midAmp: 0.40, upperAmp: 0.08)
        let thermal = ThermalContextInput(liquidTempC: 20.0, liquidTempVarianceC2: 0.04, liquidThermalProvenance: "qualifiedLiquidTemperature")
        var q1 = QuarantinedEvidenceQueue()
        var q2 = QuarantinedEvidenceQueue()

        let trace1 = PredictiveWaveBrain.run(
            wavData: wav, captureID: "C12-1", setupID: setupID, routeID: routeID,
            thermalInput: thermal, profiles: [], quarantineQueue: &q1
        )
        let trace2 = PredictiveWaveBrain.run(
            wavData: wav, captureID: "C12-1", setupID: setupID, routeID: routeID,
            thermalInput: thermal, profiles: [], quarantineQueue: &q2
        )
        XCTAssertEqual(trace1.traceDigestSHA256, trace2.traceDigestSHA256, "Replay must produce identical SHA-256 digest")

        let jsonData = try PredictiveWaveBrain.exportTraceJSON(trace1)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let decoded = try dec.decode(PredictiveWaveBrainTrace.self, from: jsonData)
        XCTAssertEqual(decoded, trace1)

        // Failed scan (empty WAV) also exports deterministically with non-empty digest.
        let failTrace = PredictiveWaveBrain.run(
            wavData: Data(), captureID: "C12-FAIL", setupID: setupID, routeID: routeID,
            thermalInput: thermal, profiles: [], quarantineQueue: &q1
        )
        XCTAssertEqual(failTrace.ingestionError, "EMPTY_WAV_INPUT")
        XCTAssertEqual(failTrace.traceDigestSHA256.count, 64)
    }

    func testC13CorruptedModelAndUnvalidatedClassRejectedAndFrozenPolicyHashIntact() {
        let corrupt = LiquidWaveLinearProfile(
            liquidID: "BAD", setupID: setupID, featureNames: PredictiveWaveFeatureExtractor.standardFeatureNames,
            referenceTempC: 20, minTempC: 30, maxTempC: 10, // inverted temp bounds!
            intercepts: [0, 0, 0, 0, 0], slopesPerC: [.nan, 0, 0, 0, 0],
            residualVariances: [-1, 1, 1, 1, 1], validated: true, modelVersion: "V1"
        )
        XCTAssertNotNil(PredictiveWaveBrain.verifyModelIntegrity([corrupt]))

        let policyHashBefore = PredictiveWaveBrain.frozenPolicySHA256()
        var q = QuarantinedEvidenceQueue()
        let trace = PredictiveWaveBrain.run(
            wavData: synthWAV(lowAmp: 0.2, midAmp: 0.4, upperAmp: 0.1),
            captureID: "C13", setupID: setupID, routeID: routeID,
            thermalInput: ThermalContextInput(liquidTempC: 20, liquidTempVarianceC2: 0.04, liquidThermalProvenance: "qualifiedLiquidTemperature"),
            profiles: [corrupt], quarantineQueue: &q
        )
        XCTAssertNotNil(trace.integrityError)
        XCTAssertEqual(PredictiveWaveBrain.frozenPolicySHA256(), policyHashBefore)
        XCTAssertEqual(CompilerValidationPolicy.frozen.acceptanceDistanceThreshold, 2.50, accuracy: 1e-12)
        XCTAssertEqual(CompilerValidationPolicy.frozen.maxNegativeFalseAccepts, 0)
    }

    // MARK: - Stage 2: Model Training & Validation Tests (PWB_T01–PWB_T06)

    func testPWB_T01SyntheticKnownCoefficientsRecoveredWithinNumericalTolerance() throws {
        let feats = ["f0", "f1", "f2", "f3"]
        let trueA = [-15.0, -4.0, -22.0, 120.0]
        let trueB = [0.40, -0.15, 0.25, -3.50]
        let temps = [15.0, 17.5, 20.0, 22.5, 25.0] // refT = 20.0

        var trainRecs: [LabeledWaveTrainingRecord] = []
        for (i, t) in temps.enumerated() {
            let vals = zip(trueA, trueB).map { $0 + $1 * (t - 20.0) }
            let obs = WaveObservation(
                featureNames: feats, values: vals, variances: [0.01, 0.01, 0.01, 0.01],
                validMask: [true, true, true, true], temperatureC: t, temperatureVarianceC2: 0.01,
                thermalProvenance: "qualifiedLiquidTemperature", setupID: setupID, captureID: "T01-\(i)"
            )
            trainRecs.append(LabeledWaveTrainingRecord(
                sampleID: "T01_S\(i)", sessionID: "T01_TR", dayID: "D1",
                liquidID: "SYNTH", setupID: setupID, observation: obs
            ))
        }
        let fitted = try WaveLinearModelTrainer.fitProfile(
            liquidID: "SYNTH", setupID: setupID, records: trainRecs, ridgeLambda: 0.0, modelVersion: "T01-V1", validated: true
        )
        for j in 0..<4 {
            XCTAssertEqual(fitted.intercepts[j], trueA[j], accuracy: 1e-9)
            XCTAssertEqual(fitted.slopesPerC[j], trueB[j], accuracy: 1e-9)
        }
    }

    func testPWB_T02DisjointHoldoutComparesPeakOnlyLowerBandFullBandAndThermalVariants() throws {
        let trainA = makeSyntheticWaveDataset(
            liquidID: "A", baseLowAmp: 0.24, lowTempSlope: 0.010,
            baseUpperAmp: 0.08, decayBase: 16.0, decayTempSlope: -0.25,
            temps: [16, 18, 20, 22, 24, 26], sessionPrefix: "TR", dayID: "D1"
        )
        let trainB = makeSyntheticWaveDataset(
            liquidID: "B", baseLowAmp: 0.05, lowTempSlope: -0.002,
            baseUpperAmp: 0.08, decayBase: 16.0, decayTempSlope: -0.25,
            temps: [16, 18, 20, 22, 24, 26], sessionPrefix: "TR", dayID: "D1"
        )
        let holdA = makeSyntheticWaveDataset(
            liquidID: "A", baseLowAmp: 0.24, lowTempSlope: 0.010,
            baseUpperAmp: 0.08, decayBase: 16.0, decayTempSlope: -0.25,
            temps: [17, 21, 25], sessionPrefix: "HO", dayID: "D2"
        )
        let holdB = makeSyntheticWaveDataset(
            liquidID: "B", baseLowAmp: 0.05, lowTempSlope: -0.002,
            baseUpperAmp: 0.08, decayBase: 16.0, decayTempSlope: -0.25,
            temps: [17, 21, 25], sessionPrefix: "HO", dayID: "D2"
        )

        // Verify zero sample/session leakage between train and holdout.
        try WaveLinearModelTrainer.verifyDisjointSplit(train: trainA + trainB, holdout: holdA + holdB)

        let pA = try WaveLinearModelTrainer.fitProfile(liquidID: "A", setupID: setupID, records: trainA, modelVersion: "V1", validated: true)
        let pB = try WaveLinearModelTrainer.fitProfile(liquidID: "B", setupID: setupID, records: trainB, modelVersion: "V1", validated: true)
        // Zero-slope (no temperature compensation) comparison baseline:
        let pANoTemp = LiquidWaveLinearProfile(
            liquidID: pA.liquidID, setupID: pA.setupID, featureNames: pA.featureNames,
            referenceTempC: pA.referenceTempC, minTempC: pA.minTempC, maxTempC: pA.maxTempC,
            intercepts: pA.intercepts, slopesPerC: [0, 0, 0, 0, 0],
            residualVariances: pA.residualVariances, validated: true, modelVersion: "NO-TEMP"
        )

        var fullTempCorrect = 0
        var lowOnlyCorrect = 0
        var fullTempScoreSum = 0.0
        var noTempScoreSum = 0.0
        for rec in holdA + holdB {
            if case .ranked(let cands) = WaveThermalRegression.rank(rec.observation, profiles: [pA, pB], minimumValidFeatures: 4) {
                if cands[0].liquidID == rec.liquidID { fullTempCorrect += 1 }
                if rec.liquidID == "A" { fullTempScoreSum += cands[0].score }
            }
            if rec.liquidID == "A",
               case .ranked(let noT) = WaveThermalRegression.rank(rec.observation, profiles: [pANoTemp], minimumValidFeatures: 4) {
                noTempScoreSum += noT[0].score
            }
            // Lower-band-only mask (feature 0 only):
            let lowMaskObs = WaveObservation(
                featureNames: rec.observation.featureNames, values: rec.observation.values,
                variances: rec.observation.variances, validMask: [true, false, false, false, false],
                temperatureC: rec.observation.temperatureC, temperatureVarianceC2: rec.observation.temperatureVarianceC2,
                thermalProvenance: rec.observation.thermalProvenance, setupID: setupID, captureID: rec.observation.captureID
            )
            if case .ranked(let lowC) = WaveThermalRegression.rank(lowMaskObs, profiles: [pA, pB], minimumValidFeatures: 1),
               lowC[0].liquidID == rec.liquidID {
                lowOnlyCorrect += 1
            }
        }
        XCTAssertEqual(fullTempCorrect, 6, "Full-band + temperature model must classify 6/6 disjoint holdout samples")
        XCTAssertEqual(lowOnlyCorrect, 6, "Lower-band-only variant distinguishes identical-dominant-peak liquids 6/6")
        XCTAssertLessThan(fullTempScoreSum, noTempScoreSum, "Temperature-conditioned model must improve residual fit over uncompensated baseline")
    }

    func testPWB_T03BlindNegativeClassAndNearNeighborQuantifyRejectionAndAmbiguity() throws {
        let trainA = makeSyntheticWaveDataset(
            liquidID: "A", baseLowAmp: 0.24, lowTempSlope: 0.005,
            baseUpperAmp: 0.08, decayBase: 16.0, decayTempSlope: -0.2,
            temps: [16, 19, 22, 25], sessionPrefix: "TR", dayID: "D1"
        )
        let pA = try WaveLinearModelTrainer.fitProfile(liquidID: "A", setupID: setupID, records: trainA, modelVersion: "V1", validated: true)
        let pNear = LiquidWaveLinearProfile(
            liquidID: "A_NEAR", setupID: setupID, featureNames: pA.featureNames,
            referenceTempC: pA.referenceTempC, minTempC: pA.minTempC, maxTempC: pA.maxTempC,
            intercepts: pA.intercepts.map { $0 + 0.05 }, slopesPerC: pA.slopesPerC,
            residualVariances: pA.residualVariances, validated: true, modelVersion: "V1"
        )

        // Blind unknown liquid (completely different upper-dominant spectrum + fast decay).
        let blindWAV = synthWAV(lowAmp: 0.02, midAmp: 0.08, upperAmp: 0.45, decayRatePerSec: 65.0)
        guard case .success(let blindCap) = WaveAudioIngestion.ingestWAV(data: blindWAV, captureID: "T03-BLIND", setupID: setupID, routeID: routeID) else {
            return XCTFail("Blind ingest failed")
        }
        let ext = PredictiveWaveFeatureExtractor.extract(from: blindCap)
        let obs = WaveObservation(
            featureNames: ext.featureNames, values: ext.values, variances: ext.variances, validMask: ext.validMask,
            temperatureC: 21.0, temperatureVarianceC2: 0.04, thermalProvenance: "qualifiedLiquidTemperature",
            setupID: setupID, captureID: "T03-BLIND"
        )
        let blindDec = WaveThermalRegression.evaluateDecision(
            WaveThermalRegression.rank(obs, profiles: [pA], minimumValidFeatures: 4),
            maxAcceptedScore: 2.5, minimumSeparationRatio: 1.5
        )
        guard case .abstain(let rBlind, _) = blindDec else { return XCTFail("Blind negative class must be rejected") }
        XCTAssertEqual(rBlind, "OUTSIDE_VALIDATED_DISTRIBUTION_UNKNOWN")

        // Near-neighbor ambiguity check.
        let nearDec = WaveThermalRegression.evaluateDecision(
            WaveThermalRegression.rank(trainA[1].observation, profiles: [pA, pNear], minimumValidFeatures: 4),
            maxAcceptedScore: 2.5, minimumSeparationRatio: 1.5
        )
        guard case .abstain(let rNear, _) = nearDec else { return XCTFail("Near-neighbor pair must abstain as ambiguous") }
        XCTAssertEqual(rNear, "OVERLAPPING_CANDIDATE_DISTRIBUTIONS")
    }

    func testPWB_T04FeatureVarianceTemperatureUncertaintyAndMissingLowerBandDirectionality() throws {
        let feats = PredictiveWaveFeatureExtractor.standardFeatureNames
        let prof = LiquidWaveLinearProfile(
            liquidID: "A", setupID: setupID, featureNames: feats,
            referenceTempC: 20, minTempC: 10, maxTempC: 35,
            intercepts: [-10, -2, -14, 4, 100], slopesPerC: [0.4, 0.2, 0.2, 0.2, -3.0],
            residualVariances: [0.25, 0.25, 0.25, 0.25, 4.0], validated: true, modelVersion: "V1"
        )
        let baseObs = WaveObservation(
            featureNames: feats, values: [-9, -1.5, -13.5, 4.5, 104],
            variances: [0.1, 0.1, 0.1, 0.1, 1.0], validMask: [true, true, true, true, true],
            temperatureC: 20, temperatureVarianceC2: 0.04,
            thermalProvenance: "qualifiedLiquidTemperature", setupID: setupID, captureID: "T04-1"
        )
        let highVarObs = WaveObservation(
            featureNames: feats, values: baseObs.values,
            variances: [2.0, 2.0, 2.0, 2.0, 25.0], validMask: [true, true, true, true, true],
            temperatureC: 20, temperatureVarianceC2: 0.04,
            thermalProvenance: "qualifiedLiquidTemperature", setupID: setupID, captureID: "T04-2"
        )
        let missingLowObs = WaveObservation(
            featureNames: feats, values: baseObs.values,
            variances: baseObs.variances, validMask: [false, true, true, false, true], // only 3 valid (< min 4)
            temperatureC: 20, temperatureVarianceC2: 0.04,
            thermalProvenance: "qualifiedLiquidTemperature", setupID: setupID, captureID: "T04-3"
        )

        guard case .ranked(let rBase) = WaveThermalRegression.rank(baseObs, profiles: [prof], minimumValidFeatures: 4),
              case .ranked(let rHighV) = WaveThermalRegression.rank(highVarObs, profiles: [prof], minimumValidFeatures: 4) else {
            return XCTFail("Expected ranked results")
        }
        XCTAssertLessThan(rHighV[0].score, rBase[0].score, "Higher feature variance must reduce standardized residual")
        guard case .insufficientEvidence = WaveThermalRegression.rank(missingLowObs, profiles: [prof], minimumValidFeatures: 4) else {
            return XCTFail("Missing lower-band features dropping below minimum must fail closed")
        }
    }

    func testPWB_T05ScoreIsNotPosteriorProbabilityAndNoFivePercentClaimWithoutEvidence() throws {
        let recs: [WaveHoldoutRecord] = [
            WaveHoldoutRecord(captureID: "1", trueLiquidID: "A", outcome: .boundedCandidate(WaveCandidateScore(liquidID: "A", score: 0.12, featureCount: 5, modelVersion: "V1"))),
            WaveHoldoutRecord(captureID: "2", trueLiquidID: "B", outcome: .abstain(reason: "OVERLAPPING_CANDIDATE_DISTRIBUTIONS", visualPrompt: WaveThermalRegression.visualConfirmationPrompt))
        ]
        let eval = WaveThermalRegression.evaluateHoldout(recs)
        XCTAssertEqual(eval.predictedCount, 1)
        XCTAssertEqual(eval.abstainedCount, 1)
        XCTAssertFalse(eval.empiricalFivePercentClaimSupported, "Must never assert 5% margin claim without independent validation")
    }

    func testPWB_T06InvarianceUnderGainAndOutOfDomainRejectionUnderAlteredSetupRouteTempAndNoise() throws {
        let trainA = makeSyntheticWaveDataset(
            liquidID: "A", baseLowAmp: 0.24, lowTempSlope: 0.005,
            baseUpperAmp: 0.08, decayBase: 16.0, decayTempSlope: -0.2,
            temps: [16, 19, 22, 25], sessionPrefix: "TR", dayID: "D1"
        )
        let pA = try WaveLinearModelTrainer.fitProfile(liquidID: "A", setupID: setupID, records: trainA, modelVersion: "V1", validated: true)

        // Altered gain (0.4x) on same liquid still matches within bounds.
        let lowGainWAV = synthWAV(lowAmp: 0.24, midAmp: 0.40, upperAmp: 0.08, decayRatePerSec: 16.0, gain: 0.4)
        var q = QuarantinedEvidenceQueue()
        let gainTrace = PredictiveWaveBrain.run(
            wavData: lowGainWAV, captureID: "T06-GAIN", setupID: setupID, routeID: routeID,
            thermalInput: ThermalContextInput(liquidTempC: 20.0, liquidTempVarianceC2: 0.04, liquidThermalProvenance: "qualifiedLiquidTemperature"),
            profiles: [pA], quarantineQueue: &q
        )
        guard case .boundedCandidate(let gCand) = gainTrace.decisionOutcome else {
            return XCTFail("Gain-scaled valid liquid should remain recognized")
        }
        XCTAssertEqual(gCand.liquidID, "A")

        // Altered container/setupID -> rejected fail-closed.
        let wrongSetupTrace = PredictiveWaveBrain.run(
            wavData: lowGainWAV, captureID: "T06-SETUP", setupID: "DIFFERENT_CONTAINER_CUP_02", routeID: routeID,
            thermalInput: ThermalContextInput(liquidTempC: 20.0, liquidTempVarianceC2: 0.04, liquidThermalProvenance: "qualifiedLiquidTemperature"),
            profiles: [pA], quarantineQueue: &q
        )
        guard case .abstain = wrongSetupTrace.decisionOutcome else { return XCTFail("Wrong container must abstain") }

        // Out-of-domain temperature (42 C) -> rejected fail-closed.
        let oodTempTrace = PredictiveWaveBrain.run(
            wavData: lowGainWAV, captureID: "T06-TEMP", setupID: setupID, routeID: routeID,
            thermalInput: ThermalContextInput(liquidTempC: 42.0, liquidTempVarianceC2: 0.04, liquidThermalProvenance: "qualifiedLiquidTemperature"),
            profiles: [pA], quarantineQueue: &q
        )
        guard case .abstain = oodTempTrace.decisionOutcome else { return XCTFail("Out-of-domain temperature must abstain") }

        // Heavy clipping noise -> rejected fail-closed.
        let clippedWAV = synthWAV(lowAmp: 0.24, midAmp: 0.40, upperAmp: 0.08, gain: 3.0)
        let clipTrace = PredictiveWaveBrain.run(
            wavData: clippedWAV, captureID: "T06-CLIP", setupID: setupID, routeID: routeID,
            thermalInput: ThermalContextInput(liquidTempC: 20.0, liquidTempVarianceC2: 0.04, liquidThermalProvenance: "qualifiedLiquidTemperature"),
            profiles: [pA], quarantineQueue: &q
        )
        guard case .abstain = clipTrace.decisionOutcome else { return XCTFail("Clipped capture must abstain") }
    }

    // MARK: - Stage 3: FINAL Integrated System Test (E2E-PWB-001)

    func testE2E_PWB_001_Full10StepOrchestrationPositiveAll7NegativeControlsAndDeterministicReplay() throws {
        // Guard frozen CompilerStore (zero unauthorized writes throughout entire E2E test).
        let storeDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LA_E2E_PWB_001_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: storeDir) }
        try FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        let store = AcousticCompilerStore(directoryURL: storeDir, preloadBundledSignatures: false)
        let policyHashStart = PredictiveWaveBrain.frozenPolicySHA256()

        // Train two independently validated synthetic profiles sharing identical dominant peak (2500 Hz)
        // but distinct lower-band signatures, using disjoint sessions from E2E evaluation fixtures.
        let trainA = makeSyntheticWaveDataset(
            liquidID: "WATER_SYNTH", baseLowAmp: 0.25, lowTempSlope: 0.008,
            baseUpperAmp: 0.08, decayBase: 16.0, decayTempSlope: -0.2,
            temps: [16, 18, 20, 22, 24, 26], sessionPrefix: "E2E_TR", dayID: "D1"
        )
        let trainB = makeSyntheticWaveDataset(
            liquidID: "PEROXIDE_SYNTH", baseLowAmp: 0.04, lowTempSlope: -0.001,
            baseUpperAmp: 0.08, decayBase: 16.0, decayTempSlope: -0.2,
            temps: [16, 18, 20, 22, 24, 26], sessionPrefix: "E2E_TR", dayID: "D1"
        )
        let profA = try WaveLinearModelTrainer.fitProfile(liquidID: "WATER_SYNTH", setupID: setupID, records: trainA, modelVersion: "E2E-V1", validated: true)
        let profB = try WaveLinearModelTrainer.fitProfile(liquidID: "PEROXIDE_SYNTH", setupID: setupID, records: trainB, modelVersion: "E2E-V1", validated: true)

        let taylorObs = TemperatureObservation(valueC: 20.5, standardUncertaintyC: 0.3, source: "TaylorProbe")
        let wallObs = TemperatureObservation(valueC: 21.1, standardUncertaintyC: 0.5, source: "WallThermostat")
        let qualifiedThermal = ThermalContextInput(
            taylorAirTemp: taylorObs, wallAirTemp: wallObs,
            liquidTempC: 21.0, liquidTempVarianceC2: 0.04,
            liquidThermalProvenance: "qualifiedLiquidTemperature"
        )

        // --- E2E POSITIVE CONTROL (all 10 substeps + deterministic replay digest verification) ---
        let posWAV = synthWAV(
            lowAmp: 0.25 + 0.008 * 1.0, midAmp: 0.40, upperAmp: 0.08,
            decayRatePerSec: 16.0 - 0.2 * 1.0, noiseAmp: 0.0004, seed: 777
        )
        var qPos1 = QuarantinedEvidenceQueue()
        let posTrace1 = PredictiveWaveBrain.run(
            wavData: posWAV, captureID: "E2E-POS-01", setupID: setupID, routeID: routeID,
            thermalInput: qualifiedThermal, profiles: [profA, profB], quarantineQueue: &qPos1
        )
        guard case .boundedCandidate(let winner) = posTrace1.decisionOutcome else {
            return XCTFail("E2E positive control must produce bounded candidate")
        }
        XCTAssertEqual(winner.liquidID, "WATER_SYNTH")
        XCTAssertEqual(posTrace1.recordedSamples, 4_096)
        XCTAssertFalse(posTrace1.opticalOutcome.triggered)
        XCTAssertEqual(posTrace1.frozenPolicySHA256, policyHashStart)

        // Replay exact same run -> bit-for-bit identical trace digest!
        var qPos2 = QuarantinedEvidenceQueue()
        let posTrace2 = PredictiveWaveBrain.run(
            wavData: posWAV, captureID: "E2E-POS-01", setupID: setupID, routeID: routeID,
            thermalInput: qualifiedThermal, profiles: [profA, profB], quarantineQueue: &qPos2
        )
        XCTAssertEqual(posTrace1.traceDigestSHA256, posTrace2.traceDigestSHA256, "E2E replay digest must match bit-for-bit")
        let exported = try PredictiveWaveBrain.exportTraceJSON(posTrace1)
        XCTAssertGreaterThan(exported.count, 100)

        // --- ALL 7 E2E NEGATIVE CONTROLS (each must produce its specific safe abstention) ---
        var qNeg = QuarantinedEvidenceQueue()

        // 1. Overlapping classes.
        let profATwin = LiquidWaveLinearProfile(
            liquidID: "WATER_TWIN", setupID: setupID, featureNames: profA.featureNames,
            referenceTempC: profA.referenceTempC, minTempC: profA.minTempC, maxTempC: profA.maxTempC,
            intercepts: profA.intercepts.map { $0 + 0.04 }, slopesPerC: profA.slopesPerC,
            residualVariances: profA.residualVariances, validated: true, modelVersion: "E2E-V1"
        )
        let neg1 = PredictiveWaveBrain.run(
            wavData: posWAV, captureID: "E2E-NEG-1-OVERLAP", setupID: setupID, routeID: routeID,
            thermalInput: qualifiedThermal, profiles: [profA, profATwin],
            cameraStateOnAmbiguity: .grantedInconclusive,
            operatorProvisionalLabel: "Clear liquid (provisional)",
            quarantineQueue: &qNeg
        )
        guard case .abstain(let r1, _) = neg1.decisionOutcome else { return XCTFail("Neg1 overlap must abstain") }
        XCTAssertEqual(r1, "OVERLAPPING_CANDIDATE_DISTRIBUTIONS")
        XCTAssertTrue(neg1.opticalOutcome.triggered)
        XCTAssertTrue(neg1.provisionalLabelQueued)

        // 2. Unknown class.
        let unkWAV = synthWAV(lowAmp: 0.02, midAmp: 0.08, upperAmp: 0.45, decayRatePerSec: 60.0, seed: 888)
        let neg2 = PredictiveWaveBrain.run(
            wavData: unkWAV, captureID: "E2E-NEG-2-UNKNOWN", setupID: setupID, routeID: routeID,
            thermalInput: qualifiedThermal, profiles: [profA, profB], quarantineQueue: &qNeg
        )
        guard case .abstain(let r2, _) = neg2.decisionOutcome else { return XCTFail("Neg2 unknown must abstain") }
        XCTAssertEqual(r2, "OUTSIDE_VALIDATED_DISTRIBUTION_UNKNOWN")

        // 3. Missing liquid temperature (ambient proxy only).
        let missingTemp = ThermalContextInput(taylorAirTemp: taylorObs, wallAirTemp: wallObs, liquidTempC: nil, liquidTempVarianceC2: nil, liquidThermalProvenance: "ambientRoomProxy")
        let neg3 = PredictiveWaveBrain.run(
            wavData: posWAV, captureID: "E2E-NEG-3-NOTEMP", setupID: setupID, routeID: routeID,
            thermalInput: missingTemp, profiles: [profA, profB], quarantineQueue: &qNeg
        )
        guard case .abstain(let r3, _) = neg3.decisionOutcome else { return XCTFail("Neg3 missing temp must abstain") }
        XCTAssertTrue(r3.contains("thermal"))

        // 4. Invalid / truncated WAV.
        let neg4 = PredictiveWaveBrain.run(
            wavData: Data(posWAV.prefix(60)), captureID: "E2E-NEG-4-BADWAV", setupID: setupID, routeID: routeID,
            thermalInput: qualifiedThermal, profiles: [profA, profB], quarantineQueue: &qNeg
        )
        guard case .abstain(let r4, _) = neg4.decisionOutcome else { return XCTFail("Neg4 invalid WAV must abstain") }
        XCTAssertTrue(r4.contains("INVALID_WAV_INGESTION"))
        XCTAssertNotNil(neg4.ingestionError)

        // 5. Corrupted model profile.
        let corruptProf = LiquidWaveLinearProfile(
            liquidID: "CORRUPT", setupID: setupID, featureNames: profA.featureNames,
            referenceTempC: 20, minTempC: 30, maxTempC: 10,
            intercepts: profA.intercepts, slopesPerC: profA.slopesPerC,
            residualVariances: profA.residualVariances, validated: true, modelVersion: "BAD"
        )
        let neg5 = PredictiveWaveBrain.run(
            wavData: posWAV, captureID: "E2E-NEG-5-CORRUPT", setupID: setupID, routeID: routeID,
            thermalInput: qualifiedThermal, profiles: [corruptProf], quarantineQueue: &qNeg
        )
        guard case .abstain(let r5, _) = neg5.decisionOutcome else { return XCTFail("Neg5 corrupt model must abstain") }
        XCTAssertTrue(r5.contains("CORRUPTED_MODEL_PROFILE"))

        // 6. Contradictory optical evidence vetoes candidate safely.
        let neg6 = PredictiveWaveBrain.run(
            wavData: posWAV, captureID: "E2E-NEG-6-OPTCONTRADICT", setupID: setupID, routeID: routeID,
            thermalInput: qualifiedThermal, profiles: [profA, profB],
            cameraStateOnAmbiguity: .grantedContradictory,
            visualNoteOnAmbiguity: "Opaque amber viscous oil contradicts clear water",
            quarantineQueue: &qNeg
        )
        guard case .abstain(let r6, _) = neg6.decisionOutcome else { return XCTFail("Neg6 optical contradiction must abstain") }
        XCTAssertEqual(r6, "OPTICAL_CONTRADICTION")

        // 7. Denied camera access on ambiguous capture remains abstained.
        let neg7 = PredictiveWaveBrain.run(
            wavData: unkWAV, captureID: "E2E-NEG-7-CAMDENIED", setupID: setupID, routeID: routeID,
            thermalInput: qualifiedThermal, profiles: [profA, profB],
            cameraStateOnAmbiguity: .denied, quarantineQueue: &qNeg
        )
        guard case .abstain = neg7.decisionOutcome else { return XCTFail("Neg7 denied camera must abstain") }
        XCTAssertEqual(neg7.opticalOutcome.reason, "CAMERA_PERMISSION_DENIED")

        // Final hard-STOP checks: frozen policy hash unchanged, zero library writes, quarantined labels unenrolled.
        XCTAssertEqual(PredictiveWaveBrain.frozenPolicySHA256(), policyHashStart)
        XCTAssertTrue(store.loadAllSignatures().isEmpty, "E2E run must never mutate AcousticCompilerStore")
        XCTAssertTrue(qNeg.entries.allSatisfy { !$0.enrolledInClassifier })
    }
}
