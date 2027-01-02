import CryptoKit
import Foundation
#if canImport(UIKit)
import UIKit
#endif

// LA-BUILD63-BRIDGE-MIGRATION-001 + LA-BUILD63-CATALOG-LINK-001
//
// Phase 1 & Build 63 Foundation:
//   1. LACatalogIdentityLinker: Reuses existing 3D molecular models, musical-note assignments (G4/E4/D4...),
//      and published scientific references strictly by canonical substance identity — NEVER manufacturing
//      chemical formulas or molecular notes for unknown personal liquids like "Chocolate MOO-MOO".
//   2. LAMultimodalExtractorBridge: Maps live ExtractedConsumerFeatures (24+ fields incl. secondaryPeaksHz,
//      spectralFlatness, activeSNRDB, dBFS, dB, dB/s, Hz, mm) & VisionFeatureVector / UIImage into
//      LAFullSignalAcousticSnapshot & LAVisualSignatureRecord with strict unit & availability integrity.
//   3. LALegacyLibraryMigrator: Atomic, idempotent, non-destructive one-time migration from legacy
//      my_liquid_library.json (LAUserLibraryEntry) into multimodal_liquid_library.json (LAMultimodalLiquidRecord),
//      preserving existing entries (e.g. Hydrogen peroxide 1659 Hz / 114.5 mm + WAV) as personal single-scan v1.

// MARK: - 1. Canonical Catalog Identity Linker (LA-BUILD63-CATALOG-LINK-001)

public struct LACatalogLinkResolution: Equatable, Sendable {
    public let isKnownCatalogIdentity: Bool
    public let canonicalSubstanceID: String?
    public let molecule3D: LAMolecule3DKind
    public let molecule3DLabel: String
    public let formulaDisplay: String?
    public let existingNoteDisplay: String?
    public let existingNoteFrequenciesHz: [Double]
    public let noteMappingProvenance: String?
    public let publishedScientificReference: LAPublishedScientificReference?
}

public enum LACatalogIdentityLinker {
    /// Resolves existing catalog assets strictly by canonical substance name/identity — NEVER by acoustic peak frequency.
    /// Unknown personal liquids (e.g. "Chocolate MOO-MOO") return `isKnownCatalogIdentity = false` with `nil` formula/note.
    public static func resolve(
        forDisplayName rawName: String,
        formulaHint: String? = nil,
        noteLibrary: LAExistingNoteLibraryLookup = LAExistingMolecularNoteLibraryAdapter()
    ) -> LACatalogLinkResolution {
        let cleanName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let mol = LAMolecule3DKind.resolve(title: cleanName, formula: formulaHint)
        let sciRef = LAScientificReferenceCatalog.lookup(forLiquidName: cleanName)

        guard mol != .unknown else {
            return LACatalogLinkResolution(
                isKnownCatalogIdentity: false,
                canonicalSubstanceID: nil,
                molecule3D: .unknown,
                molecule3DLabel: "Personal Representation (No Molecular Identity Assigned)",
                formulaDisplay: nil,
                existingNoteDisplay: nil,
                existingNoteFrequenciesHz: [],
                noteMappingProvenance: nil,
                publishedScientificReference: sciRef
            )
        }

        // Reuse existing note from read-only Molecular Note Library by canonical composition key only
        var noteDisplay: String? = nil
        var noteFreqs: [Double] = []
        var noteProv: String? = nil
        let lookupKeys: [String] = [
            mol.canonicalReferenceID,
            mol.rawValue,
            sciRef?.id ?? ""
        ].filter { !$0.isEmpty }

        for key in lookupKeys {
            if case .found(let desc) = noteLibrary.lookupNote(forCompositionKey: key) {
                noteDisplay = desc.displayNoteName
                noteFreqs = desc.baseFrequenciesHz
                noteProv = "Reused Existing Molecular Note Library (\(desc.noteLibraryVersion) • key: \(desc.compositionKey))"
                break
            }
        }

        return LACatalogLinkResolution(
            isKnownCatalogIdentity: true,
            canonicalSubstanceID: mol.canonicalReferenceID,
            molecule3D: mol,
            molecule3DLabel: "\(mol.displayName) (\(mol.rawValue)) — Reused Catalog 3D Model",
            formulaDisplay: mol.rawValue,
            existingNoteDisplay: noteDisplay,
            existingNoteFrequenciesHz: noteFreqs,
            noteMappingProvenance: noteProv,
            publishedScientificReference: sciRef
        )
    }

    /// Creates a catalog-linked `LAMultimodalLiquidRecord` that reuses existing 3D/note/scientific links when known
    /// and never manufactures molecular identities for unknown personal liquids like "Chocolate MOO-MOO".
    public static func createLinkedRecord(
        displayName: String,
        snapshots: [LAFullSignalAcousticSnapshot],
        visualReferences: [LAVisualSignatureRecord] = [],
        provenance: LALibraryProvenanceBadge = .personalUserLabeled,
        scientificValidation: LAScientificValidationSummary? = nil,
        isPrivateToUser: Bool = true
    ) -> LAMultimodalLiquidRecord {
        let link = resolve(forDisplayName: displayName)
        var record = LAMultimodalLiquidRecord.create(
            displayName: displayName,
            snapshots: snapshots,
            visualReferences: visualReferences,
            provenance: provenance,
            scientificValidation: scientificValidation,
            assignedMusicalNoteDisplay: link.existingNoteDisplay,
            assignedMusicalNoteMappingProvenance: link.noteMappingProvenance,
            isPrivateToUser: isPrivateToUser
        )
        record.molecular3DModelName = link.molecule3DLabel
        record.publishedScientificReference = link.publishedScientificReference
        record.personalRangeProfile.formulaHint = link.formulaDisplay
        record.personalRangeProfile.molecule3DRawValue = link.molecule3D.rawValue
        record.personalRangeProfile.assignedNoteDisplay = link.existingNoteDisplay
        record.personalRangeProfile.noteFrequenciesHz = link.existingNoteFrequenciesHz
        return record
    }
}

// MARK: - 2. Live Acoustic & Visual Extractor Bridge (MG01)

public enum LAMultimodalExtractorBridge {
    /// Maps live `ExtractedConsumerFeatures` + scan metadata into a full-signal `LAFullSignalAcousticSnapshot`,
    /// preserving all available acoustic bands, dBFS intensity, decay (dB/s), secondaryPeaksHz, spectralFlatness,
    /// activeSNRDB, raw WAV reference, and strict `Unavailable` handling for missing temperature/distance.
    public static func makeFullSignalSnapshot(
        from features: ExtractedConsumerFeatures,
        distanceMM: Double? = nil,
        liquidTempC: Double? = nil,
        temperatureStatus: LALiquidTemperatureStatus = .unavailable,
        wavFileName: String? = nil,
        rawWavSHA256: String? = nil,
        geometryNote: String = "Stationary Bench Geometry",
        capturedAt: Date = Date()
    ) -> LAFullSignalAcousticSnapshot {
        let bands = features.subBandShapeDB
        let lowDB: Double = bands.count >= 2 ? (bands[0] + bands[1]) * 0.5 : (bands.first ?? 0.0)
        let midDB: Double = bands.count >= 4 ? (bands[2] + bands[3]) * 0.5 : features.midToHighBandDB
        let highDB: Double = bands.count >= 6 ? (bands[4] + bands[5]) * 0.5 : features.highFreqBubbleScatterDB

        let validDist: Double? = (distanceMM != nil && distanceMM!.isFinite && distanceMM! > 0) ? distanceMM : nil
        let validTemp: Double? = (temperatureStatus != .unavailable && liquidTempC != nil && liquidTempC!.isFinite) ? liquidTempC : nil
        let resolvedTempStatus: LALiquidTemperatureStatus = (validTemp != nil) ? temperatureStatus : .unavailable

        let obs = LAAcousticFeatureObservation(
            dominantPeakHz: features.dominantPeakHz,
            spectralCentroidHz: features.spectralCentroidHz,
            decayDBPerSec: features.decaySlopeDBPerSec,
            highFreqScatterDB: features.highFreqBubbleScatterDB,
            subBandShapeDB: bands,
            acousticDistanceMM: validDist,
            liquidTempC: validTemp,
            temperatureStatus: resolvedTempStatus,
            rawWavSHA256: rawWavSHA256
        )

        return LAFullSignalAcousticSnapshot(
            capturedAt: capturedAt,
            observation: obs,
            peakAmplitudeDBFS: features.peakDBFS,
            rmsAmplitudeDBFS: features.activeRMSDBFS,
            lowerBandPowerDB: lowDB,
            midBandPowerDB: midDB,
            upperBandPowerDB: highDB,
            secondaryPeaksHz: features.secondaryPeaksHz,
            spectralFlatness: features.spectralFlatness.isFinite ? features.spectralFlatness : nil,
            activeSNRDB: features.activeSNRDB.isFinite ? features.activeSNRDB : nil,
            wavFileName: wavFileName,
            rawWavSHA256: rawWavSHA256,
            geometryNote: geometryNote
        )
    }

    /// Convenience bridge directly from a live `ConsumerScanItem` + auto acoustic distance/temp reading.
    public static func makeFullSignalSnapshot(
        from item: ConsumerScanItem,
        autoSensor: LAAcousticDistanceAndTempReading?,
        wavFileName: String? = nil
    ) -> LAFullSignalAcousticSnapshot {
        let distMM: Double? = (autoSensor?.distanceMM ?? 0) > 0 ? autoSensor?.distanceMM : nil
        let tempC: Double? = (autoSensor?.temperatureStatus != .unavailable) ? autoSensor?.estimatedLiquidTempC : nil
        let tempStatus: LALiquidTemperatureStatus = tempC != nil ? (autoSensor?.temperatureStatus ?? .unavailable) : .unavailable
        let geom = item.geometryCondition ?? "Stationary Bench Geometry"

        if let f = item.measuredFeatures {
            return makeFullSignalSnapshot(
                from: f,
                distanceMM: distMM,
                liquidTempC: tempC,
                temperatureStatus: tempStatus,
                wavFileName: wavFileName,
                rawWavSHA256: item.rawWavSHA256,
                geometryNote: geom,
                capturedAt: item.timestamp
            )
        }

        // Fallback if only top-level ConsumerScanItem scalars exist
        let obs = LAAcousticFeatureObservation(
            dominantPeakHz: item.measuredPeakHz,
            spectralCentroidHz: item.measuredCentroidHz,
            decayDBPerSec: item.measuredDecayDBPerSec,
            highFreqScatterDB: 0.0,
            subBandShapeDB: [],
            acousticDistanceMM: distMM,
            liquidTempC: tempC,
            temperatureStatus: tempStatus,
            rawWavSHA256: item.rawWavSHA256
        )
        return LAFullSignalAcousticSnapshot(
            capturedAt: item.timestamp,
            observation: obs,
            peakAmplitudeDBFS: -12.0,
            rmsAmplitudeDBFS: -24.0,
            lowerBandPowerDB: 0.0,
            midBandPowerDB: 0.0,
            upperBandPowerDB: 0.0,
            secondaryPeaksHz: [],
            spectralFlatness: nil,
            activeSNRDB: nil,
            wavFileName: wavFileName,
            rawWavSHA256: item.rawWavSHA256,
            geometryNote: geom
        )
    }

    /// Maps live `VisionFeatureVector` into a `LAVisualSignatureRecord` under KEEP/CORRECT/IGNORE rules.
    /// Strictly leaves `relativeTransmission` and `measuredRefractionIndexDelta` as `nil` (Unavailable).
    public static func makeVisualSignature(
        from vision: VisionFeatureVector,
        userConfirmedLabel: String? = nil,
        referenceImageFileName: String? = nil,
        referenceImageSHA256: String? = nil,
        associatedLiquidTempC: Double? = nil
    ) -> LAVisualSignatureRecord {
        let rgb = hsvToRGB(
            hueDegrees: vision.meanHueDegrees,
            saturation: vision.meanSaturationWB,
            value: vision.meanValueBrightness
        )
        let clarity: LAVisualClarityClass
        if vision.opticalTurbidity >= 0.65 || (vision.meanValueBrightness < 0.45 && vision.meanSaturationWB > 0.25) {
            clarity = .opaque
        } else if vision.opticalTurbidity >= 0.28 {
            clarity = .cloudy
        } else {
            clarity = .clear
        }
        let lightingReliable = vision.hasCameraFrame && vision.meanValueBrightness > 0.12 && vision.meanValueBrightness < 0.99
        return LAVisualSignatureRecord(
            rgbColor: LARGBColorStats(r: rgb.r, g: rgb.g, b: rgb.b, stdSpread: max(0.02, vision.opticalTurbidity * 0.12)),
            clarity: clarity,
            relativeTransmission: nil,
            relativeScattering: vision.opticalTurbidity.isFinite ? vision.opticalTurbidity : nil,
            measuredRefractionIndexDelta: nil,
            bubblesDetected: false,
            bubbleNotes: nil,
            surfaceFoamOrReflectionNote: String(format: "WB Sat %.2f • Turbidity %.2f (Background & glare excluded)", vision.meanSaturationWB, vision.opticalTurbidity),
            lightingAndExposureCondition: lightingReliable ? "Camera WB-Corrected Frame" : "Unreliable Exposure / No Frame",
            exposureReliabilityOK: lightingReliable,
            associatedLiquidTempC: associatedLiquidTempC,
            referenceImageFileName: referenceImageFileName,
            referenceImageSHA256: referenceImageSHA256,
            userConfirmedLabel: userConfirmedLabel
        )
    }

    #if canImport(UIKit)
    /// Extracts a `LAVisualSignatureRecord` directly from a captured central liquid ROI in a `UIImage`,
    /// ignoring outer background clutter (`IGNORE_FOR_IDENTIFICATION`) and preserving JPEG SHA-256 provenance.
    public static func makeVisualSignature(
        from image: UIImage,
        userConfirmedLabel: String?,
        store: LAMultimodalLibraryStore,
        associatedLiquidTempC: Double? = nil
    ) -> LAVisualSignatureRecord {
        let jpegData = image.jpegData(compressionQuality: 0.82)
        let sha = jpegData.map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() }
        let fileName: String? = jpegData.flatMap { data in
            store.saveVisualJPEGData(data, fileName: "vis_\(UUID().uuidString).jpg")
        }

        // Sample central 36% ROI (liquid body) to suppress background objects & container outer rim
        var meanR = 0.85, meanG = 0.85, meanB = 0.85, spread = 0.04
        if let cg = image.cgImage {
            let size = 32
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            var pixels = [UInt8](repeating: 0, count: size * size * 4)
            if let ctx = CGContext(
                data: &pixels, width: size, height: size, bitsPerComponent: 8,
                bytesPerRow: size * 4, space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) {
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))
                var rs: [Double] = [], gs: [Double] = [], bs: [Double] = []
                for y in 10..<22 {
                    for x in 10..<22 {
                        let off = (y * size + x) * 4
                        rs.append(Double(pixels[off]) / 255.0)
                        gs.append(Double(pixels[off + 1]) / 255.0)
                        bs.append(Double(pixels[off + 2]) / 255.0)
                    }
                }
                if !rs.isEmpty {
                    let n = Double(rs.count)
                    meanR = rs.reduce(0, +) / n
                    meanG = gs.reduce(0, +) / n
                    meanB = bs.reduce(0, +) / n
                    var varSum = 0.0
                    for i in 0..<rs.count {
                        let dr = rs[i] - meanR
                        let dg = gs[i] - meanG
                        let db = bs[i] - meanB
                        varSum += (dr * dr + dg * dg + db * db) / 3.0
                    }
                    spread = sqrt(varSum / n)
                }
            }
        }

        let maxC = max(meanR, max(meanG, meanB))
        let minC = min(meanR, min(meanG, meanB))
        let chroma = maxC - minC
        let clarity: LAVisualClarityClass
        if maxC < 0.52 || (chroma > 0.16 && maxC < 0.72) {
            clarity = .opaque
        } else if spread > 0.12 || chroma > 0.10 {
            clarity = .cloudy
        } else {
            clarity = .clear
        }

        return LAVisualSignatureRecord(
            rgbColor: LARGBColorStats(r: meanR, g: meanG, b: meanB, stdSpread: spread),
            clarity: clarity,
            relativeTransmission: nil,
            relativeScattering: nil,
            measuredRefractionIndexDelta: nil,
            bubblesDetected: false,
            lightingAndExposureCondition: "iPhone Camera Center-ROI Capture (Background Excluded)",
            exposureReliabilityOK: maxC > 0.08,
            associatedLiquidTempC: associatedLiquidTempC,
            referenceImageFileName: fileName,
            referenceImageSHA256: sha,
            userConfirmedLabel: userConfirmedLabel
        )
    }
    #endif

    private static func hsvToRGB(hueDegrees: Double, saturation: Double, value: Double) -> (r: Double, g: Double, b: Double) {
        let h = ((hueDegrees.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
        let s = max(0.0, min(1.0, saturation))
        let v = max(0.0, min(1.0, value))
        let c = v * s
        let x = c * (1.0 - abs(((h / 60.0).truncatingRemainder(dividingBy: 2.0)) - 1.0))
        let m = v - c
        let (r1, g1, b1): (Double, Double, Double)
        switch h {
        case 0..<60: (r1, g1, b1) = (c, x, 0)
        case 60..<120: (r1, g1, b1) = (x, c, 0)
        case 120..<180: (r1, g1, b1) = (0, c, x)
        case 180..<240: (r1, g1, b1) = (0, x, c)
        case 240..<300: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }
        return (r1 + m, g1 + m, b1 + m)
    }
}

// MARK: - 3. Atomic, Idempotent, Non-Destructive Legacy Migration (MG02)

public struct LALegacyMigrationReport: Equatable, Sendable {
    public let migratedCount: Int
    public let skippedAlreadyPresentCount: Int
    public let preservedExistingMultimodalCount: Int
    public let didRollbackOnError: Bool
    public let errorDescription: String?
}

public enum LALegacyLibraryMigrator {
    /// Non-destructively migrates `LAUserLibraryStore` (`my_liquid_library.json`) into `LAMultimodalLibraryStore`
    /// (`multimodal_liquid_library.json`) using an atomic staged write.
    /// - Original `my_liquid_library.json` and WAV files are NEVER modified or deleted.
    /// - Safeguard A: Migrated records retain `.personalUserLabeled` provenance.
    /// - Safeguard B: Migrated single-scan entries stay `.limitedSamplesSaved` (never promoted to 20-scan trained).
    /// - Idempotent: Re-running never duplicates, overwrites, or deletes already-migrated entries.
    @discardableResult
    public static func migrateIfNeeded(
        from legacyStore: LAUserLibraryStore,
        to multimodalStore: LAMultimodalLibraryStore,
        simulateFailureBeforeSwap: Bool = false
    ) -> LALegacyMigrationReport {
        let legacyEntries = legacyStore.loadAll()
        var existingRecords = multimodalStore.loadAll()
        let initialExistingCount = existingRecords.count

        guard !legacyEntries.isEmpty else {
            return LALegacyMigrationReport(
                migratedCount: 0,
                skippedAlreadyPresentCount: 0,
                preservedExistingMultimodalCount: initialExistingCount,
                didRollbackOnError: false,
                errorDescription: nil
            )
        }

        let existingKeys = Set(existingRecords.map { $0.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        var newlyMigrated: [LAMultimodalLiquidRecord] = []
        var skipped = 0

        for entry in legacyEntries {
            let key = entry.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if existingKeys.contains(key) {
                skipped += 1
                continue
            }

            let tempStatus = LALiquidTemperatureStatus(rawValue: entry.temperatureStatusRaw) ?? .unavailable
            let validTemp: Double? = (tempStatus != .unavailable) ? entry.liquidTempC : nil
            let obs = LAAcousticFeatureObservation(
                dominantPeakHz: entry.dominantPeakHz,
                spectralCentroidHz: entry.spectralCentroidHz > 0 ? entry.spectralCentroidHz : entry.dominantPeakHz,
                decayDBPerSec: entry.decayDBPerSec,
                highFreqScatterDB: entry.highFreqScatterDB,
                subBandShapeDB: entry.subBandShapeDB,
                acousticDistanceMM: entry.acousticDistanceMM,
                liquidTempC: validTemp,
                temperatureStatus: validTemp != nil ? tempStatus : .unavailable,
                rawWavSHA256: entry.rawWavSHA256
            )
            let snap = LAFullSignalAcousticSnapshot(
                capturedAt: entry.createdAt,
                observation: obs,
                peakAmplitudeDBFS: -12.0,
                rmsAmplitudeDBFS: -24.0,
                lowerBandPowerDB: entry.subBandShapeDB.first ?? 0.0,
                midBandPowerDB: entry.subBandShapeDB.count > 2 ? entry.subBandShapeDB[2] : 0.0,
                upperBandPowerDB: entry.subBandShapeDB.last ?? 0.0,
                secondaryPeaksHz: [],
                spectralFlatness: nil,
                activeSNRDB: nil,
                wavFileName: entry.wavFileName,
                rawWavSHA256: entry.rawWavSHA256,
                geometryNote: "Migrated from Build 59–62 Personal Library (Single Scan)"
            )

            // Copy legacy WAV non-destructively if stored in a different directory
            if let legacyWAV = legacyStore.wavURL(for: entry),
               let wavName = entry.wavFileName,
               !FileManager.default.fileExists(atPath: multimodalStore.audioDirectoryURL.appendingPathComponent(wavName).path),
               let wavBytes = try? Data(contentsOf: legacyWAV) {
                _ = multimodalStore.saveWAVData(wavBytes, fileName: wavName)
            }

            var rec = LACatalogIdentityLinker.createLinkedRecord(
                displayName: entry.displayName,
                snapshots: [snap],
                visualReferences: [],
                provenance: .personalUserLabeled, // Safeguard A: user-defined identity, never chemically verified
                scientificValidation: nil,
                isPrivateToUser: true
            )
            // Preserve legacy note display if catalog lookup returned nil
            if rec.assignedMusicalNoteDisplay == nil, let legacyNote = entry.assignedNoteDisplay {
                rec.assignedMusicalNoteDisplay = legacyNote
                rec.personalRangeProfile.assignedNoteDisplay = legacyNote
                rec.personalRangeProfile.noteFrequenciesHz = entry.noteFrequenciesHz
            }
            // Safeguard B: Explicitly enforce limitedSamplesSaved (single-scan never masquerades as 20-scan trained!)
            rec.personalRangeProfile.readiness = .limitedSamplesSaved
            rec.versionHistory = [
                LAReferenceVersionEntry(
                    versionNumber: 1,
                    timestamp: entry.createdAt,
                    changeSummary: "Migrated non-destructively from Build 62 Personal Library (1 scan preserved; original file untouched).",
                    addedAcousticSnapshotCount: 1,
                    addedVisualRecordCount: 0
                )
            ]
            newlyMigrated.append(rec)
        }

        guard !newlyMigrated.isEmpty else {
            return LALegacyMigrationReport(
                migratedCount: 0,
                skippedAlreadyPresentCount: skipped,
                preservedExistingMultimodalCount: initialExistingCount,
                didRollbackOnError: false,
                errorDescription: nil
            )
        }

        existingRecords.insert(contentsOf: newlyMigrated, at: 0)
        do {
            try multimodalStore.commitRecordsAtomically(existingRecords, simulateFailureBeforeSwap: simulateFailureBeforeSwap)
            return LALegacyMigrationReport(
                migratedCount: newlyMigrated.count,
                skippedAlreadyPresentCount: skipped,
                preservedExistingMultimodalCount: initialExistingCount,
                didRollbackOnError: false,
                errorDescription: nil
            )
        } catch {
            return LALegacyMigrationReport(
                migratedCount: 0,
                skippedAlreadyPresentCount: skipped,
                preservedExistingMultimodalCount: initialExistingCount,
                didRollbackOnError: true,
                errorDescription: error.localizedDescription
            )
        }
    }
}
