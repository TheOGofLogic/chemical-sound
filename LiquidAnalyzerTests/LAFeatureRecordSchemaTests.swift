import Foundation
import XCTest
@testable import LiquidAnalyzer

final class LAFeatureRecordSchemaTests: XCTestCase {

    func testUncalibratedVelocityCannotBeEncodedAsDirectlyMeasured() {
        let badVelocity = LAScalarFeature(
            name: "soundVelocityMPerSec",
            value: 1_482.3,
            unit: "m/s",
            status: .directlyMeasured,
            validity: .valid
        )
        let record = makeMinimalRecord(velocityFeature: badVelocity)

        XCTAssertThrowsError(try record.validatedJSONData()) { error in
            XCTAssertEqual(
                error as? LAFeatureSchemaViolation,
                .uncalibratedFieldMarkedDirectlyMeasured("propagation.soundVelocityMPerSec")
            )
        }
    }

    func testDerivedCalibratedFieldRequiresExplicitCalibrationID() {
        let missingCalID = LAScalarFeature(
            name: "soundVelocityMPerSec",
            value: 1_482.3,
            unit: "m/s",
            status: .derivedCalibrated,
            validity: .valid,
            calibrationID: nil
        )
        let record = makeMinimalRecord(velocityFeature: missingCalID)

        XCTAssertThrowsError(try record.validatedJSONData()) { error in
            XCTAssertEqual(
                error as? LAFeatureSchemaViolation,
                .derivedCalibratedMissingCalibrationID("propagation.soundVelocityMPerSec")
            )
        }
    }

    func testConsumerScanItemBuildsGateCompliantLAFeatureRecord() throws {
        let feat = ExtractedConsumerFeatures(
            activeSNRDB: 21.5,
            peakDBFS: -6.0,
            clippedSamples: 0,
            dominantPeakHz: 2_554.6,
            spectralCentroidHz: 2_820.0,
            midToHighBandDB: 5.4,
            decaySlopeDBPerSec: 621.0,
            highFreqBubbleScatterDB: -8.2,
            tailSNRDB: 14.0
        )
        let item = ConsumerScanItem(
            scanSequenceNumber: 1,
            status: .unmatchedSignature,
            title: "Acoustic Response",
            formulaDisplay: "",
            statusBadgeText: "Measured",
            confidencePercent: nil,
            scientificNote: "",
            constituents: [],
            tuneProfile: ChemicalTuneProfile(formulaDisplay: "", mappingSummary: "", baseFrequenciesHz: [440.0]),
            measuredPeakHz: feat.dominantPeakHz,
            measuredCentroidHz: feat.spectralCentroidHz,
            measuredDecayDBPerSec: feat.decaySlopeDBPerSec,
            measuredFeatures: feat
        )

        let waterRef = ReferencePhysicsCatalogLoader.referenceProperties(forChemicalRecordID: "H2O_DIST")
        let rec = LAFeatureRecord.from(
            scanItem: item,
            sessionID: "LA-MDMP-1-S01",
            placementID: "P1",
            classLabel: .water,
            groundTruthStatus: .labeledControl,
            temperatureC: 20.0,
            fillVolumeMl: 100.0,
            referencePhysics: waterRef
        )

        let jsonData = try rec.validatedJSONData()
        let decoded = try JSONDecoder().decode(LAFeatureRecord.self, from: jsonData)
        XCTAssertEqual(decoded.schemaVersion, "LA-FEATURES/1.0")
        XCTAssertEqual(decoded.featureDomains.propagation.soundVelocityMPerSec?.validity, .calibrationRequired)
        XCTAssertEqual(decoded.featureDomains.nonlinearity.nonlinearityBA?.validity, .calibrationRequired)
        XCTAssertEqual(decoded.featureDomains.surfaceAndInterface.surfaceTensionNPerM?.validity, .notMeasured)
        XCTAssertEqual(decoded.featureDomains.resonance.dominantDetectedPeakHz?.status, .directlyMeasured)
        XCTAssertTrue((decoded.referenceProperties ?? []).allSatisfy { $0.status == "REFERENCE_ONLY" && !$0.sourceCitation.isEmpty })
    }

    func testValidationRecordFreezesBlindPredictionBeforeGroundTruthReveal() throws {
        let acq = LAUnknownAcquisitionEntry(
            acquisition_id: "ACQ_0001",
            training_group_id: nil,
            run_number: 1,
            device_model: "iPhone",
            placement_id: "P5",
            setup_type: "direct_contact",
            temperature_f: 68.0,
            reference_status: "blind",
            measured_features: [
                LARawMeasuredFeature(feature_id: "dominantPeakHz", feature_value: 2_554.6, unit: "Hz")
            ]
        )

        let frozenAmbig = LAFrozenClassifierResult.freeze(
            predictedSampleID: nil,
            decision: .ambiguous,
            bestMatchScore: 0.72,
            secondBestSampleID: "OIL_VEG_SOY",
            secondBestScore: 0.69,
            confidenceMargin: 0.03
        )
        var record = LAValidationRecord(
            testIdentification: LAValidationTestIdentification(
                validation_test_id: "VAL_TEST_001",
                protocol_version: "LA-MDMP-1",
                library_version: "PASL-1.0",
                blind_test: true
            ),
            unknownAcquisition: LAUnknownAcquisitionBlock(test_sample_code: "BLIND_A1", acquisitions: [acq]),
            candidateComparisons: [],
            frozenClassifierResult: frozenAmbig
        )

        XCTAssertNil(record.ground_truth_reveal)
        try record.revealGroundTruth(trueSampleID: "H2O_DIST", notes: "Revealed post-freeze")
        XCTAssertEqual(record.ground_truth_reveal?.true_sample_id, "H2O_DIST")
        // AMBIGUOUS must NOT silently convert into FAIL
        XCTAssertEqual(record.ground_truth_reveal?.validation_status, .ambiguous)
        XCTAssertNil(record.ground_truth_reveal?.prediction_correct)
    }

    private func makeMinimalRecord(velocityFeature: LAScalarFeature) -> LAFeatureRecord {
        LAFeatureRecord(
            schemaVersion: LAFeatureRecord.canonicalSchemaVersion,
            recordID: UUID().uuidString.lowercased(),
            sessionID: "TEST_SESSION",
            placementID: "P1",
            sweepID: "SCAN_0001",
            classLabel: .unknown,
            groundTruthStatus: .unlabeled,
            acquisition: LAAcquisitionMetadata(
                timestamp: "2026-12-07T22:00:00Z",
                deviceModel: "iPhone",
                appBuild: "0.9.0-b43",
                sampleRateHz: 48_000.0,
                containerID: "BEAKER_1",
                geometryID: "DIRECT_CONTACT",
                temperatureC: 20.0,
                fillVolumeMl: 100.0
            ),
            quality: LAQualityBlock(
                attemptedBursts: 1,
                acceptedBursts: 1,
                clippedSamples: 0,
                activeSNRDb: 22.0,
                alignmentCorrelation: nil,
                acquisitionValidity: .valid
            ),
            featureDomains: LAFeatureDomains(
                attenuationAndDecay: LAAttenuationAndDecayDomain(
                    temporalDecayDbPerSec: nil,
                    tailEnergyRatio: nil,
                    spectralAttenuationSlopeDbPerKhz: nil,
                    lowMidEnergyRatioDb: nil,
                    highLowEnergyRatioDb: nil,
                    intrinsicAttenuationDbPerM: .calibrationRequired(name: "intrinsicAttenuationDbPerM", unit: "dB/m")
                ),
                propagation: LAPropagationDomain(
                    relativeDelayMs: nil,
                    fractionalDelaySamples: nil,
                    groupDelayMs: nil,
                    soundVelocityMPerSec: velocityFeature
                ),
                dispersion: LADispersionDomain(
                    groupDelaySlopeUsPerKhz: nil,
                    phaseSlopeRadPerKhz: nil,
                    dispersionCoefficient: .calibrationRequired(name: "dispersionCoefficient", unit: "m/(s*kHz)"),
                    frequencyDelayCurve: nil
                ),
                resonance: LAResonanceDomain(dominantDetectedPeakHz: nil, detectedPeaks: [], peakCount: 0),
                nonlinearity: LANonlinearityDomain(
                    secondHarmonicRatioDb: nil,
                    thirdHarmonicRatioDb: nil,
                    totalHarmonicDistortion: nil,
                    amplitudeDependenceSlope: nil,
                    nonlinearityBA: .calibrationRequired(name: "nonlinearityBA", unit: "dimensionless")
                ),
                impedanceAndReflection: LAImpedanceAndReflectionDomain(
                    normalizedEchoEnergy: nil,
                    reflectionAmplitudeRatio: nil,
                    reflectionLossDb: nil,
                    acousticImpedanceRayl: .calibrationRequired(name: "acousticImpedanceRayl", unit: "Pa*s/m")
                ),
                surfaceAndInterface: LASurfaceAndInterfaceDomain(
                    interfaceResponseProxy: nil,
                    meniscusSensitivityProxy: nil,
                    surfaceWaveVelocityMPerSec: .notMeasured(name: "surfaceWaveVelocityMPerSec", unit: "m/s"),
                    capillaryWavelengthMm: .notMeasured(name: "capillaryWavelengthMm", unit: "mm"),
                    surfaceTensionNPerM: .notMeasured(name: "surfaceTensionNPerM", unit: "N/m")
                ),
                spectralShape: LASpectralShapeDomain(
                    spectralCentroidHz: nil,
                    spectralFlatness: nil,
                    highFrequencyScatterDb: nil,
                    midToHighBandDb: nil,
                    spectralEnvelopeDb: nil,
                    subBandShapeDb: nil
                )
            ),
            referenceProperties: nil,
            processing: nil
        )
    }
}
