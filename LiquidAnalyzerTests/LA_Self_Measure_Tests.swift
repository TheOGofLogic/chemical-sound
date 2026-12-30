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
}
