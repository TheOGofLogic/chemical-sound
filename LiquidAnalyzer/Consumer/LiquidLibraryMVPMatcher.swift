import Foundation

/// Formula classification status enforcing the LA-LIB-1.0 scientific boundary:
/// pure compounds store a molecular formula; mixtures store a composition description.
public enum LiquidLibraryFormulaStatus: String, Codable, Equatable, Sendable {
    case pureCompound = "PURE_COMPOUND"
    case mixtureDescription = "MIXTURE_DESCRIPTION"
    case formulationUnknown = "FORMULATION_UNKNOWN"
}

/// Mandatory Acoustic Compiler provenance status for every recognition entry.
/// A `physicsSeeded` entry must never silently appear as `validatedForTestScope`.
public enum LiquidLibraryProvenance: String, Codable, Equatable, Sendable {
    case empiricallyTrained = "EMPIRICALLY_TRAINED"
    case physicsSeeded = "PHYSICS_SEEDED"
    case calibrated = "CALIBRATED"
    case validatedForTestScope = "VALIDATED_FOR_TEST_SCOPE"
    case researchOnly = "RESEARCH_ONLY"
}

/// Layer 1 Canonical SI Fluid Property Record matching `Assets/physics_properties_v1.json`.
public struct PhysicsPropertyRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String { substanceID }
    public let substanceID: String
    public let displayName: String
    public let materialKind: String
    public let formula: String
    public let formulaStatus: LiquidLibraryFormulaStatus
    public let compositionNote: String?
    public let phase: String
    public let temperatureC: Double
    public let temperatureK: Double
    public let pressureKPa: Double
    public let densityKgM3: Double
    public let soundSpeedMS: Double
    public let dynamicViscosityPaS: Double
    public let acousticImpedanceRayl: Double
    public let attenuationDBPerMAt1MHz: Double?
    public let uncertaintyNote: String?
    public let pocRole: String?
    public let sourceCitation: String
    public let measurementMethod: String
    public let notes: String?

    private enum CodingKeys: String, CodingKey {
        case substanceID = "substance_id"
        case displayName = "display_name"
        case materialKind = "material_kind"
        case formula
        case formulaStatus = "formula_status"
        case compositionNote = "composition_note"
        case phase
        case temperatureC = "temperature_c"
        case temperatureK = "temperature_k"
        case pressureKPa = "pressure_kpa"
        case densityKgM3 = "density_kg_m3"
        case soundSpeedMS = "sound_speed_m_s"
        case dynamicViscosityPaS = "dynamic_viscosity_pa_s"
        case acousticImpedanceRayl = "acoustic_impedance_rayl"
        case attenuationDBPerMAt1MHz = "attenuation_db_per_m_at_1mhz"
        case uncertaintyNote = "uncertainty_note"
        case pocRole = "poc_role"
        case sourceCitation = "source_citation"
        case measurementMethod = "measurement_method"
        case notes
    }
}

public struct PhysicsPropertyLibraryFile: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let libraryID: String
    public let unitSystem: String
    public let referenceTemperatureC: Double
    public let description: String?
    public let substances: [PhysicsPropertyRecord]

    private enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case libraryID = "library_id"
        case unitSystem = "unit_system"
        case referenceTemperatureC = "reference_temperature_c"
        case description
        case substances
    }
}

public enum LiquidLibraryMVPOutcome: String, Codable, Equatable, Sendable {
    case match = "MATCH"
    case ambiguous = "AMBIGUOUS"
    case unknown = "UNKNOWN"
    case invalid = "INVALID"
}

public struct LiquidLibraryMVPDecisionConfig: Codable, Equatable, Sendable {
    public let acceptDistance: Double
    public let minimumMargin: Double

    private enum CodingKeys: String, CodingKey {
        case acceptDistance = "accept_distance"
        case minimumMargin = "minimum_margin"
    }

    public init(acceptDistance: Double = 1.0, minimumMargin: Double = 0.25) {
        self.acceptDistance = acceptDistance
        self.minimumMargin = minimumMargin
    }
}

public struct LiquidLibraryMVPParameter: Codable, Equatable, Sendable {
    public let id: String
    public let center: Double
    public let tolerance: Double
    public let weight: Double

    public init(id: String, center: Double, tolerance: Double, weight: Double = 1.0) {
        self.id = id
        self.center = center
        self.tolerance = tolerance
        self.weight = weight
    }

    private enum CodingKeys: String, CodingKey {
        case id, center, tolerance, weight
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.center = try c.decode(Double.self, forKey: .center)
        self.tolerance = try c.decode(Double.self, forKey: .tolerance)
        self.weight = try c.decodeIfPresent(Double.self, forKey: .weight) ?? 1.0
    }
}

public struct LiquidLibraryMVPEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String { entryID }
    public let entryID: String
    public let displayName: String
    public let formula: String
    public let formulaStatus: LiquidLibraryFormulaStatus
    public let provenance: LiquidLibraryProvenance
    public let physicsRefID: String?
    public let temperatureCRange: [Double]?
    public let recitation: String
    public let parameters: [LiquidLibraryMVPParameter]

    private enum CodingKeys: String, CodingKey {
        case entryID = "entry_id"
        case displayName = "display_name"
        case formula
        case formulaStatus = "formula_status"
        case provenance
        case physicsRefID = "physics_ref_id"
        case temperatureCRange = "temperature_c_range"
        case recitation
        case parameters
    }

    public init(
        entryID: String,
        displayName: String,
        formula: String,
        formulaStatus: LiquidLibraryFormulaStatus,
        provenance: LiquidLibraryProvenance = .researchOnly,
        physicsRefID: String? = nil,
        temperatureCRange: [Double]? = nil,
        recitation: String,
        parameters: [LiquidLibraryMVPParameter]
    ) {
        self.entryID = entryID
        self.displayName = displayName
        self.formula = formula
        self.formulaStatus = formulaStatus
        self.provenance = provenance
        self.physicsRefID = physicsRefID
        self.temperatureCRange = temperatureCRange
        self.recitation = recitation
        self.parameters = parameters
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.entryID = try c.decode(String.self, forKey: .entryID)
        self.displayName = try c.decode(String.self, forKey: .displayName)
        self.formula = try c.decode(String.self, forKey: .formula)
        self.formulaStatus = try c.decodeIfPresent(LiquidLibraryFormulaStatus.self, forKey: .formulaStatus)
            ?? .formulationUnknown
        self.provenance = try c.decodeIfPresent(LiquidLibraryProvenance.self, forKey: .provenance)
            ?? .researchOnly
        self.physicsRefID = try c.decodeIfPresent(String.self, forKey: .physicsRefID)
        self.temperatureCRange = try c.decodeIfPresent([Double].self, forKey: .temperatureCRange)
        self.recitation = try c.decode(String.self, forKey: .recitation)
        self.parameters = try c.decode([LiquidLibraryMVPParameter].self, forKey: .parameters)
    }
}

public struct LiquidLibraryMVPFile: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let libraryVersion: String
    public let hardwareTarget: String?
    public let apparatusProfileID: String?
    public let decision: LiquidLibraryMVPDecisionConfig
    public let entries: [LiquidLibraryMVPEntry]

    private enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case libraryVersion = "library_version"
        case hardwareTarget = "hardware_target"
        case apparatusProfileID = "apparatus_profile_id"
        case decision
        case entries
    }

    public init(
        schemaVersion: String = "1.0",
        libraryVersion: String = "LA-LIB-1.0",
        hardwareTarget: String? = nil,
        apparatusProfileID: String? = nil,
        decision: LiquidLibraryMVPDecisionConfig = LiquidLibraryMVPDecisionConfig(),
        entries: [LiquidLibraryMVPEntry]
    ) {
        self.schemaVersion = schemaVersion
        self.libraryVersion = libraryVersion
        self.hardwareTarget = hardwareTarget
        self.apparatusProfileID = apparatusProfileID
        self.decision = decision
        self.entries = entries
    }
}

public struct LiquidLibraryMVPParameterMiss: Equatable, Sendable {
    public let parameterID: String
    public let normalizedMiss: Double?
    public let withinTolerance: Bool
    public let status: String
}

public struct LiquidLibraryMVPRankedCandidate: Equatable, Sendable {
    public let entryID: String
    public let displayName: String
    public let formula: String
    public let formulaStatus: LiquidLibraryFormulaStatus
    public let provenance: LiquidLibraryProvenance
    public let recitation: String
    public let distance: Double
    public let details: [LiquidLibraryMVPParameterMiss]
}

public struct LiquidLibraryMVPResult: Equatable, Sendable {
    public let outcome: LiquidLibraryMVPOutcome
    public let entryID: String?
    public let displayName: String?
    public let formula: String?
    public let formulaStatus: LiquidLibraryFormulaStatus?
    public let provenance: LiquidLibraryProvenance?
    public let recitation: String?
    public let distance: Double?
    public let reason: String?
    public let bestCandidate: LiquidLibraryMVPRankedCandidate?
    public let secondCandidate: LiquidLibraryMVPRankedCandidate?
    public let parameterBreakdown: [LiquidLibraryMVPParameterMiss]
    public let ranking: [LiquidLibraryMVPRankedCandidate]
}

/// Scientifically bounded catalog metadata distinguishing pure molecular formulas (`PURE_COMPOUND`)
/// from mixture composition descriptions (`MIXTURE_DESCRIPTION`).
public struct LiquidLibraryRecitationMetadata: Equatable, Sendable {
    public let entryID: String
    public let displayName: String
    public let formula: String
    public let formulaStatus: LiquidLibraryFormulaStatus
    public let recitation: String
}

public enum LiquidLibraryMVPMatcher {
    /// Returns scientifically accurate pure-compound vs. mixture metadata for known library classes.
    public static func metadata(forTargetID targetID: String, fallbackDisplayName: String? = nil, fallbackFormula: String? = nil) -> LiquidLibraryRecitationMetadata {
        let key = targetID.uppercased()
        switch key {
        case CalibratedAcousticPrototype.emptyContainerTargetID, "EMPTY_VESSEL":
            return LiquidLibraryRecitationMetadata(
                entryID: "EMPTY_CONTAINER",
                displayName: "Empty Container",
                formula: "Dry air-filled vessel; no liquid present",
                formulaStatus: .mixtureDescription,
                recitation: "Closest library match: Empty Container. Dry vessel baseline with no liquid detected."
            )
        case "WATER_DISTILLED":
            return LiquidLibraryRecitationMetadata(
                entryID: "WATER_DISTILLED",
                displayName: "Distilled Water",
                formula: "H₂O",
                formulaStatus: .pureCompound,
                recitation: "Closest library match: Distilled Water. Stored molecular formula: H 2 O."
            )
        case "H2O_DIST", "WATER_TAP_LOCAL":
            return LiquidLibraryRecitationMetadata(
                entryID: key == "WATER_TAP_LOCAL" ? "WATER_TAP_LOCAL" : "H2O_DIST",
                displayName: key == "WATER_TAP_LOCAL" ? "Tap Water" : "Water",
                formula: "Predominantly H₂O; dissolved constituents vary by source",
                formulaStatus: .mixtureDescription,
                recitation: "Closest library match: \(key == "WATER_TAP_LOCAL" ? "Tap Water" : "Water"). Library description: predominantly H 2 O with source-dependent dissolved constituents."
            )
        case "OIL_VEG", "OIL_VEG_SOY", "OIL_SOY_GREAT_VALUE":
            let name = key == "OIL_SOY_GREAT_VALUE" ? "Great Value Soybean Vegetable Oil" : "Cooking or Vegetable Oil"
            return LiquidLibraryRecitationMetadata(
                entryID: key,
                displayName: name,
                formula: "Mixture of plant triglycerides; not a single chemical formula",
                formulaStatus: .mixtureDescription,
                recitation: "Closest library match: \(name). Library description: a mixture of plant triglycerides."
            )
        case "NACL_AQ", "NACL_AQ_BRINE_MED":
            return LiquidLibraryRecitationMetadata(
                entryID: key,
                displayName: "Salt Water",
                formula: "Aqueous mixture of water (H₂O) and dissolved sodium chloride (NaCl)",
                formulaStatus: .mixtureDescription,
                recitation: "Closest library match: Salt Water. Library description: water with dissolved sodium chloride."
            )
        case "VIN_WHITE", "VIN_WHITE_5PCT":
            return LiquidLibraryRecitationMetadata(
                entryID: key,
                displayName: "Vinegar",
                formula: "Aqueous mixture of water (H₂O) and dilute acetic acid (C₂H₄O₂)",
                formulaStatus: .mixtureDescription,
                recitation: "Closest library match: Vinegar. Library description: water with dilute acetic acid."
            )
        case "H2O2_AQ":
            return LiquidLibraryRecitationMetadata(
                entryID: "H2O2_AQ",
                displayName: "Hydrogen Peroxide Solution",
                formula: "Aqueous mixture of water (H₂O) and dilute hydrogen peroxide (H₂O₂)",
                formulaStatus: .mixtureDescription,
                recitation: "Closest library match: Hydrogen Peroxide Solution. Library description: water with dilute hydrogen peroxide."
            )
        case "MILK_DAIRY", "MILK_WHOLE":
            return LiquidLibraryRecitationMetadata(
                entryID: key,
                displayName: "Milk",
                formula: "Aqueous emulsion of water, lactose, milk proteins, and lipids",
                formulaStatus: .mixtureDescription,
                recitation: "Closest library match: Milk. Library description: an aqueous emulsion of water, lactose, proteins, and milk fat."
            )
        case "COFFEE_DARK":
            return LiquidLibraryRecitationMetadata(
                entryID: "COFFEE_DARK",
                displayName: "Coffee",
                formula: "Brewed aqueous mixture of water, coffee solutes, and caffeine",
                formulaStatus: .mixtureDescription,
                recitation: "Closest library match: Coffee. Library description: brewed water extract containing dissolved coffee solutes and caffeine."
            )
        case "CITRUS_JUICE":
            return LiquidLibraryRecitationMetadata(
                entryID: "CITRUS_JUICE",
                displayName: "Citrus Juice",
                formula: "Aqueous mixture of water, citric acid, and natural fruit sugars",
                formulaStatus: .mixtureDescription,
                recitation: "Closest library match: Citrus Juice. Library description: water with citric acid and natural fruit sugars."
            )
        case "SUC_AQ":
            return LiquidLibraryRecitationMetadata(
                entryID: "SUC_AQ",
                displayName: "Sweetened Beverage",
                formula: "Aqueous mixture of water and dissolved sugars",
                formulaStatus: .mixtureDescription,
                recitation: "Closest library match: Sweetened Beverage. Library description: water with dissolved sugars."
            )
        case "ISOPROPYL_ALC":
            return LiquidLibraryRecitationMetadata(
                entryID: "ISOPROPYL_ALC",
                displayName: "Rubbing Alcohol Solution",
                formula: "Aqueous mixture of water and isopropyl alcohol (C₃H₈O)",
                formulaStatus: .mixtureDescription,
                recitation: "Closest library match: Rubbing Alcohol Solution. Library description: water mixed with isopropyl alcohol."
            )
        case "SELTZER_CARBONATED":
            return LiquidLibraryRecitationMetadata(
                entryID: "SELTZER_CARBONATED",
                displayName: "Carbonated Seltzer",
                formula: "Carbonated water containing dissolved carbon dioxide (CO₂)",
                formulaStatus: .mixtureDescription,
                recitation: "Closest library match: Carbonated Seltzer. Library description: water with dissolved carbon dioxide."
            )
        case "COLA_CARBONATED":
            return LiquidLibraryRecitationMetadata(
                entryID: "COLA_CARBONATED",
                displayName: "Cola",
                formula: "Carbonated aqueous mixture of water, sugars, caramel, and food acids",
                formulaStatus: .mixtureDescription,
                recitation: "Closest library match: Cola. Library description: carbonated water with sugars, caramel, and food acids."
            )
        case "ETHANOL_PURE", "ETOH_PURE":
            return LiquidLibraryRecitationMetadata(
                entryID: key,
                displayName: "Ethanol",
                formula: "C₂H₆O",
                formulaStatus: .pureCompound,
                recitation: "Closest library match: Ethanol. Stored molecular formula: C 2 H 6 O."
            )
        case "ACETIC_ACID_PURE":
            return LiquidLibraryRecitationMetadata(
                entryID: "ACETIC_ACID_PURE",
                displayName: "Acetic Acid",
                formula: "C₂H₄O₂",
                formulaStatus: .pureCompound,
                recitation: "Closest library match: Acetic Acid. Stored molecular formula: C 2 H 4 O 2."
            )
        case "HYDROGEN_PEROXIDE_PURE":
            return LiquidLibraryRecitationMetadata(
                entryID: "HYDROGEN_PEROXIDE_PURE",
                displayName: "Hydrogen Peroxide",
                formula: "H₂O₂",
                formulaStatus: .pureCompound,
                recitation: "Closest library match: Hydrogen Peroxide. Stored molecular formula: H 2 O 2."
            )
        default:
            let name = (fallbackDisplayName?.isEmpty == false ? fallbackDisplayName! : targetID)
                .replacingOccurrences(of: " / ", with: " or ")
            let desc = (fallbackFormula?.isEmpty == false ? fallbackFormula! : "Stored library reference")
            return LiquidLibraryRecitationMetadata(
                entryID: targetID,
                displayName: name,
                formula: desc,
                formulaStatus: .formulationUnknown,
                recitation: "Closest library match: \(name). Library description: \(desc)."
            )
        }
    }

    /// Resolves pure-compound vs. mixture metadata directly from a consumer scan item.
    public static func metadata(for item: ConsumerScanItem) -> LiquidLibraryRecitationMetadata? {
        if item.status == .emptyContainer {
            return metadata(forTargetID: CalibratedAcousticPrototype.emptyContainerTargetID)
        }
        guard item.status == .referenceMatch else { return nil }
        let lower = item.title.lowercased()
        if lower.contains("distilled water") {
            return metadata(forTargetID: "WATER_DISTILLED")
        }
        if lower.contains("tap water") {
            return metadata(forTargetID: "WATER_TAP_LOCAL")
        }
        if lower == "ethanol" || lower.contains("pure ethanol") {
            return metadata(forTargetID: "ETHANOL_PURE")
        }
        if lower == "acetic acid" || lower.contains("pure acetic acid") {
            return metadata(forTargetID: "ACETIC_ACID_PURE")
        }
        if lower == "hydrogen peroxide" || lower.contains("pure hydrogen peroxide") {
            return metadata(forTargetID: "HYDROGEN_PEROXIDE_PURE")
        }
        if let profile = ReferenceLiquidProfile.matchingProfile(for: item) {
            return metadata(
                forTargetID: profile.id,
                fallbackDisplayName: profile.displayName,
                fallbackFormula: profile.formulaDisplay
            )
        }
        if lower == "water" {
            return metadata(forTargetID: "H2O_DIST")
        }
        if lower.contains("oil") {
            return metadata(forTargetID: "OIL_VEG")
        }
        return metadata(
            forTargetID: item.title,
            fallbackDisplayName: item.title,
            fallbackFormula: item.formulaDisplay
        )
    }

    /// Extracts the standardized LA-LIB-1.0 feature dictionary directly from the app's measured acoustic features.
    public static func featureDictionary(from features: ExtractedConsumerFeatures) -> [String: Double] {
        var map: [String: Double] = [
            "dominant_peak_hz": features.dominantPeakHz,
            "centroid_hz": features.spectralCentroidHz
        ]
        let f1 = features.modalVector?.frequenciesHz.first.flatMap { $0 }
        map["modal_f1_hz"] = (f1?.isFinite == true && (f1 ?? 0) > 0) ? f1! : features.dominantPeakHz
        if features.subBandShapeDB.count > 0 { map["sub0_db"] = features.subBandShapeDB[0] }
        if features.subBandShapeDB.count > 1 { map["sub1_db"] = features.subBandShapeDB[1] }
        if features.subBandShapeDB.count > 2 { map["sub2_db"] = features.subBandShapeDB[2] }
        return map
    }

    /// Builds a valid LA-LIB-1.0 JSON library from the app's trained `CalibratedAcousticPrototype`s
    /// (replacing placeholder centers/tolerances with frozen trained centers and robust operating tolerances).
    public static func buildLibrary(
        from prototypes: [CalibratedAcousticPrototype],
        geometryCondition: String? = nil,
        decision: LiquidLibraryMVPDecisionConfig = LiquidLibraryMVPDecisionConfig()
    ) -> LiquidLibraryMVPFile? {
        let filtered = prototypes.filter { proto in
            guard let geom = geometryCondition, !geom.isEmpty else { return true }
            return (proto.geometryCondition ?? "").isEmpty || proto.geometryCondition == geom
        }
        guard !filtered.isEmpty else { return nil }

        // Keep newest trained prototype per targetID so blind scans never duplicate entries
        var latestByTarget: [String: CalibratedAcousticPrototype] = [:]
        for proto in filtered {
            if let existing = latestByTarget[proto.targetID] {
                if proto.createdAt >= existing.createdAt {
                    latestByTarget[proto.targetID] = proto
                }
            } else {
                latestByTarget[proto.targetID] = proto
            }
        }

        var entries: [LiquidLibraryMVPEntry] = []
        for targetID in latestByTarget.keys.sorted() {
            guard let proto = latestByTarget[targetID] else { continue }
            let feats = featureDictionary(from: proto.features)
            let scales = proto.featureStdDevs ?? [:]
            let meta = metadata(forTargetID: proto.targetID)

            let peakTol = max(35.0, (scales["dominant_peak_hz"] ?? scales["modal_f1_hz"] ?? 35.0) * 2.5)
            let centTol = max(55.0, (scales["spectral_centroid_hz"] ?? 55.0) * 2.5)
            let sub0Tol = max(0.75, (scales["subband_0_db"] ?? 0.75) * 2.5)
            let sub1Tol = max(0.75, (scales["subband_1_db"] ?? 0.75) * 2.5)
            let sub2Tol = max(0.75, (scales["subband_2_db"] ?? 0.75) * 2.5)

            var params: [LiquidLibraryMVPParameter] = [
                LiquidLibraryMVPParameter(
                    id: "dominant_peak_hz",
                    center: feats["dominant_peak_hz"] ?? 0.0,
                    tolerance: peakTol,
                    weight: 1.0
                ),
                LiquidLibraryMVPParameter(
                    id: "centroid_hz",
                    center: feats["centroid_hz"] ?? 0.0,
                    tolerance: centTol,
                    weight: 1.0
                )
            ]
            if let s0 = feats["sub0_db"] {
                params.append(LiquidLibraryMVPParameter(id: "sub0_db", center: s0, tolerance: sub0Tol, weight: 1.0))
            }
            if let s1 = feats["sub1_db"] {
                params.append(LiquidLibraryMVPParameter(id: "sub1_db", center: s1, tolerance: sub1Tol, weight: 1.0))
            }
            if let s2 = feats["sub2_db"] {
                params.append(LiquidLibraryMVPParameter(id: "sub2_db", center: s2, tolerance: sub2Tol, weight: 1.0))
            }

            entries.append(
                LiquidLibraryMVPEntry(
                    entryID: meta.entryID,
                    displayName: meta.displayName,
                    formula: meta.formula,
                    formulaStatus: meta.formulaStatus,
                    provenance: .empiricallyTrained,
                    recitation: meta.recitation,
                    parameters: params
                )
            )
        }

        guard !entries.isEmpty else { return nil }
        return LiquidLibraryMVPFile(
            schemaVersion: "1.0",
            libraryVersion: "LA-LIB-1.0-TRAINED",
            hardwareTarget: "IPHONE_AUDIBLE_CONTACT",
            apparatusProfileID: "LA-APP-IPHONE14PM-PLASTIC-DRY-01",
            decision: decision,
            entries: entries
        )
    }

    /// Exports the trained library as pretty-printed `LA-LIB-1.0` JSON compatible with `liquid_library_matcher.py`.
    public static func exportLibraryJSON(
        from prototypes: [CalibratedAcousticPrototype],
        geometryCondition: String? = nil
    ) -> String? {
        guard let lib = buildLibrary(from: prototypes, geometryCondition: geometryCondition) else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(lib) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Bit-identical Swift implementation of `liquid_library_matcher.py`'s `identify(features, library)`.
    public static func identify(
        features: [String: Double],
        library: LiquidLibraryMVPFile
    ) -> LiquidLibraryMVPResult {
        guard !features.isEmpty, !library.entries.isEmpty else {
            return LiquidLibraryMVPResult(
                outcome: .invalid,
                entryID: nil,
                displayName: nil,
                formula: nil,
                formulaStatus: nil,
                provenance: nil,
                recitation: nil,
                distance: nil,
                reason: "Missing feature vector or library entries",
                bestCandidate: nil,
                secondCandidate: nil,
                parameterBreakdown: [],
                ranking: []
            )
        }

        var ranked: [LiquidLibraryMVPRankedCandidate] = []
        ranked.reserveCapacity(library.entries.count)

        for entry in library.entries {
            let (dist, details) = distance(features: features, entry: entry)
            ranked.append(
                LiquidLibraryMVPRankedCandidate(
                    entryID: entry.entryID,
                    displayName: entry.displayName,
                    formula: entry.formula,
                    formulaStatus: entry.formulaStatus,
                    provenance: entry.provenance,
                    recitation: entry.recitation,
                    distance: dist,
                    details: details
                )
            )
        }

        ranked.sort { lhs, rhs in
            if lhs.distance == rhs.distance {
                return lhs.entryID < rhs.entryID
            }
            return lhs.distance < rhs.distance
        }

        let best = ranked[0]
        let second = ranked.count > 1 ? ranked[1] : nil
        let threshold = library.decision.acceptDistance
        let margin = library.decision.minimumMargin

        if !best.distance.isFinite || best.distance > threshold {
            return LiquidLibraryMVPResult(
                outcome: .unknown,
                entryID: nil,
                displayName: nil,
                formula: nil,
                formulaStatus: nil,
                provenance: nil,
                recitation: nil,
                distance: best.distance.isFinite ? best.distance : nil,
                reason: "No library entry passed the frozen acceptance distance",
                bestCandidate: best,
                secondCandidate: second,
                parameterBreakdown: best.details,
                ranking: ranked
            )
        }

        if let second, (second.distance - best.distance) < margin {
            return LiquidLibraryMVPResult(
                outcome: .ambiguous,
                entryID: nil,
                displayName: nil,
                formula: nil,
                formulaStatus: nil,
                provenance: nil,
                recitation: nil,
                distance: best.distance,
                reason: "Best and second-best entries are too close",
                bestCandidate: best,
                secondCandidate: second,
                parameterBreakdown: best.details,
                ranking: ranked
            )
        }

        return LiquidLibraryMVPResult(
            outcome: .match,
            entryID: best.entryID,
            displayName: best.displayName,
            formula: best.formula,
            formulaStatus: best.formulaStatus,
            provenance: best.provenance,
            recitation: best.recitation,
            distance: best.distance,
            reason: nil,
            bestCandidate: best,
            secondCandidate: second,
            parameterBreakdown: best.details,
            ranking: ranked
        )
    }

    private static func distance(
        features: [String: Double],
        entry: LiquidLibraryMVPEntry
    ) -> (Double, [LiquidLibraryMVPParameterMiss]) {
        guard !entry.parameters.isEmpty else {
            return (.infinity, [])
        }
        var total = 0.0
        var weightSum = 0.0
        var details: [LiquidLibraryMVPParameterMiss] = []
        details.reserveCapacity(entry.parameters.count)

        for p in entry.parameters {
            guard let val = features[p.id] else {
                return (
                    .infinity,
                    [LiquidLibraryMVPParameterMiss(parameterID: p.id, normalizedMiss: nil, withinTolerance: false, status: "MISSING")]
                )
            }
            guard val.isFinite else {
                return (
                    .infinity,
                    [LiquidLibraryMVPParameterMiss(parameterID: p.id, normalizedMiss: nil, withinTolerance: false, status: "NON_FINITE")]
                )
            }
            let tol = max(p.tolerance, 1e-12)
            let z = abs(val - p.center) / tol
            let w = max(0.0, p.weight)
            total += w * z * z
            weightSum += w
            details.append(
                LiquidLibraryMVPParameterMiss(
                    parameterID: p.id,
                    normalizedMiss: z,
                    withinTolerance: z <= 1.0,
                    status: z <= 1.0 ? "WITHIN_TOLERANCE" : "OUTSIDE_TOLERANCE"
                )
            )
        }

        return (sqrt(total / max(weightSum, 1e-12)), details)
    }
}
