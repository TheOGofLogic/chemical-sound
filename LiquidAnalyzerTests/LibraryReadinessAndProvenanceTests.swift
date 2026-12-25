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

    func testB1_CanonicalFiveClassRegistryRolesAndBackwardCompatDecoding() throws {
        let entries = CanonicalReferenceRegistry.authorizedFiveClassEntries
        XCTAssertEqual(
            entries.map(\.id),
            [
                "EMPTY_CONTAINER",
                "H2O_DIST",
                "OIL_VEG_SOY",
                "H2O_H2O2_3PCT",
                "SUC_SIMPLE_SYRUP"
            ]
        )

        let rolesByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.role) })
        XCTAssertEqual(rolesByID["EMPTY_CONTAINER"], .control)
        XCTAssertEqual(rolesByID["H2O_DIST"], .liquid)
        XCTAssertEqual(rolesByID["OIL_VEG_SOY"], .liquid)
        XCTAssertEqual(rolesByID["H2O_H2O2_3PCT"], .liquid)
        XCTAssertEqual(rolesByID["SUC_SIMPLE_SYRUP"], .liquid)
        XCTAssertEqual(CanonicalReferenceRegistry.role(for: "EMPTY_VESSEL_CTRL"), .control)
        XCTAssertEqual(
            ReferencePhysicsCatalogLoader.chemicalIDToPhysicsSubstanceID["EMPTY_CONTAINER"],
            "AIR_DRY_20C"
        )

        // Verify backward-compatible JSON decoding when legacy records omit `referenceRole`
        let classifier = OnDeviceAcousticClassifier()
        let features = classifier.extractFeatures(samples: [Float](repeating: 0.0, count: 24_000), inverseFilter: nil)
        let encodedFeatures = try JSONEncoder().encode(features)
        let featuresJSON = try XCTUnwrap(String(data: encodedFeatures, encoding: .utf8))

        for (targetID, expectedRole) in [
            ("EMPTY_CONTAINER", ReferenceClassRole.control),
            ("EMPTY_VESSEL_CTRL", ReferenceClassRole.control),
            ("H2O_DIST", ReferenceClassRole.liquid),
            ("H2O_H2O2_3PCT", ReferenceClassRole.liquid),
            ("SUC_SIMPLE_SYRUP", ReferenceClassRole.liquid)
        ] {
            let legacyJSON = """
            {"id":"\(UUID().uuidString)","createdAt":0,"targetID":"\(targetID)","features":\(featuresJSON)}
            """
            let decoded = try JSONDecoder().decode(CalibratedAcousticPrototype.self, from: Data(legacyJSON.utf8))
            XCTAssertEqual(decoded.targetID, targetID)
            XCTAssertEqual(decoded.referenceRole, expectedRole)
        }
    }

    func testB1_ProvenanceSafeguardsAndFormulationNonConflation() {
        // B1-P1: H2O2_AQ must not resolve to 3% peroxide without verified 3% provenance
        let missingH2O2 = CanonicalReferenceRegistry.resolveCanonicalID(rawID: "H2O2_AQ")
        XCTAssertNil(missingH2O2.canonicalID)
        XCTAssertEqual(missingH2O2.role, .liquid)
        XCTAssertEqual(missingH2O2.status, .unresolvedMissingConcentration)

        let wrongH2O2 = CanonicalReferenceRegistry.resolveCanonicalID(
            rawID: "H2O2_AQ",
            verifiedConcentrationNote: "10% solution"
        )
        XCTAssertNil(wrongH2O2.canonicalID)
        XCTAssertEqual(wrongH2O2.status, .unresolvedMissingConcentration)

        let verifiedH2O2 = CanonicalReferenceRegistry.resolveCanonicalID(
            rawID: "H2O2_AQ",
            verifiedConcentrationNote: "USP 3% topical solution"
        )
        XCTAssertEqual(verifiedH2O2.canonicalID, CanonicalReferenceRegistry.hydrogenPeroxide3PctID)
        XCTAssertEqual(verifiedH2O2.role, .liquid)
        XCTAssertEqual(verifiedH2O2.status, .resolvedCanonical)

        // B1-P2: OIL_VEG must not resolve to soybean oil without verified formulation provenance
        let missingOil = CanonicalReferenceRegistry.resolveCanonicalID(rawID: "OIL_VEG")
        XCTAssertNil(missingOil.canonicalID)
        XCTAssertEqual(missingOil.role, .liquid)
        XCTAssertEqual(missingOil.status, .unresolvedAmbiguousFormulation)

        let verifiedOil = CanonicalReferenceRegistry.resolveCanonicalID(
            rawID: "OIL_VEG",
            verifiedFormulationNote: "100% soybean vegetable oil"
        )
        XCTAssertEqual(verifiedOil.canonicalID, CanonicalReferenceRegistry.vegetableOilSoyID)
        XCTAssertEqual(verifiedOil.role, .liquid)
        XCTAssertEqual(verifiedOil.status, .resolvedCanonical)

        // B1-2: Distinct formulations remain uncollapsed, while empty-container aliases normalize cleanly
        let frozenFiveIDs: Set<String> = [
            CanonicalReferenceRegistry.emptyContainerID,
            CanonicalReferenceRegistry.waterDistilledID,
            CanonicalReferenceRegistry.vegetableOilSoyID,
            CanonicalReferenceRegistry.hydrogenPeroxide3PctID,
            CanonicalReferenceRegistry.simpleSyrupID
        ]
        for distinctID in ["H2O_TAP", "WATER_TAP_LOCAL", "H2O_H2O2_10PCT", "CORN_SYRUP", "MAPLE_SYRUP", "SUC_AQ"] {
            let distinct = CanonicalReferenceRegistry.resolveCanonicalID(rawID: distinctID)
            XCTAssertEqual(distinct.canonicalID, distinctID)
            XCTAssertFalse(frozenFiveIDs.contains(distinct.canonicalID ?? ""))
            XCTAssertEqual(distinct.role, .liquid)
            XCTAssertEqual(distinct.status, .distinctFormulation)
        }

        let aliasEmpty = CanonicalReferenceRegistry.resolveCanonicalID(rawID: "EMPTY_VESSEL_CTRL")
        XCTAssertEqual(aliasEmpty.canonicalID, CanonicalReferenceRegistry.emptyContainerID)
        XCTAssertEqual(aliasEmpty.role, .control)
        XCTAssertEqual(aliasEmpty.status, .resolvedCanonical)
    }

    func testB1_NewBenchEntriesRemainIneligibleForActiveAdmission() throws {
        // B1-P3: Expanding the bench schema must keep Store B admission locked until B2-B5 close
        let blockedEntries = Dictionary(
            uniqueKeysWithValues: CanonicalReferenceRegistry.authorizedFiveClassEntries.map {
                ($0.id, $0.isPrematureAdmissionBlocked)
            }
        )
        XCTAssertEqual(blockedEntries["OIL_VEG_SOY"], true)
        XCTAssertEqual(blockedEntries["H2O_H2O2_3PCT"], true)
        XCTAssertEqual(blockedEntries["SUC_SIMPLE_SYRUP"], true)

        let capID = UUID()
        let pending = LabelProvenanceCoordinator.createUnidentifiedPendingRecord(
            sampleID: "B1_PEROXIDE_PROBE",
            captureID: capID,
            originalInterpretationState: .unknown,
            originalEvidenceState: .valid,
            geometryCondition: "PLASTIC_BEAKER_100ML",
            measurementDigest: String(repeating: "9", count: 64)
        )
        let reviewed = LabelProvenanceCoordinator.evaluateAdmissionReviewEligibility(
            record: LabelProvenanceCoordinator.attachManualLabel(
                to: pending,
                proposedLabel: CanonicalReferenceRegistry.hydrogenPeroxide3PctID,
                authorityType: .knownSourceManual,
                sourceIdentifier: "B1_PROVISIONAL_UI"
            ),
            hasGate5AAuthorityVerified: true
        )
        XCTAssertNil(reviewed.admissionAuthorityID)
        XCTAssertNotEqual(reviewed.labelStatus, .admitted)

        // Empty active compiler reservoir still refuses identification despite expanded B1 seeds
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("B1CompilerGuard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = AcousticCompilerStore(directoryURL: tempDir, preloadBundledSignatures: false)
        let compiler = AcousticChemicalCompiler(store: store, policy: .frozen)
        let features = AcousticFeatureVector(
            dominantPeakHz: 2_350.0,
            decaySlopeDBPerSecond: 450.0,
            spectralCentroidHz: 2_900.0,
            midToHighBandDB: 1.5,
            highFreqScatterDB: -6.0,
            subBandEnergy1: 0.0,
            subBandEnergy2: 0.0,
            subBandEnergy3: 0.0,
            subBandEnergy4: 0.0,
            subBandEnergy5: 0.0,
            subBandEnergy6: 0.0,
            modalPeak1Hz: 1_800.0,
            modalPeak2Hz: 2_350.0,
            modalPeak3Hz: nil,
            modalPeak4Hz: nil
        )
        let quality = AcquisitionQualitySnapshot(activeSNRDB: 18.0, tailSNRDB: 12.0, clippedSamples: 0)
        let context = AcquisitionContext(
            deviceModel: "iPhone",
            vesselType: "Plastic Beaker 100mL",
            fillVolumeML: 100.0,
            temperatureC: 20.0,
            placementID: "STATIONARY_15IN_BASELINE"
        )
        let result = compiler.classify(features: features, quality: quality, context: context)
        XCTAssertEqual(result.status, .noValidatedModels)
        XCTAssertNil(result.acceptedChemicalRecordID)
        XCTAssertEqual(result.reasonCodes, ["NO_VALIDATED_MODELS_IN_ACTIVE_LIBRARY"])
    }

    func testB2_SingleScanDuplicateHashAndChecksumDisguiseBlockedFromDeployment() throws {
        let classifier = OnDeviceAcousticClassifier()
        let features = classifier.extractFeatures(samples: [Float](repeating: 0.0, count: 24_000), inverseFilter: nil)
        let geom = GeometryTestCondition.stationary15InBaseline.rawValue

        // 1. Single scan without held-out validation or real WAV SHA-256 cannot deploy
        let singleScanProto = CalibratedAcousticPrototype(
            targetID: "H2O_DIST",
            features: features,
            geometryCondition: geom,
            sourceBatchRunID: "SINGLE_SCAN_01",
            steadyStateSweepCount: 1
        )
        let singleLib = LSLSignatureLibraryEvaluator.buildLocalVesselLibrary(
            geometryCondition: geom,
            prototypes: [singleScanProto],
            minSamplesPerClass: 1
        )
        XCTAssertTrue(singleLib.activeDeployableEntries.isEmpty)
        XCTAssertEqual(singleLib.entries.first?.validationStatus, .provisionalBench)
        // Must NOT stuff featureVectorChecksum into rawWavSHA256
        XCTAssertEqual(singleLib.entries.first?.verifiedSampleRefs.first?.rawWavSHA256, "")

        // 2. LSLLibraryEntry.isDeployable rejects duplicate rawWavSHA256 across 2 synthetic refs
        let cfg = LSLAcquisitionConfig(
            configID: "CFG_B2",
            hardwareDomain: "IPHONE_NATIVE",
            couplingMode: "AIRBORNE_MODE_A",
            containerSpec: "CUP_100ML",
            geometryBounds: geom,
            preprocessingVersion: "PREP-1.0",
            featureExtractorVersion: "FEAT-1.0"
        )
        let model = LSLClassDistributionModel(
            featureNames: ["dominant_peak_hz"],
            meanVector: [2_300.0],
            invCovMatrix: [[0.01]],
            withinClassDispersion: 0.5,
            matchThreshold: 1.35,
            ambiguousThreshold: 1.95,
            minMarginOverRunnerUp: 0.22,
            trainingSampleCount: 2,
            trainingBatchCount: 1
        )
        let duplicateDigest = String(repeating: "a", count: 64)
        let duplicateEntry = LSLLibraryEntry(
            entryID: "H2O_DIST",
            displayName: "Water",
            familyID: "AQUEOUS",
            knownReferenceDescription: LSLKnownReferenceDescription(typicalFormula: "H2O", typicalConstituents: [], nominalConcentrationNote: "Distilled"),
            acquisitionConfigID: cfg.configID,
            validationStatus: .validatedDeployable,
            verifiedSampleRefs: [
                LSLVerifiedSampleRef(sampleID: "S1", batchID: "B1", sessionID: "SES1", containerID: "C1", rawWavSHA256: duplicateDigest),
                LSLVerifiedSampleRef(sampleID: "S2", batchID: "B1", sessionID: "SES1", containerID: "C1", rawWavSHA256: duplicateDigest)
            ],
            distributionModel: model
        )
        XCTAssertFalse(duplicateEntry.isDeployable(forConfigID: cfg.configID))
    }

    func testB2_ValidationLeakageRejectedAcrossCaptureHashSessionAndPhysicalSample() {
        let capTrain = UUID()
        let capVal = UUID()
        let shaTrain = String(repeating: "a", count: 64)
        let shaVal = String(repeating: "b", count: 64)

        let clean = B2AcousticValidationEvidence(
            isIndependentlyValidated: true,
            trainingCaptureIDs: [capTrain],
            trainingRawWavSHA256s: [shaTrain],
            trainingSessionIDs: ["SES_TRAIN"],
            trainingPhysicalSampleIDs: ["PHY_TRAIN"],
            heldOutValidationCaptureIDs: [capVal],
            heldOutValidationRawWavSHA256s: [shaVal],
            heldOutValidationSessionIDs: ["SES_VAL"],
            heldOutValidationPhysicalSampleIDs: ["PHY_VAL"],
            negativeControlPassed: true
        )
        XCTAssertFalse(clean.hasDataLeakage)
        XCTAssertTrue(clean.isQualifiedAndLeakageFree)

        let leakedSession = B2AcousticValidationEvidence(
            isIndependentlyValidated: true,
            trainingCaptureIDs: [capTrain],
            trainingRawWavSHA256s: [shaTrain],
            trainingSessionIDs: ["SES_SHARED"],
            trainingPhysicalSampleIDs: ["PHY_TRAIN"],
            heldOutValidationCaptureIDs: [capVal],
            heldOutValidationRawWavSHA256s: [shaVal],
            heldOutValidationSessionIDs: ["SES_SHARED"],
            heldOutValidationPhysicalSampleIDs: ["PHY_VAL"],
            negativeControlPassed: true
        )
        XCTAssertTrue(leakedSession.hasDataLeakage)
        XCTAssertFalse(leakedSession.isQualifiedAndLeakageFree)

        let leakedPhysicalSample = B2AcousticValidationEvidence(
            isIndependentlyValidated: true,
            trainingCaptureIDs: [capTrain],
            trainingRawWavSHA256s: [shaTrain],
            trainingSessionIDs: ["SES_TRAIN"],
            trainingPhysicalSampleIDs: ["PHY_SAME"],
            heldOutValidationCaptureIDs: [capVal],
            heldOutValidationRawWavSHA256s: [shaVal],
            heldOutValidationSessionIDs: ["SES_VAL"],
            heldOutValidationPhysicalSampleIDs: ["PHY_SAME"],
            negativeControlPassed: true
        )
        XCTAssertTrue(leakedPhysicalSample.hasDataLeakage)
        XCTAssertFalse(leakedPhysicalSample.isQualifiedAndLeakageFree)
    }

    func testB2_ThreeGatesOpticalVsBarcodeAndMissingContradictoryInvalidDistinction() {
        let capLive = UUID()
        let shaLive = String(repeating: "c", count: 64)
        let validAcoustic = B2AcousticValidationEvidence(
            isIndependentlyValidated: true,
            trainingCaptureIDs: [UUID()],
            trainingRawWavSHA256s: [String(repeating: "a", count: 64)],
            trainingSessionIDs: ["SES_T"],
            trainingPhysicalSampleIDs: ["PHY_T"],
            heldOutValidationCaptureIDs: [UUID()],
            heldOutValidationRawWavSHA256s: [String(repeating: "b", count: 64)],
            heldOutValidationSessionIDs: ["SES_V"],
            heldOutValidationPhysicalSampleIDs: ["PHY_V"],
            negativeControlPassed: true
        )
        let barcode = ScannerProvenanceMetadata(
            scannerSymbology: .qr,
            rawPayloadDigestSHA256: String(repeating: "d", count: 64),
            sourceIdentifier: "GTIN:001",
            sourceIssuerOrCatalog: "GS1",
            resolvedProductLabel: "Distilled Water",
            expectedContainerSpec: "CUP_100ML",
            resolverStatus: .resolvedVerified,
            captureLinkID: capLive
        )

        // Gate 1 passes, barcode resolved, but optical & thermal are MISSING -> Gate 2 & 3 stay blocked with MISSING diagnostics
        let missingOpticalThermal = B2MultimodalEvidenceEnvelope(
            captureID: capLive,
            rawWavSHA256: shaLive,
            measurementSessionID: "LIVE_1",
            physicalSampleID: "PHY_LIVE_1",
            containerID: "CUP_100ML",
            opticalProvenance: nil,
            barcodeProvenance: barcode,
            thermalProvenance: nil
        )
        let missingEval = B2ThreeGateEvaluator.evaluate(
            candidateTargetID: "H2O_DIST",
            acousticValidation: validAcoustic,
            multimodalEnvelope: missingOpticalThermal,
            requireOpticalEvidence: true,
            requireThermalEvidence: true
        )
        XCTAssertTrue(missingEval.gate1AcousticReferenceValidated)
        XCTAssertFalse(missingEval.gate2MultimodalEvidenceValidated)
        XCTAssertFalse(missingEval.gate3FinalIdentificationAuthorized)
        XCTAssertFalse(missingEval.barcodeContainerContentVerified)
        XCTAssertEqual(missingEval.finalDisposition, "UNKNOWN")
        XCTAssertTrue(missingEval.missingReasons.contains("EVIDENCE_MISSING_OPTICAL_SENSOR"))
        XCTAssertTrue(missingEval.missingReasons.contains("EVIDENCE_MISSING_THERMAL_MEASUREMENT"))
        XCTAssertTrue(missingEval.contradictoryReasons.isEmpty)
        XCTAssertTrue(missingEval.invalidReasons.isEmpty)
        XCTAssertNil(missingEval.admissionAuthorityID)

        // Contradictory barcode + unstable thermal anchor -> UNKNOWN keeps CONTRADICTORY separate from INVALID
        let conflictEnvelope = B2MultimodalEvidenceEnvelope(
            captureID: capLive,
            rawWavSHA256: shaLive,
            measurementSessionID: "LIVE_2",
            physicalSampleID: "PHY_LIVE_2",
            containerID: "CUP_100ML",
            opticalProvenance: B2OpticalSensorProvenance(opticalCenterBrightness: 0.72, opticalInteriorContrast: 0.14, opticalRimContrast: 0.45, opticsLocked: true),
            barcodeProvenance: barcode,
            thermalProvenance: B2ThermalProvenance(measuredLiquidTempC: 21.0, measuredAmbientTempC: 21.5, temperatureState: .valid, thermalEvidenceConflicting: false, temperatureAnchorStable: false)
        )
        let conflictEval = B2ThreeGateEvaluator.evaluate(
            candidateTargetID: "OIL_VEG_SOY",
            acousticValidation: validAcoustic,
            multimodalEnvelope: conflictEnvelope,
            requireOpticalEvidence: true,
            requireThermalEvidence: true,
            acousticComparisonMatched: true,
            barcodeMatchesAcousticCandidate: false,
            opticalAgreesWithAcousticCandidate: true
        )
        XCTAssertEqual(conflictEval.finalDisposition, "UNKNOWN")
        XCTAssertTrue(conflictEval.contradictoryReasons.contains("EVIDENCE_CONTRADICTION_BARCODE_VS_ACOUSTIC"))
        XCTAssertTrue(conflictEval.invalidReasons.contains("EVIDENCE_INVALID_THERMAL_CALIBRATION"))
        XCTAssertTrue(conflictEval.missingReasons.isEmpty)
        XCTAssertNil(conflictEval.admissionAuthorityID)
    }

    func testB2_SessionIDPreservesNonEmptyAndKeepsMissingNilWithoutInventedUUID() {
        XCTAssertEqual(
            ConsumerScanItem.normalizedSessionID("R1_20X_20261223_130000"),
            "R1_20X_20261223_130000"
        )
        XCTAssertEqual(
            ConsumerScanItem.normalizedSessionID("  SINGLE_20261223_130001  "),
            "SINGLE_20261223_130001"
        )
        XCTAssertNil(ConsumerScanItem.normalizedSessionID(nil))
        XCTAssertNil(ConsumerScanItem.normalizedSessionID(""))
        XCTAssertNil(ConsumerScanItem.normalizedSessionID("   \n\t  "))

        // Two captures missing session identity remain nil (`EVIDENCE_MISSING_INDEPENDENT_VALIDATION`), never synthetic UUIDs
        let missingSessionEvidence = B2AcousticValidationEvidence(
            isIndependentlyValidated: true,
            trainingCaptureIDs: [UUID()],
            trainingRawWavSHA256s: [String(repeating: "a", count: 64)],
            trainingSessionIDs: [""],
            trainingPhysicalSampleIDs: ["PHY_1"],
            heldOutValidationCaptureIDs: [UUID()],
            heldOutValidationRawWavSHA256s: [String(repeating: "b", count: 64)],
            heldOutValidationSessionIDs: [""],
            heldOutValidationPhysicalSampleIDs: ["PHY_2"],
            negativeControlPassed: true
        )
        // Note: empty string session IDs must not qualify as independent sessions
        XCTAssertFalse(missingSessionEvidence.isQualifiedAndLeakageFree)
    }

    func testB3_MissingFeaturesOmittedNeverSubstitutedWithSyntheticZeros() {
        let incomplete = ExtractedConsumerFeatures(
            activeSNRDB: 22.0,
            peakDBFS: .nan,
            clippedSamples: 0,
            dominantPeakHz: 2_400.0,
            spectralCentroidHz: 2_900.0,
            midToHighBandDB: 2.5,
            decaySlopeDBPerSec: -5.0,
            highFreqBubbleScatterDB: -7.5,
            subBandShapeDB: [1.0, 2.0, 3.0], // < 6 subbands -> incomplete
            intraScanPersistenceRatio: .infinity,
            modalVector: nil,
            hasValidAcousticMeasurement: true
        )
        let extracted = LSLSignatureLibraryEvaluator.extractRawCanonicalFeatureMap(from: incomplete)
        XCTAssertNil(extracted.values[LSLSignatureLibraryEvaluator.conditionalSlopeFeatureName])
        XCTAssertNil(extracted.values["peak_dbfs"])
        XCTAssertNil(extracted.values["log_decay_db_per_s"])
        XCTAssertNil(extracted.values["intra_scan_persistence"])
        XCTAssertNil(extracted.values["subband_4_db"])
        XCTAssertNil(extracted.values["cepstral_1"])
        XCTAssertNil(extracted.values["cepstral_2"])
        XCTAssertNil(extracted.values["cepstral_3"])
        XCTAssertTrue(extracted.missingOptionalFeatures.contains(LSLSignatureLibraryEvaluator.conditionalSlopeFeatureName))
        XCTAssertTrue(extracted.missingRequiredFeatures.contains("peak_dbfs"))
        XCTAssertTrue(extracted.missingRequiredFeatures.contains("log_decay_db_per_s"))
        XCTAssertTrue(extracted.missingRequiredFeatures.contains("cepstral_1"))
    }

    func testB3_ConditionalAttenuationSlopeAndFrozenModelSchemaEnforcement() {
        let geom = GeometryTestCondition.stationary15InBaseline.rawValue
        let cfg = LSLAcquisitionConfig(
            configID: "B3_CFG",
            hardwareDomain: "IPHONE_NATIVE",
            couplingMode: "AIRBORNE_MODE_A",
            containerSpec: "CUP_100ML",
            geometryBounds: geom,
            preprocessingVersion: "PREP-1.0",
            featureExtractorVersion: "FEAT-1.2.0-CONTINUOUS"
        )
        let refs = [
            LSLVerifiedSampleRef(sampleID: "S1", batchID: "B1", sessionID: "SES1", containerID: "C1", rawWavSHA256: String(repeating: "a", count: 64)),
            LSLVerifiedSampleRef(sampleID: "S2", batchID: "B2", sessionID: "SES2", containerID: "C1", rawWavSHA256: String(repeating: "b", count: 64))
        ]
        // 1. Model prospectively compiled WITH attenuation_slope_db_khz in required schema fails closed when slope is absent
        let withSlopeReq = LSLSignatureLibraryEvaluator.coreRequiredAcousticFeatureNames + [LSLSignatureLibraryEvaluator.conditionalSlopeFeatureName]
        let modelWithSlope = LSLClassDistributionModel(
            featureNames: withSlopeReq,
            requiredFeatureNames: withSlopeReq,
            optionalFeatureNames: [],
            meanVector: [Double](repeating: 1.0, count: withSlopeReq.count),
            invCovMatrix: (0..<withSlopeReq.count).map { i in (0..<withSlopeReq.count).map { j in i == j ? 1.0 : 0.0 } },
            withinClassDispersion: 0.5,
            matchThreshold: 1.35,
            ambiguousThreshold: 1.95,
            minMarginOverRunnerUp: 0.22,
            trainingSampleCount: 12,
            trainingBatchCount: 2
        )
        XCTAssertTrue(modelWithSlope.hasExplicitFrozenSchema)
        XCTAssertEqual(modelWithSlope.modelSchemaSHA256.count, 64)

        let scanNoSlope = ExtractedConsumerFeatures(
            activeSNRDB: 22.0,
            peakDBFS: -42.0,
            clippedSamples: 0,
            dominantPeakHz: 2_400.0,
            spectralCentroidHz: 2_900.0,
            midToHighBandDB: 2.0,
            decaySlopeDBPerSec: 320.0,
            highFreqBubbleScatterDB: -7.5,
            subBandShapeDB: [1.0, 1.0, 1.0, 1.0, 1.0, 1.0],
            intraScanPersistenceRatio: 0.85,
            modalVector: nil
        )
        let scanMapNoSlope = LSLSignatureLibraryEvaluator.canonicalFeatureMap(from: scanNoSlope)
        XCTAssertNil(modelWithSlope.mahalanobisDistance(features: scanMapNoSlope))

        let libWithSlope = LSLLibraryEntry(
            entryID: "H2O_DIST",
            displayName: "Water",
            familyID: "AQUEOUS",
            knownReferenceDescription: LSLKnownReferenceDescription(typicalFormula: "H2O", typicalConstituents: [], nominalConcentrationNote: "Distilled"),
            acquisitionConfigID: cfg.configID,
            validationStatus: .validatedDeployable,
            verifiedSampleRefs: refs,
            distributionModel: modelWithSlope
        )
        let evalBlocked = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "SCAN_NO_SLOPE",
            scanConfig: cfg,
            features: scanMapNoSlope,
            qcPassed: true,
            library: LSLLibrarySignatureLibraryAliasHelper.makeLib(cfg: cfg, entries: [libWithSlope])
        )
        XCTAssertEqual(evalBlocked.identityResult.status, .invalid)
        XCTAssertTrue(evalBlocked.identityResult.reasonCodes.contains("MISSING_OR_NONFINITE_REQUIRED_FEATURES"))

        // 2. Model prospectively validated WITHOUT attenuation_slope_db_khz evaluates cleanly over its 12 frozen required features
        let coreReq = LSLSignatureLibraryEvaluator.coreRequiredAcousticFeatureNames
        let coreMeans = coreReq.map { scanMapNoSlope[$0]! }
        let modelWithoutSlope = LSLClassDistributionModel(
            featureNames: coreReq,
            requiredFeatureNames: coreReq,
            optionalFeatureNames: [LSLSignatureLibraryEvaluator.conditionalSlopeFeatureName],
            meanVector: coreMeans,
            invCovMatrix: (0..<coreReq.count).map { i in (0..<coreReq.count).map { j in i == j ? 1.0 : 0.0 } },
            withinClassDispersion: 0.5,
            matchThreshold: 1.35,
            ambiguousThreshold: 1.95,
            minMarginOverRunnerUp: 0.22,
            trainingSampleCount: 12,
            trainingBatchCount: 2
        )
        XCTAssertNotEqual(modelWithSlope.modelSchemaSHA256, modelWithoutSlope.modelSchemaSHA256)
        XCTAssertNotNil(modelWithoutSlope.mahalanobisDistance(features: scanMapNoSlope))
    }

    func testB3_MissingBaselineAndIncompleteTrainingFailClosed() {
        let geom = GeometryTestCondition.stationary15InBaseline.rawValue
        let incompleteFeat = ExtractedConsumerFeatures(
            activeSNRDB: 22.0,
            peakDBFS: .nan,
            clippedSamples: 0,
            dominantPeakHz: 2_400.0,
            spectralCentroidHz: 2_900.0,
            midToHighBandDB: 2.0,
            decaySlopeDBPerSec: 320.0,
            subBandShapeDB: [1.0, 2.0], // incomplete bands -> missing required dimensions
            hasValidAcousticMeasurement: true
        )
        let validBaseline = CalibratedAcousticPrototype(
            targetID: CanonicalReferenceRegistry.emptyContainerID,
            features: ExtractedConsumerFeatures(
                activeSNRDB: 22.0,
                peakDBFS: -45.0,
                clippedSamples: 0,
                dominantPeakHz: 2_500.0,
                spectralCentroidHz: 3_000.0,
                midToHighBandDB: 2.0,
                decaySlopeDBPerSec: 800.0,
                subBandShapeDB: [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]
            ),
            geometryCondition: geom
        )
        // Missing required dimensions must fail closed (`nil`) instead of z = 0
        XCTAssertNil(LSLSignatureLibraryEvaluator.emptyBaselineDistance(features: incompleteFeat, emptyBaseline: validBaseline))

        let incompleteProto = CalibratedAcousticPrototype(
            targetID: "H2O_DIST",
            features: incompleteFeat,
            geometryCondition: geom,
            sourceBatchRunID: "INCOMPLETE_B3",
            steadyStateSweepCount: 12,
            rawWavSHA256: String(repeating: "a", count: 64),
            captureID: UUID(),
            measurementSessionID: "SES_INC_TRAIN",
            physicalSampleID: "PHY_INC_TRAIN",
            containerID: "CUP_100ML",
            acousticValidationReport: B2AcousticValidationEvidence(
                isIndependentlyValidated: true,
                trainingCaptureIDs: [UUID()],
                trainingRawWavSHA256s: [String(repeating: "a", count: 64)],
                trainingSessionIDs: ["SES_INC_TRAIN"],
                trainingPhysicalSampleIDs: ["PHY_INC_TRAIN"],
                heldOutValidationCaptureIDs: [UUID()],
                heldOutValidationRawWavSHA256s: [String(repeating: "b", count: 64)],
                heldOutValidationSessionIDs: ["SES_INC_VAL"],
                heldOutValidationPhysicalSampleIDs: ["PHY_INC_VAL"],
                negativeControlPassed: true
            )
        )
        let built = LSLSignatureLibraryEvaluator.buildLocalVesselLibrary(
            geometryCondition: geom,
            prototypes: [incompleteProto],
            minSamplesPerClass: 2
        )
        XCTAssertTrue(built.activeDeployableEntries.isEmpty)
        XCTAssertEqual(built.entries.first?.validationStatus, .provisionalBench)
    }

    func testB3_EmptyRecordingProducesInvalidPlaceholderAndAbstainsEverywhere() throws {
        let classifier = OnDeviceAcousticClassifier()
        let emptyFeatures = classifier.extractFeatures(samples: [], inverseFilter: nil)
        XCTAssertFalse(emptyFeatures.hasValidAcousticMeasurement)
        XCTAssertTrue(emptyFeatures.subBandShapeDB.isEmpty)
        XCTAssertEqual(emptyFeatures.dominantPeakHz, 0.0)
        XCTAssertEqual(emptyFeatures.spectralCentroidHz, 0.0)

        // Must serialize cleanly without NaN encoding crash while remaining strictly non-interpretable
        let encoded = try JSONEncoder().encode(emptyFeatures)
        let decoded = try JSONDecoder().decode(ExtractedConsumerFeatures.self, from: encoded)
        XCTAssertFalse(decoded.hasValidAcousticMeasurement)
        XCTAssertTrue(LSLSignatureLibraryEvaluator.canonicalFeatureMap(from: decoded).isEmpty)

        // End-to-end classifySamples and aggregator fail closed on empty audio
        let emptyResult = classifier.classifySamples(
            samples: [],
            inverseFilter: nil,
            geometryCondition: GeometryTestCondition.stationary15InBaseline.rawValue,
            calibratedPrototypes: [],
            inferenceModeOverride: .signatureLibraryStrict
        )
        XCTAssertEqual(emptyResult.gateDecision, "REJECTED_SIGNAL_QUALITY")
        XCTAssertEqual(emptyResult.status, .unclearScan)
        XCTAssertFalse(emptyResult.measuredFeatures?.hasValidAcousticMeasurement ?? true)
        XCTAssertNil(BatchSteadyStateFeatureAggregator.aggregate(items: [emptyResult], targetID: "H2O_DIST"))
    }

    func testB3_LegacyJsonModelWithoutFrozenSchemaRejectedFromDeployment() throws {
        let cfg = LSLAcquisitionConfig(
            configID: "B3_LEGACY_CFG",
            hardwareDomain: "IPHONE_NATIVE",
            couplingMode: "AIRBORNE_MODE_A",
            containerSpec: "CUP_100ML",
            geometryBounds: "FIXED",
            preprocessingVersion: "PREP-1.0",
            featureExtractorVersion: "FEAT-1.0"
        )
        let legacyModelJSON = """
        {
          "feature_names": ["spectral_centroid_hz"],
          "mean_vector": [2900.0],
          "inv_cov_matrix": [[0.01]],
          "within_class_dispersion": 0.5,
          "match_threshold": 1.35,
          "ambiguous_threshold": 1.95,
          "min_margin_over_runner_up": 0.22,
          "training_sample_count": 12,
          "training_batch_count": 2
        }
        """
        let decodedLegacy = try JSONDecoder().decode(LSLClassDistributionModel.self, from: Data(legacyModelJSON.utf8))
        XCTAssertFalse(decodedLegacy.hasExplicitFrozenSchema)

        let entry = LSLLibraryEntry(
            entryID: "H2O_DIST",
            displayName: "Water",
            familyID: "AQUEOUS",
            knownReferenceDescription: LSLKnownReferenceDescription(typicalFormula: "H2O", typicalConstituents: [], nominalConcentrationNote: "Distilled"),
            acquisitionConfigID: cfg.configID,
            validationStatus: .validatedDeployable,
            verifiedSampleRefs: [
                LSLVerifiedSampleRef(sampleID: "S1", batchID: "B1", sessionID: "SES1", containerID: "C1", rawWavSHA256: String(repeating: "a", count: 64)),
                LSLVerifiedSampleRef(sampleID: "S2", batchID: "B2", sessionID: "SES2", containerID: "C1", rawWavSHA256: String(repeating: "b", count: 64))
            ],
            distributionModel: decodedLegacy
        )
        XCTAssertFalse(entry.isDeployable(forConfigID: cfg.configID))
    }

    // MARK: - B4 Tests: Inference Isolation, Simulator Stamping, B4-7 History Immutability & B4-8 Verifiable Authority

    func testB4_1_DefaultClassifierFailsClosedWithoutHeuristicOrProvisionalMatches() throws {
        let classifier = OnDeviceAcousticClassifier()
        XCTAssertEqual(classifier.inferenceMode, .signatureLibraryStrict)
        XCTAssertTrue(classifier.referenceLibrary.isEmpty)

        // Even with clean synthetic water resonance + blue/golden optical frames, default strict classifier abstains
        let sr = 48_000.0
        let total = 24_000
        var waterSamples = [Float](repeating: 0.0002, count: total)
        for i in 7_200..<total {
            let dt = Double(i - 7_200) / sr
            let env = exp(-5.0 * dt)
            waterSamples[i] = Float(0.22 * env * sin(2.0 * .pi * 2_250.0 * dt))
        }
        let noOpticsResult = classifier.classifySamples(samples: waterSamples, inverseFilter: nil)
        XCTAssertEqual(noOpticsResult.status, .unmatchedSignature)
        XCTAssertEqual(noOpticsResult.gateDecision, "LSL_UNKNOWN")
        XCTAssertNotEqual(noOpticsResult.title, "Water")
    }

    func testB4_2_ProvisionalModelsBlockedAndAggregateCountsCannotSatisfyRuleA8() throws {
        let geom = GeometryTestCondition.stationary15InBaseline.rawValue
        let features = ExtractedConsumerFeatures(
            activeSNRDB: 28.0,
            peakDBFS: -16.0,
            clippedSamples: 0,
            dominantPeakHz: 2_250.0,
            spectralCentroidHz: 3_100.0,
            midToHighBandDB: 1.5,
            decaySlopeDBPerSec: 650.0
        )
        let provProto = CalibratedAcousticPrototype(
            targetID: "H2O_DIST",
            features: features,
            geometryCondition: geom,
            sourceBatchRunID: "PROV_SINGLE_01",
            steadyStateSweepCount: 1
        )
        let lib = LSLSignatureLibraryEvaluator.buildLocalVesselLibrary(
            geometryCondition: geom,
            prototypes: [provProto],
            minSamplesPerClass: 2
        )
        XCTAssertTrue(lib.activeDeployableEntries.isEmpty)
        XCTAssertEqual(lib.entries.first?.validationStatus, .provisionalBench)

        let capID = UUID()
        let txSamples: [Float] = (0..<128).map { Float(sin(2.0 * .pi * 3_000.0 * Double($0) / 48_000.0) * 0.5) }
        let rxSamples: [Float] = (0..<128).map { Float(sin(2.0 * .pi * 3_000.0 * Double($0) / 48_000.0) * 0.2) }
        let dTX = SignalHandoffStageDescriptor(waveformID: "B4_TX", samples: txSamples, sampleRateHz: 48_000.0)
        let dRX = SignalHandoffStageDescriptor(waveformID: "B4_RX", samples: rxSamples, sampleRateHz: 48_000.0)
        let txOK = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: "B4_RUN", generated: dTX, scheduled: dTX)
        let rxOK = SignalHandshakeEvaluator.verifyRXLibraryHandshake(captureID: capID, runID: "B4_RUN", rxCaptured: dRX, rxAnalyzed: dRX, rxLibraryInput: dRX, reading: nil)

        let validTempInsignia = TemperatureInsigniaAssessment(
            state: .valid,
            measuredTemperatureC: 20.0,
            referenceTemperatureC: 20.0,
            validatedRangeC: [15.0, 30.0],
            temperatureOffsetC: 0.0,
            appliedCorrectionsByFeature: [:],
            reasonCodes: [],
            statusSummary: "Valid calibrated thermal range."
        )
        let legacyClaim = ConsumerScanItem(
            id: capID,
            batchRunID: "B4_RUN",
            geometryCondition: geom,
            gateDecision: "PASS_REFERENCE_MATCH",
            status: .referenceMatch,
            title: "Water",
            formulaDisplay: "H₂O",
            statusBadgeText: "Experimental Reference Match • 88% Similarity",
            confidencePercent: 88,
            scientificNote: "Legacy match",
            constituents: [],
            tuneProfile: ReferenceLiquidProfile.provisionalLibrary[0].tuneProfile,
            measuredPeakHz: 2_250.0,
            measuredCentroidHz: 3_100.0,
            measuredDecayDBPerSec: 650.0,
            measuredFeatures: features,
            topCandidateName: "Water",
            topCandidateDistance: 0.42,
            allCandidateDistances: [CandidateScoreEntry(profileID: "H2O_DIST", displayName: "Water", distance: 0.42)],
            temperatureInsignia: validTempInsignia
        )
        let receipt = SignalHandshakeEvaluator.buildConsumerScanReceipt(
            scanItem: legacyClaim,
            sampleID: "B4_PROV_SAMPLE",
            txHandshake: txOK,
            rxHandshake: rxOK
        )
        XCTAssertFalse(receipt.compatibleProfilesSearched.isEmpty)

        // Aggregate prototype count (3) and non-empty searched profiles MUST NOT satisfy A8
        let bundle = BoundedReasoningEvaluator.evaluateConsumerScan(
            scanItem: legacyClaim,
            searchReceipt: receipt,
            calibratedPrototypeCount: 3
        )
        XCTAssertEqual(bundle.boundedAssessment.interpretationState, .insufficientEvidence)
        XCTAssertEqual(bundle.boundedAssessment.triggeredAbstentionRule, .ruleA8UnvalidatedSourceBlock)
        XCTAssertTrue(bundle.boundedAssessment.explanationReceipt.q5WhyOutcome.contains("SLICE1_UNVALIDATED_SOURCE_BLOCKED") || bundle.legacyDecision.reasonCodes.isEmpty == false)
        XCTAssertEqual(bundle.boundedAssessment.confidenceVector.integrity, .pass)
    }

    func testB4_3_ModeBSimulatorOutputsLabeledSimulatedAndBlockedFromValidatedIdentification() throws {
        let core = LiquidAnalyzerContactCore(
            sampleRateHz: 40_000_000.0,
            carrierFrequencyHz: 5_000_000.0,
            containerDiameterMeters: 0.065,
            gateStartUs: 18.0,
            gateEndUs: 260.0,
            detectionThreshold: 0.14
        )
        let trace = core.generateSimulatedTrace(liquid: .water, temperatureCelsius: 20.0, snrDb: 34.0, deterministicSeed: 7001)
        let meas = try XCTUnwrap(core.processAScan(rfSignal: trace, temperatureCelsius: 20.0))
        let simDecision = try XCTUnwrap(MultiModalFusionClassifier().evaluateModeBContactMeasurement(meas))
        XCTAssertEqual(simDecision.gateDecision, "SIMULATED_MODE_B_SYNTHETIC_ONLY")
        XCTAssertTrue(simDecision.statusBadgeText.contains("SIMULATED"))
        XCTAssertTrue(simDecision.statusBadgeText.contains("Not Physical"))

        let capID = UUID()
        let txSamples: [Float] = (0..<128).map { Float(sin(2.0 * .pi * 3_000.0 * Double($0) / 48_000.0) * 0.5) }
        let rxSamples: [Float] = (0..<128).map { Float(sin(2.0 * .pi * 3_000.0 * Double($0) / 48_000.0) * 0.2) }
        let dTX = SignalHandoffStageDescriptor(waveformID: "B4_SIM_TX", samples: txSamples, sampleRateHz: 48_000.0)
        let dRX = SignalHandoffStageDescriptor(waveformID: "B4_SIM_RX", samples: rxSamples, sampleRateHz: 48_000.0)
        let txOK = SignalHandshakeEvaluator.verifyTXHandshake(captureID: capID, runID: "B4_SIM_RUN", generated: dTX, scheduled: dTX)
        let rxOK = SignalHandshakeEvaluator.verifyRXLibraryHandshake(captureID: capID, runID: "B4_SIM_RUN", rxCaptured: dRX, rxAnalyzed: dRX, rxLibraryInput: dRX, reading: nil)

        let feats = ExtractedConsumerFeatures(
            activeSNRDB: 30.0, peakDBFS: -18.0, clippedSamples: 0,
            dominantPeakHz: 2_250.0, spectralCentroidHz: 3_100.0,
            midToHighBandDB: 1.5, decaySlopeDBPerSec: 650.0
        )
        let simTempInsignia = TemperatureInsigniaAssessment(
            state: .valid,
            measuredTemperatureC: 20.0,
            referenceTemperatureC: 20.0,
            validatedRangeC: [15.0, 30.0],
            temperatureOffsetC: 0.0,
            appliedCorrectionsByFeature: [:],
            reasonCodes: [],
            statusSummary: "Valid calibrated thermal range."
        )
        let simItem = ConsumerScanItem(
            id: capID,
            batchRunID: "B4_SIM_RUN",
            gateDecision: simDecision.gateDecision,
            status: .referenceMatch,
            title: simDecision.profile.displayName,
            formulaDisplay: simDecision.profile.formulaDisplay,
            statusBadgeText: simDecision.statusBadgeText,
            confidencePercent: simDecision.confidencePercent,
            scientificNote: simDecision.scientificNote,
            constituents: [],
            tuneProfile: simDecision.profile.tuneProfile,
            measuredPeakHz: 2_250.0,
            measuredCentroidHz: 3_100.0,
            measuredDecayDBPerSec: 650.0,
            measuredFeatures: feats,
            topCandidateName: "Water",
            topCandidateDistance: 0.20,
            allCandidateDistances: [CandidateScoreEntry(profileID: "H2O_DIST", displayName: "Water", distance: 0.20)],
            fusionAttribution: simDecision.attribution,
            temperatureInsignia: simTempInsignia
        )
        let simReceipt = SignalHandshakeEvaluator.buildConsumerScanReceipt(
            scanItem: simItem,
            sampleID: "B4_SIM_SAMPLE",
            txHandshake: txOK,
            rxHandshake: rxOK
        )
        XCTAssertEqual(simReceipt.decisionAuthority?.origin, .simulatedSynthetic)
        let bundle = BoundedReasoningEvaluator.evaluateConsumerScan(
            scanItem: simItem,
            searchReceipt: simReceipt,
            calibratedPrototypeCount: 1
        )
        XCTAssertEqual(bundle.boundedAssessment.interpretationState, .insufficientEvidence)
        XCTAssertEqual(bundle.boundedAssessment.triggeredAbstentionRule, .ruleA8UnvalidatedSourceBlock)
    }

    @MainActor
    func testB4_4_HistoricalEvidenceImmutabilityInMemoryAndPersistentStorage_B4_7() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LA_B4_7_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let histURL = tempDir.appendingPathComponent("history.json")
        let protoURL = tempDir.appendingPathComponent("protos.json")
        let histStore = ConsumerHistoryStore(fileURL: histURL)
        let protoStore = CalibratedPrototypeStore(fileURL: protoURL)

        let geom = GeometryTestCondition.stationary15InBaseline.rawValue
        let feats = ExtractedConsumerFeatures(
            activeSNRDB: 26.0, peakDBFS: -20.0, clippedSamples: 0,
            dominantPeakHz: 2_380.0, spectralCentroidHz: 3_320.0,
            midToHighBandDB: 2.0, decaySlopeDBPerSec: 720.0
        )
        let rawSHA = String(repeating: "f", count: 64)
        let fixedDate = Date(timeIntervalSince1970: 1_766_000_000)
        let originalItem = ConsumerScanItem(
            scannedAt: fixedDate,
            scanSequenceNumber: 42,
            batchRunID: "B4_PHYS_RUN",
            geometryCondition: geom,
            gateDecision: "LSL_UNKNOWN",
            rejectionReason: "NO_VALIDATED_MODELS_IN_ACTIVE_LIBRARY",
            status: .unmatchedSignature,
            title: "Unknown / Not in Active Library",
            formulaDisplay: "UNKNOWN",
            statusBadgeText: "Unknown • Not in Active Library",
            confidencePercent: nil,
            scientificNote: "Original physical record.",
            constituents: [],
            tuneProfile: ReferenceLiquidProfile.provisionalLibrary[0].tuneProfile,
            measuredPeakHz: 2_380.0,
            measuredCentroidHz: 3_320.0,
            measuredDecayDBPerSec: 720.0,
            measuredFeatures: feats,
            rawWavSHA256: rawSHA
        )
        histStore.saveAll([originalItem])
        let benchProto = CalibratedAcousticPrototype(
            createdAt: fixedDate,
            targetID: "H2O_DIST",
            features: feats,
            geometryCondition: geom,
            rawWavSHA256: rawSHA
        )
        try protoStore.upsertBaselineVerified(benchProto)

        let historyBytesBefore = try Data(contentsOf: histURL)
        let protoBytesBefore = try Data(contentsOf: protoURL)

        let logger = AuditLogger(logFileURL: tempDir.appendingPathComponent("audit.jsonl"))
        let machine = AcquisitionStateMachine(auditLogger: logger)
        let acq = AcquisitionCoordinator(stateMachine: machine, auditLogger: logger)
        let coord = ConsumerScanCoordinator(
            researchCoordinator: acq,
            classifier: OnDeviceAcousticClassifier(),
            historyStore: histStore,
            prototypeStore: protoStore
        )
        XCTAssertEqual(coord.history, [originalItem])
        XCTAssertEqual(coord.calibratedPrototypes, [benchProto])

        // Switch inference modes repeatedly + run explicit research reanalysis
        coord.selectedInferenceMode = .multiModalFusion
        coord.selectedInferenceMode = .pureAcousticModeA
        coord.selectedInferenceMode = .signatureLibraryStrict
        let derivative = coord.runResearchReanalysis(for: originalItem, mode: .multiModalFusion)

        // Both in-memory history and serialized disk storage for Store B & History MUST remain identical
        XCTAssertEqual(coord.history, [originalItem])
        XCTAssertEqual(coord.history.first?.rawWavSHA256, rawSHA)
        XCTAssertEqual(coord.history.first?.gateDecision, "LSL_UNKNOWN")
        XCTAssertEqual(coord.calibratedPrototypes, [benchProto])
        XCTAssertEqual(try Data(contentsOf: histURL), historyBytesBefore)
        XCTAssertEqual(try Data(contentsOf: protoURL), protoBytesBefore)

        // Derivative is stored separately with explicit non-validated provenance linking back to sourceScanID
        XCTAssertEqual(derivative.sourceScanID, originalItem.id)
        XCTAssertEqual(derivative.sourceRawWavSHA256, rawSHA)
        XCTAssertEqual(derivative.provenanceTag, "RESEARCH_REANALYSIS_DERIVATIVE_UNVALIDATED")
        XCTAssertEqual(coord.researchReanalysisDerivatives.count, 1)
    }

    func testB4_5_VerifiableDecisionAuthorityChecksAllFiveSafeguards_B4_8() throws {
        let cfg = LSLAcquisitionConfig(
            configID: "B4_CFG",
            hardwareDomain: "IPHONE_NATIVE",
            couplingMode: "AIRBORNE_MODE_A",
            containerSpec: "CUP_100ML",
            geometryBounds: "FIXED",
            preprocessingVersion: "PREP-1.0",
            featureExtractorVersion: "FEAT-1.0"
        )
        let model = LSLClassDistributionModel(
            featureNames: ["spectral_centroid_hz"],
            requiredFeatureNames: ["spectral_centroid_hz"],
            optionalFeatureNames: [],
            featureExtractionVersion: cfg.featureExtractorVersion,
            missingValuePolicy: LSLClassDistributionModel.defaultMissingValuePolicy,
            meanVector: [3_000.0],
            invCovMatrix: [[0.01]],
            withinClassDispersion: 0.5,
            matchThreshold: 1.35,
            ambiguousThreshold: 1.95,
            minMarginOverRunnerUp: 0.22,
            trainingSampleCount: 10,
            trainingBatchCount: 2
        )
        let refs = [
            LSLVerifiedSampleRef(sampleID: "S1", batchID: "B1", sessionID: "SES1", containerID: "C1", rawWavSHA256: String(repeating: "a", count: 64)),
            LSLVerifiedSampleRef(sampleID: "S2", batchID: "B2", sessionID: "SES2", containerID: "C1", rawWavSHA256: String(repeating: "b", count: 64))
        ]
        func makeEntry(authority: DecisionReferenceAuthority?) -> LSLLibraryEntry {
            LSLLibraryEntry(
                entryID: "H2O_DIST",
                displayName: "Water",
                familyID: "AQUEOUS",
                knownReferenceDescription: LSLKnownReferenceDescription(typicalFormula: "H₂O", typicalConstituents: [], nominalConcentrationNote: "Distilled"),
                acquisitionConfigID: cfg.configID,
                validationStatus: .validatedDeployable,
                verifiedSampleRefs: refs,
                distributionModel: model,
                admissionAuthority: authority
            )
        }

        let validAuth = DecisionReferenceAuthority(
            entryID: "H2O_DIST",
            authorizedEntryID: "H2O_DIST",
            admissionAuthorityID: "AUTH-PI-2026-001",
            validationStatusRaw: "VALIDATED_DEPLOYABLE",
            isAuthorityRevoked: false,
            libraryID: "B4_LIB",
            libraryVersion: "1.0.0",
            expectedLibraryVersion: "1.0.0",
            measurementConditionsCompatible: true,
            origin: .validatedPhysicalLibrary
        )
        XCTAssertTrue(makeEntry(authority: validAuth).isDeployable(forConfigID: cfg.configID, expectedLibraryVersion: "1.0.0", measurementConditionsCompatible: true))

        // 1. Authority belongs to wrong entry
        let wrongEntryAuth = DecisionReferenceAuthority(
            entryID: "H2O_DIST",
            authorizedEntryID: "OIL_VEG_SOY",
            admissionAuthorityID: "AUTH-PI-2026-002",
            validationStatusRaw: "VALIDATED_DEPLOYABLE",
            isAuthorityRevoked: false,
            libraryID: "B4_LIB",
            libraryVersion: "1.0.0",
            expectedLibraryVersion: "1.0.0",
            measurementConditionsCompatible: true,
            origin: .validatedPhysicalLibrary
        )
        XCTAssertFalse(makeEntry(authority: wrongEntryAuth).isDeployable(forConfigID: cfg.configID, expectedLibraryVersion: "1.0.0", measurementConditionsCompatible: true))

        // 2. Provisional status even when admissionAuthorityID is populated
        let provStatusAuth = DecisionReferenceAuthority(
            entryID: "H2O_DIST",
            authorizedEntryID: "H2O_DIST",
            admissionAuthorityID: "AUTH-PI-2026-003",
            validationStatusRaw: "PROVISIONAL_BENCH",
            isAuthorityRevoked: false,
            libraryID: "B4_LIB",
            libraryVersion: "1.0.0",
            expectedLibraryVersion: "1.0.0",
            measurementConditionsCompatible: true,
            origin: .provisionalBench
        )
        XCTAssertFalse(makeEntry(authority: provStatusAuth).isDeployable(forConfigID: cfg.configID, expectedLibraryVersion: "1.0.0", measurementConditionsCompatible: true))

        // 3. Revoked authority
        let revokedAuth = DecisionReferenceAuthority(
            entryID: "H2O_DIST",
            authorizedEntryID: "H2O_DIST",
            admissionAuthorityID: "AUTH-PI-2026-004",
            validationStatusRaw: "VALIDATED_DEPLOYABLE",
            isAuthorityRevoked: true,
            libraryID: "B4_LIB",
            libraryVersion: "1.0.0",
            expectedLibraryVersion: "1.0.0",
            measurementConditionsCompatible: true,
            origin: .validatedPhysicalLibrary
        )
        XCTAssertFalse(makeEntry(authority: revokedAuth).isDeployable(forConfigID: cfg.configID, expectedLibraryVersion: "1.0.0", measurementConditionsCompatible: true))

        // 4. Frozen Library version mismatch
        let staleVersionAuth = DecisionReferenceAuthority(
            entryID: "H2O_DIST",
            authorizedEntryID: "H2O_DIST",
            admissionAuthorityID: "AUTH-PI-2026-005",
            validationStatusRaw: "VALIDATED_DEPLOYABLE",
            isAuthorityRevoked: false,
            libraryID: "B4_LIB",
            libraryVersion: "0.9.0",
            expectedLibraryVersion: "1.0.0",
            measurementConditionsCompatible: true,
            origin: .validatedPhysicalLibrary
        )
        XCTAssertFalse(makeEntry(authority: staleVersionAuth).isDeployable(forConfigID: cfg.configID, expectedLibraryVersion: "1.0.0", measurementConditionsCompatible: true))

        // 5. Incompatible measurement conditions
        let badCondAuth = DecisionReferenceAuthority(
            entryID: "H2O_DIST",
            authorizedEntryID: "H2O_DIST",
            admissionAuthorityID: "AUTH-PI-2026-006",
            validationStatusRaw: "VALIDATED_DEPLOYABLE",
            isAuthorityRevoked: false,
            libraryID: "B4_LIB",
            libraryVersion: "1.0.0",
            expectedLibraryVersion: "1.0.0",
            measurementConditionsCompatible: false,
            origin: .validatedPhysicalLibrary
        )
        XCTAssertFalse(makeEntry(authority: badCondAuth).isDeployable(forConfigID: cfg.configID, expectedLibraryVersion: "1.0.0", measurementConditionsCompatible: true))
        XCTAssertFalse(makeEntry(authority: validAuth).isDeployable(forConfigID: cfg.configID, expectedLibraryVersion: "1.0.0", measurementConditionsCompatible: false))

        // Verify BoundedReasoningEvaluator blocks each invalid authority via Rule A8 and permits only validAuth
        let specFreqs = [1_500.0, 3_000.0, 6_000.0, 9_000.0]
        let specLosses = [2.0, 4.0, 6.0, 8.0]
        let spectrumPts = try zip(specFreqs, specLosses).map { f, l in
            try AttenuationPoint(
                frequencyHz: f,
                transmittedAmplitude: 1.0,
                receivedAmplitude: pow(10.0, -l / 20.0),
                insertionLossDB: l,
                snrDB: 26.0,
                qualityOutcome: .pass
            )
        }
        let profile = LiquidProfile(
            profileID: "H2O_DIST",
            liquidLabel: "Water",
            geometryCondition: "FIXED_JIG_V1",
            couplingMode: "DIRECT_CONTACT",
            featureDistributions: [
                "resonance_frequency_hz": GaussianFeatureDistribution(mean: 12_300.0, standardDeviation: 150.0, weight: 0.12, critical: false, minimumSimilarity: 0.60),
                "peak_frequency_hz": GaussianFeatureDistribution(mean: 12_345.0, standardDeviation: 150.0, weight: 0.10, critical: false, minimumSimilarity: 0.60),
                "normalized_amplitude": GaussianFeatureDistribution(mean: 0.500, standardDeviation: 0.03, weight: 0.12, critical: true, minimumSimilarity: 0.70),
                "insertion_loss_db": GaussianFeatureDistribution(mean: 6.0206, standardDeviation: 0.25, weight: 0.10, critical: false, minimumSimilarity: 0.60),
                "time_of_flight_seconds": GaussianFeatureDistribution(mean: 0.0012345, standardDeviation: 0.000010, weight: 0.15, critical: true, minimumSimilarity: 0.75),
                "waveform_shape_score": GaussianFeatureDistribution(mean: 0.980, standardDeviation: 0.02, weight: 0.13, critical: true, minimumSimilarity: 0.85),
                "thermal_time_constant_seconds": GaussianFeatureDistribution(mean: 1.2345, standardDeviation: 0.05, weight: 0.08, critical: false, minimumSimilarity: 0.60)
            ],
            attenuationSpectrum: SpectrumDistribution(
                frequenciesHz: specFreqs,
                means: specLosses,
                standardDeviations: [0.25, 0.25, 0.25, 0.25],
                weight: 0.20,
                critical: true,
                minimumSimilarity: 0.80
            )
        )
        let bLib = LiquidProfileLibrary(libraryID: "B4_LIB", libraryVersion: "1.0.0", profiles: [profile])
        let reading = LiquidReading(
            readingID: "B4_AUTH_READ",
            temperatureC: 20.0,
            secondaryTemperatureC: 20.0,
            temperatureAnchorStable: true,
            resonanceFrequencyHz: 12_300.0,
            peakFrequencyHz: 12_345.0,
            transmittedAmplitude: 1.0,
            receivedAmplitude: 0.500,
            normalizedAmplitude: 0.500,
            insertionLossDB: 6.0206,
            attenuationSpectrum: spectrumPts,
            timeOfFlightSeconds: 0.0012345,
            waveformShapeScore: 0.980,
            thermalResponse: ThermalResponseFingerprint(thermalTimeConstantSeconds: 1.2345),
            geometryCondition: "FIXED_JIG_V1",
            couplingMode: "DIRECT_CONTACT",
            snrDB: 26.0,
            clippingFraction: 0.0
        )
        let decision = LiquidLibraryComparator.evaluateSingleReading(reading: reading, library: bLib, mode: .quickScan1)
        XCTAssertEqual(decision.disposition, .identified)

        let passAssess = BoundedReasoningEvaluator.evaluate(
            decision: decision,
            library: bLib,
            dualChannel: DualChannelEvidenceContext(decisionReferenceAuthority: validAuth)
        )
        XCTAssertEqual(passAssess.interpretationState, .identified)

        for badAuth in [wrongEntryAuth, provStatusAuth, revokedAuth, staleVersionAuth, badCondAuth] {
            let blockedAssess = BoundedReasoningEvaluator.evaluate(
                decision: decision,
                library: bLib,
                dualChannel: DualChannelEvidenceContext(decisionReferenceAuthority: badAuth)
            )
            XCTAssertEqual(blockedAssess.interpretationState, .insufficientEvidence)
            XCTAssertEqual(blockedAssess.triggeredAbstentionRule, .ruleA8UnvalidatedSourceBlock)
        }
    }

    // MARK: - B5 Tests: Frozen Milk Holdout Exclusion Policy (LA_B5_MILK_HOLDOUT_V1)

    func testB5_1_FrozenMilkHoldoutPolicyReproducesExactSHA256And13IDs() {
        XCTAssertEqual(CanonicalReferenceRegistry.milkHoldoutExclusionSetID, "LA_B5_MILK_HOLDOUT_V1")
        XCTAssertEqual(CanonicalReferenceRegistry.milkHoldoutPolicyVersion, "1.0.0")
        XCTAssertEqual(CanonicalReferenceRegistry.milkHoldoutRejectionCode, "HOLDOUT_MILK_EXCLUDED_FROM_TRAINING")
        XCTAssertEqual(CanonicalReferenceRegistry.frozenMilkHoldoutIDsV1.count, 13)
        XCTAssertEqual(
            CanonicalReferenceRegistry.frozenMilkHoldoutIDsV1,
            [
                "BUTTERMILK_KEFIR",
                "CREAM_HALF_HALF",
                "CREAM_HEAVY",
                "MILK",
                "MILK_2PCT",
                "MILK_ALMOND",
                "MILK_COCONUT",
                "MILK_DAIRY",
                "MILK_OAT",
                "MILK_SKIM",
                "MILK_SOY",
                "MILK_WHOLE",
                "WHOLE_MILK"
            ]
        )
        let recomputedDigest = CanonicalReferenceRegistry.computeMilkHoldoutPolicySHA256()
        XCTAssertEqual(recomputedDigest, "09b585c066f689cb2dbfd2d1b26d0a7a79a410a6b2cc42c59bfddb725d7a3261")
        XCTAssertEqual(recomputedDigest, CanonicalReferenceRegistry.expectedMilkHoldoutPolicySHA256)

        for target in CanonicalReferenceRegistry.frozenMilkHoldoutIDsV1 {
            let res = CanonicalReferenceRegistry.checkMilkHoldout(rawID: target)
            XCTAssertTrue(res.isExcluded, "Expected \(target) to be excluded")
            XCTAssertTrue(res.isInFrozenV1List)
            XCTAssertFalse(res.triggeredSecondaryGuard)
            XCTAssertEqual(res.reasonCode, "HOLDOUT_MILK_EXCLUDED_FROM_TRAINING")
        }

        // Refinement 1: secondary prefix/family guard blocks uncatalogued dairy items without mutating frozen v1.0.0 list
        let sec = CanonicalReferenceRegistry.checkMilkHoldout(rawID: "MILK_EXPERIMENTAL_99", familyID: "DAIRY_AND_EMULSIONS")
        XCTAssertTrue(sec.isExcluded)
        XCTAssertFalse(sec.isInFrozenV1List)
        XCTAssertTrue(sec.triggeredSecondaryGuard)
        XCTAssertEqual(sec.reasonCode, "HOLDOUT_MILK_EXCLUDED_FROM_TRAINING")
        XCTAssertEqual(CanonicalReferenceRegistry.computeMilkHoldoutPolicySHA256(), CanonicalReferenceRegistry.expectedMilkHoldoutPolicySHA256)

        XCTAssertFalse(CanonicalReferenceRegistry.isMilkHoldoutExcluded(rawID: "H2O_DIST"))
        XCTAssertFalse(CanonicalReferenceRegistry.isMilkHoldoutExcluded(rawID: "EMPTY_CONTAINER"))
    }

    @MainActor
    func testB5_2_AllTrainingCoordinatorAndStoreBAPIsRejectMilkBeforePersistence() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LA_B5_2_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let histURL = tempDir.appendingPathComponent("history.json")
        let protoURL = tempDir.appendingPathComponent("protos.json")
        let compDir = tempDir.appendingPathComponent("compiler", isDirectory: true)
        let histStore = ConsumerHistoryStore(fileURL: histURL)
        let protoStore = CalibratedPrototypeStore(fileURL: protoURL)
        let compStore = AcousticCompilerStore(directoryURL: compDir, preloadBundledSignatures: false)

        let geom = GeometryTestCondition.stationary15InBaseline.rawValue
        let feats = ExtractedConsumerFeatures(
            activeSNRDB: 28.0, peakDBFS: -18.0, clippedSamples: 0,
            dominantPeakHz: 2_320.0, spectralCentroidHz: 3_150.0,
            midToHighBandDB: 2.0, decaySlopeDBPerSec: 710.0
        )
        let baseDate = Date(timeIntervalSince1970: 1_766_000_000)
        let scanItem = ConsumerScanItem(
            scannedAt: baseDate,
            scanSequenceNumber: 1,
            batchRunID: "B5_TRAIN_RUN",
            geometryCondition: geom,
            gateDecision: "LSL_UNKNOWN",
            status: .unmatchedSignature,
            title: "Unknown / Not in Active Library",
            formulaDisplay: "UNKNOWN",
            statusBadgeText: "Unknown",
            confidencePercent: nil,
            scientificNote: "Scan observation",
            constituents: [],
            tuneProfile: ReferenceLiquidProfile.provisionalLibrary[0].tuneProfile,
            measuredPeakHz: 2_320.0,
            measuredCentroidHz: 3_150.0,
            measuredDecayDBPerSec: 710.0,
            measuredFeatures: feats,
            rawWavSHA256: String(repeating: "a", count: 64)
        )
        histStore.saveAll([scanItem])
        let waterProto = CalibratedAcousticPrototype(
            createdAt: baseDate,
            targetID: "H2O_DIST",
            features: feats,
            geometryCondition: geom,
            rawWavSHA256: String(repeating: "b", count: 64)
        )
        try protoStore.upsertBaselineVerified(waterProto)

        let histBytesBefore = try Data(contentsOf: histURL)
        let protoBytesBefore = try Data(contentsOf: protoURL)

        let logger = AuditLogger(logFileURL: tempDir.appendingPathComponent("audit.jsonl"))
        let machine = AcquisitionStateMachine(auditLogger: logger)
        let acq = AcquisitionCoordinator(stateMachine: machine, auditLogger: logger)
        let coord = ConsumerScanCoordinator(
            researchCoordinator: acq,
            classifier: OnDeviceAcousticClassifier(),
            historyStore: histStore,
            prototypeStore: protoStore,
            compilerStore: compStore
        )

        let enrollment = SignatureEnrollmentService(store: compStore, policy: .frozen)
        for milkTarget in ["MILK_WHOLE", "MILK_DAIRY", "WHOLE_MILK", "MILK_2PCT", "CREAM_HEAVY"] {
            let milkProto = CalibratedAcousticPrototype(targetID: milkTarget, features: feats, geometryCondition: geom)
            XCTAssertThrowsError(try protoStore.upsertBaselineVerified(milkProto)) { err in
                XCTAssertTrue(err.localizedDescription.contains("HOLDOUT_MILK_EXCLUDED_FROM_TRAINING"))
            }
            XCTAssertThrowsError(try coord.teachCalibratedBatchBaselineVerified(items: [scanItem], targetID: milkTarget)) { err in
                XCTAssertTrue(err.localizedDescription.contains("HOLDOUT_MILK_EXCLUDED_FROM_TRAINING"))
            }
            XCTAssertThrowsError(try coord.commitPlacementAwarePairVerified(targetID: milkTarget, displayName: "Milk", placementItems: ["P1": [scanItem]])) { err in
                XCTAssertTrue(err.localizedDescription.contains("HOLDOUT_MILK_EXCLUDED_FROM_TRAINING"))
            }
            coord.teachCalibratedStandard(from: scanItem, targetID: milkTarget)
            XCTAssertTrue(coord.consumerAlertMessage?.contains("HOLDOUT_MILK_EXCLUDED_FROM_TRAINING") ?? false)

            let compileRes = coord.enrollAndCompileScans(
                items: [scanItem],
                chemicalRecordID: milkTarget,
                vesselType: "Glass",
                fillVolumeML: 100.0,
                temperatureC: 20.0,
                placementID: "P1"
            )
            XCTAssertNil(compileRes.signature)
            XCTAssertTrue(compileRes.errorMessage?.contains("HOLDOUT_MILK_EXCLUDED_FROM_TRAINING") ?? false)

            XCTAssertThrowsError(try enrollment.beginEnrollment(chemicalRecordID: milkTarget, context: coord.currentAcquisitionContext())) { err in
                XCTAssertTrue(err.localizedDescription.contains("HOLDOUT_MILK_EXCLUDED_FROM_TRAINING"))
            }
        }

        // Persistent Store B & History remain byte-for-byte unchanged
        XCTAssertEqual(coord.calibratedPrototypes, [waterProto])
        XCTAssertEqual(try Data(contentsOf: protoURL), protoBytesBefore)
        XCTAssertEqual(try Data(contentsOf: histURL), histBytesBefore)
    }

    @MainActor
    func testB5_3_LegacyStoreBMilkEntryCannotDeployAndHistoryPreservedReadOnly() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LA_B5_3_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let histURL = tempDir.appendingPathComponent("history.json")
        let protoURL = tempDir.appendingPathComponent("protos.json")
        let histStore = ConsumerHistoryStore(fileURL: histURL)
        let protoStore = CalibratedPrototypeStore(fileURL: protoURL)

        let geom = GeometryTestCondition.stationary15InBaseline.rawValue
        let feats = ExtractedConsumerFeatures(
            activeSNRDB: 28.0, peakDBFS: -18.0, clippedSamples: 0,
            dominantPeakHz: 2_301.1, spectralCentroidHz: 3_154.0,
            midToHighBandDB: 5.4, decaySlopeDBPerSec: 1_269.0
        )
        let legacyMilkScan = ConsumerScanItem(
            scannedAt: Date(timeIntervalSince1970: 1_765_600_000),
            scanSequenceNumber: 6,
            batchRunID: "LEGACY_MILK_SCAN",
            geometryCondition: geom,
            gateDecision: "LSL_UNKNOWN",
            status: .unmatchedSignature,
            title: "Unknown / Not in Active Library",
            formulaDisplay: "UNKNOWN",
            statusBadgeText: "Historical Milk Observation",
            confidencePercent: nil,
            scientificNote: "Preserved physical milk scan.",
            constituents: [],
            tuneProfile: ReferenceLiquidProfile.provisionalLibrary[0].tuneProfile,
            measuredPeakHz: 2_301.1,
            measuredCentroidHz: 3_154.0,
            measuredDecayDBPerSec: 1_269.0,
            measuredFeatures: feats,
            rawWavSHA256: String(repeating: "c", count: 64)
        )
        histStore.saveAll([legacyMilkScan])

        // Simulate a legacy MILK_WHOLE prototype pre-existing on disk alongside a valid validation report
        let legacyMilkProto = CalibratedAcousticPrototype(
            targetID: "MILK_WHOLE",
            features: feats,
            geometryCondition: geom,
            sourceBatchRunID: "LEGACY_MILK_BATCH",
            steadyStateSweepCount: 12,
            rawWavSHA256: String(repeating: "d", count: 64),
            captureID: UUID(),
            measurementSessionID: "SES_MILK_TRAIN",
            physicalSampleID: "PHY_MILK_TRAIN",
            containerID: "CUP_100ML",
            acousticValidationReport: B2AcousticValidationEvidence(
                isIndependentlyValidated: true,
                trainingCaptureIDs: [UUID()],
                trainingRawWavSHA256s: [String(repeating: "d", count: 64)],
                trainingSessionIDs: ["SES_MILK_TRAIN"],
                trainingPhysicalSampleIDs: ["PHY_MILK_TRAIN"],
                heldOutValidationCaptureIDs: [UUID()],
                heldOutValidationRawWavSHA256s: [String(repeating: "e", count: 64)],
                heldOutValidationSessionIDs: ["SES_MILK_VAL"],
                heldOutValidationPhysicalSampleIDs: ["PHY_MILK_VAL"],
                negativeControlPassed: true,
                validatedAt: Date()
            )
        )
        try protoStore.saveAllVerified([legacyMilkProto])

        let built = LSLSignatureLibraryEvaluator.buildLocalVesselLibrary(
            geometryCondition: geom,
            prototypes: protoStore.loadAll(),
            minSamplesPerClass: 2
        )
        XCTAssertTrue(built.activeDeployableEntries.isEmpty)
        XCTAssertTrue(built.entries.isEmpty)

        // Even a direct LSLLibraryEntry constructed with validationStatus == .validatedDeployable for MILK_WHOLE must refuse deployment
        let cfg = built.acquisitionConfig
        let model = LSLClassDistributionModel(
            featureNames: ["spectral_centroid_hz"],
            requiredFeatureNames: ["spectral_centroid_hz"],
            optionalFeatureNames: [],
            featureExtractionVersion: cfg.featureExtractorVersion,
            missingValuePolicy: LSLClassDistributionModel.defaultMissingValuePolicy,
            meanVector: [3_154.0],
            invCovMatrix: [[0.01]],
            withinClassDispersion: 0.5,
            matchThreshold: 1.35,
            ambiguousThreshold: 1.95,
            minMarginOverRunnerUp: 0.22,
            trainingSampleCount: 12,
            trainingBatchCount: 2
        )
        let directMilkEntry = LSLLibraryEntry(
            entryID: "MILK_WHOLE",
            displayName: "Whole Milk",
            familyID: "DAIRY_AND_EMULSIONS",
            knownReferenceDescription: LSLKnownReferenceDescription(typicalFormula: "Emulsion", typicalConstituents: [], nominalConcentrationNote: "Dairy"),
            acquisitionConfigID: cfg.configID,
            validationStatus: .validatedDeployable,
            verifiedSampleRefs: [
                LSLVerifiedSampleRef(sampleID: "M1", batchID: "B1", sessionID: "S1", containerID: "C1", rawWavSHA256: String(repeating: "a", count: 64)),
                LSLVerifiedSampleRef(sampleID: "M2", batchID: "B2", sessionID: "S2", containerID: "C1", rawWavSHA256: String(repeating: "b", count: 64))
            ],
            distributionModel: model
        )
        XCTAssertFalse(directMilkEntry.isDeployable(forConfigID: cfg.configID))

        // Historical Milk record stays preserved read-only
        let logger = AuditLogger(logFileURL: tempDir.appendingPathComponent("audit.jsonl"))
        let coord = ConsumerScanCoordinator(
            researchCoordinator: AcquisitionCoordinator(stateMachine: AcquisitionStateMachine(auditLogger: logger), auditLogger: logger),
            classifier: OnDeviceAcousticClassifier(),
            historyStore: histStore,
            prototypeStore: protoStore
        )
        XCTAssertEqual(coord.history, [legacyMilkScan])
    }

    func testB5_4_CompilerValidationBlocksPreExistingPendingMilkSignature() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("LA_B5_4_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let compStore = AcousticCompilerStore(directoryURL: tempDir, preloadBundledSignatures: false)
        let enrollment = SignatureEnrollmentService(store: compStore, policy: .frozen)

        let stats = FeatureStatistics(
            mean: [Double?](repeating: 2_300.0, count: AcousticFeatureVector.dimensionCount),
            standardDeviation: [Double?](repeating: 25.0, count: AcousticFeatureVector.dimensionCount),
            median: [Double?](repeating: 2_300.0, count: AcousticFeatureVector.dimensionCount),
            minimum: [Double?](repeating: 2_250.0, count: AcousticFeatureVector.dimensionCount),
            maximum: [Double?](repeating: 2_350.0, count: AcousticFeatureVector.dimensionCount),
            validCounts: [Int](repeating: 10, count: AcousticFeatureVector.dimensionCount),
            featureWeights: [Double](repeating: 1.0, count: AcousticFeatureVector.dimensionCount),
            varianceFloors: AcousticFeatureVector.defaultVarianceFloors
        )
        let pendingMilkSig = AcousticSignature(
            chemicalRecordID: "MILK_WHOLE",
            displayLabel: "Milk",
            statistics: stats,
            supportedDeviceModels: ["iPhone"],
            supportedVesselTypes: ["Cup"],
            supportedCouplingModes: ["AIRBORNE"],
            excitationProtocolID: "SIG_ESS_v1",
            trainingAcquisitionIDs: [UUID()],
            trainingSampleCount: 10,
            status: .validationPending,
            isActive: false
        )
        try compStore.saveSignature(pendingMilkSig)

        XCTAssertThrowsError(
            try enrollment.validateAndActivate(
                signatureID: pendingMilkSig.id,
                heldOutTargetScans: [],
                negativeControlScans: []
            )
        ) { err in
            XCTAssertTrue(err.localizedDescription.contains("HOLDOUT_MILK_EXCLUDED_FROM_TRAINING"))
        }
        XCTAssertEqual(compStore.signature(id: pendingMilkSig.id)?.isActive, false)
    }

    func testB5_5_BlindUnknownInferenceHasZeroMilkNameShortcuts() throws {
        let cfg = LSLAcquisitionConfig(
            configID: "B5_BLIND_CFG",
            hardwareDomain: "IPHONE_NATIVE",
            couplingMode: "AIRBORNE_MODE_A",
            containerSpec: "CUP_100ML",
            geometryBounds: "FIXED",
            preprocessingVersion: "PREP-1.0",
            featureExtractorVersion: "FEAT-1.0"
        )
        let featureNames = ["spectral_centroid_hz", "log_decay_db_per_s"]
        let waterModel = LSLClassDistributionModel(
            featureNames: featureNames,
            requiredFeatureNames: featureNames,
            optionalFeatureNames: [],
            featureExtractionVersion: cfg.featureExtractorVersion,
            missingValuePolicy: LSLClassDistributionModel.defaultMissingValuePolicy,
            meanVector: [3_300.0, 2.8],
            invCovMatrix: [[1.0 / (80.0 * 80.0), 0.0], [0.0, 1.0 / (0.15 * 0.15)]],
            withinClassDispersion: 0.5,
            matchThreshold: 1.35,
            ambiguousThreshold: 1.95,
            minMarginOverRunnerUp: 0.22,
            trainingSampleCount: 12,
            trainingBatchCount: 2
        )
        let waterEntry = LSLLibraryEntry(
            entryID: "H2O_DIST",
            displayName: "Water",
            familyID: "AQUEOUS",
            knownReferenceDescription: LSLKnownReferenceDescription(typicalFormula: "H₂O", typicalConstituents: [], nominalConcentrationNote: "Distilled"),
            acquisitionConfigID: cfg.configID,
            validationStatus: .validatedDeployable,
            verifiedSampleRefs: [
                LSLVerifiedSampleRef(sampleID: "W1", batchID: "B1", sessionID: "S1", containerID: "C1", rawWavSHA256: String(repeating: "a", count: 64)),
                LSLVerifiedSampleRef(sampleID: "W2", batchID: "B2", sessionID: "S2", containerID: "C1", rawWavSHA256: String(repeating: "b", count: 64))
            ],
            distributionModel: waterModel
        )
        let lib = LSLLibrarySignatureLibraryAliasHelper.makeLib(cfg: cfg, entries: [waterEntry])

        // 1. Acoustic vector outside H2O_DIST bounds returns UNKNOWN via distance math
        let oodMilk = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "MILK_WHOLE_CHALLENGE_OOD",
            scanConfig: cfg,
            features: ["spectral_centroid_hz": 2_400.0, "log_decay_db_per_s": 3.8],
            qcPassed: true,
            library: lib
        )
        XCTAssertEqual(oodMilk.identityResult.status, .unknown)

        // 2. Scan carrying "MILK_WHOLE" in scanID but physically matching H2O_DIST features still resolves via acoustic evidence
        // (proving zero label/name shortcutting during blind inference)
        let acousticWaterMatch = LSLSignatureLibraryEvaluator.evaluate(
            scanID: "MILK_WHOLE_BLIND_VECTOR_TEST",
            scanConfig: cfg,
            features: ["spectral_centroid_hz": 3_305.0, "log_decay_db_per_s": 2.81],
            qcPassed: true,
            library: lib
        )
        XCTAssertEqual(acousticWaterMatch.identityResult.status, .match)
        XCTAssertEqual(acousticWaterMatch.identityResult.matchedEntryID, "H2O_DIST")
    }

    // MARK: - Short-Recording Guard Regression Tests (C1–C10)

    private func makeCleanToneBuffer(
        totalSamples: Int,
        preRollFrames: Int = 7_200,
        toneHz: Double = 2_650.0,
        sampleRateHz: Double = 48_000.0,
        amplitude: Float = 0.25
    ) -> [Float] {
        var buf = [Float](repeating: 0.0, count: totalSamples)
        for i in 0..<totalSamples {
            if i >= preRollFrames {
                let t = Double(i - preRollFrames) / sampleRateHz
                let env = Float(exp(-12.0 * t))
                buf[i] = amplitude * env * Float(sin(2.0 * Double.pi * toneHz * t))
            } else {
                // Low-level deterministic dither (~ -85 dBFS) so pre-roll has a finite noise floor
                buf[i] = (i % 2 == 0) ? 5e-5 : -5e-5
            }
        }
        return buf
    }

    func testShortGuard_C1ToC5_EmptyAndShortBoundariesFailClosedWithoutSyntheticPeak() {
        let classifier = OnDeviceAcousticClassifier()
        let geom = GeometryTestCondition.stationary15InBaseline.rawValue

        // C1: Empty buffer (0 samples)
        let c1Feat = classifier.extractFeatures(samples: [], inverseFilter: nil, sampleRateHz: 48_000.0, preRollFrames: 7_200, activeFrames: 9_600)
        XCTAssertFalse(c1Feat.hasValidAcousticMeasurement)
        XCTAssertEqual(c1Feat.invalidMeasurementReason, "EMPTY_RECORDING")
        XCTAssertEqual(c1Feat.dominantPeakHz, 0.0)
        let c1Res = classifier.classifySamples(samples: [], inverseFilter: nil, geometryCondition: geom, calibratedPrototypes: [], inferenceModeOverride: .signatureLibraryStrict)
        XCTAssertEqual(c1Res.status, .unclearScan)
        XCTAssertEqual(c1Res.gateDecision, "REJECTED_SIGNAL_QUALITY")
        XCTAssertTrue(c1Res.rejectionReason?.hasPrefix("EMPTY_RECORDING") ?? false)

        // C2 (1 & 64 samples), C3 (7_200 exact preRoll), C4 (7_201 preRoll + 1), C5 (11_999 sub-threshold)
        for count in [1, 64, 7_200, 7_201, 11_999] {
            let tone = makeCleanToneBuffer(totalSamples: count, preRollFrames: 7_200)
            let feat = classifier.extractFeatures(samples: tone, inverseFilter: nil, sampleRateHz: 48_000.0, preRollFrames: 7_200, activeFrames: 9_600)
            XCTAssertFalse(feat.hasValidAcousticMeasurement, "Expected failure for count=\(count)")
            XCTAssertEqual(feat.invalidMeasurementReason, "INSUFFICIENT_CAPTURE_FRAMES", "count=\(count)")
            XCTAssertEqual(feat.dominantPeakHz, 0.0, "C4 must not emit synthetic 2,220 Hz fallback (count=\(count))")
            XCTAssertNotEqual(feat.dominantPeakHz, 2_220.0, "count=\(count)")

            let scanRes = classifier.classifySamples(
                samples: tone,
                inverseFilter: nil,
                sampleRateHz: 48_000.0,
                preRollFrames: 7_200,
                activeFrames: 9_600,
                geometryCondition: geom,
                calibratedPrototypes: [],
                inferenceModeOverride: .signatureLibraryStrict
            )
            XCTAssertEqual(scanRes.status, .unclearScan)
            XCTAssertEqual(scanRes.gateDecision, "REJECTED_SIGNAL_QUALITY")
            XCTAssertTrue(scanRes.rejectionReason?.hasPrefix("INSUFFICIENT_CAPTURE_FRAMES") ?? false)
            XCTAssertFalse(scanRes.measuredFeatures?.hasValidAcousticMeasurement ?? true)
        }
    }

    func testShortGuard_C6aAndC6b_ExactThresholdSeparatesFrameGateFromSignalQuality() {
        let classifier = OnDeviceAcousticClassifier()
        let geom = GeometryTestCondition.stationary15InBaseline.rawValue

        // C6a: Exact 12_000-sample threshold + valid clean 2,650 Hz tone -> valid finite features
        let valid12k = makeCleanToneBuffer(totalSamples: 12_000, preRollFrames: 7_200, toneHz: 2_650.0, amplitude: 0.25)
        let f6a = classifier.extractFeatures(samples: valid12k, inverseFilter: nil, sampleRateHz: 48_000.0, preRollFrames: 7_200, activeFrames: 9_600)
        XCTAssertTrue(f6a.hasValidAcousticMeasurement)
        XCTAssertNil(f6a.invalidMeasurementReason)
        XCTAssertTrue(f6a.spectralCentroidHz.isFinite && f6a.spectralCentroidHz > 0.0)
        XCTAssertTrue(f6a.dominantPeakHz.isFinite)
        XCTAssertEqual(f6a.dominantPeakHz, 2_650.0, accuracy: 40.0)
        XCTAssertTrue(f6a.decaySlopeDBPerSec.isFinite && f6a.decaySlopeDBPerSec > 0.0)
        XCTAssertTrue(f6a.peakDBFS.isFinite)
        XCTAssertTrue(f6a.activeSNRDB.isFinite && f6a.activeSNRDB > 20.0)
        XCTAssertNotEqual(f6a.featureVectorChecksum, "00000000")

        // C6b: Exact 12_000-sample threshold + poor signal quality (digital silence & excess clipping)
        // Must clear the frame-count check cleanly yet STILL reject on signal quality (never INSUFFICIENT_CAPTURE_FRAMES)
        let silent12k = [Float](repeating: 0.0, count: 12_000)
        let f6bSilent = classifier.extractFeatures(samples: silent12k, inverseFilter: nil, sampleRateHz: 48_000.0, preRollFrames: 7_200, activeFrames: 9_600)
        XCTAssertNil(f6bSilent.invalidMeasurementReason)
        let r6bSilent = classifier.classifySamples(
            samples: silent12k,
            inverseFilter: nil,
            sampleRateHz: 48_000.0,
            preRollFrames: 7_200,
            activeFrames: 9_600,
            geometryCondition: geom,
            calibratedPrototypes: [],
            inferenceModeOverride: .signatureLibraryStrict
        )
        XCTAssertEqual(r6bSilent.status, .unclearScan)
        XCTAssertEqual(r6bSilent.gateDecision, "REJECTED_SIGNAL_QUALITY")
        XCTAssertFalse(r6bSilent.rejectionReason?.contains("INSUFFICIENT_CAPTURE_FRAMES") ?? true)
        XCTAssertTrue(r6bSilent.rejectionReason?.hasPrefix("LOW_ACTIVE_SNR") ?? false)

        let clipped12k = makeCleanToneBuffer(totalSamples: 12_000, preRollFrames: 7_200, toneHz: 2_650.0, amplitude: 1.0)
        let r6bClipped = classifier.classifySamples(
            samples: clipped12k,
            inverseFilter: nil,
            sampleRateHz: 48_000.0,
            preRollFrames: 7_200,
            activeFrames: 9_600,
            geometryCondition: geom,
            calibratedPrototypes: [],
            inferenceModeOverride: .signatureLibraryStrict
        )
        XCTAssertEqual(r6bClipped.status, .unclearScan)
        XCTAssertEqual(r6bClipped.gateDecision, "REJECTED_SIGNAL_QUALITY")
        XCTAssertTrue(r6bClipped.rejectionReason?.hasPrefix("ADC_CLIPPING") ?? false)
    }

    func testShortGuard_C7ToC9_ValidDeconvAndNegativeConfigAndOverflowAndBadRateAndNonFinite() {
        let classifier = OnDeviceAcousticClassifier()
        let geom = GeometryTestCondition.stationary15InBaseline.rawValue
        let valid24k = makeCleanToneBuffer(totalSamples: 24_000, preRollFrames: 7_200, toneHz: 2_650.0, amplitude: 0.25)

        // C7: Normal 24_000-sample direct + deconvolution path extraction remains valid
        let f7Direct = classifier.extractFeatures(samples: valid24k, inverseFilter: nil, sampleRateHz: 48_000.0, preRollFrames: 7_200, activeFrames: 9_600)
        XCTAssertTrue(f7Direct.hasValidAcousticMeasurement)
        XCTAssertNil(f7Direct.invalidMeasurementReason)
        XCTAssertEqual(f7Direct.dominantPeakHz, 2_650.0, accuracy: 40.0)

        let synthInv = [Float](repeating: 0.01, count: 600)
        let f7Deconv = classifier.extractFeatures(samples: valid24k, inverseFilter: synthInv, sampleRateHz: 48_000.0, preRollFrames: 7_200, activeFrames: 9_600)
        XCTAssertTrue(f7Deconv.hasValidAcousticMeasurement)
        XCTAssertNil(f7Deconv.invalidMeasurementReason)

        // C8a: Negative preRollFrames (-100) with BOTH short and normal 24_000 buffers -> immediate INVALID_FRAME_CONFIGURATION (never clamped to 0)
        for buf in [makeCleanToneBuffer(totalSamples: 100, preRollFrames: 0), valid24k] {
            let f8a = classifier.extractFeatures(samples: buf, inverseFilter: nil, sampleRateHz: 48_000.0, preRollFrames: -100, activeFrames: 9_600)
            XCTAssertFalse(f8a.hasValidAcousticMeasurement)
            XCTAssertEqual(f8a.invalidMeasurementReason, "INVALID_FRAME_CONFIGURATION")
            let r8a = classifier.classifySamples(
                samples: buf,
                inverseFilter: nil,
                sampleRateHz: 48_000.0,
                preRollFrames: -100,
                activeFrames: 9_600,
                geometryCondition: geom,
                calibratedPrototypes: [],
                inferenceModeOverride: .signatureLibraryStrict
            )
            XCTAssertEqual(r8a.status, .unclearScan)
            XCTAssertEqual(r8a.gateDecision, "REJECTED_SIGNAL_QUALITY")
            XCTAssertTrue(r8a.rejectionReason?.hasPrefix("INVALID_FRAME_CONFIGURATION") ?? false)
        }

        // C8b: Non-positive activeFrames (0 and -50) -> immediate INVALID_FRAME_CONFIGURATION
        for badActive in [0, -50] {
            let f8b = classifier.extractFeatures(samples: valid24k, inverseFilter: nil, sampleRateHz: 48_000.0, preRollFrames: 7_200, activeFrames: badActive)
            XCTAssertFalse(f8b.hasValidAcousticMeasurement)
            XCTAssertEqual(f8b.invalidMeasurementReason, "INVALID_FRAME_CONFIGURATION")
        }

        // C8c: Arithmetic overflow (Int.max - 10, 9_600) and (7_200, Int.max) -> immediate FRAME_BOUNDARY_OVERFLOW without wrapping
        for (pre, act) in [(Int.max - 10, 9_600), (7_200, Int.max)] {
            let f8c = classifier.extractFeatures(samples: valid24k, inverseFilter: nil, sampleRateHz: 48_000.0, preRollFrames: pre, activeFrames: act)
            XCTAssertFalse(f8c.hasValidAcousticMeasurement)
            XCTAssertEqual(f8c.invalidMeasurementReason, "FRAME_BOUNDARY_OVERFLOW")
            let r8c = classifier.classifySamples(
                samples: valid24k,
                inverseFilter: nil,
                sampleRateHz: 48_000.0,
                preRollFrames: pre,
                activeFrames: act,
                geometryCondition: geom,
                calibratedPrototypes: [],
                inferenceModeOverride: .signatureLibraryStrict
            )
            XCTAssertEqual(r8c.status, .unclearScan)
            XCTAssertEqual(r8c.gateDecision, "REJECTED_SIGNAL_QUALITY")
            XCTAssertTrue(r8c.rejectionReason?.hasPrefix("FRAME_BOUNDARY_OVERFLOW") ?? false)
        }

        // C9: Invalid sample rates & non-finite samples fail closed cleanly
        for badRate in [0.0, -48_000.0, Double.nan, Double.infinity] {
            let f9Rate = classifier.extractFeatures(samples: valid24k, inverseFilter: nil, sampleRateHz: badRate, preRollFrames: 7_200, activeFrames: 9_600)
            XCTAssertFalse(f9Rate.hasValidAcousticMeasurement)
            XCTAssertEqual(f9Rate.invalidMeasurementReason, "INVALID_SAMPLE_RATE")
        }

        var nanBuf = valid24k
        nanBuf[8_000] = Float.nan
        let f9NaN = classifier.extractFeatures(samples: nanBuf, inverseFilter: nil, sampleRateHz: 48_000.0, preRollFrames: 7_200, activeFrames: 9_600)
        XCTAssertFalse(f9NaN.hasValidAcousticMeasurement)
        XCTAssertEqual(f9NaN.invalidMeasurementReason, "NON_FINITE_SAMPLES")

        var infBuf = valid24k
        infBuf[9_000] = Float.infinity
        let r9Inf = classifier.classifySamples(
            samples: infBuf,
            inverseFilter: nil,
            sampleRateHz: 48_000.0,
            preRollFrames: 7_200,
            activeFrames: 9_600,
            geometryCondition: geom,
            calibratedPrototypes: [],
            inferenceModeOverride: .signatureLibraryStrict
        )
        XCTAssertEqual(r9Inf.status, .unclearScan)
        XCTAssertEqual(r9Inf.gateDecision, "REJECTED_SIGNAL_QUALITY")
        XCTAssertTrue(r9Inf.rejectionReason?.hasPrefix("NON_FINITE_SAMPLES") ?? false)
    }

    func testShortGuard_C10_SerializationLegacyDecodingAndB1ToB5Parity() throws {
        let classifier = OnDeviceAcousticClassifier()
        let shortFeat = classifier.extractFeatures(
            samples: makeCleanToneBuffer(totalSamples: 7_200, preRollFrames: 7_200),
            inverseFilter: nil,
            sampleRateHz: 48_000.0,
            preRollFrames: 7_200,
            activeFrames: 9_600
        )
        XCTAssertFalse(shortFeat.hasValidAcousticMeasurement)
        XCTAssertEqual(shortFeat.invalidMeasurementReason, "INSUFFICIENT_CAPTURE_FRAMES")

        // Round-trip preserves invalidMeasurementReason and stays excluded from canonical map & aggregation
        let encoded = try JSONEncoder().encode(shortFeat)
        let decoded = try JSONDecoder().decode(ExtractedConsumerFeatures.self, from: encoded)
        XCTAssertFalse(decoded.hasValidAcousticMeasurement)
        XCTAssertEqual(decoded.invalidMeasurementReason, "INSUFFICIENT_CAPTURE_FRAMES")
        XCTAssertTrue(LSLSignatureLibraryEvaluator.canonicalFeatureMap(from: decoded).isEmpty)

        // Legacy JSON omitting invalidMeasurementReason must still decode cleanly (nil)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var legacyObj = obj
        legacyObj.removeValue(forKey: "invalidMeasurementReason")
        let legacyData = try JSONSerialization.data(withJSONObject: legacyObj)
        let legacyDecoded = try JSONDecoder().decode(ExtractedConsumerFeatures.self, from: legacyData)
        XCTAssertFalse(legacyDecoded.hasValidAcousticMeasurement)
        XCTAssertNil(legacyDecoded.invalidMeasurementReason)

        // B5 holdout digest remains invariant
        XCTAssertEqual(
            CanonicalReferenceRegistry.computeMilkHoldoutPolicySHA256(),
            CanonicalReferenceRegistry.expectedMilkHoldoutPolicySHA256
        )
    }
}

private enum LSLLibrarySignatureLibraryAliasHelper {
    static func makeLib(cfg: LSLAcquisitionConfig, entries: [LSLLibraryEntry]) -> LSLLiquidSignatureLibrary {
        LSLLiquidSignatureLibrary(
            libraryID: "B3_TEST_LIB",
            libraryVersion: "1.0.0",
            acquisitionConfig: cfg,
            entries: entries
        )
    }
}
