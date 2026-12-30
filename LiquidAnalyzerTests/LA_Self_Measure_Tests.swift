import Foundation
import XCTest
@testable import LiquidAnalyzer

// LA-SELF-MEASURE-001 deterministic synthetic tests (S01–S18).
// No claim of physical calibration or chemical recognition.
final class LASelfMeasureTests: XCTestCase {
    let rate = 48_000.0
    let route = "BuiltInMic|BuiltInSpeaker"

    func speed(_ t: Double = 20) -> Double {
        ProbeMath.airSpeed(t)!
    }

    func delay(_ d: Double, _ t: Double = 20, latency: Double = 0.15) -> Double {
        2 * d / speed(t) + latency
    }

    func calibration() throws -> ProbeCalibration {
        try CalibrationBuilder.create(
            CalibrationAnchor(knownDistanceMM: 300, roomTemperatureC: 20, measuredDirectToEchoMS: delay(300)),
            CalibrationAnchor(knownDistanceMM: 600, roomTemperatureC: 20, measuredDirectToEchoMS: delay(600)),
            routeID: route,
            sampleRate: rate
        )
    }

    func capture(
        signal: ProbeSignal,
        distance: Double = 300,
        temp: Double = 20,
        latency: Double = 0.15,
        echoGain: Float = 0.65,
        addEcho: Bool = true,
        routeID: String? = nil
    ) -> ProbeCapture {
        let direct = 2000
        let offset = Int((delay(distance, temp, latency: latency) / 1000 * rate).rounded())
        var data = [Float](repeating: 0, count: 6000)
        for i in signal.samples.indices {
            data[direct + i] += signal.samples[i] * 0.8
            if addEcho {
                data[direct + offset + i] += signal.samples[i] * echoGain
            }
        }
        return ProbeCapture(samples: data, sampleRate: rate, routeID: routeID ?? route)
    }

    func evaluate(
        distance: Double = 300,
        temp: Double = 20,
        addEcho: Bool = true,
        thermal: String = "nominal",
        routeID: String? = nil
    ) throws -> SelfMeasurement {
        let sig = ProbeSignal.chirp()
        return ActiveMeasuringStick.evaluate(
            capture: capture(signal: sig, distance: distance, temp: temp, addEcho: addEcho, routeID: routeID),
            signal: sig,
            calibration: try calibration(),
            roomTempC: temp,
            operatorDistanceMM: distance,
            phoneThermalState: thermal
        )
    }

    func testS01ChirpFiniteBoundedAndNonzero() {
        let s = ProbeSignal.chirp()
        XCTAssertEqual(s.sampleRate, rate)
        XCTAssertGreaterThan(s.samples.count, 500)
        XCTAssertTrue(s.samples.allSatisfy { $0.isFinite && abs($0) <= 0.21 })
        XCTAssertTrue(s.samples.contains { abs($0) > 0.05 })
    }

    func testS02AirSpeedIncreasesWithTemperature() {
        XCTAssertLessThan(speed(18), speed(27))
        XCTAssertNil(ProbeMath.airSpeed(.nan))
        XCTAssertNil(ProbeMath.airSpeed(100))
    }

    func testS03TwoDistanceCalibrationRecoversLatency() throws {
        let c = try calibration()
        XCTAssertEqual(c.calibratedLatencyMS, 0.15, accuracy: 1e-10)
        XCTAssertEqual(c.knownDistance1MM, 300)
        XCTAssertEqual(c.knownDistance2MM, 600)
    }

    func testS04CalibrationRejectsCoincidentDistances() {
        let a = CalibrationAnchor(knownDistanceMM: 300, roomTemperatureC: 20, measuredDirectToEchoMS: delay(300))
        XCTAssertThrowsError(try CalibrationBuilder.create(a, a, routeID: route, sampleRate: rate))
    }

    func testS05CalibrationRejectsIncorrectSlope() {
        let a = CalibrationAnchor(knownDistanceMM: 300, roomTemperatureC: 20, measuredDirectToEchoMS: delay(300))
        let b = CalibrationAnchor(knownDistanceMM: 600, roomTemperatureC: 20, measuredDirectToEchoMS: delay(600) + 0.6)
        XCTAssertThrowsError(try CalibrationBuilder.create(a, b, routeID: route, sampleRate: rate))
    }

    func testS06CalibrationRejectsChangingTemperature() {
        let a = CalibrationAnchor(knownDistanceMM: 300, roomTemperatureC: 20, measuredDirectToEchoMS: delay(300))
        let b = CalibrationAnchor(knownDistanceMM: 600, roomTemperatureC: 27, measuredDirectToEchoMS: delay(600, 27))
        XCTAssertThrowsError(try CalibrationBuilder.create(a, b, routeID: route, sampleRate: rate))
    }

    func testS07NormalizedCorrelationDetectsInjectedSignal() {
        let sig = ProbeSignal.chirp()
        var data = [Float](repeating: 0, count: 2500)
        for i in sig.samples.indices { data[500 + i] = sig.samples[i] }
        let corr = ProbeMath.correlations(capture: data, template: sig.samples)
        XCTAssertGreaterThan(corr[500], 0.99)
        XCTAssertEqual(ProbeMath.candidates(corr, in: 400...600).first?.sampleIndex, 500)
    }

    func testS08EmptySignalCannotProduceEcho() {
        let sig = ProbeSignal.chirp()
        let corr = ProbeMath.correlations(capture: [Float](repeating: 0, count: 4000), template: sig.samples)
        XCTAssertTrue(ProbeMath.candidates(corr, in: 0...1000).isEmpty)
    }

    func testS09MatchedEchoReturnsDistance() throws {
        let r = try evaluate()
        XCTAssertEqual(r.status, .consistent)
        XCTAssertEqual(r.acousticDistanceMM!, 300, accuracy: 10)
        XCTAssertNotNil(r.residualMS)
        XCTAssertNil(r.userPrompt)
    }

    func testS10TemperatureAdjustedDistance() throws {
        let r = try evaluate(distance: 300, temp: 27)
        XCTAssertEqual(r.status, .consistent)
        XCTAssertEqual(r.acousticDistanceMM!, 300, accuracy: 10)
    }

    func testS11NoEchoRequestsVision() throws {
        let r = try evaluate(addEcho: false)
        XCTAssertEqual(r.status, .requestVision)
        XCTAssertEqual(r.userPrompt, "Can I see it?")
    }

    func testS12ChangedAudioRouteFailsClosed() throws {
        let r = try evaluate(routeID: "Bluetooth")
        XCTAssertEqual(r.status, .insufficientEvidence)
        XCTAssertNil(r.acousticDistanceMM)
    }

    func testS13SeriousPhoneThermalStateBlocksMeasurement() throws {
        let r = try evaluate(thermal: "serious")
        XCTAssertEqual(r.status, .insufficientEvidence)
        XCTAssertEqual(r.reason, "DEVICE_THERMAL_CONSTRAINT")
    }

    func testS14CriticalPhoneThermalStateBlocksMeasurement() throws {
        let r = try evaluate(thermal: "critical")
        XCTAssertEqual(r.status, .insufficientEvidence)
    }

    func testS15MissingAmbientTemperatureFailsClosed() throws {
        let sig = ProbeSignal.chirp()
        let r = ActiveMeasuringStick.evaluate(
            capture: capture(signal: sig),
            signal: sig,
            calibration: try calibration(),
            roomTempC: nil,
            operatorDistanceMM: 300,
            phoneThermalState: "nominal"
        )
        XCTAssertEqual(r.status, .insufficientEvidence)
        XCTAssertNil(r.estimatedAirTemperatureC)
    }

    func testS16MissingDistanceFailsClosed() throws {
        let sig = ProbeSignal.chirp()
        let r = ActiveMeasuringStick.evaluate(
            capture: capture(signal: sig),
            signal: sig,
            calibration: try calibration(),
            roomTempC: 20,
            operatorDistanceMM: nil,
            phoneThermalState: "nominal"
        )
        XCTAssertEqual(r.status, .insufficientEvidence)
    }

    func testS17CalibrationJSONRoundTrip() throws {
        let original = try calibration()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let restored = try decoder.decode(ProbeCalibration.self, from: encoder.encode(original))
        XCTAssertEqual(restored.id, original.id)
        XCTAssertEqual(restored.calibratedLatencyMS, original.calibratedLatencyMS)
        XCTAssertEqual(restored.routeID, original.routeID)
    }

    func testS18CalibrationRejectsNegativeLatency() {
        let a = CalibrationAnchor(knownDistanceMM: 300, roomTemperatureC: 20, measuredDirectToEchoMS: 2 * 300 / speed() - 0.3)
        let b = CalibrationAnchor(knownDistanceMM: 600, roomTemperatureC: 20, measuredDirectToEchoMS: 2 * 600 / speed() - 0.3)
        XCTAssertThrowsError(try CalibrationBuilder.create(a, b, routeID: route, sampleRate: rate))
    }

    // MARK: - LA-SELF-MEASURE-WAVEFORM-001 Regression & Filtering Tests (S19–S24)

    func testS19ShortChirpDetectsWeakEchoAt300mmWhere18msRawFailsClosed() throws {
        let cal = try calibration()
        let weakEchoGain: Float = 0.04 // ~-26 dB below 0.80 direct bleed

        // 18 ms raw chirp fails closed because direct bleed overlaps the 1.75 ms echo window.
        let longSig = ProbeSignal.chirp()
        let longCap = capture(signal: longSig, distance: 300, temp: 20, echoGain: weakEchoGain, addEcho: true)
        let longRes = ActiveMeasuringStick.evaluate(
            capture: longCap,
            signal: longSig,
            calibration: cal,
            roomTempC: 20,
            operatorDistanceMM: 300,
            phoneThermalState: "nominal"
        )
        XCTAssertEqual(longRes.status, .requestVision)
        XCTAssertNil(longRes.acousticDistanceMM)

        // 1.0 ms short chirp finishes before 1.75 ms and resolves the weak -26 dB echo cleanly.
        let shortSig = ProbeSignal.shortChirp()
        let shortCap = capture(signal: shortSig, distance: 300, temp: 20, echoGain: weakEchoGain, addEcho: true)
        let shortRes = ActiveMeasuringStick.evaluate(
            capture: shortCap,
            signal: shortSig,
            calibration: cal,
            roomTempC: 20,
            operatorDistanceMM: 300,
            phoneThermalState: "nominal"
        )
        XCTAssertEqual(shortRes.status, .consistent)
        XCTAssertEqual(shortRes.waveformID, shortSig.id)
        XCTAssertEqual(try XCTUnwrap(shortRes.acousticDistanceMM), 300.0, accuracy: 5.0)
        XCTAssertGreaterThan(try XCTUnwrap(shortRes.echoCorrelation), 0.90)
    }

    func testS20CompressedPulseWidthExclusionCatchesCloseMultipathForBoth1msAnd18msChirps() throws {
        let cal = try calibration()

        func makeMultipathCapture(signal: ProbeSignal) -> (capture: ProbeCapture, openAir: ProbeCapture) {
            let direct = 2000
            let off1 = Int((delay(450, 20, latency: 0.15) / 1000 * rate).rounded())
            let off2 = Int((delay(478, 20, latency: 0.15) / 1000 * rate).rounded()) // +28 mm competing reflection
            var data = [Float](repeating: 0, count: 6000)
            var ref = [Float](repeating: 0, count: 6000)
            for i in signal.samples.indices {
                let dSample = signal.samples[i] * 0.8
                ref[direct + i] += dSample
                data[direct + i] += dSample
                data[direct + off1 + i] += signal.samples[i] * 0.08
                data[direct + off2 + i] += signal.samples[i] * 0.072 // 0.90x competing echo
            }
            return (
                ProbeCapture(samples: data, sampleRate: rate, routeID: route),
                ProbeCapture(samples: ref, sampleRate: rate, routeID: route)
            )
        }

        // 1.0 ms short chirp catches +28 mm multipath and retains both competing echo candidates.
        let shortSig = ProbeSignal.shortChirp()
        let shortPair = makeMultipathCapture(signal: shortSig)
        let shortRes = ActiveMeasuringStick.evaluate(
            capture: shortPair.capture,
            signal: shortSig,
            calibration: cal,
            roomTempC: 20,
            operatorDistanceMM: 450,
            phoneThermalState: "nominal"
        )
        XCTAssertEqual(shortRes.status, .requestVision)
        XCTAssertEqual(shortRes.reason, "AMBIGUOUS_MULTIPATH_ECHO")
        XCTAssertGreaterThanOrEqual(shortRes.echoCandidates.count, 2)

        // 18 ms chirp with direct subtraction ALSO catches +28 mm multipath (previously suppressed by count/10 = 86 samples!).
        let longSig = ProbeSignal.chirp()
        let longPair = makeMultipathCapture(signal: longSig)
        let longRes = ActiveMeasuringStick.evaluate(
            capture: longPair.capture,
            signal: longSig,
            calibration: cal,
            roomTempC: 20,
            operatorDistanceMM: 450,
            phoneThermalState: "nominal",
            openAirReference: longPair.openAir
        )
        XCTAssertEqual(longRes.status, .requestVision)
        XCTAssertEqual(longRes.reason, "AMBIGUOUS_MULTIPATH_ECHO")
        XCTAssertTrue(longRes.usedDirectSubtraction)
        XCTAssertGreaterThanOrEqual(longRes.echoCandidates.count, 2)
    }

    func testS21OpenAirDirectSubtractionRecoversEchoUnderRingingAndStaysSilentWithNoEcho() throws {
        let cal = try calibration()
        let sig = ProbeSignal.shortChirp()
        let direct = 2000
        let off = Int((delay(300, 20, latency: 0.15) / 1000 * rate).rounded())

        // Build direct + damped speaker ringing tail extending into the 300 mm window.
        var openAir = [Float](repeating: 0, count: 6000)
        for i in sig.samples.indices { openAir[direct + i] += sig.samples[i] * 0.8 }
        let ringStart = direct + sig.samples.count
        for k in 0..<140 {
            let t = Double(k) / rate
            openAir[ringStart + k] += Float(0.06 * exp(-t / 0.0012) * sin(2 * Double.pi * 3_400 * t))
        }
        var withEcho = openAir
        for i in sig.samples.indices { withEcho[direct + off + i] += sig.samples[i] * 0.04 }

        let refCap = ProbeCapture(samples: openAir, sampleRate: rate, routeID: route)
        let echoCap = ProbeCapture(samples: withEcho, sampleRate: rate, routeID: route)

        let res = ActiveMeasuringStick.evaluate(
            capture: echoCap,
            signal: sig,
            calibration: cal,
            roomTempC: 20,
            operatorDistanceMM: 300,
            phoneThermalState: "nominal",
            openAirReference: refCap
        )
        XCTAssertEqual(res.status, .consistent)
        XCTAssertTrue(res.usedDirectSubtraction)
        XCTAssertEqual(try XCTUnwrap(res.acousticDistanceMM), 300.0, accuracy: 5.0)
        XCTAssertGreaterThan(try XCTUnwrap(res.echoCorrelation), 0.95)

        // Open-air negative control (no reflector) MUST still fail closed (zero false lock).
        let negRes = ActiveMeasuringStick.evaluate(
            capture: refCap,
            signal: sig,
            calibration: cal,
            roomTempC: 20,
            operatorDistanceMM: 300,
            phoneThermalState: "nominal",
            openAirReference: refCap
        )
        XCTAssertEqual(negRes.status, .requestVision)
        XCTAssertNil(negRes.acousticDistanceMM)
        XCTAssertEqual(negRes.userPrompt, "Can I see it?")
    }

    func testS22SpeakerRingingDetectorFlagsHeavyRingingAndClearsCleanPulse() {
        let sig = ProbeSignal.shortChirp()
        let direct = 2000
        var clean = [Float](repeating: 0, count: 4000)
        for i in sig.samples.indices { clean[direct + i] = sig.samples[i] * 0.8 }
        let cleanDiag = DirectPathFilter.detectSpeakerRinging(
            capture: ProbeCapture(samples: clean, sampleRate: rate, routeID: route),
            signal: sig,
            directIndex: direct
        )
        XCTAssertFalse(cleanDiag.ringingDetected)

        var ringed = clean
        let tailStart = direct + sig.samples.count
        for k in 0..<120 {
            let t = Double(k) / rate
            ringed[tailStart + k] = Float(0.05 * exp(-t / 0.0012) * sin(2 * Double.pi * 3_400 * t))
        }
        let ringDiag = DirectPathFilter.detectSpeakerRinging(
            capture: ProbeCapture(samples: ringed, sampleRate: rate, routeID: route),
            signal: sig,
            directIndex: direct
        )
        XCTAssertTrue(ringDiag.ringingDetected)
        XCTAssertNotNil(ringDiag.ringingTailDB)
    }

    func testS23CalibratedLatencyOffsetCancelsIdenticallyAcross300_450_600mm() throws {
        let sig = ProbeSignal.shortChirp()
        let trueLatency = 0.22
        let cal = try CalibrationBuilder.create(
            CalibrationAnchor(knownDistanceMM: 300, roomTemperatureC: 20, measuredDirectToEchoMS: delay(300, 20, latency: trueLatency)),
            CalibrationAnchor(knownDistanceMM: 600, roomTemperatureC: 20, measuredDirectToEchoMS: delay(600, 20, latency: trueLatency)),
            routeID: route,
            sampleRate: rate
        )
        XCTAssertEqual(cal.calibratedLatencyMS, trueLatency, accuracy: 1e-10)

        for d in [300.0, 450.0, 600.0] {
            let cap = capture(signal: sig, distance: d, temp: 20, latency: trueLatency, echoGain: 0.08, addEcho: true)
            let res = ActiveMeasuringStick.evaluate(
                capture: cap,
                signal: sig,
                calibration: cal,
                roomTempC: 20,
                operatorDistanceMM: d,
                phoneThermalState: "nominal"
            )
            XCTAssertEqual(res.status, .consistent)
            XCTAssertEqual(try XCTUnwrap(res.acousticDistanceMM), d, accuracy: 5.0)
            XCTAssertLessThan(abs(try XCTUnwrap(res.residualMS)), 0.03)
        }
    }

    func testS24ProvisionalLatencyResidualLimit012msEnforced() throws {
        // Residual = 0.05 ms <= 0.12 ms passes.
        let aOk = CalibrationAnchor(knownDistanceMM: 300, roomTemperatureC: 20, measuredDirectToEchoMS: delay(300, 20, latency: 0.15))
        let bOk = CalibrationAnchor(knownDistanceMM: 600, roomTemperatureC: 20, measuredDirectToEchoMS: delay(600, 20, latency: 0.25))
        let cal = try CalibrationBuilder.create(aOk, bOk, routeID: route, sampleRate: rate, residualToleranceMS: 0.12)
        XCTAssertEqual(cal.maximumPathResidualMS, 0.12, accuracy: 1e-12)

        // Residual = 0.15 ms > 0.12 ms is rejected.
        let aBad = CalibrationAnchor(knownDistanceMM: 300, roomTemperatureC: 20, measuredDirectToEchoMS: delay(300, 20, latency: 0.15))
        let bBad = CalibrationAnchor(knownDistanceMM: 600, roomTemperatureC: 20, measuredDirectToEchoMS: delay(600, 20, latency: 0.45))
        XCTAssertThrowsError(try CalibrationBuilder.create(aBad, bBad, routeID: route, sampleRate: rate, allowedSlopeRelativeError: 0.30, residualToleranceMS: 0.12))
    }
}
