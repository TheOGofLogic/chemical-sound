import Foundation

// LA-TRAIN-GUIDED-001 Amendment B (Multimodal Liquid Library & Conditional Eyes: TG10–TG15)
// + LA-SCIENTIFIC-REFERENCE-001 (Published Scientific Reference Integration: NIST / AIST / PubChem)
//
// Strictly additive & isolated from Build 62 UI, CompilerValidationPolicy.frozen, LiquidAnalyzer/Compiler/,
// Audio/, Waveforms/, and historical tags testflight-build-51..62.
//
// Governing invariants enforced in types and runtime guards:
//   1. Units are never conflated: dBFS (digital full-scale amplitude), dB (relative band/scatter power),
//      and dB/s (acoustic energy decay rate) are stored as distinct typed measurements with explicit units.
//   2. Three-part record separation:
//        Part A: Published Scientific Reference (NIST Chemistry WebBook, AIST SDBS, PubChem, NIST Atomic)
//        Part B: Our Own Full-Signal Measured Acoustic Data (never reduced to a single dominant peak!)
//        Part C: Visual Signature & Personal Library Information (Chocolate MOO-MOO sovereignty preserved!)
//   3. Published IR/Raman spectra or bulk sound speeds NEVER fabricate or substitute for iPhone acoustic ranges.
//   4. Conditional Eyes:
//        Job A (Verify): Offered ONLY when a candidate has a usable visual reference AND the camera channel
//                        can actually help distinguish competing candidates (Adaptive Visual Evidence Selector).
//        Job B (Learn):  Offered optionally after training to attach/version a Visual Signature Record.
//   5. User labels, molecular 3D illustrations, label-derived musical notes, and published reference cards
//      are NEVER counted as independent chemical confirmation (TG13).

// MARK: - Part A: Published Scientific Reference Layer (LA-SCIENTIFIC-REFERENCE-001)

public enum LAScientificSourceRepository: String, Codable, Equatable, Sendable {
    case nistChemistryWebBook = "NIST Chemistry WebBook (webbook.nist.gov)"
    case nistAtomicSpectra = "NIST Atomic Spectra Database (nist.gov/pml/atomic-spectra-database)"
    case aistSDBS = "AIST Spectral Database for Organic Compounds (sdbs.db.aist.go.jp)"
    case pubChem = "PubChem (pubchem.ncbi.nlm.nih.gov)"
}

public struct LAPublishedOpticalReference: Codable, Equatable, Sendable {
    public let modality: String // e.g., "Raman", "Mid-IR", "UV-Vis"
    public let summaryBands: String // Published molecular vibrational/optical band summary
    public let source: LAScientificSourceRepository
    /// Explicit safeguard: molecular IR/Raman bands describe photonic/vibrational physics, NOT iPhone audible acoustic peaks.
    public let isPhoneAcousticEquivalent: Bool

    public init(modality: String, summaryBands: String, source: LAScientificSourceRepository) {
        self.modality = modality
        self.summaryBands = summaryBands
        self.source = source
        self.isPhoneAcousticEquivalent = false
    }
}

public struct LAPublishedScientificReference: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let canonicalName: String
    public let chemicalFormula: String
    public let concentrationCondition: String
    public let pubChemCID: Int?
    public let casRegistryNumber: String?
    public let densityGPerCm3At20C: Double?
    public let bulkSoundSpeedMPerSAt20C: Double?
    public let refractiveIndexAt20C: Double?
    public let publishedAppearanceNote: String
    public let opticalReferences: [LAPublishedOpticalReference]
    public let sources: [LAScientificSourceRepository]
    public let perValueSources: [String: String]
    /// Hard scientific invariant: published literature NEVER fabricates iPhone container acoustic ranges.
    public let suppliesMeasuredIPhoneAcousticRanges: Bool

    public init(
        id: String,
        canonicalName: String,
        chemicalFormula: String,
        concentrationCondition: String = "Standard Reference (20 °C, 1 atm)",
        pubChemCID: Int?,
        casRegistryNumber: String?,
        densityGPerCm3At20C: Double?,
        bulkSoundSpeedMPerSAt20C: Double?,
        refractiveIndexAt20C: Double?,
        publishedAppearanceNote: String,
        opticalReferences: [LAPublishedOpticalReference],
        sources: [LAScientificSourceRepository],
        perValueSources: [String: String] = [:]
    ) {
        self.id = id
        self.canonicalName = canonicalName
        self.chemicalFormula = chemicalFormula
        self.concentrationCondition = concentrationCondition
        self.pubChemCID = pubChemCID
        self.casRegistryNumber = casRegistryNumber
        self.densityGPerCm3At20C = densityGPerCm3At20C
        self.bulkSoundSpeedMPerSAt20C = bulkSoundSpeedMPerSAt20C
        self.refractiveIndexAt20C = refractiveIndexAt20C
        self.publishedAppearanceNote = publishedAppearanceNote
        self.opticalReferences = opticalReferences
        self.sources = sources
        self.perValueSources = perValueSources
        self.suppliesMeasuredIPhoneAcousticRanges = false
    }
}

/// Read-only curated catalog of established literature reference metadata (NIST, AIST, PubChem).
/// Strictly informational & provenance-tagged; never invents iPhone acoustic waveforms or peaks.
public enum LAScientificReferenceCatalog {
    public static let entries: [LAPublishedScientificReference] = [
        LAPublishedScientificReference(
            id: "H2O",
            canonicalName: "Water",
            chemicalFormula: "H₂O",
            concentrationCondition: "Pure Liquid Water (100% H₂O, 20 °C, 1 atm)",
            pubChemCID: 962,
            casRegistryNumber: "7732-18-5",
            densityGPerCm3At20C: 0.9982,
            bulkSoundSpeedMPerSAt20C: 1482.3,
            refractiveIndexAt20C: 1.3330,
            publishedAppearanceNote: "Clear, colorless liquid; visually indistinguishable from dilute H₂O₂ or saline under ordinary RGB imaging.",
            opticalReferences: [
                LAPublishedOpticalReference(modality: "Raman", summaryBands: "Broad O–H stretch ~3200–3450 cm⁻¹; H–O–H bend ~1640 cm⁻¹", source: .nistChemistryWebBook),
                LAPublishedOpticalReference(modality: "Mid-IR", summaryBands: "Strong O–H stretch ~3400 cm⁻¹; bending ~1645 cm⁻¹", source: .nistChemistryWebBook)
            ],
            sources: [.nistChemistryWebBook, .pubChem, .nistAtomicSpectra],
            perValueSources: [
                "densityGPerCm3At20C": "NIST Chemistry WebBook (IAPWS-95 Thermophysical Properties of Fluid Systems, 20 °C)",
                "bulkSoundSpeedMPerSAt20C": "NIST Chemistry WebBook (IAPWS-95 Speed of Sound in Water, 20 °C)",
                "refractiveIndexAt20C": "CRC Handbook / NIST Optical Reference (589 nm, 20 °C)"
            ]
        ),
        LAPublishedScientificReference(
            id: "H2O2_AQ",
            canonicalName: "Hydrogen Peroxide (Aqueous)",
            chemicalFormula: "H₂O₂ + H₂O",
            concentrationCondition: "Dilute Household Aqueous Solution (~3% w/w H₂O₂ in H₂O, 20 °C — concentration-dependent)",
            pubChemCID: 784,
            casRegistryNumber: "7722-84-1",
            densityGPerCm3At20C: 1.01,
            bulkSoundSpeedMPerSAt20C: nil,
            refractiveIndexAt20C: 1.335,
            publishedAppearanceNote: "Clear, colorless liquid; 3% aqueous solution closely resembles water in RGB photography (differentiation requires specialized optical methods such as Raman ~877 cm⁻¹ O–O stretch).",
            opticalReferences: [
                LAPublishedOpticalReference(modality: "Raman", summaryBands: "Diagnostic O–O stretch ~877 cm⁻¹ alongside aqueous O–H bands", source: .nistChemistryWebBook)
            ],
            sources: [.nistChemistryWebBook, .pubChem],
            perValueSources: [
                "densityGPerCm3At20C": "PubChem CID 784 / Aqueous 3% w/w H₂O₂ solution reference (20 °C)",
                "refractiveIndexAt20C": "Aqueous 3% w/w H₂O₂ optical interpolation (20 °C)",
                "ramanBand": "Published aqueous H₂O₂ Raman O–O stretch ~877 cm⁻¹"
            ]
        ),
        LAPublishedScientificReference(
            id: "C2H5OH",
            canonicalName: "Ethanol",
            chemicalFormula: "C₂H₅OH",
            concentrationCondition: "Neat Anhydrous Ethanol (~100% C₂H₅OH, 20 °C, 1 atm)",
            pubChemCID: 702,
            casRegistryNumber: "64-17-5",
            densityGPerCm3At20C: 0.7893,
            bulkSoundSpeedMPerSAt20C: 1161.8,
            refractiveIndexAt20C: 1.3611,
            publishedAppearanceNote: "Clear, colorless volatile liquid; similar RGB appearance to water.",
            opticalReferences: [
                LAPublishedOpticalReference(modality: "Raman", summaryBands: "C–C–O symmetric stretch ~883 cm⁻¹; C–H stretches ~2875–2975 cm⁻¹", source: .aistSDBS),
                LAPublishedOpticalReference(modality: "Mid-IR", summaryBands: "O–H stretch ~3350 cm⁻¹; C–O stretch ~1050 cm⁻¹", source: .nistChemistryWebBook)
            ],
            sources: [.nistChemistryWebBook, .aistSDBS, .pubChem],
            perValueSources: [
                "densityGPerCm3At20C": "NIST Chemistry WebBook / PubChem CID 702 (20 °C)",
                "bulkSoundSpeedMPerSAt20C": "Published ultrasonic speed of sound in pure ethanol (20 °C)",
                "refractiveIndexAt20C": "PubChem CID 702 (589 nm, 20 °C)"
            ]
        ),
        LAPublishedScientificReference(
            id: "CH3COOH_AQ",
            canonicalName: "Vinegar (Dilute Acetic Acid)",
            chemicalFormula: "CH₃COOH + H₂O",
            concentrationCondition: "Household Distilled Vinegar (~5% w/v CH₃COOH in H₂O, 20 °C — concentration-dependent)",
            pubChemCID: 176,
            casRegistryNumber: "64-19-7",
            densityGPerCm3At20C: 1.006,
            bulkSoundSpeedMPerSAt20C: nil,
            refractiveIndexAt20C: 1.337,
            publishedAppearanceNote: "Clear colorless (white vinegar) to amber (apple cider vinegar) liquid.",
            opticalReferences: [
                LAPublishedOpticalReference(modality: "Raman", summaryBands: "C–C stretch ~892 cm⁻¹; C=O stretch ~1710 cm⁻¹", source: .aistSDBS)
            ],
            sources: [.nistChemistryWebBook, .aistSDBS, .pubChem],
            perValueSources: [
                "densityGPerCm3At20C": "Aqueous 5% acetic acid reference (20 °C)",
                "refractiveIndexAt20C": "Aqueous 5% acetic acid optical reference (20 °C)"
            ]
        ),
        LAPublishedScientificReference(
            id: "NACL_AQ",
            canonicalName: "Saline (Aqueous Sodium Chloride)",
            chemicalFormula: "NaCl + H₂O",
            concentrationCondition: "Isotonic Aqueous Saline (~0.9% w/v NaCl in H₂O, 20 °C — concentration-dependent)",
            pubChemCID: 5234,
            casRegistryNumber: "7647-14-5",
            densityGPerCm3At20C: 1.005,
            bulkSoundSpeedMPerSAt20C: 1495.0,
            refractiveIndexAt20C: 1.3345,
            publishedAppearanceNote: "Clear, colorless aqueous solution; visually indistinguishable from water in RGB images.",
            opticalReferences: [
                LAPublishedOpticalReference(modality: "Raman", summaryBands: "Perturbed aqueous O–H stretch ~3200–3450 cm⁻¹", source: .nistChemistryWebBook)
            ],
            sources: [.nistChemistryWebBook, .pubChem],
            perValueSources: [
                "densityGPerCm3At20C": "Aqueous 0.9% NaCl density reference (20 °C)",
                "bulkSoundSpeedMPerSAt20C": "Aqueous 0.9% NaCl acoustic reference (20 °C)",
                "refractiveIndexAt20C": "Aqueous 0.9% NaCl refractive index (20 °C)"
            ]
        ),
        LAPublishedScientificReference(
            id: "OIL_VEG",
            canonicalName: "Vegetable Oil (Triglyceride Mixture)",
            chemicalFormula: "C₅₇H₁₀₄O₆ (typ.)",
            concentrationCondition: "Refined Food-Grade Triglyceride Mixture (20 °C — source-dependent mixture)",
            pubChemCID: 5497163,
            casRegistryNumber: "8001-22-7",
            densityGPerCm3At20C: 0.918,
            bulkSoundSpeedMPerSAt20C: 1450.0,
            refractiveIndexAt20C: 1.468,
            publishedAppearanceNote: "Pale yellow to golden translucent viscous liquid; distinguishable in RGB hue from colorless water.",
            opticalReferences: [
                LAPublishedOpticalReference(modality: "Raman", summaryBands: "C=C stretch ~1655 cm⁻¹; CH₂ scissor ~1440 cm⁻¹; ester C=O ~1745 cm⁻¹", source: .aistSDBS)
            ],
            sources: [.aistSDBS, .pubChem],
            perValueSources: [
                "densityGPerCm3At20C": "Typical refined soybean/canola triglyceride density range (20 °C)",
                "bulkSoundSpeedMPerSAt20C": "Published ultrasonic speed in refined vegetable oil (~1440–1460 m/s, 20 °C)",
                "refractiveIndexAt20C": "Refined vegetable oil Abbe refractive index (20 °C)"
            ]
        )
    ]

    public static func lookup(forLiquidName name: String) -> LAPublishedScientificReference? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if key.contains("peroxide") || key.contains("h2o2") { return entries.first { $0.id == "H2O2_AQ" } }
        if key.contains("ethanol") || key.contains("alcohol") { return entries.first { $0.id == "C2H5OH" } }
        if key.contains("vinegar") || key.contains("acetic") { return entries.first { $0.id == "CH3COOH_AQ" } }
        if key.contains("saline") || key.contains("salt") { return entries.first { $0.id == "NACL_AQ" } }
        if key.contains("oil") { return entries.first { $0.id == "OIL_VEG" } }
        if key.contains("water") || key == "h2o" { return entries.first { $0.id == "H2O" } }
        return nil
    }
}

// MARK: - Part B: Explicit-Unit Full-Signal Measured Acoustic Layer (TG10, TG15, SR03)

public struct LAUnitTaggedRange: Codable, Equatable, Sendable {
    public let quantityName: String
    public let unit: String // Explicitly "Hz", "dBFS", "dB", "dB/s", "mm", "°C" — NEVER conflated!
    public let referenceDefinition: String
    public let range: LAFeatureRangeSummary

    public init(quantityName: String, unit: String, referenceDefinition: String, range: LAFeatureRangeSummary) {
        self.quantityName = quantityName
        self.unit = unit
        self.referenceDefinition = referenceDefinition
        self.range = range
    }
}

public struct LAFullSignalAcousticSnapshot: Codable, Equatable, Sendable {
    public let snapshotID: UUID
    public let capturedAt: Date
    public let observation: LAAcousticFeatureObservation
    public let peakAmplitudeDBFS: Double // Digital full-scale peak (0 dBFS = ±1.0)
    public let rmsAmplitudeDBFS: Double  // Digital full-scale RMS
    public let lowerBandPowerDB: Double  // Relative band power (dB) in 500–2000 Hz
    public let midBandPowerDB: Double    // Relative band power (dB) in 2000–6000 Hz
    public let upperBandPowerDB: Double  // Relative band power (dB) in 6000–16000 Hz
    public let secondaryPeaksHz: [Double] // Additional modal resonance peaks (Hz)
    public let spectralFlatness: Double?  // Spectral flatness [0..1] (nil if unavailable)
    public let activeSNRDB: Double?       // Active probe SNR in dB (nil if unavailable)
    public let wavFileName: String?
    public let rawWavSHA256: String?
    public let geometryNote: String

    public init(
        snapshotID: UUID = UUID(),
        capturedAt: Date = Date(),
        observation: LAAcousticFeatureObservation,
        peakAmplitudeDBFS: Double,
        rmsAmplitudeDBFS: Double,
        lowerBandPowerDB: Double,
        midBandPowerDB: Double,
        upperBandPowerDB: Double,
        secondaryPeaksHz: [Double] = [],
        spectralFlatness: Double? = nil,
        activeSNRDB: Double? = nil,
        wavFileName: String? = nil,
        rawWavSHA256: String? = nil,
        geometryNote: String = "Stationary Bench Geometry"
    ) {
        self.snapshotID = snapshotID
        self.capturedAt = capturedAt
        self.observation = observation
        self.peakAmplitudeDBFS = peakAmplitudeDBFS
        self.rmsAmplitudeDBFS = rmsAmplitudeDBFS
        self.lowerBandPowerDB = lowerBandPowerDB
        self.midBandPowerDB = midBandPowerDB
        self.upperBandPowerDB = upperBandPowerDB
        self.secondaryPeaksHz = secondaryPeaksHz
        self.spectralFlatness = spectralFlatness
        self.activeSNRDB = activeSNRDB
        self.wavFileName = wavFileName
        self.rawWavSHA256 = rawWavSHA256
        self.geometryNote = geometryNote
    }

    /// Rejects single-peak-only summaries: requires centroid, decay, and multi-band spectral info alongside peak Hz.
    public var preservesFullSignalBeyondSinglePeak: Bool {
        observation.dominantPeakHz > 0
            && observation.spectralCentroidHz > 0
            && observation.decayDBPerSec > 0
            && observation.subBandShapeDB.count >= 3
            && peakAmplitudeDBFS.isFinite
            && rmsAmplitudeDBFS.isFinite
    }
}

public struct LAMeasuredAcousticProfileSummary: Codable, Equatable, Sendable {
    public let peakFrequencyHz: LAUnitTaggedRange
    public let spectralCentroidHz: LAUnitTaggedRange
    public let lowerBandPowerDB: LAUnitTaggedRange
    public let midBandPowerDB: LAUnitTaggedRange
    public let upperBandPowerDB: LAUnitTaggedRange
    public let intensityRMSDBFS: LAUnitTaggedRange
    public let decayRateDBPerSec: LAUnitTaggedRange
    public let acousticDistanceMM: LAUnitTaggedRange?
    public let liquidTempC: LAUnitTaggedRange?
    public let temperatureStatus: LALiquidTemperatureStatus

    public static func summarize(snapshots: [LAFullSignalAcousticSnapshot]) -> LAMeasuredAcousticProfileSummary {
        let obs = snapshots.map(\.observation)
        let peakR = LAFeatureRangeSummary.compute(from: obs.map(\.dominantPeakHz))
        let centR = LAFeatureRangeSummary.compute(from: obs.map(\.spectralCentroidHz))
        let lowR = LAFeatureRangeSummary.compute(from: snapshots.map(\.lowerBandPowerDB))
        let midR = LAFeatureRangeSummary.compute(from: snapshots.map(\.midBandPowerDB))
        let highR = LAFeatureRangeSummary.compute(from: snapshots.map(\.upperBandPowerDB))
        let dbfsR = LAFeatureRangeSummary.compute(from: snapshots.map(\.rmsAmplitudeDBFS))
        let decayR = LAFeatureRangeSummary.compute(from: obs.map(\.decayDBPerSec))

        let dists = obs.compactMap(\.acousticDistanceMM).filter { $0.isFinite && $0 > 0 }
        let distRange: LAUnitTaggedRange? = dists.isEmpty ? nil : LAUnitTaggedRange(
            quantityName: "Acoustic Distance",
            unit: "mm",
            referenceDefinition: "Round-trip air-path ToF calibrated geometry",
            range: LAFeatureRangeSummary.compute(from: dists)
        )

        let temps = obs.compactMap { o -> Double? in
            guard o.temperatureStatus != .unavailable, let t = o.liquidTempC, t.isFinite else { return nil }
            return t
        }
        let tempRange: LAUnitTaggedRange? = temps.isEmpty ? nil : LAUnitTaggedRange(
            quantityName: "Liquid Temperature",
            unit: "°C",
            referenceDefinition: "Qualified liquid temperature reading/estimator (air-path excluded)",
            range: LAFeatureRangeSummary.compute(from: temps)
        )

        return LAMeasuredAcousticProfileSummary(
            peakFrequencyHz: LAUnitTaggedRange(quantityName: "Dominant Peak Frequency", unit: "Hz", referenceDefinition: "FFT spectral peak (one feature among full profile)", range: peakR),
            spectralCentroidHz: LAUnitTaggedRange(quantityName: "Spectral Centroid", unit: "Hz", referenceDefinition: "Energy-weighted mean spectral frequency", range: centR),
            lowerBandPowerDB: LAUnitTaggedRange(quantityName: "Lower Band (0.5–2 kHz)", unit: "dB", referenceDefinition: "Relative band power in dB vs total echo energy", range: lowR),
            midBandPowerDB: LAUnitTaggedRange(quantityName: "Mid Band (2–6 kHz)", unit: "dB", referenceDefinition: "Relative band power in dB vs total echo energy", range: midR),
            upperBandPowerDB: LAUnitTaggedRange(quantityName: "Upper Band (6–16 kHz)", unit: "dB", referenceDefinition: "Relative band power in dB vs total echo energy", range: highR),
            intensityRMSDBFS: LAUnitTaggedRange(quantityName: "Acoustic Intensity (RMS)", unit: "dBFS", referenceDefinition: "Digital full-scale RMS (0 dBFS = ±1.0 full scale)", range: dbfsR),
            decayRateDBPerSec: LAUnitTaggedRange(quantityName: "Acoustic Decay Rate", unit: "dB/s", referenceDefinition: "Envelope energy decay slope over ring-down tail", range: decayR),
            acousticDistanceMM: distRange,
            liquidTempC: tempRange,
            temperatureStatus: tempRange != nil ? .estimated : .unavailable
        )
    }
}

// MARK: - Part C: Visual Signature Record & Three-Category Information Filter (KEEP / CORRECT / IGNORE)

public enum LAVisualFilterCategory: String, Codable, Equatable, Sendable {
    case keep = "KEEP"
    case correct = "CORRECT"
    case ignoreForIdentification = "IGNORE_FOR_IDENTIFICATION"
}

public enum LAVisualObservationCue: String, CaseIterable, Codable, Equatable, Sendable {
    case liquidRGBColor = "Liquid RGB Color & Spread"
    case liquidClarityOpacity = "Liquid Clarity / Opacity"
    case relativeTransmission = "Relative Light Transmission"
    case lightScatteringCloudiness = "Light Scattering / Cloudiness"
    case bubblesFoamSediment = "Bubbles, Foam & Sediment"
    case controlledRefraction = "Controlled-Geometry Refraction"
    case ambientLightingWhiteBalance = "Ambient Lighting & White Balance"
    case cameraExposureGain = "Camera Auto-Exposure & ISO Gain"
    case containerGeometryDistance = "Container Geometry & Viewing Distance"
    case backgroundObjects = "Background Furniture / Walls / Room Clutter"
    case containerLabelsLogos = "Container Printed Labels & Logos"
    case specularGlareReflections = "Window / Ceiling / Phone Specular Glare"
    case handCameraMotion = "Unrelated Hand / Phone Motion"
    case sensorCompressionNoise = "Sensor Noise & JPEG Compression Artifacts"
}

public enum LAVisualInformationFilter {
    /// Classifies each optical cue into KEEP, CORRECT, or IGNORE_FOR_IDENTIFICATION for liquid visual signatures.
    /// Note: Container labels remain separately storable as product-label evidence, never mixed into optical liquid signatures.
    public static func category(for cue: LAVisualObservationCue) -> LAVisualFilterCategory {
        switch cue {
        case .liquidRGBColor,
             .liquidClarityOpacity,
             .relativeTransmission,
             .lightScatteringCloudiness,
             .bubblesFoamSediment,
             .controlledRefraction:
            return .keep
        case .ambientLightingWhiteBalance,
             .cameraExposureGain,
             .containerGeometryDistance:
            return .correct
        case .backgroundObjects,
             .containerLabelsLogos,
             .specularGlareReflections,
             .handCameraMotion,
             .sensorCompressionNoise:
            return .ignoreForIdentification
        }
    }
}

public enum LAVisualClarityClass: String, Codable, Equatable, Sendable {
    case clear = "Clear"
    case cloudy = "Cloudy"
    case opaque = "Opaque"
    case mixed = "Mixed"
}

public struct LARGBColorStats: Codable, Equatable, Sendable {
    public let r: Double // 0...1
    public let g: Double // 0...1
    public let b: Double // 0...1
    public let stdSpread: Double // 0...1

    public init(r: Double, g: Double, b: Double, stdSpread: Double = 0.04) {
        self.r = max(0, min(1, r))
        self.g = max(0, min(1, g))
        self.b = max(0, min(1, b))
        self.stdSpread = max(0, stdSpread)
    }

    public func euclideanDistance(to other: LARGBColorStats) -> Double {
        let dr = r - other.r
        let dg = g - other.g
        let db = b - other.b
        return sqrt(dr * dr + dg * dg + db * db)
    }
}

public struct LAVisualSignatureRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let capturedAt: Date
    public let rgbColor: LARGBColorStats
    public let clarity: LAVisualClarityClass
    /// Strictly nil ("Unavailable") unless controlled transmission geometry actually supports an estimate.
    public let relativeTransmission: Double?
    public let relativeScattering: Double?
    /// Strictly nil ("Unavailable") unless controlled refraction reference grid exists.
    public let measuredRefractionIndexDelta: Double?
    public let bubblesDetected: Bool
    public let bubbleNotes: String?
    public let surfaceFoamOrReflectionNote: String?
    public let lightingAndExposureCondition: String
    public let exposureReliabilityOK: Bool
    public let associatedLiquidTempC: Double?
    public let referenceImageFileName: String?
    public let referenceImageSHA256: String?
    public let userConfirmedLabel: String?
    /// Hard safeguard: an ordinary RGB camera photograph NEVER independently establishes chemical composition.
    public let establishesIndependentChemicalComposition: Bool

    public init(
        id: UUID = UUID(),
        capturedAt: Date = Date(),
        rgbColor: LARGBColorStats,
        clarity: LAVisualClarityClass,
        relativeTransmission: Double? = nil,
        relativeScattering: Double? = nil,
        measuredRefractionIndexDelta: Double? = nil,
        bubblesDetected: Bool = false,
        bubbleNotes: String? = nil,
        surfaceFoamOrReflectionNote: String? = nil,
        lightingAndExposureCondition: String = "Indoor Diffused Lighting (Exposure Locked)",
        exposureReliabilityOK: Bool = true,
        associatedLiquidTempC: Double? = nil,
        referenceImageFileName: String? = nil,
        referenceImageSHA256: String? = nil,
        userConfirmedLabel: String? = nil
    ) {
        self.id = id
        self.capturedAt = capturedAt
        self.rgbColor = rgbColor
        self.clarity = clarity
        self.relativeTransmission = relativeTransmission
        self.relativeScattering = relativeScattering
        self.measuredRefractionIndexDelta = measuredRefractionIndexDelta
        self.bubblesDetected = bubblesDetected
        self.bubbleNotes = bubbleNotes
        self.surfaceFoamOrReflectionNote = surfaceFoamOrReflectionNote
        self.lightingAndExposureCondition = lightingAndExposureCondition
        self.exposureReliabilityOK = exposureReliabilityOK
        self.associatedLiquidTempC = associatedLiquidTempC
        self.referenceImageFileName = referenceImageFileName
        self.referenceImageSHA256 = referenceImageSHA256
        self.userConfirmedLabel = userConfirmedLabel
        self.establishesIndependentChemicalComposition = false
    }

    public var isClearColorlessRGB: Bool {
        let maxC = max(rgbColor.r, max(rgbColor.g, rgbColor.b))
        let minC = min(rgbColor.r, min(rgbColor.g, rgbColor.b))
        let chroma = maxC - minC
        return clarity == .clear && chroma < 0.08 && maxC > 0.70
    }
}

// MARK: - Unified Multimodal Liquid Record & Versioned History (TG10, TG13, TG15)

public struct LAReferenceVersionEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let versionNumber: Int
    public let timestamp: Date
    public let changeSummary: String
    public let addedAcousticSnapshotCount: Int
    public let addedVisualRecordCount: Int

    public init(
        id: UUID = UUID(),
        versionNumber: Int,
        timestamp: Date = Date(),
        changeSummary: String,
        addedAcousticSnapshotCount: Int,
        addedVisualRecordCount: Int
    ) {
        self.id = id
        self.versionNumber = versionNumber
        self.timestamp = timestamp
        self.changeSummary = changeSummary
        self.addedAcousticSnapshotCount = addedAcousticSnapshotCount
        self.addedVisualRecordCount = addedVisualRecordCount
    }
}

public struct LAMultimodalLiquidRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var versionNumber: Int
    public let createdAt: Date
    public var updatedAt: Date

    // Identity
    public var displayName: String
    public var provenance: LALibraryProvenanceBadge
    public var isPrivateToUser: Bool

    // Part A: Published Scientific Reference (clearly separated, optional)
    public var publishedScientificReference: LAPublishedScientificReference?

    // Part B: Our Own Full-Signal Measured Acoustic Layer
    public var acousticSnapshots: [LAFullSignalAcousticSnapshot]
    public var acousticSummary: LAMeasuredAcousticProfileSummary
    public var personalRangeProfile: LAPersonalRangeProfile

    // Part C: Visual & Personal Information
    public var visualReferences: [LAVisualSignatureRecord]
    public var molecular3DModelName: String
    /// Hard safeguard: molecular 3D visualization is an educational structural model, NEVER acoustic 3D imaging.
    public let is3DReconstructedFromAcousticSignal: Bool
    public var assignedMusicalNoteDisplay: String?
    public var assignedMusicalNoteMappingProvenance: String?
    public var versionHistory: [LAReferenceVersionEntry]

    public static func create(
        displayName: String,
        snapshots: [LAFullSignalAcousticSnapshot],
        visualReferences: [LAVisualSignatureRecord] = [],
        provenance: LALibraryProvenanceBadge = .personalUserLabeled,
        scientificValidation: LAScientificValidationSummary? = nil,
        assignedMusicalNoteDisplay: String? = nil,
        assignedMusicalNoteMappingProvenance: String? = nil,
        isPrivateToUser: Bool = true
    ) -> LAMultimodalLiquidRecord {
        let cleanName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let obs = snapshots.map(\.observation)
        let rangeProfile = LAPersonalRangeProfile.build(
            displayName: cleanName,
            observations: obs,
            provenance: provenance,
            scientificValidation: scientificValidation,
            assignedNoteDisplay: assignedMusicalNoteDisplay,
            isPrivateToUser: isPrivateToUser
        )
        let summary = LAMeasuredAcousticProfileSummary.summarize(snapshots: snapshots)
        let sciRef = LAScientificReferenceCatalog.lookup(forLiquidName: cleanName)
        let mol = LAMolecule3DKind.resolve(title: cleanName, formula: sciRef?.chemicalFormula)
        let v1 = LAReferenceVersionEntry(
            versionNumber: 1,
            changeSummary: "Initial multimodal record created (\(snapshots.count) acoustic snapshots, \(visualReferences.count) visual references).",
            addedAcousticSnapshotCount: snapshots.count,
            addedVisualRecordCount: visualReferences.count
        )
        return LAMultimodalLiquidRecord(
            id: rangeProfile.id,
            versionNumber: 1,
            createdAt: Date(),
            updatedAt: Date(),
            displayName: cleanName,
            provenance: provenance,
            isPrivateToUser: isPrivateToUser,
            publishedScientificReference: sciRef,
            acousticSnapshots: snapshots,
            acousticSummary: summary,
            personalRangeProfile: rangeProfile,
            visualReferences: visualReferences,
            molecular3DModelName: mol.displayName,
            is3DReconstructedFromAcousticSignal: false,
            assignedMusicalNoteDisplay: assignedMusicalNoteDisplay,
            assignedMusicalNoteMappingProvenance: assignedMusicalNoteMappingProvenance,
            versionHistory: [v1]
        )
    }

    /// TG15: Appends new acoustic or visual observations as a new version without silently replacing earlier measurements or images!
    public func appendingVersion(
        additionalSnapshots: [LAFullSignalAcousticSnapshot] = [],
        additionalVisuals: [LAVisualSignatureRecord] = [],
        changeSummary: String
    ) -> LAMultimodalLiquidRecord {
        var next = self
        next.versionNumber += 1
        next.updatedAt = Date()
        next.acousticSnapshots.append(contentsOf: additionalSnapshots)
        next.visualReferences.append(contentsOf: additionalVisuals)
        next.acousticSummary = LAMeasuredAcousticProfileSummary.summarize(snapshots: next.acousticSnapshots)
        next.personalRangeProfile = LAPersonalRangeProfile.build(
            id: self.id,
            createdAt: self.createdAt,
            displayName: self.displayName,
            observations: next.acousticSnapshots.map(\.observation),
            provenance: self.provenance,
            scientificValidation: self.personalRangeProfile.scientificValidation,
            assignedNoteDisplay: self.assignedMusicalNoteDisplay,
            isPrivateToUser: self.isPrivateToUser
        )
        next.versionHistory.append(
            LAReferenceVersionEntry(
                versionNumber: next.versionNumber,
                changeSummary: changeSummary,
                addedAcousticSnapshotCount: additionalSnapshots.count,
                addedVisualRecordCount: additionalVisuals.count
            )
        )
        return next
    }
}

// MARK: - Independent Evidence Counter (TG13)

public enum LAEvidenceOriginKind: String, Equatable, Sendable {
    case liveAcousticProbeMeasurement
    case controlledOpticalLiquidObservation
    case qualifiedLiquidTemperatureProbe
    case userEnteredLabel
    case molecular3DIllustrationFromLabel
    case musicalNoteDerivedFromLabel
    case publishedLiteratureMetadata
}

public enum LAIndependentEvidenceAuditor {
    /// TG13: Only physical live measurements count as independent evidence of a live sample.
    /// User-entered labels, molecular 3D illustrations, label-derived notes, and published literature NEVER count as independent confirmation.
    public static func isIndependentPhysicalEvidence(_ origin: LAEvidenceOriginKind) -> Bool {
        switch origin {
        case .liveAcousticProbeMeasurement,
             .controlledOpticalLiquidObservation,
             .qualifiedLiquidTemperatureProbe:
            return true
        case .userEnteredLabel,
             .molecular3DIllustrationFromLabel,
             .musicalNoteDerivedFromLabel,
             .publishedLiteratureMetadata:
            return false
        }
    }

    public static func countIndependentEvidence(_ origins: [LAEvidenceOriginKind]) -> Int {
        origins.filter { isIndependentPhysicalEvidence($0) }.count
    }
}

// MARK: - Conditional Eyes & Adaptive Visual Evidence Selector (TG11, TG12, TG14)

public enum LAVisualComparisonVerdict: String, Equatable, Sendable {
    case supportsCandidate = "VISUAL_SUPPORTS_CANDIDATE"
    case contradictsCandidate = "VISUAL_CONTRADICTS_CANDIDATE"
    case inconclusive = "VISUAL_INCONCLUSIVE"
}

public struct LAEyesEscalationDecision: Equatable, Sendable {
    public let shouldOfferVisualComparison: Bool
    public let promptMessage: String
    public let candidateRecordID: UUID?
    public let candidateName: String?
    public let diagnosticReason: String
}

public struct LAVisualComparisonReport: Equatable, Sendable {
    public let verdict: LAVisualComparisonVerdict
    public let candidateName: String
    public let plainEnglishExplanation: String
    public let rgbDistance: Double
    public let clarityMatched: Bool
    public let establishesChemicalIdentity: Bool
}

public struct LAExplainableRecognitionReport: Equatable, Sendable {
    public let acousticStatus: LARecognitionReportStatus
    public let acousticSummaryText: String
    public let eyesOffer: LAEyesEscalationDecision
    public let visualReport: LAVisualComparisonReport?
    public let finalPlainEnglishSummary: String
}

public enum LAConditionalEyesCoordinator {
    /// Job A (TG11): Decides whether Eyes should offer visual comparison after acoustic identification.
    /// NEVER asks "May I see it?" as verification if the candidate has NO stored visual reference,
    /// OR if competing candidates are both clear & colorless (where RGB cannot distinguish them).
    public static func evaluateVisualEscalation(
        acousticResult: LAPersonalMatchEvaluation,
        candidateRecords: [LAMultimodalLiquidRecord],
        competingCandidateIDs: [UUID] = []
    ) -> LAEyesEscalationDecision {
        guard let nearestName = acousticResult.nearestCandidateName,
              let candidate = candidateRecords.first(where: { $0.displayName.caseInsensitiveCompare(nearestName) == .orderedSame }) else {
            return LAEyesEscalationDecision(
                shouldOfferVisualComparison: false,
                promptMessage: "I could not find a suitable reference in your library.",
                candidateRecordID: nil,
                candidateName: nil,
                diagnosticReason: "No matching or close candidate exists in the multimodal library."
            )
        }

        // TG11 Rule 1: Must have at least one usable visual reference stored for this candidate!
        guard let candidateVisual = candidate.visualReferences.last(where: { $0.exposureReliabilityOK }) else {
            return LAEyesEscalationDecision(
                shouldOfferVisualComparison: false,
                promptMessage: "I have no stored visual reference for \(candidate.displayName) yet, so Eyes cannot verify it visually.",
                candidateRecordID: candidate.id,
                candidateName: candidate.displayName,
                diagnosticReason: "Candidate '\(candidate.displayName)' has zero usable visual references; suppressing verification camera prompt."
            )
        }

        // Adaptive Visual Evidence Selector: If competing candidates are all clear & colorless (e.g. Water vs 3% H₂O₂),
        // RGB photography cannot distinguish them — honestly decline to pretend visual check resolves it!
        if !competingCandidateIDs.isEmpty {
            let competitors = candidateRecords.filter { competingCandidateIDs.contains($0.id) && $0.id != candidate.id }
            let allClearColorless = candidateVisual.isClearColorlessRGB
                && !competitors.isEmpty
                && competitors.allSatisfy { comp in
                    comp.visualReferences.last?.isClearColorlessRGB == true
                }
            if allClearColorless {
                return LAEyesEscalationDecision(
                    shouldOfferVisualComparison: false,
                    promptMessage: "Visual comparison is inconclusive: the competing candidates look nearly identical (clear and colorless) to an ordinary RGB camera.",
                    candidateRecordID: candidate.id,
                    candidateName: candidate.displayName,
                    diagnosticReason: "Adaptive Visual Evidence Selector suppressed RGB comparison because all competing candidates are clear & colorless."
                )
            }
        }

        // Visual reference exists AND camera channel can provide meaningful evidence -> offer Compare Visually | Not Now
        return LAEyesEscalationDecision(
            shouldOfferVisualComparison: true,
            promptMessage: "This liquid sounds similar to your saved \(candidate.displayName). I also have visual information for \(candidate.displayName). Would you like me to compare them?",
            candidateRecordID: candidate.id,
            candidateName: candidate.displayName,
            diagnosticReason: "Usable visual reference found for '\(candidate.displayName)' and camera channel is informative."
        )
    }

    /// Compares a live visual observation against a candidate's stored visual reference (supports / contradicts / inconclusive).
    public static func compareVisually(
        liveVisual: LAVisualSignatureRecord,
        against candidate: LAMultimodalLiquidRecord,
        competingClearLiquidExists: Bool = false
    ) -> LAVisualComparisonReport {
        guard let refVisual = candidate.visualReferences.last(where: { $0.exposureReliabilityOK }) else {
            return LAVisualComparisonReport(
                verdict: .inconclusive,
                candidateName: candidate.displayName,
                plainEnglishExplanation: "Visual comparison is inconclusive: no reliable reference visual signature is stored for \(candidate.displayName).",
                rgbDistance: .infinity,
                clarityMatched: false,
                establishesChemicalIdentity: false
            )
        }
        guard liveVisual.exposureReliabilityOK else {
            return LAVisualComparisonReport(
                verdict: .inconclusive,
                candidateName: candidate.displayName,
                plainEnglishExplanation: "Visual comparison is inconclusive: camera exposure or lighting was unreliable.",
                rgbDistance: liveVisual.rgbColor.euclideanDistance(to: refVisual.rgbColor),
                clarityMatched: liveVisual.clarity == refVisual.clarity,
                establishesChemicalIdentity: false
            )
        }

        let rgbDist = liveVisual.rgbColor.euclideanDistance(to: refVisual.rgbColor)
        let clarityMatch = (liveVisual.clarity == refVisual.clarity)

        // Strong visual contradiction (e.g., Chocolate MOO-MOO brown/opaque vs clear/transparent Water)
        if !clarityMatch || rgbDist > 0.25 {
            return LAVisualComparisonReport(
                verdict: .contradictsCandidate,
                candidateName: candidate.displayName,
                plainEnglishExplanation: String(format: "Visual evidence contradicts %@: live appearance (%@, RGB diff %.2f) does not match the saved visual reference (%@).",
                                                candidate.displayName, liveVisual.clarity.rawValue, rgbDist, refVisual.clarity.rawValue),
                rgbDistance: rgbDist,
                clarityMatched: clarityMatch,
                establishesChemicalIdentity: false
            )
        }

        // Clear/colorless ambiguity safeguard (e.g., Water vs 3% Hydrogen Peroxide)
        if competingClearLiquidExists && liveVisual.isClearColorlessRGB && refVisual.isClearColorlessRGB {
            return LAVisualComparisonReport(
                verdict: .inconclusive,
                candidateName: candidate.displayName,
                plainEnglishExplanation: "Visual comparison is inconclusive. These clear, colorless liquids cannot be reliably distinguished using the available camera measurements.",
                rgbDistance: rgbDist,
                clarityMatched: true,
                establishesChemicalIdentity: false
            )
        }

        return LAVisualComparisonReport(
            verdict: .supportsCandidate,
            candidateName: candidate.displayName,
            plainEnglishExplanation: String(format: "Visual evidence supports your saved %@ signature (%@, RGB diff %.2f). Visual agreement supports similarity but does not independently prove chemical composition.",
                                            candidate.displayName, liveVisual.clarity.rawValue, rgbDist),
            rgbDistance: rgbDist,
            clarityMatched: true,
            establishesChemicalIdentity: false
        )
    }

    /// Job B (TG12): Prompt offered optionally after acoustic training completes (regardless of scientific validation).
    public static func postTrainingVisualLearningPrompt(for liquidName: String) -> String {
        "I've saved the acoustic measurements for \(liquidName). Would you like to add a visual identity?"
    }

    /// TG14: Builds a full explainable multimodal recognition report — acoustic result ALWAYS presented first,
    /// followed by whether visual evidence supports, contradicts, or cannot resolve the candidate.
    public static func buildExplainableReport(
        acousticResult: LAPersonalMatchEvaluation,
        records: [LAMultimodalLiquidRecord],
        optionalLiveVisual: LAVisualSignatureRecord? = nil,
        competingCandidateIDs: [UUID] = []
    ) -> LAExplainableRecognitionReport {
        let eyesOffer = evaluateVisualEscalation(
            acousticResult: acousticResult,
            candidateRecords: records,
            competingCandidateIDs: competingCandidateIDs
        )
        let acousticText = "\(acousticResult.screenHeadline) — \(acousticResult.plainEnglishReason)"

        var visualReport: LAVisualComparisonReport? = nil
        if let liveVis = optionalLiveVisual,
           let candID = eyesOffer.candidateRecordID,
           let cand = records.first(where: { $0.id == candID }) {
            let hasClearCompetitor = records.contains { rec in
                rec.id != cand.id && rec.visualReferences.last?.isClearColorlessRGB == true
            }
            visualReport = compareVisually(
                liveVisual: liveVis,
                against: cand,
                competingClearLiquidExists: hasClearCompetitor
            )
        }

        let finalSummary: String
        if let vr = visualReport {
            finalSummary = "Acoustic: \(acousticText) | Visual: \(vr.plainEnglishExplanation)"
        } else {
            finalSummary = "Acoustic: \(acousticText) | Eyes: \(eyesOffer.promptMessage)"
        }

        return LAExplainableRecognitionReport(
            acousticStatus: acousticResult.status,
            acousticSummaryText: acousticText,
            eyesOffer: eyesOffer,
            visualReport: visualReport,
            finalPlainEnglishSummary: finalSummary
        )
    }
}

// MARK: - Versioned Multimodal Library Store (TG10, TG12, TG15)

public final class LAMultimodalLibraryStore: @unchecked Sendable {
    private let lock = NSLock()
    public let directoryURL: URL
    private let jsonURL: URL

    public init(directoryURL: URL? = nil) {
        let base = directoryURL ?? {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            return docs.appendingPathComponent("UnifiedBrain", isDirectory: true)
        }()
        self.directoryURL = base
        self.jsonURL = base.appendingPathComponent("multimodal_liquid_library.json")
    }

    public func loadAll() -> [LAMultimodalLiquidRecord] {
        lock.lock()
        defer { lock.unlock() }
        return loadUnlocked()
    }

    public func find(named name: String) -> LAMultimodalLiquidRecord? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return loadAll().first { $0.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key }
    }

    /// Saves a new record or appends a new version (TG15: never silently discards earlier snapshots or images!).
    @discardableResult
    public func saveOrAppendVersion(_ record: LAMultimodalLiquidRecord) -> LAMultimodalLiquidRecord {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        var current = loadUnlocked()
        let key = record.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if let idx = current.firstIndex(where: { $0.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key }) {
            let existing = current[idx]
            let versioned = existing.appendingVersion(
                additionalSnapshots: record.acousticSnapshots,
                additionalVisuals: record.visualReferences,
                changeSummary: "Appended \(record.acousticSnapshots.count) acoustic snapshots and \(record.visualReferences.count) visual records."
            )
            current[idx] = versioned
            persistUnlocked(current)
            return versioned
        }

        current.insert(record, at: 0)
        persistUnlocked(current)
        return record
    }

    /// Job B (TG12 + TG15): Attaches a new Visual Signature Record as a new version without replacing existing acoustic or visual history.
    @discardableResult
    public func attachVisualIdentity(
        toLiquidNamed name: String,
        visual: LAVisualSignatureRecord
    ) -> LAMultimodalLiquidRecord? {
        lock.lock()
        defer { lock.unlock() }
        var current = loadUnlocked()
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let idx = current.firstIndex(where: { $0.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key }) else {
            return nil
        }
        let updated = current[idx].appendingVersion(
            additionalSnapshots: [],
            additionalVisuals: [visual],
            changeSummary: "Added user-confirmed visual identity (\(visual.clarity.rawValue))."
        )
        current[idx] = updated
        persistUnlocked(current)
        return updated
    }

    public var jsonFileURL: URL { jsonURL }

    public var audioDirectoryURL: URL {
        directoryURL.appendingPathComponent("library_audio", isDirectory: true)
    }

    public var visualDirectoryURL: URL {
        directoryURL.appendingPathComponent("library_visuals", isDirectory: true)
    }

    public func wavURL(for record: LAMultimodalLiquidRecord) -> URL? {
        guard let name = record.acousticSnapshots.last(where: { $0.wavFileName != nil })?.wavFileName else { return nil }
        let url = audioDirectoryURL.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func visualImageURL(for visual: LAVisualSignatureRecord) -> URL? {
        guard let name = visual.referenceImageFileName else { return nil }
        let url = visualDirectoryURL.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    @discardableResult
    public func saveWAVData(_ wavData: Data, fileName: String) -> String? {
        guard !wavData.isEmpty else { return nil }
        try? FileManager.default.createDirectory(at: audioDirectoryURL, withIntermediateDirectories: true)
        let target = audioDirectoryURL.appendingPathComponent(fileName)
        return (try? wavData.write(to: target, options: .atomic)) != nil ? fileName : nil
    }

    @discardableResult
    public func saveVisualJPEGData(_ jpegData: Data, fileName: String) -> String? {
        guard !jpegData.isEmpty else { return nil }
        try? FileManager.default.createDirectory(at: visualDirectoryURL, withIntermediateDirectories: true)
        let target = visualDirectoryURL.appendingPathComponent(fileName)
        return (try? jpegData.write(to: target, options: .atomic)) != nil ? fileName : nil
    }

    @discardableResult
    public func delete(id: UUID, userAuthorized: Bool) -> Bool {
        guard userAuthorized else { return false }
        lock.lock()
        defer { lock.unlock() }
        var current = loadUnlocked()
        let before = current.count
        current.removeAll { $0.id == id }
        guard current.count != before else { return false }
        return (try? persistAtomicallyUnlocked(current)) != nil
    }

    @discardableResult
    public func rename(id: UUID, newName: String, userAuthorized: Bool) -> Bool {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard userAuthorized, !clean.isEmpty else { return false }
        lock.lock()
        defer { lock.unlock() }
        var current = loadUnlocked()
        guard let idx = current.firstIndex(where: { $0.id == id }) else { return false }
        current[idx].displayName = clean
        current[idx].personalRangeProfile.displayName = clean
        current[idx].updatedAt = Date()
        return (try? persistAtomicallyUnlocked(current)) != nil
    }

    /// Atomic staged commit: encodes JSON to a temp file, validates round-trip decode & record count,
    /// and atomically replaces `multimodal_liquid_library.json` so interrupted writes never corrupt the store.
    public func commitRecordsAtomically(
        _ records: [LAMultimodalLiquidRecord],
        simulateFailureBeforeSwap: Bool = false
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        try persistAtomicallyUnlocked(records, simulateFailureBeforeSwap: simulateFailureBeforeSwap)
    }

    private func loadUnlocked() -> [LAMultimodalLiquidRecord] {
        guard let data = try? Data(contentsOf: jsonURL) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([LAMultimodalLiquidRecord].self, from: data)) ?? []
    }

    private func persistUnlocked(_ records: [LAMultimodalLiquidRecord]) {
        try? persistAtomicallyUnlocked(records)
    }

    private func persistAtomicallyUnlocked(
        _ records: [LAMultimodalLiquidRecord],
        simulateFailureBeforeSwap: Bool = false
    ) throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        let encoded = try enc.encode(records)

        let stagingURL = directoryURL.appendingPathComponent("multimodal_liquid_library.\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: stagingURL) }
        try encoded.write(to: stagingURL, options: .atomic)

        // Verify staging file decodes cleanly with identical record count before atomic swap
        let stagedData = try Data(contentsOf: stagingURL)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let verified = try dec.decode([LAMultimodalLiquidRecord].self, from: stagedData)
        guard verified.count == records.count else {
            throw NSError(domain: "LAMultimodalLibraryStore", code: 1001, userInfo: [NSLocalizedDescriptionKey: "Staged verification count mismatch."])
        }

        if simulateFailureBeforeSwap {
            throw NSError(domain: "LAMultimodalLibraryStore", code: 1002, userInfo: [NSLocalizedDescriptionKey: "Simulated interrupted atomic swap (rollback check)."])
        }

        if FileManager.default.fileExists(atPath: jsonURL.path) {
            _ = try FileManager.default.replaceItemAt(jsonURL, withItemAt: stagingURL)
        } else {
            try FileManager.default.moveItem(at: stagingURL, to: jsonURL)
        }
    }
}
