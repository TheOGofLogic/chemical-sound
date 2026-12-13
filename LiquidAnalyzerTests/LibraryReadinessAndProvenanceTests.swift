import Foundation
import XCTest
@testable import LiquidAnalyzer

/// Deterministic Slice 3 known-answer tests verifying:
/// - Read-only reference compatibility & eligibility (`channel`, `geometry`/`container`, `coupling`,
///   `thermal`, `library`/`profile`/`version`, `revoked`, fail-closed reasons, Store B hash invariance)
/// - Pending `LabelProvenanceRecord` & `ScannerProvenanceMetadata` (`AUTHORITATIVE_SCANNED_SOURCE` vs `ORDINARY_USER`)
/// - Malformed / catalog-miss / offline scans, scan/manual conflict, decanted-container restraint
/// - Immutable original `UNKNOWN` preservation & strict lock (`admissionAuthorityID == nil`, never `ADMITTED`).
final class LibraryReadinessAndProvenanceTests: XCTestCase {

    private func makeTestLibrary(requiresTemp: Bool = false) -> (LiquidProfileLibrary, LiquidProfile) {
        let model: ThermalCompensationModel? = requiresTemp ? ThermalCompensationModel(
            isCalibrated: true,
            calibrationID: "CAL_SLICE3",
            calibrationAnchorID: "ANCHOR_SLICE3",
            anchorStable: true,
            referenceTemperatureC: 20.0,
            validatedMinTempC: 15.0,
            validatedMaxTempC: 30.0,
            calibrationSampleCount: 20,
            featureCurves: ["peak_frequency_hz": ThermalFeatureCurve(linearCoeffPerC: 1.5)]
        ) : nil
        let profile = LiquidProfile(
            profileID: "WATER_SLICE3_V1",
            version: "1.2.0",
            liquidLabel: "Reference Water",
            geometryCondition: "FIXED_JIG_V1",
            couplingMode: "AIR_COUPLED_FIXED",
            featureDistributions: [
                "peak_frequency_hz": GaussianFeatureDistribution(mean: 2_314.5, standardDeviation: 80.0, weight: 0.5, critical: false, minimumSimilarity: 0.60),
                "normalized_amplitude": GaussianFeatureDistribution(mean: 0.500, standardDeviation: 0.03, weight: 0.5, critical: true, minimumSimilarity: 0.70)
            ],
            thermalModel: model,
            requiresTemperatureValidation: requiresTemp
        )
        let library = LiquidProfileLibrary(libraryID: "SLICE3_LIB", libraryVersion: "3.0.0", profiles: [profile])
        return (library, profile)
    }

    func testSlice3_CompatibleVsChannelGeometryContainerCouplingThermalAndRevokedEligibility() {
        let (lib, profile) = makeTestLibrary(requiresTemp: true)
        let initialHash = lib.libraryHashSHA256

        let provA = ReferenceProfileProvenance.from(
            profile: profile,
            library: lib,
            supportedChannel: .channelA_Airborne,
            isChannelExperimentallyValidated: true,
            supportedContainerSpecs: ["GLASS_250ML"]
        )
        let compatibleObs = ReferenceObservationContext(
            channel: .channelA_Airborne,
            isChannelExperimentallyValidated: true,
            geometryCondition: "FIXED_JIG_V1",
            containerSpec: "GLASS_250ML",
            couplingMode: "AIR_COUPLED_FIXED",
            couplingQualityState: .qualified,
            temperatureC: 22.0,
            secondaryTemperatureC: 22.0,
            temperatureAnchorStable: true,
            thermalEvidenceConflicting: false
        )

        let okEval = LibraryReadinessEvaluator.evaluateLibraryReadiness(library: lib, profiles: [provA], observation: compatibleObs)
        XCTAssertEqual(okEval.storeBHashBefore, initialHash)
        XCTAssertEqual(okEval.storeBHashAfter, initialHash)
        XCTAssertEqual(okEval.eligibleProfileIDs, ["WATER_SLICE3_V1"])
        XCTAssertTrue(okEval.ineligibleProfileIDs.isEmpty)
        XCTAssertNil(okEval.decisions.first?.recommendedAbstentionRule)

        // Channel B mismatch + unvalidated Channel B block
        let provBUnvalidated = ReferenceProfileProvenance.from(
            profile: profile,
            library: lib,
            supportedChannel: .channelB_StructuralContact,
            isChannelExperimentallyValidated: false
        )
        let chBMismatch = LibraryReadinessEvaluator.evaluateProfileEligibility(profile: provBUnvalidated, observation: compatibleObs)
        XCTAssertFalse(chBMismatch.isEligibleForComparison)
        XCTAssertTrue(chBMismatch.ineligibilityReasons.contains(.channelMismatch))
        XCTAssertTrue(chBMismatch.ineligibilityReasons.contains(.unvalidatedChannelBlocked))
        XCTAssertEqual(chBMismatch.recommendedAbstentionRule, .ruleA8UnvalidatedSourceBlock)

        let unvalChBObs = ReferenceObservationContext(
            channel: .channelB_StructuralContact,
            isChannelExperimentallyValidated: false,
            geometryCondition: "FIXED_JIG_V1",
            containerSpec: "GLASS_250ML",
            couplingMode: "AIR_COUPLED_FIXED",
            couplingQualityState: .qualified,
            temperatureC: 22.0
        )
        let chBBlocked = LibraryReadinessEvaluator.evaluateProfileEligibility(profile: provBUnvalidated, observation: unvalChBObs)
        XCTAssertFalse(chBBlocked.isEligibleForComparison)
        XCTAssertTrue(chBBlocked.ineligibilityReasons.contains(.unvalidatedChannelBlocked))
        XCTAssertEqual(chBBlocked.recommendedAbstentionRule, .ruleA8UnvalidatedSourceBlock)

        // Geometry, container & coupling mismatch
        let mismatchObs = ReferenceObservationContext(
            channel: .channelA_Airborne,
            isChannelExperimentallyValidated: true,
            geometryCondition: "HANDHELD_FREE_AIR",
            containerSpec: "PLASTIC_500ML",
            couplingMode: "UNKNOWN_COUPLING",
            couplingQualityState: .unresolved,
            temperatureC: 22.0
        )
        let mismatchDecision = LibraryReadinessEvaluator.evaluateProfileEligibility(profile: provA, observation: mismatchObs)
        XCTAssertFalse(mismatchDecision.isEligibleForComparison)
        XCTAssertTrue(mismatchDecision.ineligibilityReasons.contains(.geometryMismatch))
        XCTAssertTrue(mismatchDecision.ineligibilityReasons.contains(.containerMismatch))
        XCTAssertTrue(mismatchDecision.ineligibilityReasons.contains(.couplingModeMismatch))
        XCTAssertTrue(mismatchDecision.ineligibilityReasons.contains(.couplingQualityNotQualified))
        XCTAssertEqual(mismatchDecision.recommendedAbstentionRule, .ruleA3ContextUnresolved)

        // Thermal out-of-range, unstable anchor & conflict
        let coldObs = ReferenceObservationContext(
            geometryCondition: "FIXED_JIG_V1",
            containerSpec: "GLASS_250ML",
            couplingMode: "AIR_COUPLED_FIXED",
            temperatureC: 4.0,
            temperatureAnchorStable: false,
            thermalEvidenceConflicting: true
        )
        let thermalDecision = LibraryReadinessEvaluator.evaluateProfileEligibility(profile: provA, observation: coldObs)
        XCTAssertFalse(thermalDecision.isEligibleForComparison)
        XCTAssertTrue(thermalDecision.ineligibilityReasons.contains(.thermalConflicting))
        XCTAssertTrue(thermalDecision.ineligibilityReasons.contains(.thermalAnchorUnstable))
        XCTAssertTrue(thermalDecision.ineligibilityReasons.contains(.thermalMissingOrOutOfRange))
        XCTAssertEqual(thermalDecision.recommendedAbstentionRule, .ruleA5CriticalContradiction)

        // Revoked profile blocked even under otherwise matching Channel A observation
        let revokedProv = ReferenceProfileProvenance.from(
            profile: profile,
            library: lib,
            supportedChannel: .channelA_Airborne,
            supportedContainerSpecs: ["GLASS_250ML"],
            isRevoked: true,
            revocationReason: "Fixture drifted during audit."
        )
        let revokedDecision = LibraryReadinessEvaluator.evaluateProfileEligibility(profile: revokedProv, observation: compatibleObs)
        XCTAssertFalse(revokedDecision.isEligibleForComparison)
        XCTAssertTrue(revokedDecision.ineligibilityReasons.contains(.referenceRevoked))
        XCTAssertEqual(revokedDecision.recommendedAbstentionRule, .ruleA8UnvalidatedSourceBlock)
        XCTAssertEqual(lib.libraryHashSHA256, initialHash)
    }

    func testSlice3_AuthoritativeScannerVsOrdinaryUserAndDecantedRestraintAndUnknownPreservation() {
        let capID = UUID()
        let digest = String(repeating: "a", count: 64)
        let baseRecord = LabelProvenanceCoordinator.createUnidentifiedPendingRecord(
            sampleID: "SAMPLE_001",
            captureID: capID,
            originalInterpretationState: .unknown,
            originalEvidenceState: .valid,
            geometryCondition: "BOTTLE_PET_500ML",
            measurementDigest: digest
        )
        XCTAssertEqual(baseRecord.labelStatus, .unlabeled)
        XCTAssertNil(baseRecord.admissionAuthorityID)

        // Authoritative scan strengthens Gate 5A provenance while preserving UNKNOWN & never proving contents
        let scanMeta = ScannerProvenanceMetadata(
            scannerSymbology: .qr,
            rawPayloadDigestSHA256: String(repeating: "b", count: 64),
            sourceIdentifier: "GTIN:00123456789012",
            sourceIssuerOrCatalog: "GS1_VERIFIED_REGISTRY",
            resolvedProductLabel: "Sugar Water Standard 10%",
            expectedContainerSpec: "BOTTLE_PET_500ML",
            resolverStatus: .resolvedVerified,
            captureLinkID: capID
        )
        XCTAssertFalse(scanMeta.isContainerContentVerified)
        XCTAssertTrue(scanMeta.packageBoundaryStatement.contains("does not establish chemical composition"))

        let scanPending = LabelProvenanceCoordinator.attachScannerProvenance(to: baseRecord, scanner: scanMeta)
        XCTAssertEqual(scanPending.originalInterpretationState, .unknown)
        XCTAssertEqual(scanPending.originalEvidenceState, .valid)
        XCTAssertEqual(scanPending.measurementDigest, digest)
        XCTAssertEqual(scanPending.labelAuthorityType, .authoritativeScannedSource)
        XCTAssertEqual(scanPending.labelStatus, .sourceVerifiedPending)
        XCTAssertNil(scanPending.admissionAuthorityID)

        // Gate 5A review eligibility NEVER promotes to ADMITTED and NEVER sets admissionAuthorityID in Slice 3
        let reviewReady = LabelProvenanceCoordinator.evaluateAdmissionReviewEligibility(
            record: scanPending,
            hasGate5AAuthorityVerified: true
        )
        XCTAssertEqual(reviewReady.labelStatus, .eligibleForAdmissionReview)
        XCTAssertNotEqual(reviewReady.labelStatus, .admitted)
        XCTAssertNil(reviewReady.admissionAuthorityID)
        XCTAssertEqual(reviewReady.originalInterpretationState, .unknown)

        // Ordinary user label cannot bypass Gate 5A into admission review
        let userLabeled = LabelProvenanceCoordinator.attachManualLabel(
            to: baseRecord,
            proposedLabel: "Sugar Water",
            authorityType: .ordinaryUser
        )
        XCTAssertEqual(userLabeled.labelStatus, .userProposed)
        XCTAssertEqual(userLabeled.labelAuthorityType, .ordinaryUser)
        XCTAssertEqual(userLabeled.originalInterpretationState, .unknown)
        let blockedUserReview = LabelProvenanceCoordinator.evaluateAdmissionReviewEligibility(
            record: userLabeled,
            hasGate5AAuthorityVerified: true
        )
        XCTAssertEqual(blockedUserReview.labelStatus, .userProposed)
        XCTAssertNil(blockedUserReview.admissionAuthorityID)
        XCTAssertTrue(blockedUserReview.quarantineOrRejectionReasons.contains("ORDINARY_OR_UNVERIFIED_LABEL_CANNOT_ENTER_ADMISSION_REVIEW"))
    }

    func testSlice3_ScannerFailuresConflictsAndRevocationFailClosedWithoutMutatingUnknown() {
        let capID = UUID()
        let base = LabelProvenanceCoordinator.createUnidentifiedPendingRecord(
            sampleID: "SAMPLE_FAIL_01",
            captureID: capID,
            originalInterpretationState: .unknown,
            originalEvidenceState: .valid,
            geometryCondition: "GLASS_250ML",
            measurementDigest: String(repeating: "c", count: 64)
        )

        // Malformed, catalog miss, offline scans remain UNLABELED with explicit diagnostics
        for (status, expectedReason) in [
            (ScannerResolverStatus.malformedPayload, "SCAN_MALFORMED_OR_MISSING_DIGEST"),
            (ScannerResolverStatus.resolvedCatalogMiss, "SCAN_CATALOG_MISS"),
            (ScannerResolverStatus.offlineUnresolved, "SCAN_OFFLINE_UNRESOLVED")
        ] {
            let badScan = ScannerProvenanceMetadata(
                scannerSymbology: .eanUPC,
                rawPayloadDigestSHA256: String(repeating: "d", count: 64),
                sourceIdentifier: "UPC:000",
                sourceIssuerOrCatalog: "CATALOG_A",
                resolverStatus: status,
                captureLinkID: capID
            )
            let res = LabelProvenanceCoordinator.attachScannerProvenance(to: base, scanner: badScan)
            XCTAssertEqual(res.labelStatus, .unlabeled)
            XCTAssertTrue(res.quarantineOrRejectionReasons.contains(expectedReason))
            XCTAssertEqual(res.originalInterpretationState, .unknown)
            XCTAssertNil(res.admissionAuthorityID)
        }

        // Container mismatch quarantines cleanly
        let geomConflictScan = ScannerProvenanceMetadata(
            scannerSymbology: .dataMatrix,
            rawPayloadDigestSHA256: String(repeating: "e", count: 64),
            sourceIdentifier: "LOT:99",
            sourceIssuerOrCatalog: "CATALOG_A",
            resolvedProductLabel: "Isotonic Saline",
            expectedContainerSpec: "CAN_ALUMINUM_355ML",
            resolverStatus: .resolvedVerified,
            captureLinkID: capID
        )
        let geomQuarantined = LabelProvenanceCoordinator.attachScannerProvenance(to: base, scanner: geomConflictScan)
        XCTAssertEqual(geomQuarantined.labelStatus, .quarantined)
        XCTAssertTrue(geomQuarantined.quarantineOrRejectionReasons.contains("SCAN_CONTAINER_GEOMETRY_CONFLICT"))

        // Manual vs Scanned label conflict quarantines cleanly
        let manualFirst = LabelProvenanceCoordinator.attachManualLabel(
            to: base,
            proposedLabel: "Distilled Water",
            authorityType: .knownSourceManual,
            sourceIdentifier: "LAB_PREP_01"
        )
        let conflictingScan = ScannerProvenanceMetadata(
            scannerSymbology: .qr,
            rawPayloadDigestSHA256: String(repeating: "f", count: 64),
            sourceIdentifier: "SKU:APPLE_JUICE",
            sourceIssuerOrCatalog: "REGISTRY_B",
            resolvedProductLabel: "Apple Juice",
            expectedContainerSpec: "GLASS_250ML",
            resolverStatus: .resolvedVerified,
            captureLinkID: capID
        )
        let conflicted = LabelProvenanceCoordinator.attachScannerProvenance(to: manualFirst, scanner: conflictingScan)
        XCTAssertEqual(conflicted.labelStatus, .quarantined)
        XCTAssertTrue(conflicted.quarantineOrRejectionReasons.contains("CONFLICTING_LABEL_PROVENANCE"))
        XCTAssertEqual(conflicted.originalInterpretationState, .unknown)

        // Revocation preserves historical UNKNOWN and digest while blocking future reliance
        let revoked = LabelProvenanceCoordinator.revokeProvenance(record: manualFirst, reason: "Lot recalled by issuer")
        XCTAssertEqual(revoked.labelStatus, .revoked)
        XCTAssertEqual(revoked.originalInterpretationState, .unknown)
        XCTAssertEqual(revoked.measurementDigest, base.measurementDigest)
        XCTAssertNil(revoked.admissionAuthorityID)
        let postRevokeReview = LabelProvenanceCoordinator.evaluateAdmissionReviewEligibility(
            record: revoked,
            hasGate5AAuthorityVerified: true
        )
        XCTAssertEqual(postRevokeReview.labelStatus, .revoked)
    }

    func testSlice3_ClearingManualLabelResetsAuthorityTypeToNoneAndStatusToUnlabeled() {
        let capID = UUID()
        let digest = String(repeating: "7", count: 64)
        let base = LabelProvenanceCoordinator.createUnidentifiedPendingRecord(
            sampleID: "SAMPLE_CLEAR_01",
            captureID: capID,
            originalInterpretationState: .unknown,
            originalEvidenceState: .valid,
            geometryCondition: "GLASS_250ML",
            measurementDigest: digest
        )

        let labeled = LabelProvenanceCoordinator.attachManualLabel(
            to: base,
            proposedLabel: "Spring Water",
            authorityType: .knownSourceManual,
            sourceIdentifier: "LOT_CLEAR_01"
        )
        XCTAssertEqual(labeled.labelAuthorityType, .knownSourceManual)
        XCTAssertEqual(labeled.labelStatus, .sourceVerifiedPending)

        // Clearing with blank label must reset authorityType to LabelAuthorityType.none (never retain prior authority)
        let clearedByEmpty = LabelProvenanceCoordinator.attachManualLabel(
            to: labeled,
            proposedLabel: "   ",
            authorityType: .knownSourceManual
        )
        XCTAssertNil(clearedByEmpty.proposedLabel)
        XCTAssertEqual(clearedByEmpty.labelAuthorityType, LabelAuthorityType.none)
        XCTAssertEqual(clearedByEmpty.labelStatus, .unlabeled)
        XCTAssertEqual(clearedByEmpty.originalInterpretationState, .unknown)
        XCTAssertEqual(clearedByEmpty.measurementDigest, digest)
        XCTAssertNil(clearedByEmpty.admissionAuthorityID)

        // Clearing via authorityType == LabelAuthorityType.none resets ordinaryUser claim cleanly
        let userLabeled = LabelProvenanceCoordinator.attachManualLabel(
            to: base,
            proposedLabel: "Tap Water",
            authorityType: .ordinaryUser
        )
        XCTAssertEqual(userLabeled.labelAuthorityType, .ordinaryUser)
        let clearedByNoneAuthority = LabelProvenanceCoordinator.attachManualLabel(
            to: userLabeled,
            proposedLabel: "Tap Water",
            authorityType: LabelAuthorityType.none
        )
        XCTAssertNil(clearedByNoneAuthority.proposedLabel)
        XCTAssertEqual(clearedByNoneAuthority.labelAuthorityType, LabelAuthorityType.none)
        XCTAssertEqual(clearedByNoneAuthority.labelStatus, .unlabeled)
        XCTAssertEqual(clearedByNoneAuthority.originalInterpretationState, .unknown)
        XCTAssertEqual(clearedByNoneAuthority.measurementDigest, digest)
        XCTAssertNil(clearedByNoneAuthority.admissionAuthorityID)
    }
}
