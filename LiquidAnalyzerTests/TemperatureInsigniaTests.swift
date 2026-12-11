import Foundation
import XCTest
@testable import LiquidAnalyzer

final class TemperatureInsigniaTests: XCTestCase {

    private func makeLSLConfig(id: String = "PHONE_BENCH_TEMP_V1") -> LSLAcquisitionConfig {
        LSLAcquisitionConfig(
            configID: id,
            hardwareDomain: "IPHONE_NATIVE",
            couplingMode: "AIRBORNE_MODE_A",
            sampleRateHz: 48_000,
            excitationWaveformID: "SIG_ESS_v1",
            excitationSHA256: "sha256-ess-v1",
            containerSpec: "BOROSILICATE_15ML",
            geometryBounds: "30CM_FIXED_JIG",
            temperatureCMin: 10.0,
            temperatureCMax: 35.0
        )
    }

    private func makeCalibratedThermalModel(anchorStable: Bool = true) -> ThermalCompensationModel {
        ThermalCompensationModel(
            isCalibrated: true,
            calibrationID: "THERM_CAL_H2O_2026",
            calibrationAnchorID: "ANCHOR_FIXED_30CM_REF",
            anchorStable: anchorStable,
            referenceTemperatureC: 20.0,
            validatedMinTempC: 15.0,
            validatedMaxTempC: 30.0,
            maxConflictDeltaC: 2.0,
            compensationDeadbandC: 0.25,
            calibrationSampleCount: 20,
            featureCurves: [
                "sound_speed_m_s": ThermalFeatureCurve(linearCoeffPerC: 3.0),
                "attenuation_np_m": ThermalFeatureCurve(linearCoeffPerC: -0.05)
            ]
        )
    }

    private func makeLibrary(
        waterThermal: ThermalCompensationModel?,
        enforceInsignia: Bool = true
    ) -> LSLLiquidSignatureLibrary {
        let cfg = makeLSLConfig()
        let waterModel = LSLClassDistributionModel(
            featureNames: ["sound_speed_m_s", "attenuation_np_m"],
            meanVector: [1482.0, 2.5],
            invCovMatrix: [[1.0 / 25.0, 0.0], [0.0, 1.0 / 0.16]],
            withinClassDispersion: 0.5,
            matchThreshold: 1.35,
            ambiguousThreshold: 2.0,
            minMarginOverRunnerUp: 0.25,
            trainingSampleCount: 12,
            trainingBatchCount: 2
        )
        let oilModel = LSLClassDistributionModel(
            featureNames: ["sound_speed_m_s", "attenuation_np_m"],
            meanVector: [1450.0, 6.2],
            invCovMatrix: [[1.0 / 25.0, 0.0], [0.0, 1.0 / 0.16]],
            withinClassDispersion: 0.5,
            matchThreshold: 1.35,
            ambiguousThreshold: 2.0,
            minMarginOverRunnerUp: 0.25,
            trainingSampleCount: 12,
            trainingBatchCount: 2
        )
        let refs = [
            LSLVerifiedSampleRef(sampleID: "S1", batchID: "B1", sessionID: "SES1", containerID: "C1", rawWavSHA256: "h1", temperatureC: 20.0),
            LSLVerifiedSampleRef(sampleID: "S2", batchID: "B2", sessionID: "SES2", containerID: "C1", rawWavSHA256: "h2", temperatureC: 25.0)
        ]
        return LSLLiquidSignatureLibrary(
            libraryID: "LSL_THERMAL_SWIFT",
            libraryVersion: "1.0.0",
            acquisitionConfig: cfg,
            entries: [
                LSLLibraryEntry(
                    entryID: "H2O_DIST",
                    displayName: "Water",
                    familyID: "AQUEOUS",
                    knownReferenceDescription: LSLKnownReferenceDescription(
                        typicalFormula: "H2O",
                        typicalConstituents: [["name": "Water"]],
                        nominalConcentrationNote: "Distilled water"
                    ),
                    temperatureCRange: [15.0, 30.0],
                    acquisitionConfigID: cfg.configID,
                    validationStatus: .validatedDeployable,
                    verifiedSampleRefs: refs,
                    distributionModel: waterModel,
                    thermalCompensationModel: waterThermal
                ),
                LSLLibraryEntry(
                    entryID: "OIL_VEG",
                    displayName: "Vegetable Oil",
                    familyID: "LIPID",
                    knownReferenceDescription: LSLKnownReferenceDescription(
                        typicalFormula: "Triglycerides",
                        typicalConstituents: [["name": "Oil"]],
                        nominalConcentrationNote: "Reference oil"
                    ),
                    temperatureCRange: [15.0, 30.0],
                    acquisitionConfigID: cfg.configID,
                    validationStatus: .validatedDeployable,
                    verifiedSampleRefs: refs,
                    distributionModel: oilModel,
                    thermalCompensationModel: waterThermal
                )
            ],
            enforceTemperatureInsignia: enforceInsignia
        )
    }

    func testFiveInsigniaStatesAndPermittedFailClosedFlags() {
        XCTAssertEqual(TemperatureInsigniaState.valid.badgeText, "VALID")
        XCTAssertEqual(TemperatureInsigniaState.compensated.badgeText, "COMPENSATED")
        XCTAssertEqual(TemperatureInsigniaState.outOfRange.badgeText, "OUT OF RANGE")
        XCTAssertEqual(TemperatureInsigniaState.unresolved.badgeText, "UNRESOLVED")
        XCTAssertEqual(TemperatureInsigniaState.notCalibrated.badgeText, "NOT CALIBRATED")

        XCTAssertTrue(TemperatureInsigniaState.valid.allowsClassification)
        XCTAssertTrue(TemperatureInsigniaState.compensated.allowsClassification)
        XCTAssertTrue(TemperatureInsigniaState.outOfRange.failsClosed)
        XCTAssertTrue(TemperatureInsigniaState.unresolved.failsClosed)
        XCTAssertTrue(TemperatureInsigniaState.notCalibrated.failsClosed)
    }

    func testValidAndCompensatedLibraryMatching() {
        let model = makeCalibratedThermalModel(anchorStable: true)
        let lib = makeLibrary(waterThermal: model, enforceInsignia: true)
        let cfg = makeLSLConfig()

        let validRes = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "VALID_20C",
            scanConfig: cfg,
            features: ["sound_speed_m_s": 1482.0, "attenuation_np_m": 2.5],
            qcPassed: true,
            temperatureC: 20.0,
            library: lib
        )
        XCTAssertEqual(validRes.identityResult.status, .match)
        XCTAssertEqual(validRes.temperatureInsignia?.state, .valid)

        let compRes = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "COMP_28C",
            scanConfig: cfg,
            features: ["sound_speed_m_s": 1506.0, "attenuation_np_m": 2.1],
            qcPassed: true,
            temperatureC: 28.0,
            library: lib
        )
        XCTAssertEqual(compRes.identityResult.status, .match)
        XCTAssertEqual(compRes.identityResult.matchedEntryID, "H2O_DIST")
        XCTAssertEqual(compRes.temperatureInsignia?.state, .compensated)
        XCTAssertEqual(compRes.measuredFeatures["sound_speed_m_s"], 1506.0)
        XCTAssertEqual(compRes.temperatureInsignia?.appliedCorrectionsByFeature["sound_speed_m_s"] ?? 0.0, 24.0, accuracy: 1e-6)
    }

    func testFailClosedStatesOutOfRangeUnresolvedNotCalibrated() {
        let model = makeCalibratedThermalModel(anchorStable: true)
        let lib = makeLibrary(waterThermal: model, enforceInsignia: true)
        let cfg = makeLSLConfig()

        // OUT OF RANGE (34 C > 30 C)
        let oorRes = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "OOR_34C",
            scanConfig: cfg,
            features: ["sound_speed_m_s": 1524.0, "attenuation_np_m": 1.8],
            qcPassed: true,
            temperatureC: 34.0,
            library: lib
        )
        XCTAssertEqual(oorRes.identityResult.status, .invalid)
        XCTAssertEqual(oorRes.temperatureInsignia?.state, .outOfRange)

        // UNRESOLVED: unstable anchor (Build 12 failure mode)
        let unstableLib = makeLibrary(waterThermal: makeCalibratedThermalModel(anchorStable: false), enforceInsignia: true)
        let anchorRes = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "ANCHOR_UNSTABLE",
            scanConfig: cfg,
            features: ["sound_speed_m_s": 1482.0, "attenuation_np_m": 2.5],
            qcPassed: true,
            temperatureC: 20.0,
            library: unstableLib
        )
        XCTAssertEqual(anchorRes.identityResult.status, .invalid)
        XCTAssertEqual(anchorRes.temperatureInsignia?.state, .unresolved)

        // UNRESOLVED: sensor disagreement
        let conflictRes = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "CONFLICT",
            scanConfig: cfg,
            features: ["sound_speed_m_s": 1482.0, "attenuation_np_m": 2.5],
            qcPassed: true,
            temperatureC: 20.0,
            library: lib,
            secondaryTemperatureC: 24.5
        )
        XCTAssertEqual(conflictRes.identityResult.status, .invalid)
        XCTAssertEqual(conflictRes.temperatureInsignia?.state, .unresolved)

        // NOT CALIBRATED
        let uncalLib = makeLibrary(waterThermal: nil, enforceInsignia: true)
        let uncalRes = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "NOT_CAL",
            scanConfig: cfg,
            features: ["sound_speed_m_s": 1482.0, "attenuation_np_m": 2.5],
            qcPassed: true,
            temperatureC: 20.0,
            library: uncalLib
        )
        XCTAssertEqual(uncalRes.identityResult.status, .invalid)
        XCTAssertEqual(uncalRes.temperatureInsignia?.state, .notCalibrated)
    }

    func testCompilerFailsClosedOnOutOfRangeAndUnresolvedContext() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TempCompilerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = AcousticCompilerStore(directoryURL: dir, preloadBundledSignatures: false)
        let vectors = (0..<10).map { i in
            AcousticFeatureVector(
                dominantPeakHz: 2200.0 + Double(i),
                decaySlopeDBPerSecond: 300.0,
                spectralCentroidHz: 2300.0,
                midToHighBandDB: -4.0,
                highFreqScatterDB: -18.0,
                subBandEnergy1: -10.0,
                subBandEnergy2: -8.0,
                subBandEnergy3: -12.0,
                subBandEnergy4: -14.0,
                subBandEnergy5: -18.0,
                subBandEnergy6: -22.0
            )
        }
        let stats = SignatureCompiler.calculateStatistics(vectors: vectors)
        let thermal = ThermalCompensationModel(
            isCalibrated: true,
            anchorStable: true,
            referenceTemperatureC: 20.0,
            validatedMinTempC: 15.0,
            validatedMaxTempC: 30.0,
            calibrationSampleCount: 10,
            featureCurves: ["dominantPeakHz": ThermalFeatureCurve(linearCoeffPerC: 5.0)]
        )
        let sig = AcousticSignature(
            chemicalRecordID: "H2O_DIST",
            displayLabel: "Water",
            statistics: stats,
            supportedDeviceModels: ["iPhone"],
            supportedVesselTypes: ["Glass"],
            supportedCouplingModes: ["DRY_CONTACT_SIDEWALL"],
            temperatureRangeMinC: 15.0,
            temperatureRangeMaxC: 30.0,
            excitationProtocolID: AcquisitionContext.defaultExcitationProtocolID,
            trainingAcquisitionIDs: [UUID()],
            trainingSampleCount: 10,
            status: .validated,
            isActive: true,
            thermalModel: thermal,
            requiresTemperatureValidation: true
        )
        try store.saveSignature(sig)
        let compiler = AcousticChemicalCompiler(store: store, policy: .frozen)

        // At 26 C (+6 C * 5 Hz/C = +30 Hz on dominantPeakHz) -> COMPENSATED & recognized
        let compRes = compiler.classify(
            features: AcousticFeatureVector(
                dominantPeakHz: 2234.5,
                decaySlopeDBPerSecond: 300.0,
                spectralCentroidHz: 2300.0,
                midToHighBandDB: -4.0,
                highFreqScatterDB: -18.0,
                subBandEnergy1: -10.0,
                subBandEnergy2: -8.0,
                subBandEnergy3: -12.0,
                subBandEnergy4: -14.0,
                subBandEnergy5: -18.0,
                subBandEnergy6: -22.0
            ),
            quality: AcquisitionQualitySnapshot(activeSNRDB: 20.0, tailSNRDB: 10.0, clippedSamples: 0),
            context: AcquisitionContext(vesselType: "Glass", temperatureC: 26.0)
        )
        XCTAssertEqual(compRes.status, .recognized)
        XCTAssertEqual(compRes.temperatureInsignia?.state, .compensated)

        // Outside validated range (33 C) -> fail closed outOfOperatingDomain + .outOfRange
        let oorRes = compiler.classify(
            features: vectors[0],
            quality: AcquisitionQualitySnapshot(activeSNRDB: 20.0, tailSNRDB: 10.0, clippedSamples: 0),
            context: AcquisitionContext(vesselType: "Glass", temperatureC: 33.0)
        )
        XCTAssertEqual(oorRes.status, .outOfOperatingDomain)
        XCTAssertEqual(oorRes.temperatureInsignia?.state, .outOfRange)
    }
}
