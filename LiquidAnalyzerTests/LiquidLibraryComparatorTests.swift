import Foundation
import XCTest
@testable import LiquidAnalyzer

final class LiquidLibraryComparatorTests: XCTestCase {

    private func makeSpectrum(_ losses: [Double], freqs: [Double]? = nil, pathCalibrated: Bool = false) throws -> [AttenuationPoint] {
        let fs = freqs ?? (0..<losses.count).map { 1000.0 * Double($0 + 1) }
        return try zip(fs, losses).map { f, loss in
            try AttenuationPoint(
                frequencyHz: f,
                transmittedAmplitude: 1.0,
                receivedAmplitude: max(0.05, 1.0 - 0.1 * loss),
                insertionLossDB: loss,
                attenuationDBPerMeter: pathCalibrated ? (loss / 0.30) : nil,
                pathCalibrated: pathCalibrated,
                snrDB: 22.0,
                qualityOutcome: .pass
            )
        }
    }

    private func waterProfile(requireTemp: Bool = false, anchorStable: Bool = true) -> LiquidProfile {
        let tm = ThermalCompensationModel(
            isCalibrated: true,
            anchorStable: anchorStable,
            referenceTemperatureC: 20.0,
            validatedMinTempC: 15.0,
            validatedMaxTempC: 30.0,
            calibrationSampleCount: 20,
            featureCurves: ["time_of_flight_seconds": ThermalFeatureCurve(linearCoeffPerC: -0.000001)]
        )
        return LiquidProfile(
            profileID: "WATER_REF",
            liquidLabel: "Water",
            featureDistributions: [
                "resonance_frequency_hz": GaussianFeatureDistribution(mean: 40100.0, standardDeviation: 500.0, weight: 0.15, critical: false, minimumSimilarity: 0.50),
                "peak_frequency_hz": GaussianFeatureDistribution(mean: 40000.0, standardDeviation: 500.0, weight: 0.10, critical: false, minimumSimilarity: 0.50),
                "normalized_amplitude": GaussianFeatureDistribution(mean: 1.0, standardDeviation: 0.08, weight: 0.10, critical: false, minimumSimilarity: 0.50),
                "insertion_loss_db": GaussianFeatureDistribution(mean: 0.40, standardDeviation: 0.10, weight: 0.10, critical: false, minimumSimilarity: 0.50),
                "time_of_flight_seconds": GaussianFeatureDistribution(mean: 0.000590, standardDeviation: 0.000003, weight: 0.15, critical: true, minimumSimilarity: 0.50),
                "waveform_shape_score": GaussianFeatureDistribution(mean: 0.95, standardDeviation: 0.04, weight: 0.15, critical: true, minimumSimilarity: 0.85),
                "thermal_time_constant_seconds": GaussianFeatureDistribution(mean: 1.0, standardDeviation: 0.10, weight: 0.10, critical: false, minimumSimilarity: 0.50)
            ],
            attenuationSpectrum: SpectrumDistribution(
                frequenciesHz: [1000.0, 2000.0, 3000.0, 4000.0, 5000.0],
                means: [0.20, 0.40, 0.60, 0.80, 1.00],
                standardDeviations: [0.08, 0.08, 0.08, 0.08, 0.08],
                weight: 0.15,
                critical: true,
                minimumSimilarity: 0.80
            ),
            thermalModel: requireTemp ? tm : nil,
            requiresTemperatureValidation: requireTemp
        )
    }

    private func milkProfile() -> LiquidProfile {
        LiquidProfile(
            profileID: "MILK_REF",
            liquidLabel: "Milk",
            featureDistributions: [
                "resonance_frequency_hz": GaussianFeatureDistribution(mean: 38000.0, standardDeviation: 500.0, weight: 0.15, critical: false, minimumSimilarity: 0.50),
                "peak_frequency_hz": GaussianFeatureDistribution(mean: 37900.0, standardDeviation: 500.0, weight: 0.10, critical: false, minimumSimilarity: 0.50),
                "normalized_amplitude": GaussianFeatureDistribution(mean: 0.55, standardDeviation: 0.08, weight: 0.10, critical: false, minimumSimilarity: 0.50),
                "insertion_loss_db": GaussianFeatureDistribution(mean: 1.20, standardDeviation: 0.12, weight: 0.10, critical: false, minimumSimilarity: 0.50),
                "time_of_flight_seconds": GaussianFeatureDistribution(mean: 0.000575, standardDeviation: 0.000003, weight: 0.15, critical: true, minimumSimilarity: 0.50),
                "waveform_shape_score": GaussianFeatureDistribution(mean: 0.80, standardDeviation: 0.04, weight: 0.15, critical: true, minimumSimilarity: 0.85),
                "thermal_time_constant_seconds": GaussianFeatureDistribution(mean: 1.45, standardDeviation: 0.10, weight: 0.10, critical: false, minimumSimilarity: 0.50)
            ],
            attenuationSpectrum: SpectrumDistribution(
                frequenciesHz: [1000.0, 2000.0, 3000.0, 4000.0, 5000.0],
                means: [0.50, 0.90, 1.30, 1.70, 2.10],
                standardDeviations: [0.08, 0.08, 0.08, 0.08, 0.08],
                weight: 0.15,
                critical: true,
                minimumSimilarity: 0.80
            )
        )
    }

    private func waterReading(id: String = "W1", partition: DatasetPartition = .blindValidation, temp: Double = 20.0, tof: Double = 0.000590, peak: Double? = 40000.0) throws -> LiquidReading {
        LiquidReading(
            readingID: id,
            datasetPartition: partition,
            temperatureC: temp,
            resonanceFrequencyHz: 40100.0,
            peakFrequencyHz: peak,
            transmittedAmplitude: 1.0,
            receivedAmplitude: 1.0,
            referenceFrequencyHz: 2000.0,
            insertionLossDB: 0.40,
            attenuationSpectrum: try makeSpectrum([0.20, 0.40, 0.60, 0.80, 1.00]),
            timeOfFlightSeconds: tof,
            waveformShapeScore: 0.95,
            spectralShape: [0.20, 0.40, 0.60, 0.80, 1.00],
            thermalResponse: ThermalResponseFingerprint(thermalTimeConstantSeconds: 1.0),
            snrDB: 22.0,
            clippingFraction: 0.0
        )
    }

    func testAT001AntiPeakOnlyFoolThePeakBlocksWaterIdentification() throws {
        let lib = LiquidProfileLibrary(libraryID: "L_AT001", profiles: [waterProfile(), milkProfile()])
        let fooled = LiquidReading(
            readingID: "AT001_FOOL_PEAK",
            temperatureC: 20.0,
            resonanceFrequencyHz: 40100.0,
            peakFrequencyHz: 40000.0,
            transmittedAmplitude: 1.0,
            receivedAmplitude: 0.45,
            insertionLossDB: 1.35,
            attenuationSpectrum: try makeSpectrum([0.85, 1.25, 1.65, 2.05, 2.45]),
            timeOfFlightSeconds: 0.000635,
            waveformShapeScore: 0.52,
            thermalResponse: ThermalResponseFingerprint(thermalTimeConstantSeconds: 1.70),
            snrDB: 22.0
        )
        let dec = LiquidLibraryComparator.evaluateSingleReading(reading: fooled, library: lib)
        XCTAssertNotEqual(dec.disposition, .identified)
        XCTAssertNil(dec.identifiedLabel)
        XCTAssertTrue(dec.disposition == .unknown || dec.disposition == .ambiguous)
    }

    func testAT002AndAT003PeakCannotOverpowerAndMissingPeakFollowsPolicy() throws {
        let lib = LiquidProfileLibrary(libraryID: "L_AT002", profiles: [waterProfile(), milkProfile()])
        let milkWithWaterPeak = LiquidReading(
            readingID: "AT002",
            temperatureC: 20.0,
            resonanceFrequencyHz: 40100.0,
            peakFrequencyHz: 40000.0,
            transmittedAmplitude: 1.0,
            receivedAmplitude: 0.55,
            insertionLossDB: 1.20,
            attenuationSpectrum: try makeSpectrum([0.50, 0.90, 1.30, 1.70, 2.10]),
            timeOfFlightSeconds: 0.000575,
            waveformShapeScore: 0.80,
            thermalResponse: ThermalResponseFingerprint(thermalTimeConstantSeconds: 1.45),
            snrDB: 22.0
        )
        let dec2 = LiquidLibraryComparator.evaluateSingleReading(reading: milkWithWaterPeak, library: lib)
        XCTAssertNotEqual(dec2.identifiedProfileID, "WATER_REF")
        XCTAssertEqual(dec2.candidateScores.first?.profileID, "MILK_REF")

        let noPeak = try waterReading(id: "AT003", peak: nil)
        let dec3 = LiquidLibraryComparator.evaluateSingleReading(reading: noPeak, library: lib)
        XCTAssertEqual(dec3.disposition, .identified)
        XCTAssertEqual(dec3.identifiedLabel, "Water")
        XCTAssertTrue(dec3.candidateScores.first?.missingFeatures.contains("peak_frequency_hz") == true)
    }

    func testAT006ToAT010OutliersAndAttenuationSpectrumRules() throws {
        let lib = LiquidProfileLibrary(libraryID: "L_RUN", profiles: [waterProfile(), milkProfile()])
        var readings = try (0..<19).map { try waterReading(id: "R_\($0)") }
        readings.append(try waterReading(id: "R_OUT", tof: 0.000790))
        let runDec = LiquidLibraryComparator.evaluateRun(runID: "RUN_AT006", readings: readings, library: lib)
        XCTAssertEqual(runDec.retainedRawReadings.count, 20)
        XCTAssertEqual(runDec.excludedOutlierReadingIDs, ["R_OUT"])
        XCTAssertEqual(runDec.disposition, .identified)
        XCTAssertEqual(runDec.confirmationTier, .multiScanConfirmed)

        // AT-010: uncalibrated path forbids attenuation_db_per_meter
        XCTAssertThrowsError(
            try AttenuationPoint(
                frequencyHz: 1000.0,
                transmittedAmplitude: 1.0,
                receivedAmplitude: 0.8,
                insertionLossDB: 0.2,
                attenuationDBPerMeter: 0.67,
                pathCalibrated: false
            )
        )
    }

    func testAT014ToAT017ModesAndReadOnlyProtection() throws {
        let dev = try (0..<20).map { try waterReading(id: "TR_\($0)", partition: .development) }
        let trained = try LiquidLibraryComparator.trainProfile(
            profileID: "W_TR",
            liquidLabel: "Water",
            knownReadings: dev,
            baseWeights: ["resonance_frequency_hz": 0.15, "peak_frequency_hz": 0.10, "normalized_amplitude": 0.10, "insertion_loss_db": 0.10, "time_of_flight_seconds": 0.15, "waveform_shape_score": 0.15, "thermal_time_constant_seconds": 0.10]
        )
        XCTAssertFalse(trained.validationAccuracyClaimPermitted)
        let lib = LiquidProfileLibrary(libraryID: "L_RO", profiles: [trained.profile])
        XCTAssertThrowsError(try LiquidLibraryComparator.attemptLibraryMutation(library: lib, newProfile: milkProfile(), mode: .measure20))
        XCTAssertThrowsError(try LiquidLibraryComparator.attemptLibraryMutation(library: lib, newProfile: milkProfile(), mode: .quickScan1))
        XCTAssertThrowsError(try LiquidLibraryComparator.assertTrainingCannotReportAccuracy(mode: .train20))
    }

    func testAT023ToAT033GuardModeSixBlocksAndThresholdsHashParity() throws {
        let th = AppliedThresholds()
        XCTAssertEqual(th.configurationHashSHA256, "38493adc1c4e9dac1943e349937f671d893a143390777f3455cf03686f012220")

        let thGuard = AppliedThresholds(minimumIndependentModalitiesRequired: 1)
        let tonight = LiquidProfile(
            profileID: "TONIGHT",
            liquidLabel: "Water (With Ice)",
            featureDistributions: ["peak_frequency_hz": GaussianFeatureDistribution(mean: 40500.0, standardDeviation: 500.0, weight: 1.0)]
        )
        let drink = PersonalDrinkReferenceProfile(
            profileID: "DRINK",
            displayName: "Water",
            longTermBaseline: waterProfile(),
            immediateReference: tonight
        )
        let ok = GuardReferenceComparator.compare(
            reading: LiquidReading(readingID: "G1", peakFrequencyHz: 40510.0, snrDB: 22.0),
            drinkProfile: drink,
            thresholds: thGuard
        )
        XCTAssertEqual(ok.status, .consistentWithReference)
        XCTAssertEqual(ok.referenceSourceUsed, "IMMEDIATE_REFERENCE")

        let z040 = sqrt(-2.0 * log(0.40)) * 500.0
        let chg = GuardReferenceComparator.compare(
            reading: LiquidReading(readingID: "G2", peakFrequencyHz: 40500.0 + z040, snrDB: 22.0),
            drinkProfile: drink,
            thresholds: thGuard
        )
        XCTAssertEqual(chg.status, .significantChangeDetected)
        for banned in GuardReferenceComparator.prohibitedResultPhrases {
            XCTAssertFalse(ok.headlineText.lowercased().contains(banned))
            XCTAssertFalse(chg.explanationText.lowercased().contains(banned))
        }

        let consistentBlk: (Int) -> ConfirmationBlockInput = { idx in
            ConfirmationBlockInput(blockIndex: idx, readings: (0..<20).map { LiquidReading(readingID: "C_\(idx)_\($0)", peakFrequencyHz: 40500.0, snrDB: 22.0) })
        }
        let changedBlk: (Int) -> ConfirmationBlockInput = { idx in
            ConfirmationBlockInput(blockIndex: idx, readings: (0..<20).map { LiquidReading(readingID: "D_\(idx)_\($0)", peakFrequencyHz: 40500.0 + z040, snrDB: 22.0) })
        }
        let sixRes = try GuardReferenceComparator.evaluateSixBlocks(
            blocks: [consistentBlk(1), changedBlk(2), consistentBlk(3), changedBlk(4), changedBlk(5), consistentBlk(6)],
            drinkProfile: drink,
            thresholds: thGuard
        )
        XCTAssertEqual(sixRes.summaryStatus, .mixedResult)
        XCTAssertEqual(sixRes.blocks.count, 6)
    }

    func testCrossLanguageJSONFixtureRoundTrip() throws {
        // Resolve tests/fixtures/library_comparator_fixture.json relative to repository root
        let sourceFile = URL(fileURLWithPath: #filePath)
        let repoRoot = sourceFile.deletingLastPathComponent().deletingLastPathComponent()
        let fixtureURL = repoRoot.appendingPathComponent("tests/fixtures/library_comparator_fixture.json")
        let data = try Data(contentsOf: fixtureURL)
        struct FixtureEnvelope: Codable {
            let thresholds: AppliedThresholds
            let library: LiquidProfileLibrary
            let reading: LiquidReading
            let expected_decision: SingleReadingDecision
        }
        let env = try JSONDecoder().decode(FixtureEnvelope.self, from: data)
        let dec = LiquidLibraryComparator.evaluateSingleReading(
            reading: env.reading,
            library: env.library,
            thresholds: env.thresholds,
            mode: .quickScan1
        )
        XCTAssertEqual(dec.disposition, env.expected_decision.disposition)
        XCTAssertEqual(dec.appliedThresholds.configurationHashSHA256, env.expected_decision.appliedThresholds.configurationHashSHA256)
    }
}
