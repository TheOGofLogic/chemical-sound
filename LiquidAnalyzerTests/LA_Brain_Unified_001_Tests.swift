import Foundation
import XCTest
@testable import LiquidAnalyzer

// LA-BRAIN-UNIFIED-001 tests (B01–B18).
// Synthetic fixtures test software behavior only; they are NOT scientific validation data.
final class UnifiedBrainBaselineTests: XCTestCase {
    private func context(
        room: Double? = 20,
        path: Double? = 300,
        latency: Double? = 0,
        echo: Double? = nil,
        vessel: String = "CUP_01"
    ) -> UnifiedBrainContext {
        UnifiedBrainContext(
            vesselID: vessel,
            nominalFillML: 450,
            roomTempC: room,
            liquidTempC: 21,
            phoneThermalState: "nominal",
            operatorDistanceMM: 300,
            pathDistanceMM: path,
            pathCalibrationLatencyMS: latency,
            echoDelayMS: echo,
            elapsedSinceFillS: 60,
            timestamp: Date(timeIntervalSince1970: 0)
        )
    }

    private func scan(
        _ id: String,
        low: Double = 2240,
        high: Double = 2505,
        lowDB: Double = -97,
        highDB: Double = -96,
        lowDecay: Double? = 760,
        highDecay: Double? = 1000,
        context: UnifiedBrainContext? = nil
    ) -> AcousticScan {
        AcousticScan(
            scanID: id,
            peaks: [
                Resonance(hz: low, db: lowDB, decayDBPerS: lowDecay),
                Resonance(hz: high, db: highDB, decayDBPerS: highDecay)
            ],
            centroidHz: 4200,
            hfScatterDB: -2.5,
            subbandsDB: [1, 2, 3, -1, -2, -3],
            context: context ?? self.context(),
            rawRecordingID: "raw_\(id).wav"
        )
    }

    // MARK: Environmental baseline: path and temperature are not interchangeable

    func testB01KnownAirPathPredictionAndResidual() {
        let speed = 331.3 + 0.606 * 20
        let expected = 0.6 / speed * 1000
        let report = AcousticBaseline.assess(context(echo: expected + 0.08))
        XCTAssertEqual(report.predictedDelayMS!, expected, accuracy: 1e-10)
        XCTAssertEqual(report.residualMS!, 0.08, accuracy: 1e-10)
        XCTAssertFalse(report.usableForCorrection)
    }

    func testB02HigherAmbientTemperatureShortensExpectedDelay() {
        let cold = AcousticBaseline.assess(context(room: 18)).predictedDelayMS!
        let warm = AcousticBaseline.assess(context(room: 27)).predictedDelayMS!
        XCTAssertLessThan(warm, cold)
    }

    func testB03DoublePathLengthDoublesPropagationDelayWithoutLatency() {
        let short = AcousticBaseline.assess(context(path: 300)).predictedDelayMS!
        let long = AcousticBaseline.assess(context(path: 600)).predictedDelayMS!
        XCTAssertEqual(long, 2 * short, accuracy: 1e-10)
    }

    func testB04CalibratedLatencyAddsToExpectedDelay() {
        let base = AcousticBaseline.assess(context(latency: 0)).predictedDelayMS!
        let shifted = AcousticBaseline.assess(context(latency: 0.25)).predictedDelayMS!
        XCTAssertEqual(shifted - base, 0.25, accuracy: 1e-10)
    }

    func testB05UnknownPathOrCalibrationFailsClosed() {
        for c in [
            context(path: nil), context(latency: nil), context(room: nil),
            context(path: 0), context(path: -1), context(room: .nan),
            context(room: 100), context(latency: -0.1)
        ] {
            let r = AcousticBaseline.assess(c)
            XCTAssertNil(r.predictedDelayMS)
            XCTAssertNil(r.residualMS)
            XCTAssertFalse(r.usableForCorrection)
            XCTAssertEqual(r.provenance, "UNCALIBRATED_PATH")
        }
    }

    func testB06NoEchoStillPredictsButCannotCalculateResidual() {
        let r = AcousticBaseline.assess(context(echo: nil))
        XCTAssertNotNil(r.predictedDelayMS)
        XCTAssertNil(r.residualMS)
    }

    func testB07FixtureGapNotSubstitutedForAcousticPath() {
        let c = context(path: nil)
        XCTAssertNil(AcousticBaseline.assess(c).predictedDelayMS)
    }

    // MARK: Multiband range and correspondence

    func testB08RangeLearnerStoresDistributionNotSinglePeak() {
        let r = Stats.summarize([100, 101, 102, 103, 104, 105, 106, 107, 108, 109])!
        XCTAssertEqual(r.median, 104.5, accuracy: 1e-12)
        XCTAssertLessThan(r.p05, r.median)
        XCTAssertGreaterThan(r.p95, r.median)
        XCTAssertGreaterThan(r.sampleSD, 0)
    }

    func testB09MatchingIgnoresWhichBandIsLouder() {
        let a = scan("a", lowDB: -96, highDB: -97)
        let b = scan("b", lowDB: -98, highDB: -95)
        let p = BandMatcher.match(a, lowAnchor: 2240, highAnchor: 2505, lowWindow: 45, highWindow: 45)!
        let q = BandMatcher.match(b, lowAnchor: 2240, highAnchor: 2505, lowWindow: 45, highWindow: 45)!
        XCTAssertEqual(p.low.hz, q.low.hz)
        XCTAssertEqual(p.high.hz, q.high.hz)
        XCTAssertEqual(p.deltaF, 265)
    }

    func testB10MissingBandDoesNotMatchUnrelatedPeak() {
        let s = scan("missing", high: 3100)
        XCTAssertNil(BandMatcher.match(s, lowAnchor: 2240, highAnchor: 2505, lowWindow: 45, highWindow: 45))
    }

    func testB11SamePeakCannotFillBothBands() {
        let s = scan("one", low: 2240, high: 2240)
        XCTAssertNil(BandMatcher.match(s, lowAnchor: 2240, highAnchor: 2505, lowWindow: 45, highWindow: 45))
    }

    func testB12TrainingNeedsFinitePairedDecaysAndMinimumScans() {
        let valid = (0..<10).map { scan("v\($0)", low: 2240 + Double($0) * 0.1) }
        XCTAssertNotNil(FingerprintBuilder.build(valid))
        XCTAssertNil(FingerprintBuilder.build(Array(valid.prefix(9))))
        let missingDecay = (0..<10).map { scan("d\($0)", lowDecay: nil) }
        XCTAssertNil(FingerprintBuilder.build(missingDecay))
    }

    func testB13CompetingPeaksWarnWithoutInvalidatingWaves() {
        let mixed = (0..<10).map { i in
            scan("m\(i)", lowDB: i < 5 ? -95 : -99, highDB: i < 5 ? -99 : -95)
        }
        let fp = FingerprintBuilder.build(mixed)!
        XCTAssertEqual(fp.coherence, .competingResonances)
        XCTAssertEqual(fp.trainingScanIDs.count, 10)
        XCTAssertEqual(fp.recordingIDs.count, 10)
    }

    func testB14MatchedScanHasFiniteDistanceAndFullDimensions() {
        let scans = (0..<10).map { scan("t\($0)", low: 2240 + Double($0) * 0.1) }
        let fp = FingerprintBuilder.build(scans)!
        let r = FingerprintScorer.score(scan("test"), against: fp)
        XCTAssertNotNil(r.distance)
        XCTAssertEqual(r.comparedDimensions, 16)
        XCTAssertNil(r.missingBand)
    }

    // MARK: Abstention and sound governance

    func testB15NoCalibratedGateMeansNoRecognition() {
        let scans = (0..<10).map { scan("t\($0)") }
        let fp = FingerprintBuilder.build(scans)!
        let identity = Identity(
            id: UUID(),
            label: "Municipal Tap Water",
            state: .validated,
            fingerprint: fp,
            validationReceipt: "test-only",
            signiaSoundFile: "water-v1.wav",
            soundVersion: 1
        )
        let evidence = FusionEvidence(
            thermometerSupported: true,
            visionSupported: true,
            contextCompatible: true,
            independentValidationSatisfied: true
        )
        let result = UnifiedBrain.evaluate(
            scan("new"),
            library: [identity],
            fusion: evidence,
            calibratedDistanceGate: nil
        )
        XCTAssertEqual(result.verdict, .insufficientEvidence)
        XCTAssertNil(result.soundFile)
    }

    func testB16PendingIdentityNeverProducesSound() {
        let fp = FingerprintBuilder.build((0..<10).map { scan("t\($0)") })!
        let identity = Identity(
            id: UUID(),
            label: "Water",
            state: .pending,
            fingerprint: fp,
            validationReceipt: nil,
            signiaSoundFile: nil,
            soundVersion: 1
        )
        let evidence = FusionEvidence(
            thermometerSupported: true,
            visionSupported: true,
            contextCompatible: true,
            independentValidationSatisfied: true
        )
        let result = UnifiedBrain.evaluate(
            scan("new"),
            library: [identity],
            fusion: evidence,
            calibratedDistanceGate: 2.5
        )
        XCTAssertEqual(result.verdict, .unknown)
        XCTAssertNil(result.soundFile)
    }

    func testB17ConflictingThermometerOrVisionFailsClosed() {
        let fp = FingerprintBuilder.build((0..<10).map { scan("t\($0)") })!
        let identity = Identity(
            id: UUID(),
            label: "Water",
            state: .validated,
            fingerprint: fp,
            validationReceipt: "test-only",
            signiaSoundFile: "water-v1.wav",
            soundVersion: 1
        )
        for evidence in [
            FusionEvidence(thermometerSupported: false, visionSupported: true, contextCompatible: true, independentValidationSatisfied: true),
            FusionEvidence(thermometerSupported: true, visionSupported: false, contextCompatible: true, independentValidationSatisfied: true),
            FusionEvidence(thermometerSupported: true, visionSupported: true, contextCompatible: false, independentValidationSatisfied: true)
        ] {
            let r = UnifiedBrain.evaluate(
                scan("new"),
                library: [identity],
                fusion: evidence,
                calibratedDistanceGate: 2.5
            )
            XCTAssertEqual(r.verdict, .insufficientEvidence)
            XCTAssertNil(r.soundFile)
        }
    }

    func testB18LibraryJSONRoundTripPreservesRangesAndProvenance() throws {
        let fp = FingerprintBuilder.build((0..<10).map { scan("t\($0)") })!
        let item = Identity(
            id: UUID(),
            label: "Water",
            state: .pending,
            fingerprint: fp,
            validationReceipt: nil,
            signiaSoundFile: nil,
            soundVersion: 1
        )
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        try SigniaLibraryStorage.save([item], to: url)
        let loaded = try SigniaLibraryStorage.load(from: url)
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded[0].fingerprint.ranges.count, 16)
        XCTAssertEqual(loaded[0].fingerprint.trainingScanIDs.count, 10)
        XCTAssertEqual(loaded[0].state, .pending)
        XCTAssertNil(loaded[0].signiaSoundFile)
    }
}
