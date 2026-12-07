import Foundation
import XCTest
@testable import LiquidAnalyzer

final class AcousticResponseModelTests: XCTestCase {

    func testPreservesOriginalIdentityTimestampAndRoundTripsCodable() throws {
        let fixedID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        let fixedDate = Date(timeIntervalSince1970: 1_765_100_000.0)
        let modeID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!

        let original = AcousticResponseResult(
            id: fixedID,
            timestamp: fixedDate,
            scanNumber: 42,
            dominantPeakFrequencyHz: 2_318.5,
            dominantPeakValidity: .valid,
            candidateModes: [
                ModeEstimate(
                    id: modeID,
                    slotIndex: 1,
                    frequencyHz: 2_318.5,
                    qFactor: 18.4,
                    decayDbPerSec: 412.0,
                    decayFitRSquared: 0.94,
                    relativeShiftFromReferencePct: -3.2,
                    validity: .valid
                )
            ],
            spectralCentroidHz: 2_610.0,
            midToHighBandDB: 2.4,
            measuredDecaySlopeDBPerSec: 412.0,
            measuredDecayValidity: .valid,
            decayDisplayBand: .intermediateMeasuredDecay,
            highFreqScatterDB: -8.1,
            activeSNRDB: 26.5,
            tailSNRDB: 14.2,
            alignmentOffsetSamples: 240,
            intraScanPersistenceRatio: 0.91,
            alignmentCorrelation: 0.982,
            phaseConcentration: nil,
            sampleRateHz: 48_000.0,
            acceptedBurstCount: 19,
            attemptedBurstCount: 20,
            clippedSampleCount: 0,
            measurementGeometry: "Close-Range (<8 in)",
            processingVersion: AcousticResponseResult.defaultProcessingVersion,
            sourceSessionID: "R1_20X_TEST",
            overallValidity: .valid,
            qualityNotes: []
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AcousticResponseResult.self, from: data)

        XCTAssertEqual(decoded.id, fixedID)
        XCTAssertEqual(decoded.timestamp.timeIntervalSince1970, fixedDate.timeIntervalSince1970, accuracy: 1e-6)
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.detectedPeakFrequenciesHz, [2_318.5])
        XCTAssertEqual(decoded.candidateQFactors, [18.4])
    }

    func testModalValidityMasksSuppressInvalidQAndDecayEstimates() {
        let modal = ModalVector4(
            frequenciesHz: [1_420.0, 2_510.0, nil, 4_110.0],
            validityMask: [1, 1, 0, 1],
            qualityFactorsQ: [22.0, 9.5, 5.0, 14.0],
            qValidityMask: [1, 0, 0, 1],
            decayAlphaPerSec: [45.0, 120.0, nil, 80.0],
            decayDBPerSec: [390.0, 1_042.0, nil, 695.0],
            decayRSquared: [0.95, 0.42, nil, 0.61],
            decayValidityMask: [1, 0, 0, 1],
            spectralAttenuationSlopeDBPerKHz: -1.8,
            bubbleScatter55to85DB: -7.5,
            latePreRollNoiseDBFS: -84.0
        )

        let features = ExtractedConsumerFeatures(
            activeSNRDB: 24.0,
            peakDBFS: -6.0,
            clippedSamples: 0,
            dominantPeakHz: 2_510.0,
            spectralCentroidHz: 2_480.0,
            midToHighBandDB: 1.9,
            decaySlopeDBPerSec: 390.0,
            tailSNRDB: 11.5,
            modalVector: modal
        )

        let item = makeScanItem(features: features, scanNumber: 7)
        let result = AcousticResponseResult.from(scanItem: item)

        // Slot 3 was masked (validityMask == 0), so only 3 candidate modes should be present.
        XCTAssertEqual(result.candidateModes.count, 3)
        XCTAssertEqual(result.detectedPeakFrequenciesHz.count, result.candidateQFactors.count)

        // Mode 1: valid Q, valid decay, high R^2 -> .valid
        let m1 = result.candidateModes[0]
        XCTAssertEqual(m1.slotIndex, 1)
        XCTAssertEqual(m1.qFactor, 22.0)
        XCTAssertEqual(m1.decayDbPerSec, 390.0)
        XCTAssertEqual(m1.decayFitRSquared, 0.95)
        XCTAssertEqual(m1.validity, .valid)

        // Mode 2: qValidityMask == 0 and decayValidityMask == 0 -> both MUST be nil, validity .poorDecayFit
        let m2 = result.candidateModes[1]
        XCTAssertEqual(m2.slotIndex, 2)
        XCTAssertNil(m2.qFactor)
        XCTAssertNil(m2.decayDbPerSec)
        XCTAssertNil(m2.decayFitRSquared)
        XCTAssertEqual(m2.validity, .poorDecayFit)

        // Mode 4: decay R^2 = 0.61 (< 0.70) -> .poorDecayFit
        let m4 = result.candidateModes[2]
        XCTAssertEqual(m4.slotIndex, 4)
        XCTAssertEqual(m4.qFactor, 14.0)
        XCTAssertEqual(m4.validity, .poorDecayFit)
    }

    func testDecayDisplayBandAvoidsCausalLabelsAndRespectsValidity() {
        XCTAssertEqual(DecayRateDisplayBand.from(decayDbPerSec: 180.0, validity: .valid), .slowerMeasuredDecay)
        XCTAssertEqual(DecayRateDisplayBand.from(decayDbPerSec: 450.0, validity: .valid), .intermediateMeasuredDecay)
        XCTAssertEqual(DecayRateDisplayBand.from(decayDbPerSec: 1_120.0, validity: .valid), .fasterMeasuredDecay)
        XCTAssertEqual(DecayRateDisplayBand.from(decayDbPerSec: 450.0, validity: .poorDecayFit), .unavailable)
        XCTAssertEqual(DecayRateDisplayBand.from(decayDbPerSec: 450.0, validity: .lowSignal), .unavailable)

        let forbiddenTerms = ["viscous", "thin-walled", "fill damping", "mass loading", "oil", "water"]
        for band in DecayRateDisplayBand.allCases {
            let label = band.displayLabel.lowercased()
            for term in forbiddenTerms {
                XCTAssertFalse(label.contains(term), "Display band '\(label)' must not contain causal term '\(term)'")
            }
        }
    }

    func testPhaseConcentrationRemainsNilUnlessCoherenceValidityPasses() {
        let features = ExtractedConsumerFeatures(
            activeSNRDB: 22.0,
            peakDBFS: -8.0,
            clippedSamples: 0,
            dominantPeakHz: 2_115.0,
            spectralCentroidHz: 2_300.0,
            midToHighBandDB: 1.5,
            decaySlopeDBPerSec: 310.0,
            tailSNRDB: 10.0
        )
        let item = makeScanItem(features: features, scanNumber: 3)

        // Default single-sweep adapter: neither alignmentCorrelation nor phaseConcentration is fabricated.
        let defaultResult = AcousticResponseResult.from(scanItem: item)
        XCTAssertNil(defaultResult.alignmentCorrelation)
        XCTAssertNil(defaultResult.phaseConcentration)

        // Alignment correlation may be supplied without authorizing phaseConcentration.
        let unverifiedPhase = AcousticResponseResult.from(
            scanItem: item,
            alignmentCorrelation: 0.94,
            phaseConcentration: 0.88,
            phaseValidityPassed: false
        )
        XCTAssertEqual(unverifiedPhase.alignmentCorrelation, 0.94)
        XCTAssertNil(unverifiedPhase.phaseConcentration)

        // Only when phaseValidityPassed == true does phaseConcentration surface.
        let verifiedPhase = AcousticResponseResult.from(
            scanItem: item,
            alignmentCorrelation: 0.94,
            phaseConcentration: 0.992,
            phaseValidityPassed: true
        )
        XCTAssertEqual(verifiedPhase.phaseConcentration, 0.992)
    }

    func testBatchBurstCountsAndClippingProvenanceFromRealTelemetry() {
        let goodFeat = ExtractedConsumerFeatures(
            activeSNRDB: 25.0,
            peakDBFS: -5.0,
            clippedSamples: 0,
            dominantPeakHz: 2_400.0,
            spectralCentroidHz: 2_500.0,
            midToHighBandDB: 2.0,
            decaySlopeDBPerSec: 520.0,
            tailSNRDB: 12.0
        )
        let clippedFeat = ExtractedConsumerFeatures(
            activeSNRDB: 25.0,
            peakDBFS: 0.0,
            clippedSamples: 42,
            dominantPeakHz: 2_400.0,
            spectralCentroidHz: 2_500.0,
            midToHighBandDB: 2.0,
            decaySlopeDBPerSec: 520.0,
            tailSNRDB: 12.0
        )

        let good1 = makeScanItem(features: goodFeat, scanNumber: 1, batchRunID: "R1_20X_20261207")
        let good2 = makeScanItem(features: goodFeat, scanNumber: 2, batchRunID: "R1_20X_20261207")
        let bad3 = makeScanItem(features: clippedFeat, scanNumber: 3, batchRunID: "R1_20X_20261207")

        let batchResult = AcousticResponseResult.from(
            scanItem: good1,
            batchMembers: [good1, good2, bad3],
            sampleRateHz: 48_000.0
        )
        XCTAssertEqual(batchResult.attemptedBurstCount, 3)
        XCTAssertEqual(batchResult.acceptedBurstCount, 2)
        XCTAssertEqual(batchResult.sampleRateHz, 48_000.0)
        XCTAssertEqual(batchResult.sourceSessionID, "R1_20X_20261207")
        XCTAssertEqual(batchResult.clippedSampleCount, 0)

        let clippedResult = AcousticResponseResult.from(scanItem: bad3)
        XCTAssertEqual(clippedResult.clippedSampleCount, 42)
        XCTAssertEqual(clippedResult.overallValidity, .lowSignal)
        XCTAssertEqual(clippedResult.acceptedBurstCount, 0)
        XCTAssertEqual(clippedResult.attemptedBurstCount, 1)
    }

    func testEndToEndClassifierOutputMapsCleanlyToAcousticResponseResult() {
        let sampleRate = 48_000.0
        let total = 24_000
        var samples = [Float](repeating: 0.0, count: total)
        for i in 7_200..<total {
            let t = Double(i - 7_200) / sampleRate
            let env = exp(-8.0 * t)
            samples[i] = Float(0.35 * env * sin(2.0 * .pi * 2_250.0 * t))
        }

        let classifier = OnDeviceAcousticClassifier()
        let scanItem = classifier.classifySamples(
            samples: samples,
            inverseFilter: nil,
            sampleRateHz: sampleRate,
            preRollFrames: 7_200,
            activeFrames: 9_600
        )

        let response = AcousticResponseResult.from(scanItem: scanItem, sampleRateHz: sampleRate)
        XCTAssertEqual(response.id, scanItem.id)
        XCTAssertEqual(response.sampleRateHz, sampleRate)
        XCTAssertNotNil(response.dominantPeakFrequencyHz)
        if let feat = scanItem.measuredFeatures {
            XCTAssertEqual(response.dominantPeakFrequencyHz ?? 0.0, feat.dominantPeakHz, accuracy: 1e-6)
            XCTAssertEqual(response.spectralCentroidHz ?? 0.0, feat.spectralCentroidHz, accuracy: 1e-6)
            XCTAssertEqual(response.clippedSampleCount, feat.clippedSamples)
        }
        XCTAssertNil(response.phaseConcentration)
    }

    func testBaselineComparisonComputesExactMeasuredDeltasAndPerModeShifts() {
        let baseModal = ModalVector4(
            frequenciesHz: [1_500.0, 2_500.0, nil, nil],
            validityMask: [1, 1, 0, 0],
            qualityFactorsQ: [20.0, 15.0, nil, nil],
            qValidityMask: [1, 1, 0, 0],
            decayAlphaPerSec: [30.0, 40.0, nil, nil],
            decayDBPerSec: [260.0, 350.0, nil, nil],
            decayRSquared: [0.95, 0.92, nil, nil],
            decayValidityMask: [1, 1, 0, 0]
        )
        let nextModal = ModalVector4(
            frequenciesHz: [1_350.0, 2_375.0, nil, nil],
            validityMask: [1, 1, 0, 0],
            qualityFactorsQ: [12.0, 10.0, nil, nil],
            qValidityMask: [1, 1, 0, 0],
            decayAlphaPerSec: [65.0, 80.0, nil, nil],
            decayDBPerSec: [560.0, 700.0, nil, nil],
            decayRSquared: [0.91, 0.89, nil, nil],
            decayValidityMask: [1, 1, 0, 0]
        )

        let baseFeat = ExtractedConsumerFeatures(
            activeSNRDB: 26.0,
            peakDBFS: -6.0,
            clippedSamples: 0,
            dominantPeakHz: 2_500.0,
            spectralCentroidHz: 2_400.0,
            midToHighBandDB: 2.0,
            decaySlopeDBPerSec: 300.0,
            highFreqBubbleScatterDB: -9.0,
            tailSNRDB: 12.0,
            modalVector: baseModal
        )
        let nextFeat = ExtractedConsumerFeatures(
            activeSNRDB: 24.0,
            peakDBFS: -7.0,
            clippedSamples: 0,
            dominantPeakHz: 2_375.0,
            spectralCentroidHz: 2_150.0,
            midToHighBandDB: 3.5,
            decaySlopeDBPerSec: 620.0,
            highFreqBubbleScatterDB: -7.5,
            tailSNRDB: 11.0,
            modalVector: nextModal
        )

        let baseItem = makeScanItem(features: baseFeat, scanNumber: 1)
        let nextItem = makeScanItem(features: nextFeat, scanNumber: 2)

        let ref = AcousticResponseResult.from(scanItem: baseItem)
        let cur = AcousticResponseResult.from(scanItem: nextItem)

        let same = BaselineComparisonSummary.compare(reference: ref, current: ref)
        XCTAssertEqual(same.status, .sameAsReference)

        let diff = BaselineComparisonSummary.compare(reference: ref, current: cur)
        XCTAssertEqual(diff.status, .shiftedFromBaseline)
        XCTAssertEqual(diff.deltaDominantPeakHz ?? 0.0, -125.0, accuracy: 1e-6)
        XCTAssertEqual(diff.deltaDominantPeakPct ?? 0.0, -5.0, accuracy: 1e-6)
        XCTAssertEqual(diff.deltaMeasuredDecayDBPerSec ?? 0.0, 320.0, accuracy: 1e-6)
        XCTAssertEqual(diff.deltaSpectralCentroidHz ?? 0.0, -250.0, accuracy: 1e-6)
        XCTAssertEqual(diff.deltaMidToHighBandDB ?? 0.0, 1.5, accuracy: 1e-6)
        XCTAssertEqual(diff.deltaHighFreqScatterDB ?? 0.0, 1.5, accuracy: 1e-6)
        XCTAssertEqual(diff.modeDeltas.count, 2)
        XCTAssertEqual(diff.modeDeltas[0].deltaPct, -10.0, accuracy: 1e-6)
        XCTAssertEqual(diff.modeDeltas[1].deltaPct, -5.0, accuracy: 1e-6)
    }

    func testBaselineComparisonFlagsLowQualityScanWithCaution() {
        let goodFeat = ExtractedConsumerFeatures(
            activeSNRDB: 25.0,
            peakDBFS: -6.0,
            clippedSamples: 0,
            dominantPeakHz: 2_400.0,
            spectralCentroidHz: 2_400.0,
            midToHighBandDB: 2.0,
            decaySlopeDBPerSec: 320.0,
            tailSNRDB: 12.0
        )
        let lowSNRFeat = ExtractedConsumerFeatures(
            activeSNRDB: 0.5,
            peakDBFS: -38.0,
            clippedSamples: 0,
            dominantPeakHz: 2_410.0,
            spectralCentroidHz: 2_405.0,
            midToHighBandDB: 2.0,
            decaySlopeDBPerSec: 330.0,
            tailSNRDB: 1.0
        )

        let ref = AcousticResponseResult.from(scanItem: makeScanItem(features: goodFeat, scanNumber: 1))
        let cur = AcousticResponseResult.from(scanItem: makeScanItem(features: lowSNRFeat, scanNumber: 2))
        let cmp = BaselineComparisonSummary.compare(reference: ref, current: cur)
        XCTAssertEqual(cmp.status, .lowQualityComparison)
    }

    func testPrototypeAdapterPreservesOriginalIdentityAndFeatures() {
        let fixedID = UUID(uuidString: "22222222-3333-4444-5555-666666666666")!
        let fixedDate = Date(timeIntervalSince1970: 1_765_200_000.0)
        let feat = ExtractedConsumerFeatures(
            activeSNRDB: 27.0,
            peakDBFS: -5.5,
            clippedSamples: 0,
            dominantPeakHz: 2_180.0,
            spectralCentroidHz: 2_310.0,
            midToHighBandDB: 1.8,
            decaySlopeDBPerSec: 410.0,
            tailSNRDB: 13.0
        )
        let proto = CalibratedAcousticPrototype(
            id: fixedID,
            createdAt: fixedDate,
            targetID: CalibratedAcousticPrototype.emptyContainerTargetID,
            features: feat,
            geometryCondition: GeometryTestCondition.closeRangeSub8In.rawValue
        )

        let res = AcousticResponseResult.from(prototype: proto)
        XCTAssertEqual(res.id, fixedID)
        XCTAssertEqual(res.timestamp.timeIntervalSince1970, fixedDate.timeIntervalSince1970, accuracy: 1e-6)
        XCTAssertEqual(res.dominantPeakFrequencyHz ?? 0.0, 2_180.0, accuracy: 1e-6)
        XCTAssertEqual(res.measuredDecaySlopeDBPerSec ?? 0.0, 410.0, accuracy: 1e-6)
    }

    // MARK: - Helper

    private func makeScanItem(
        features: ExtractedConsumerFeatures,
        scanNumber: Int,
        batchRunID: String? = nil
    ) -> ConsumerScanItem {
        ConsumerScanItem(
            scanSequenceNumber: scanNumber,
            batchRunID: batchRunID,
            batchScanIndex: batchRunID != nil ? scanNumber : nil,
            batchTotalCount: batchRunID != nil ? 3 : nil,
            geometryCondition: GeometryTestCondition.closeRangeSub8In.rawValue,
            status: .unmatchedSignature,
            title: "Acoustic Profile",
            formulaDisplay: "N/A",
            statusBadgeText: "Measured",
            confidencePercent: nil,
            scientificNote: "Test scan",
            constituents: [],
            tuneProfile: ChemicalTuneProfile(
                formulaDisplay: "N/A",
                mappingSummary: "Test",
                baseFrequenciesHz: [440.0]
            ),
            measuredPeakHz: features.dominantPeakHz,
            measuredCentroidHz: features.spectralCentroidHz,
            measuredDecayDBPerSec: features.decaySlopeDBPerSec,
            measuredFeatures: features
        )
    }
}
