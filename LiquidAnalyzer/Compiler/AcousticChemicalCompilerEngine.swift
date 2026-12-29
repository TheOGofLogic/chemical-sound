import Foundation

// MARK: - Quality Gate

public enum AcquisitionQualityGate {
    public static func evaluate(
        features: AcousticFeatureVector,
        quality: AcquisitionQualitySnapshot,
        policy: CompilerValidationPolicy = .frozen
    ) -> (decision: QualityDecision, reasonCodes: [String]) {
        var reasons: [String] = []
        if quality.isConditioningCycle {
            reasons.append("QUALITY_WARMUP_PURGE")
        }
        if quality.clippedSamples > policy.maxClippedSamples {
            reasons.append("QUALITY_CLIPPED_SAMPLES")
        }
        if !quality.activeSNRDB.isFinite || quality.activeSNRDB < policy.minActiveSNRDB {
            reasons.append("QUALITY_LOW_ACTIVE_SNR")
        }
        if !quality.tailSNRDB.isFinite || quality.tailSNRDB < policy.minTailSNRDB {
            reasons.append("QUALITY_LOW_TAIL_SNR")
        }
        if !quality.intraScanPersistenceRatio.isFinite || quality.intraScanPersistenceRatio < policy.minPersistenceRatio {
            reasons.append("QUALITY_LOW_PERSISTENCE")
        }
        if !features.dominantPeakHz.isFinite || features.dominantPeakHz <= 0.0 {
            reasons.append("QUALITY_NO_DOMINANT_PEAK")
        }
        if reasons.isEmpty {
            return (.accepted, [])
        }
        return (.rejected, reasons)
    }
}

// MARK: - Atomic Local Store (Chemical Records, Training Acquisitions, Signatures)

/// Thread-safe persistent repository for the 4-layer compiler.
/// Bootstraps static Chemical Records from `Assets/catalog_v1_100plus.json` (with built-in fallback)
/// and persists training acquisitions (accepted + rejected) and signatures cleanly across restarts.
public final class AcousticCompilerStore: @unchecked Sendable {
    private let lock = NSLock()
    private let directoryURL: URL
    private let acquisitionsURL: URL
    private let signaturesURL: URL
    private let customRecordsURL: URL

    private var cachedCatalogRecords: [ChemicalRecord]

    public init(directoryURL: URL? = nil, preloadBundledSignatures: Bool = true) {
        let baseDir: URL = directoryURL ?? {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            return docs.appendingPathComponent("AcousticCompiler", isDirectory: true)
        }()
        self.directoryURL = baseDir
        self.acquisitionsURL = baseDir.appendingPathComponent("training_acquisitions.json")
        self.signaturesURL = baseDir.appendingPathComponent("acoustic_signatures.json")
        self.customRecordsURL = baseDir.appendingPathComponent("custom_chemical_records.json")
        self.cachedCatalogRecords = Self.loadBundledChemicalRecords()

        if preloadBundledSignatures, !FileManager.default.fileExists(atPath: signaturesURL.path) {
            let bundled = Self.loadBundledBaselineSignatures()
            if !bundled.isEmpty {
                try? writeJSONUnlocked(bundled, to: signaturesURL)
            }
        }
    }

    public static func loadBundledBaselineSignatures() -> [AcousticSignature] {
        let candidateURLs: [URL?] = [
            Bundle.main.url(forResource: "baseline_signatures", withExtension: "json", subdirectory: "Assets"),
            Bundle.main.url(forResource: "baseline_signatures", withExtension: "json"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Assets/baseline_signatures.json")
        ]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for case let url? in candidateURLs {
            if let data = try? Data(contentsOf: url),
               let parsed = try? decoder.decode([AcousticSignature].self, from: data) {
                return parsed
            }
        }
        return []
    }

    // MARK: Chemical Library (Layer 3)

    public func allChemicalRecords() -> [ChemicalRecord] {
        lock.lock()
        defer { lock.unlock() }
        let custom = loadCustomRecordsUnlocked()
        var merged = cachedCatalogRecords
        let existingIDs = Set(merged.map(\.id))
        for rec in custom where !existingIDs.contains(rec.id) {
            merged.append(rec)
        }
        return merged
    }

    public func chemicalRecord(id: String) -> ChemicalRecord? {
        allChemicalRecords().first(where: { $0.id == id })
    }

    public func upsertCustomChemicalRecord(_ record: ChemicalRecord) throws {
        lock.lock()
        defer { lock.unlock() }
        var custom = loadCustomRecordsUnlocked()
        custom.removeAll { $0.id == record.id }
        custom.append(record)
        try writeJSONUnlocked(custom, to: customRecordsURL)
    }

    // MARK: Training Acquisitions (Layer 1 -> Layer 2 Evidence)

    public func loadAllAcquisitions() -> [TrainingAcquisition] {
        lock.lock()
        defer { lock.unlock() }
        return readJSONUnlocked([TrainingAcquisition].self, from: acquisitionsURL) ?? []
    }

    public func saveAcquisition(_ acquisition: TrainingAcquisition) throws {
        lock.lock()
        defer { lock.unlock() }
        var all = readJSONUnlocked([TrainingAcquisition].self, from: acquisitionsURL) ?? []
        all.removeAll { $0.id == acquisition.id }
        all.append(acquisition)
        try writeJSONUnlocked(all, to: acquisitionsURL)
    }

    public func fetchAcquisitions(ids: [UUID]) -> [TrainingAcquisition] {
        let wanted = Set(ids)
        return loadAllAcquisitions().filter { wanted.contains($0.id) }
    }

    public func acquisitions(forChemicalRecordID recordID: String) -> [TrainingAcquisition] {
        loadAllAcquisitions().filter { $0.chemicalRecordID == recordID }
    }

    // MARK: Acoustic Signatures (Layer 2 Translation Reservoir)

    public func loadAllSignatures() -> [AcousticSignature] {
        lock.lock()
        defer { lock.unlock() }
        return readJSONUnlocked([AcousticSignature].self, from: signaturesURL) ?? []
    }

    public func fetchActiveValidatedSignatures() -> [AcousticSignature] {
        loadAllSignatures().filter { $0.status == .validated && $0.isActive }
    }

    public func signature(id: UUID) -> AcousticSignature? {
        loadAllSignatures().first(where: { $0.id == id })
    }

    public func saveSignature(_ signature: AcousticSignature) throws {
        lock.lock()
        defer { lock.unlock() }
        var all = readJSONUnlocked([AcousticSignature].self, from: signaturesURL) ?? []
        all.removeAll { $0.id == signature.id }
        all.append(signature)
        try writeJSONUnlocked(all, to: signaturesURL)
    }

    public func deleteSignature(id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        var all = readJSONUnlocked([AcousticSignature].self, from: signaturesURL) ?? []
        all.removeAll { $0.id == id }
        try writeJSONUnlocked(all, to: signaturesURL)
    }

    public func clearAllCompilerData() throws {
        lock.lock()
        defer { lock.unlock() }
        try writeJSONUnlocked([TrainingAcquisition](), to: acquisitionsURL)
        try writeJSONUnlocked([AcousticSignature](), to: signaturesURL)
    }

    // MARK: Private Persistence & Catalog Bootstrap

    private func loadCustomRecordsUnlocked() -> [ChemicalRecord] {
        readJSONUnlocked([ChemicalRecord].self, from: customRecordsURL) ?? []
    }

    private func readJSONUnlocked<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    private func writeJSONUnlocked<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)
        try data.write(to: url, options: .atomic)
    }

    private static func loadBundledChemicalRecords() -> [ChemicalRecord] {
        var records: [ChemicalRecord] = []

        if let manifest = LSLCatalogBundleLoader.loadBundledCatalog() {
            for entry in manifest.entries {
                var props: [String: String] = [
                    "Family": entry.familyID,
                    "Kind": entry.entryKind
                ]
                if let range = entry.concentrationRange, !range.isEmpty {
                    props["Concentration"] = range
                }
                if let note = entry.knownReferenceDescription?.nominalConcentrationNote, !note.isEmpty {
                    props["Reference Note"] = note
                }
                records.append(
                    ChemicalRecord(
                        id: entry.entryID,
                        commonName: entry.displayName,
                        formula: entry.knownReferenceDescription?.typicalFormula,
                        category: entry.familyID,
                        description: entry.knownReferenceDescription?.nominalConcentrationNote,
                        aliases: [],
                        properties: props,
                        referencePhysics: ReferencePhysicsCatalogLoader.referenceProperties(forChemicalRecordID: entry.entryID),
                        sourceNotes: entry.knownReferenceDescription?.disclaimer
                    )
                )
            }
        }

        // Always ensure core bench records & Empty Vessel Control exist even in headless swift test environments
        let coreSeeds: [ChemicalRecord] = [
            ChemicalRecord(
                id: "H2O_DIST",
                commonName: "Water",
                formula: "H₂O",
                category: "AQUEOUS_WATER",
                description: "Distilled, purified, or potable tap water reference record.",
                aliases: ["Tap Water", "Distilled Water"],
                properties: ["Molar Mass": "18.015 g/mol", "Density (20 °C)": "0.998 g/cm³"],
                sourceNotes: "Static chemical knowledge entry; acoustic translation requires supervised training and validation."
            ),
            ChemicalRecord(
                id: "OIL_VEG_SOY",
                commonName: "Cooking Oil (Vegetable / Soybean)",
                formula: "Triglycerides (C₅₅H₉₈O₆ family)",
                category: "LIPID_OIL",
                description: "Refined plant triglyceride cooking oil reference record.",
                aliases: ["Vegetable Oil", "Canola Oil", "Soybean Oil"],
                properties: ["Density (20 °C)": "~0.92 g/cm³"],
                sourceNotes: "Static chemical knowledge entry; acoustic translation requires supervised training and validation."
            ),
            ChemicalRecord(
                id: "EMPTY_CONTAINER",
                commonName: "Empty Cup (Control)",
                formula: "Air-Filled Vessel",
                category: "CONTROL_BASELINE",
                description: "Canonical negative control class representing the dry empty container in the same setup.",
                aliases: ["EMPTY_VESSEL_CTRL", "Empty Cup", "Dry Beaker"],
                properties: ["Role": "Control"],
                sourceNotes: "Vessel control only; separated from liquid references."
            ),
            ChemicalRecord(
                id: "EMPTY_VESSEL_CTRL",
                commonName: "Empty Container (Control)",
                formula: "Air-Filled Vessel",
                category: "CONTROL_BASELINE",
                description: "Negative control class representing the dry empty container in the same setup.",
                aliases: ["Empty Cup", "Dry Beaker"],
                properties: ["Role": "Negative Control"],
                sourceNotes: "Used as a negative control during signature validation."
            ),
            ChemicalRecord(
                id: "H2O_H2O2_3PCT",
                commonName: "Hydrogen Peroxide (3%)",
                formula: "H₂O + 3% H₂O₂",
                category: "AQUEOUS_OXIDIZER",
                description: "Canonical 3% aqueous hydrogen peroxide liquid reference (distinct from 10% or pure peroxide).",
                aliases: ["Stabilized OTC 3% H2O2"],
                properties: ["Solute": "Hydrogen Peroxide (3% w/w)"],
                sourceNotes: "Static chemical knowledge entry; ineligible for active reference admission until B2-B5 close and validation passes."
            ),
            ChemicalRecord(
                id: "SUC_SIMPLE_SYRUP",
                commonName: "Simple Syrup",
                formula: "H₂O + C₁₂H₂₂O₁₁ (50–65% Brix)",
                category: "SUGARS_AND_SYRUPS",
                description: "Canonical sucrose-water simple syrup liquid reference (distinct from corn syrup, maple syrup, or dilute sucrose drink).",
                aliases: ["Simple Syrup (1:1 / 2:1)"],
                properties: ["Solute": "Sucrose (~50-65% Brix)"],
                sourceNotes: "Static chemical knowledge entry; ineligible for active reference admission until B2-B5 close and validation passes."
            ),
            ChemicalRecord(
                id: "NACL_AQ_BRINE_MED",
                commonName: "Salt / Saline Water",
                formula: "H₂O + NaCl",
                category: "AQUEOUS_ELECTROLYTE",
                description: "Aqueous sodium chloride electrolyte reference record.",
                aliases: ["Saline", "Saltwater"],
                properties: ["Solute": "Sodium Chloride (NaCl)"],
                sourceNotes: "Static chemical knowledge entry."
            ),
            ChemicalRecord(
                id: "VIN_WHITE_5PCT",
                commonName: "White Vinegar (5%)",
                formula: "H₂O + CH₃COOH",
                category: "AQUEOUS_ORGANIC_ACID",
                description: "Household 5% acetic acid aqueous solution.",
                aliases: ["Vinegar"],
                properties: ["Solute": "Acetic Acid (~5%)"],
                sourceNotes: "Static chemical knowledge entry."
            )
        ]

        let presentIDs = Set(records.map(\.id))
        for seed in coreSeeds where !presentIDs.contains(seed.id) {
            var enriched = seed
            enriched.referencePhysics = ReferencePhysicsCatalogLoader.referenceProperties(forChemicalRecordID: seed.id)
            records.insert(enriched, at: 0)
        }
        return records
    }
}

// MARK: - Signature Compiler & Distance Engine

// MARK: - Pre-Compilation Training Batch Coherence Evaluator (LA-BIMODAL-001)

/// Stateless pre-compilation diagnostic that detects competing acoustic resonances
/// (dominant-peak switching / multimodal training distributions) before signature persistence.
/// Uses sample standard deviation (N - 1) to match `SignatureCompiler.calculateStatistics`.
/// Never fabricates replacement values for non-finite measurements and never alters
/// distance scoring, feature weights, variance floors, or frozen validation thresholds.
public enum TrainingBatchCoherenceEvaluator {
    public static func evaluate(
        vectors: [AcousticFeatureVector],
        policy: TrainingCoherencePolicy = .frozen,
        evaluatedAt: Date = Date()
    ) -> TrainingCoherenceReport {
        let usablePeaks = vectors
            .map(\.dominantPeakHz)
            .filter { $0.isFinite && $0 > 0.0 }

        guard usablePeaks.count >= policy.minimumUsableScans else {
            return TrainingCoherenceReport(
                outcome: .insufficientData,
                usableScanCount: usablePeaks.count,
                totalInputScanCount: vectors.count,
                reasonCodes: ["INSUFFICIENT_USABLE_SCANS"],
                operatorAcknowledged: false,
                acknowledgedAt: nil,
                evaluatedAt: evaluatedAt
            )
        }

        let peakSD = sampleStandardDeviation(usablePeaks)
        let sortedPeaks = usablePeaks.sorted()
        var maxGap = 0.0
        if sortedPeaks.count >= 2 {
            for i in 1..<sortedPeaks.count {
                let gap = sortedPeaks[i] - sortedPeaks[i - 1]
                if gap.isFinite && gap > maxGap {
                    maxGap = gap
                }
            }
        }
        let floorRatio = (policy.dominantPeakVarianceFloorHz > 0.0)
            ? (peakSD / policy.dominantPeakVarianceFloorHz)
            : nil

        let finiteDecays = vectors
            .map(\.decaySlopeDBPerSecond)
            .filter(\.isFinite)
        let decaySD: Double? = finiteDecays.count >= 2
            ? sampleStandardDeviation(finiteDecays)
            : nil

        let sdExceeded = peakSD > policy.maxCoherentPeakSDHz
        let gapExceeded = maxGap > policy.maxCoherentPeakGapHz

        var reasons: [String] = []
        if sdExceeded {
            reasons.append("PEAK_SD_EXCEEDS_COHERENCE_LIMIT")
        }
        if gapExceeded {
            reasons.append("PEAK_CLUSTER_GAP_DETECTED")
        }

        let outcome: TrainingCoherenceOutcome
        if sdExceeded || gapExceeded {
            outcome = .multimodalWarning
            if let dSD = decaySD, dSD > policy.coupledDecaySDTelemetryThresholdDBPerS {
                reasons.append("COUPLED_DECAY_VARIANCE_INFLATED")
            }
        } else {
            outcome = .coherent
            reasons.append("COHERENT_UNIMODAL_TRAINING")
        }

        return TrainingCoherenceReport(
            outcome: outcome,
            usableScanCount: usablePeaks.count,
            totalInputScanCount: vectors.count,
            dominantPeakSDHz: peakSD,
            dominantPeakFloorRatio: floorRatio,
            largestSortedPeakGapHz: maxGap,
            dominantPeakMinHz: sortedPeaks.first,
            dominantPeakMaxHz: sortedPeaks.last,
            decaySlopeSDDBPerS: decaySD,
            reasonCodes: reasons,
            operatorAcknowledged: false,
            acknowledgedAt: nil,
            evaluatedAt: evaluatedAt
        )
    }

    /// Sample standard deviation with Bessel's correction (N - 1), matching `SignatureCompiler.calculateStatistics`.
    private static func sampleStandardDeviation(_ values: [Double]) -> Double {
        guard values.count > 1 else { return 0.0 }
        let mean = values.reduce(0.0, +) / Double(values.count)
        let sumSq = values.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) }
        return sqrt(max(0.0, sumSq / Double(values.count - 1)))
    }
}

public enum SignatureCompiler {
    public static func conditionsAreCompatible(_ acquisitions: [TrainingAcquisition]) -> (Bool, String?) {
        guard let first = acquisitions.first else { return (false, "No acquisitions provided") }
        for acq in acquisitions.dropFirst() {
            if acq.context.deviceModel != first.context.deviceModel {
                return (false, "Mixed device models (\(first.context.deviceModel) vs. \(acq.context.deviceModel))")
            }
            if acq.context.featureSchemaVersion != first.context.featureSchemaVersion {
                return (false, "Mixed feature schema versions")
            }
            if acq.context.excitationProtocolID != first.context.excitationProtocolID {
                return (false, "Mixed excitation protocols")
            }
            let v1 = (first.context.vesselType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let v2 = (acq.context.vesselType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !v1.isEmpty && !v2.isEmpty && v1 != v2 {
                return (false, "Mixed vessel types (\(first.context.vesselType ?? "") vs. \(acq.context.vesselType ?? ""))")
            }
        }
        return (true, nil)
    }

    public static func calculateStatistics(vectors: [AcousticFeatureVector]) -> FeatureStatistics {
        let dim = AcousticFeatureVector.dimensionCount
        let floors = AcousticFeatureVector.defaultVarianceFloors
        var means: [Double?] = []
        var sds: [Double?] = []
        var medians: [Double?] = []
        var mins: [Double?] = []
        var maxs: [Double?] = []
        var counts: [Int] = []

        let rows = vectors.map { $0.orderedOptionalValues() }
        for j in 0..<dim {
            let vals = rows.compactMap { j < $0.count ? $0[j] : nil }.filter(\.isFinite)
            counts.append(vals.count)
            guard !vals.isEmpty else {
                means.append(nil)
                sds.append(nil)
                medians.append(nil)
                mins.append(nil)
                maxs.append(nil)
                continue
            }
            let sorted = vals.sorted()
            let mean = vals.reduce(0.0, +) / Double(vals.count)
            let med: Double = {
                let mid = sorted.count / 2
                if sorted.count % 2 == 0 {
                    return 0.5 * (sorted[mid - 1] + sorted[mid])
                }
                return sorted[mid]
            }()
            let variance: Double = {
                guard vals.count > 1 else { return 0.0 }
                let sumSq = vals.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) }
                return sumSq / Double(vals.count - 1)
            }()
            means.append(mean)
            sds.append(sqrt(max(0.0, variance)))
            medians.append(med)
            mins.append(sorted.first)
            maxs.append(sorted.last)
        }

        return FeatureStatistics(
            mean: means,
            standardDeviation: sds,
            median: medians,
            minimum: mins,
            maximum: maxs,
            validCounts: counts,
            featureWeights: AcousticFeatureVector.defaultFeatureWeights,
            varianceFloors: floors
        )
    }

    /// Computes mask-aware diagonal standardized distance over mutually valid feature dimensions,
    /// optionally applying validated thermal mean shifts when `temperatureAssessment?.allowsClassification == true`.
    public static func distance(
        vector: AcousticFeatureVector,
        to signature: AcousticSignature,
        temperatureAssessment: TemperatureInsigniaAssessment? = nil
    ) -> (distance: Double, comparedDimensions: Int) {
        let vals = vector.orderedOptionalValues()
        let stats = signature.statistics
        let names = AcousticFeatureVector.featureNames
        let dim = min(vals.count, stats.mean.count)
        let deltas = (temperatureAssessment?.state == .compensated)
            ? (temperatureAssessment?.appliedCorrectionsByFeature ?? [:])
            : [:]
        var weightedSumSq = 0.0
        var totalWeight = 0.0
        var used = 0

        for j in 0..<dim {
            guard let x = vals[j], x.isFinite,
                  var mu = stats.mean[j], mu.isFinite else {
                continue
            }
            if j < names.count, let delta = deltas[names[j]], delta.isFinite {
                mu += delta
            }
            let rawSD = (j < stats.standardDeviation.count ? stats.standardDeviation[j] : nil) ?? 0.0
            let floor = j < stats.varianceFloors.count ? stats.varianceFloors[j] : 1.0
            let denom = max(rawSD, floor)
            let w = j < stats.featureWeights.count ? stats.featureWeights[j] : 1.0
            guard w > 0.0, w.isFinite else {
                continue
            }
            let z = (x - mu) / denom
            weightedSumSq += w * z * z
            totalWeight += w
            used += 1
        }

        guard used > 0, totalWeight > 0 else {
            return (.infinity, 0)
        }
        return (sqrt(weightedSumSq / totalWeight), used)
    }

    public static func assessTemperature(
        for signature: AcousticSignature,
        context: AcquisitionContext
    ) -> TemperatureInsigniaAssessment {
        let input = ThermalEvidenceInput(
            primaryTemperatureC: context.temperatureC,
            secondaryTemperatureC: context.secondaryTemperatureC,
            anchorStable: context.temperatureAnchorStable,
            hasConflictingEvidence: context.thermalEvidenceConflicting
        )
        if let thermalModel = signature.thermalModel {
            return TemperatureInsigniaEvaluator.assess(evidence: input, model: thermalModel)
        }
        if signature.requiresTemperatureValidation {
            return TemperatureInsigniaEvaluator.assess(evidence: input, model: nil)
        }
        return TemperatureInsigniaEvaluator.assessPassiveBounds(
            temperatureC: context.temperatureC,
            secondaryTemperatureC: context.secondaryTemperatureC,
            anchorStable: context.temperatureAnchorStable,
            hasConflictingEvidence: context.thermalEvidenceConflicting,
            minTempC: signature.temperatureRangeMinC,
            maxTempC: signature.temperatureRangeMaxC
        )
    }

    public static func isWithinOperatingDomain(
        signature: AcousticSignature,
        context: AcquisitionContext
    ) -> Bool {
        guard signature.featureSchemaVersion == context.featureSchemaVersion else { return false }
        guard signature.excitationProtocolID == context.excitationProtocolID else { return false }
        if !signature.supportedDeviceModels.isEmpty && !signature.supportedDeviceModels.contains(context.deviceModel) {
            return false
        }
        if let vessel = context.vesselType?.trimmingCharacters(in: .whitespacesAndNewlines),
           !vessel.isEmpty,
           !signature.supportedVesselTypes.isEmpty {
            let lowerSupported = Set(signature.supportedVesselTypes.map { $0.lowercased() })
            if !lowerSupported.contains(vessel.lowercased()) {
                return false
            }
        }
        if !context.temperatureAnchorStable || context.thermalEvidenceConflicting {
            return false
        }
        let tempAssessment = assessTemperature(for: signature, context: context)
        if signature.requiresTemperatureValidation || signature.thermalModel != nil {
            if tempAssessment.failsClosed {
                return false
            }
        } else if tempAssessment.state == .outOfRange || tempAssessment.state == .unresolved {
            return false
        }
        return true
    }

    public static func validate(
        candidate: AcousticSignature,
        positiveControls: [TrainingAcquisition],
        negativeControls: [TrainingAcquisition],
        policy: CompilerValidationPolicy = .frozen
    ) -> ValidationReport {
        let posDistances = positiveControls.map { distance(vector: $0.rawFeatures, to: candidate).distance }
        let negDistances = negativeControls.map { distance(vector: $0.rawFeatures, to: candidate).distance }

        let trueAccepts = posDistances.filter { $0 <= policy.acceptanceDistanceThreshold }.count
        let falseRejects = posDistances.count - trueAccepts
        let falseAccepts = negDistances.filter { $0 <= policy.acceptanceDistanceThreshold }.count
        let trueRejects = negDistances.count - falseAccepts

        let medPos = median(posDistances)
        let medNeg = median(negDistances)
        let sepRatio = medPos > 1e-6 ? (medNeg / medPos) : (medNeg > policy.acceptanceDistanceThreshold ? 10.0 : 0.0)

        var reasons: [String] = []
        let recall = posDistances.isEmpty ? 0.0 : Double(trueAccepts) / Double(posDistances.count)
        let targetAccepted = recall >= policy.minimumPositiveRecall
        if !targetAccepted {
            reasons.append("POSITIVE_RECALL_BELOW_THRESHOLD")
        }

        var controlsPassed = true
        if falseAccepts > policy.maxNegativeFalseAccepts {
            controlsPassed = false
            reasons.append("NEGATIVE_CONTROL_FALSE_ACCEPT")
        }
        if medNeg <= policy.acceptanceDistanceThreshold || sepRatio < policy.minimumSeparationRatio {
            controlsPassed = false
            reasons.append("INSUFFICIENT_CLASS_SEPARATION")
        }
        if reasons.isEmpty {
            reasons.append("PREREGISTERED_VALIDATION_PASSED")
        }

        return ValidationReport(
            targetAccepted: targetAccepted,
            requiredControlsPassed: controlsPassed,
            positiveCount: positiveControls.count,
            negativeCount: negativeControls.count,
            trueAcceptCount: trueAccepts,
            falseRejectCount: falseRejects,
            falseAcceptCount: falseAccepts,
            trueRejectCount: trueRejects,
            medianPositiveDistance: medPos,
            medianNegativeDistance: medNeg,
            separationRatio: sepRatio,
            reasonCodes: reasons
        )
    }

    private static func median(_ values: [Double]) -> Double {
        let finite = values.filter(\.isFinite).sorted()
        guard !finite.isEmpty else { return .infinity }
        let mid = finite.count / 2
        if finite.count % 2 == 0 {
            return 0.5 * (finite[mid - 1] + finite[mid])
        }
        return finite[mid]
    }
}

// MARK: - Enrollment & Validation Service (Phases A–G)

public final class SignatureEnrollmentService: @unchecked Sendable {
    public let store: AcousticCompilerStore
    public let policy: CompilerValidationPolicy

    public init(
        store: AcousticCompilerStore,
        policy: CompilerValidationPolicy = .frozen
    ) {
        self.store = store
        self.policy = policy
    }

    public func beginEnrollment(
        chemicalRecordID: String,
        context: AcquisitionContext
    ) throws -> EnrollmentSession {
        let holdout = CanonicalReferenceRegistry.checkMilkHoldout(rawID: chemicalRecordID)
        if holdout.isExcluded {
            throw CompilerEnrollmentError.holdoutMilkExcludedFromTraining(
                holdout.detail ?? CanonicalReferenceRegistry.milkHoldoutRejectionCode
            )
        }
        guard store.chemicalRecord(id: chemicalRecordID) != nil else {
            throw CompilerEnrollmentError.missingChemicalRecord(chemicalRecordID)
        }
        return EnrollmentSession(
            chemicalRecordID: chemicalRecordID,
            baseContext: context,
            acquisitionIDs: [],
            state: .collecting
        )
    }

    @discardableResult
    public func addTrainingScan(
        recordingID: UUID = UUID(),
        features: AcousticFeatureVector,
        quality: AcquisitionQualitySnapshot,
        contextOverride: AcquisitionContext? = nil,
        to session: inout EnrollmentSession
    ) throws -> TrainingAcquisition {
        guard session.state == .collecting else {
            throw CompilerEnrollmentError.sessionNotCollecting
        }
        let ctx = contextOverride ?? session.baseContext
        let evaluation = AcquisitionQualityGate.evaluate(
            features: features,
            quality: quality,
            policy: policy
        )
        let acq = TrainingAcquisition(
            rawRecordingID: recordingID,
            rawFeatures: features,
            chemicalRecordID: session.chemicalRecordID,
            context: ctx,
            qualitySnapshot: quality,
            qualityDecision: evaluation.decision,
            qualityReasons: evaluation.reasonCodes,
            operatorConfirmedIdentity: true
        )
        try store.saveAcquisition(acq)
        session.acquisitionIDs.append(acq.id)
        return acq
    }

    /// Compiles accepted training acquisitions into a candidate signature locked at `.validationPending` (`isActive = false`).
    /// Runs LA-BIMODAL-001 pre-compilation coherence evaluation before persisting any signature:
    /// - `.insufficientData`: throws `insufficientAcceptedTrainingData` (no signature persisted).
    /// - `.multimodalWarning` without explicit acknowledgment: throws `multimodalWarningRequiresAcknowledgment` (no signature persisted).
    /// - `.multimodalWarning` with `acknowledgeMultimodalWarning == true`: stamps auditable acknowledgment and compiles to `.validationPending` (`isActive = false`, never triggers validation or activation).
    public func compileSignature(
        from session: inout EnrollmentSession,
        acknowledgeMultimodalWarning: Bool = false,
        coherencePolicy: TrainingCoherencePolicy = .frozen
    ) throws -> AcousticSignature {
        let holdout = CanonicalReferenceRegistry.checkMilkHoldout(rawID: session.chemicalRecordID)
        if holdout.isExcluded {
            throw CompilerEnrollmentError.holdoutMilkExcludedFromTraining(
                holdout.detail ?? CanonicalReferenceRegistry.milkHoldoutRejectionCode
            )
        }
        let acquisitions = store.fetchAcquisitions(ids: session.acquisitionIDs)
        let accepted = acquisitions.filter {
            $0.qualityDecision == .accepted &&
                $0.operatorConfirmedIdentity &&
                $0.chemicalRecordID == session.chemicalRecordID
        }
        guard accepted.count >= policy.minimumAcceptedTrainingScans else {
            throw CompilerEnrollmentError.insufficientAcceptedTrainingData(
                have: accepted.count,
                required: policy.minimumAcceptedTrainingScans
            )
        }
        let (compat, reason) = SignatureCompiler.conditionsAreCompatible(accepted)
        guard compat else {
            throw CompilerEnrollmentError.incompatibleAcquisitionConditions(reason ?? "Unknown mismatch")
        }

        let vectors = accepted.map(\.rawFeatures)
        let rawCoherence = TrainingBatchCoherenceEvaluator.evaluate(
            vectors: vectors,
            policy: coherencePolicy
        )
        let stampedCoherence: TrainingCoherenceReport
        switch rawCoherence.outcome {
        case .insufficientData:
            throw CompilerEnrollmentError.insufficientAcceptedTrainingData(
                have: rawCoherence.usableScanCount,
                required: coherencePolicy.minimumUsableScans
            )
        case .multimodalWarning:
            guard acknowledgeMultimodalWarning else {
                throw CompilerEnrollmentError.multimodalWarningRequiresAcknowledgment(rawCoherence)
            }
            stampedCoherence = rawCoherence.withOperatorAcknowledgment()
        case .coherent:
            stampedCoherence = rawCoherence
        }

        let stats = SignatureCompiler.calculateStatistics(vectors: vectors)
        let temps = accepted.compactMap { $0.context.temperatureC }
        let vols = accepted.compactMap { $0.context.fillVolumeML }
        let label = store.chemicalRecord(id: session.chemicalRecordID)?.commonName ?? session.chemicalRecordID

        let candidate = AcousticSignature(
            chemicalRecordID: session.chemicalRecordID,
            displayLabel: label,
            statistics: stats,
            featureSchemaVersion: session.baseContext.featureSchemaVersion,
            normalizationProfileID: "DIAG_ZSCORE_FLOOR_V1",
            supportedDeviceModels: Array(Set(accepted.map { $0.context.deviceModel })).sorted(),
            supportedVesselTypes: Array(Set(accepted.compactMap { $0.context.vesselType?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted(),
            supportedCouplingModes: Array(Set(accepted.compactMap { $0.context.couplingMode })).sorted(),
            temperatureRangeMinC: temps.min(),
            temperatureRangeMaxC: temps.max(),
            volumeRangeMinML: vols.min(),
            volumeRangeMaxML: vols.max(),
            excitationProtocolID: session.baseContext.excitationProtocolID,
            trainingAcquisitionIDs: accepted.map(\.id),
            validationAcquisitionIDs: [],
            trainingSampleCount: accepted.count,
            validationSampleCount: 0,
            status: .validationPending,
            isActive: false,
            trainingCoherenceReport: stampedCoherence
        )
        try store.saveSignature(candidate)
        session.compiledSignatureID = candidate.id
        session.state = .awaitingValidation
        return candidate
    }

    /// Runs preregistered held-out positive + negative-control validation.
    /// Activates ONLY if every criterion passes; otherwise transitions to `.rejected` (`isActive = false`).
    public func validateAndActivate(
        signatureID: UUID,
        heldOutTargetScans: [TrainingAcquisition],
        negativeControlScans: [TrainingAcquisition]
    ) throws -> ValidationReport {
        guard var signature = store.signature(id: signatureID) else {
            throw CompilerEnrollmentError.signatureNotFound(signatureID)
        }
        let holdout = CanonicalReferenceRegistry.checkMilkHoldout(rawID: signature.chemicalRecordID)
        if holdout.isExcluded {
            throw CompilerEnrollmentError.holdoutMilkExcludedFromTraining(
                holdout.detail ?? CanonicalReferenceRegistry.milkHoldoutRejectionCode
            )
        }
        guard signature.status == .validationPending else {
            throw CompilerEnrollmentError.signatureNotAwaitingValidation(signature.status)
        }

        // Prevent training/validation data leakage
        let trainIDs = Set(signature.trainingAcquisitionIDs)
        let trainRecordingIDs = Set(store.fetchAcquisitions(ids: signature.trainingAcquisitionIDs).map(\.rawRecordingID))
        let allValidation = heldOutTargetScans + negativeControlScans
        let leakedCount = allValidation.filter {
            trainIDs.contains($0.id) || trainRecordingIDs.contains($0.rawRecordingID)
        }.count
        guard leakedCount == 0 else {
            throw CompilerEnrollmentError.validationLeakageDetected(leakedCount)
        }

        let validPos = heldOutTargetScans.filter {
            $0.qualityDecision == .accepted && $0.chemicalRecordID == signature.chemicalRecordID
        }
        let validNeg = negativeControlScans.filter {
            $0.qualityDecision == .accepted && $0.chemicalRecordID != signature.chemicalRecordID
        }

        guard validPos.count >= policy.minimumPositiveValidationScans else {
            throw CompilerEnrollmentError.insufficientPositiveControls(
                have: validPos.count,
                required: policy.minimumPositiveValidationScans
            )
        }
        guard validNeg.count >= policy.minimumNegativeValidationScans else {
            throw CompilerEnrollmentError.insufficientNegativeControls(
                have: validNeg.count,
                required: policy.minimumNegativeValidationScans
            )
        }

        let report = SignatureCompiler.validate(
            candidate: signature,
            positiveControls: validPos,
            negativeControls: validNeg,
            policy: policy
        )

        signature.validationAcquisitionIDs = (validPos + validNeg).map(\.id)
        signature.validationSampleCount = signature.validationAcquisitionIDs.count
        signature.lastValidationReport = report
        if report.targetAccepted && report.requiredControlsPassed {
            signature.status = .validated
            signature.isActive = true
        } else {
            signature.status = .rejected
            signature.isActive = false
        }
        signature.updatedAt = Date()
        try store.saveSignature(signature)
        return report
    }

    public func retireSignature(id: UUID) throws {
        guard var sig = store.signature(id: id) else {
            throw CompilerEnrollmentError.signatureNotFound(id)
        }
        sig.status = .retired
        sig.isActive = false
        sig.updatedAt = Date()
        try store.saveSignature(sig)
    }
}

// MARK: - Operational Compiler Translation Engine (Phase H)

public final class AcousticChemicalCompiler: @unchecked Sendable {
    public let store: AcousticCompilerStore
    public let policy: CompilerValidationPolicy

    public init(
        store: AcousticCompilerStore,
        policy: CompilerValidationPolicy = .frozen
    ) {
        self.store = store
        self.policy = policy
    }

    public func classify(
        features: AcousticFeatureVector,
        quality: AcquisitionQualitySnapshot,
        context: AcquisitionContext
    ) -> CompilerResult {
        let activeSignatures = store.fetchActiveValidatedSignatures()
        guard !activeSignatures.isEmpty else {
            return CompilerResult(
                status: .noValidatedModels,
                reasonCodes: ["NO_VALIDATED_MODELS_IN_ACTIVE_LIBRARY"]
            )
        }

        let qualityEval = AcquisitionQualityGate.evaluate(
            features: features,
            quality: quality,
            policy: policy
        )
        guard qualityEval.decision == .accepted else {
            return CompilerResult(
                status: .poorQuality,
                reasonCodes: qualityEval.reasonCodes
            )
        }

        let compatible = activeSignatures.filter {
            SignatureCompiler.isWithinOperatingDomain(signature: $0, context: context)
        }
        guard !compatible.isEmpty else {
            let fallbackAssessment = activeSignatures.first.map {
                SignatureCompiler.assessTemperature(for: $0, context: context)
            }
            let tempReasons = (fallbackAssessment?.failsClosed == true)
                ? (fallbackAssessment?.reasonCodes ?? [])
                : []
            return CompilerResult(
                status: .outOfOperatingDomain,
                reasonCodes: ["NO_COMPATIBLE_SIGNATURE_FOR_TEST_CONDITIONS"] + tempReasons,
                temperatureInsignia: fallbackAssessment
            )
        }

        let rankedEntries: [(match: CandidateMatch, insignia: TemperatureInsigniaAssessment)] = compatible.map { sig in
            let tempInsignia = SignatureCompiler.assessTemperature(for: sig, context: context)
            let (dist, dims) = SignatureCompiler.distance(
                vector: features,
                to: sig,
                temperatureAssessment: tempInsignia
            )
            let sim = dist.isFinite ? exp(-0.5 * dist) : 0.0
            let passed = dist.isFinite && dist <= policy.acceptanceDistanceThreshold
            let domains = AFVDomainPartition.evaluateDomains(vector: features, signature: sig)
            let match = CandidateMatch(
                signatureID: sig.id,
                chemicalRecordID: sig.chemicalRecordID,
                displayLabel: sig.displayLabel,
                distance: dist,
                similarity: sim,
                passedAcceptanceGate: passed,
                comparedDimensionCount: dims,
                domainBreakdown: domains
            )
            return (match, tempInsignia)
        }.sorted { $0.match.distance < $1.match.distance }

        let ranked = rankedEntries.map(\.match)
        let primaryInsignia = rankedEntries.first?.insignia

        let accepted = ranked.filter(\.passedAcceptanceGate)
        guard let best = accepted.first else {
            return CompilerResult(
                status: .unknown,
                candidates: ranked,
                reasonCodes: ["NO_SIGNATURE_PASSED_ACCEPTANCE_GATE"],
                temperatureInsignia: primaryInsignia
            )
        }

        if ranked.count >= 2 {
            let runnerUp = ranked[1]
            let secondAlsoAccepted = runnerUp.passedAcceptanceGate
            let marginTooTight = runnerUp.distance <= policy.ambiguityRunnerUpCeiling &&
                (runnerUp.distance - best.distance) < policy.ambiguityMarginThreshold
            if secondAlsoAccepted || marginTooTight {
                return CompilerResult(
                    status: .ambiguous,
                    candidates: ranked,
                    reasonCodes: ["MULTIPLE_PLAUSIBLE_SIGNATURES"],
                    temperatureInsignia: primaryInsignia
                )
            }
        }

        guard store.chemicalRecord(id: best.chemicalRecordID) != nil else {
            return CompilerResult(
                status: .unknown,
                candidates: ranked,
                reasonCodes: ["MATCHED_SIGNATURE_HAS_NO_CHEMICAL_RECORD"],
                temperatureInsignia: primaryInsignia
            )
        }

        let winningInsignia = rankedEntries.first(where: { $0.match.signatureID == best.signatureID })?.insignia ?? primaryInsignia
        return CompilerResult(
            status: .recognized,
            acceptedChemicalRecordID: best.chemicalRecordID,
            acceptedSignatureID: best.signatureID,
            candidates: ranked,
            reasonCodes: ["VALIDATED_ACOUSTIC_ASSOCIATION_ACCEPTED"] + (winningInsignia?.reasonCodes ?? []),
            temperatureInsignia: winningInsignia
        )
    }
}
