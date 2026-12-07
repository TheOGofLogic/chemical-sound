import Foundation

// MARK: - Provenance Tiers (Strictly Separating Science Reference vs. Instrument Measurement)

/// Strict provenance classification preventing textbook literature properties from ever being
/// misrepresented as live smartphone measurements.
public enum AttributeProvenance: String, Codable, Equatable, CaseIterable, Sendable {
    case reference = "REFERENCE"
    case measured = "MEASURED"
    case derivedExperimental = "DERIVED_EXPERIMENTAL"
    case unvalidated = "UNVALIDATED"

    public var badgeLabel: String {
        switch self {
        case .reference: return "REFERENCE"
        case .measured: return "MEASURED"
        case .derivedExperimental: return "DERIVED / EXPERIMENTAL"
        case .unvalidated: return "UNVALIDATED"
        }
    }
}

/// Six canonical physical-acoustic domains organizing each Physical-Acoustic Signature Library entry.
public enum PhysicalAcousticDomainID: String, Codable, Equatable, CaseIterable, Identifiable, Sendable {
    case domainAPropagation = "DOMAIN_A_PROPAGATION"
    case domainBAttenuation = "DOMAIN_B_ATTENUATION"
    case domainCResonance = "DOMAIN_C_RESONANCE"
    case domainDNonlinear = "DOMAIN_D_NONLINEAR"
    case domainEInterface = "DOMAIN_E_INTERFACE"
    case domainFReference = "DOMAIN_F_REFERENCE"

    public var id: String { rawValue }

    public var shortTitle: String {
        switch self {
        case .domainAPropagation: return "Domain A: Propagation"
        case .domainBAttenuation: return "Domain B: Attenuation"
        case .domainCResonance: return "Domain C: Resonance"
        case .domainDNonlinear: return "Domain D: Nonlinear Response"
        case .domainEInterface: return "Domain E: Interface & Coupling"
        case .domainFReference: return "Domain F: Reference Physics"
        }
    }

    /// Default provenance of this domain on the current iPhone audible speaker/mic apparatus.
    public var phoneApparatusProvenance: AttributeProvenance {
        switch self {
        case .domainAPropagation: return .unvalidated
        case .domainBAttenuation: return .measured
        case .domainCResonance: return .measured
        case .domainDNonlinear: return .unvalidated
        case .domainEInterface: return .derivedExperimental
        case .domainFReference: return .reference
        }
    }
}

// MARK: - Domain F: Temperature-Conditioned Reference Physical Properties (SI Literature Only)

/// Traceable SI reference physical properties loaded from `Assets/physics_properties_v1.json` (NIST / IAPWS-95).
/// Strictly labeled `REFERENCE`—never participates directly in acoustic distance scoring and never claimed as phone-measured.
public struct ReferencePhysicalProperties: Codable, Equatable, Sendable {
    public let substanceID: String
    public let referenceTemperatureC: Double
    public let pressureKPa: Double
    public let phase: String
    public let densityKgPerM3: Double?
    public let soundSpeedMPerS: Double?
    public let thermalVelocitySlopeMPerSK: Double?
    public let dynamicViscosityPaS: Double?
    public let acousticImpedanceRayl: Double?
    public let attenuationDBPerMAt1MHz: Double?
    public let nonlinearParameterBOverA: Double?
    public let surfaceTensionMNPerM: Double?
    public let dispersionNote: String?
    public let uncertaintyNote: String?
    public let sourceCitation: String?

    public var acousticImpedanceMRayl: Double? {
        acousticImpedanceRayl.map { $0 / 1_000_000.0 }
    }

    public init(
        substanceID: String,
        referenceTemperatureC: Double = 20.0,
        pressureKPa: Double = 101.325,
        phase: String = "LIQUID",
        densityKgPerM3: Double? = nil,
        soundSpeedMPerS: Double? = nil,
        thermalVelocitySlopeMPerSK: Double? = nil,
        dynamicViscosityPaS: Double? = nil,
        acousticImpedanceRayl: Double? = nil,
        attenuationDBPerMAt1MHz: Double? = nil,
        nonlinearParameterBOverA: Double? = nil,
        surfaceTensionMNPerM: Double? = nil,
        dispersionNote: String? = nil,
        uncertaintyNote: String? = nil,
        sourceCitation: String? = nil
    ) {
        self.substanceID = substanceID
        self.referenceTemperatureC = referenceTemperatureC
        self.pressureKPa = pressureKPa
        self.phase = phase
        self.densityKgPerM3 = densityKgPerM3
        self.soundSpeedMPerS = soundSpeedMPerS
        self.thermalVelocitySlopeMPerSK = thermalVelocitySlopeMPerSK
        self.dynamicViscosityPaS = dynamicViscosityPaS
        self.acousticImpedanceRayl = acousticImpedanceRayl
        self.attenuationDBPerMAt1MHz = attenuationDBPerMAt1MHz
        self.nonlinearParameterBOverA = nonlinearParameterBOverA
        self.surfaceTensionMNPerM = surfaceTensionMNPerM
        self.dispersionNote = dispersionNote
        self.uncertaintyNote = uncertaintyNote
        self.sourceCitation = sourceCitation
    }
}

// MARK: - Per-Domain Agreement Breakdown (Attached to CandidateMatch)

/// Per-domain similarity/distance contribution so multi-domain agreement is inspectable
/// rather than hidden inside a single scalar peak or distance number.
public struct DomainAgreementScore: Codable, Equatable, Identifiable, Sendable {
    public var id: String { domain.rawValue }
    public let domain: PhysicalAcousticDomainID
    public let provenance: AttributeProvenance
    public let distance: Double?
    public let agreementScore: Double?
    public let comparedFeatureCount: Int
    public let statusNote: String

    public init(
        domain: PhysicalAcousticDomainID,
        provenance: AttributeProvenance,
        distance: Double?,
        agreementScore: Double?,
        comparedFeatureCount: Int,
        statusNote: String
    ) {
        self.domain = domain
        self.provenance = provenance
        self.distance = distance
        self.agreementScore = agreementScore
        self.comparedFeatureCount = comparedFeatureCount
        self.statusNote = statusNote
    }
}

/// Maps `AFV-1.0` feature indices (0..<15) into Domains B, C, and E while keeping Domains A and D honestly marked unvalidated on phone audio.
public enum AFVDomainPartition {
    /// Domain B (Attenuation): decaySlope (1), midToHighBandDB (3), subBandEnergy1..6 (5..10)
    public static let domainBAttenuationIndices: [Int] = [1, 3, 5, 6, 7, 8, 9, 10]
    /// Domain C (Resonance): dominantPeakHz (0), spectralCentroidHz (2), modalPeak1..4 (11..14)
    public static let domainCResonanceIndices: [Int] = [0, 2, 11, 12, 13, 14]
    /// Domain E (Interface / Coupling): highFreqScatterDB (4)
    public static let domainEInterfaceIndices: [Int] = [4]

    public static func evaluateDomains(
        vector: AcousticFeatureVector,
        signature: AcousticSignature
    ) -> [DomainAgreementScore] {
        let vals = vector.orderedOptionalValues()
        let stats = signature.statistics

        func scoreIndices(
            _ indices: [Int],
            domain: PhysicalAcousticDomainID,
            provenance: AttributeProvenance,
            activeNote: String
        ) -> DomainAgreementScore {
            var sq = 0.0
            var wSum = 0.0
            var used = 0
            for j in indices where j < vals.count && j < stats.mean.count {
                guard let x = vals[j], x.isFinite,
                      let mu = stats.mean[j], mu.isFinite else {
                    continue
                }
                let rawSD = (j < stats.standardDeviation.count ? stats.standardDeviation[j] : nil) ?? 0.0
                let floor = j < stats.varianceFloors.count ? stats.varianceFloors[j] : 1.0
                let denom = max(rawSD, floor)
                let w = j < stats.featureWeights.count ? stats.featureWeights[j] : 1.0
                let z = (x - mu) / denom
                sq += w * z * z
                wSum += w
                used += 1
            }
            guard used > 0, wSum > 0 else {
                return DomainAgreementScore(
                    domain: domain,
                    provenance: .unvalidated,
                    distance: nil,
                    agreementScore: nil,
                    comparedFeatureCount: 0,
                    statusNote: "No valid features available"
                )
            }
            let d = sqrt(sq / wSum)
            let agree = d.isFinite ? exp(-0.5 * d) : 0.0
            return DomainAgreementScore(
                domain: domain,
                provenance: provenance,
                distance: d,
                agreementScore: agree,
                comparedFeatureCount: used,
                statusNote: "\(used)/\(indices.count) \(activeNote)"
            )
        }

        return [
            DomainAgreementScore(
                domain: .domainAPropagation,
                provenance: .unvalidated,
                distance: nil,
                agreementScore: nil,
                comparedFeatureCount: 0,
                statusNote: "Unvalidated on phone audio (requires calibrated MHz/path-length sensor)"
            ),
            scoreIndices(
                domainBAttenuationIndices,
                domain: .domainBAttenuation,
                provenance: .measured,
                activeNote: "attenuation/decay features"
            ),
            scoreIndices(
                domainCResonanceIndices,
                domain: .domainCResonance,
                provenance: .measured,
                activeNote: "resonance peak features"
            ),
            DomainAgreementScore(
                domain: .domainDNonlinear,
                provenance: .unvalidated,
                distance: nil,
                agreementScore: nil,
                comparedFeatureCount: 0,
                statusNote: "Unvalidated on smartphone speaker/mic apparatus"
            ),
            scoreIndices(
                domainEInterfaceIndices,
                domain: .domainEInterface,
                provenance: .derivedExperimental,
                activeNote: "HF scatter / coupling feature"
            )
        ]
    }
}

// MARK: - Loader for Assets/physics_properties_v1.json (Traceable SI Reference Layer)

private struct RawPhysicsCatalogFile: Decodable {
    let substances: [RawPhysicsSubstance]
}

private struct RawPhysicsSubstance: Decodable {
    let substanceID: String
    let phase: String?
    let temperatureC: Double?
    let pressureKPa: Double?
    let densityKgPerM3: Double?
    let soundSpeedMPerS: Double?
    let dynamicViscosityPaS: Double?
    let acousticImpedanceRayl: Double?
    let attenuationDBPerMAt1MHz: Double?
    let uncertaintyNote: String?
    let sourceCitation: String?

    private enum CodingKeys: String, CodingKey {
        case substanceID = "substance_id"
        case phase
        case temperatureC = "temperature_c"
        case pressureKPa = "pressure_kpa"
        case densityKgPerM3 = "density_kg_m3"
        case soundSpeedMPerS = "sound_speed_m_s"
        case dynamicViscosityPaS = "dynamic_viscosity_pa_s"
        case acousticImpedanceRayl = "acoustic_impedance_rayl"
        case attenuationDBPerMAt1MHz = "attenuation_db_per_m_at_1mhz"
        case uncertaintyNote = "uncertainty_note"
        case sourceCitation = "source_citation"
    }
}

public enum ReferencePhysicsCatalogLoader {
    /// Supplemental established 20 °C acoustic literature constants (B/A, surface tension, thermal slope, dispersion)
    /// paired strictly with traceable SI anchors; omitted (`nil`) wherever not established.
    private struct SupplementalConstants {
        let thermalSlope: Double?
        let bOverA: Double?
        let surfaceTension: Double?
        let dispersionNote: String?
    }

    private static let supplementalBySubstanceID: [String: SupplementalConstants] = [
        "AIR_DRY_20C": SupplementalConstants(
            thermalSlope: 0.60,
            bOverA: 0.40,
            surfaceTension: nil,
            dispersionNote: "Negligible at audible frequencies in dry air"
        ),
        "WATER_DISTILLED": SupplementalConstants(
            thermalSlope: 2.9,
            bOverA: 5.0,
            surfaceTension: 72.8,
            dispersionNote: "Negligible (<0.01%) across 1 kHz–100 MHz in pure liquid H₂O"
        ),
        "WATER_TAP_LOCAL": SupplementalConstants(
            thermalSlope: 2.9,
            bOverA: 5.0,
            surfaceTension: 72.5,
            dispersionNote: "Negligible in low-TDS potable water"
        ),
        "OIL_SOY_GREAT_VALUE": SupplementalConstants(
            thermalSlope: -3.2,
            bOverA: 9.6,
            surfaceTension: 32.0,
            dispersionNote: "Mild visco-thermal relaxation dispersion at MHz frequencies"
        ),
        "VINEGAR_WHITE_5PCT": SupplementalConstants(
            thermalSlope: 2.6,
            bOverA: nil,
            surfaceTension: 63.0,
            dispersionNote: "Slight aqueous acetic-acid relaxation above 1 MHz"
        ),
        "BRINE_NACL_20PCT": SupplementalConstants(
            thermalSlope: 2.1,
            bOverA: 5.8,
            surfaceTension: 79.0,
            dispersionNote: "Low bulk dispersion; elevated ionic velocity & impedance"
        ),
        "ETHANOL_PURE": SupplementalConstants(
            thermalSlope: -3.4,
            bOverA: 10.5,
            surfaceTension: 22.3,
            dispersionNote: "Low bulk dispersion; strong negative thermal slope"
        ),
        "ISOPROPANOL_70_AQ": SupplementalConstants(
            thermalSlope: -3.0,
            bOverA: nil,
            surfaceTension: 25.0,
            dispersionNote: "Binary alcohol-water relaxation dispersion"
        ),
        "GLYCERIN_PURE": SupplementalConstants(
            thermalSlope: -2.2,
            bOverA: 9.0,
            surfaceTension: 63.4,
            dispersionNote: "Strong viscous relaxation dispersion & high attenuation"
        ),
        "HYDROGEN_PEROXIDE_PURE": SupplementalConstants(
            thermalSlope: nil,
            bOverA: nil,
            surfaceTension: 80.4,
            dispersionNote: "Reference anhydrous literature values only"
        )
    ]

    /// Maps Chemical Library IDs (`catalog_v1_100plus.json` / core records) to canonical `physics_properties_v1.json` substance IDs.
    public static let chemicalIDToPhysicsSubstanceID: [String: String] = [
        "EMPTY_VESSEL_CTRL": "AIR_DRY_20C",
        "H2O_DIST": "WATER_DISTILLED",
        "H2O_TAP": "WATER_TAP_LOCAL",
        "OIL_VEG_SOY": "OIL_SOY_GREAT_VALUE",
        "OIL_VEG": "OIL_SOY_GREAT_VALUE",
        "VIN_WHITE_5PCT": "VINEGAR_WHITE_5PCT",
        "VIN_WHITE": "VINEGAR_WHITE_5PCT",
        "NACL_AQ_BRINE_MED": "BRINE_NACL_20PCT",
        "NACL_AQ": "BRINE_NACL_20PCT",
        "IPA_70_AQ": "ISOPROPANOL_70_AQ",
        "ISOPROPYL_ALC": "ISOPROPANOL_70_AQ",
        "ETHANOL_PURE": "ETHANOL_PURE",
        "GLYCERIN_PURE": "GLYCERIN_PURE",
        "GLYCERIN_50PCT_WATER_AQ": "GLYCERIN_50PCT_WATER_AQ",
        "H2O2_AQ": "HYDROGEN_PEROXIDE_PURE",
        "ACETIC_ACID_PURE": "ACETIC_ACID_PURE"
    ]

    private static let cachedBySubstanceID: [String: ReferencePhysicalProperties] = {
        var map = loadFromJSON()
        // Built-in minimal fallback for headless swift test if cwd lacks Assets/
        if map["WATER_DISTILLED"] == nil {
            map["WATER_DISTILLED"] = ReferencePhysicalProperties(
                substanceID: "WATER_DISTILLED",
                referenceTemperatureC: 20.0,
                pressureKPa: 101.325,
                phase: "LIQUID",
                densityKgPerM3: 998.2,
                soundSpeedMPerS: 1482.3,
                thermalVelocitySlopeMPerSK: 2.9,
                dynamicViscosityPaS: 0.001002,
                acousticImpedanceRayl: 1_479_631.9,
                attenuationDBPerMAt1MHz: 0.217,
                nonlinearParameterBOverA: 5.0,
                surfaceTensionMNPerM: 72.8,
                dispersionNote: "Negligible (<0.01%) across 1 kHz–100 MHz in pure liquid H₂O",
                uncertaintyNote: "IAPWS-95 standard precision (293.15 K)",
                sourceCitation: "NIST Chemistry WebBook / IAPWS-95 (293.15 K, 101.325 kPa)"
            )
        }
        if map["AIR_DRY_20C"] == nil {
            map["AIR_DRY_20C"] = ReferencePhysicalProperties(
                substanceID: "AIR_DRY_20C",
                referenceTemperatureC: 20.0,
                pressureKPa: 101.325,
                phase: "GAS",
                densityKgPerM3: 1.204,
                soundSpeedMPerS: 343.2,
                thermalVelocitySlopeMPerSK: 0.60,
                dynamicViscosityPaS: 0.0000181,
                acousticImpedanceRayl: 413.21,
                attenuationDBPerMAt1MHz: nil,
                nonlinearParameterBOverA: 0.40,
                surfaceTensionMNPerM: nil,
                dispersionNote: "Negligible at audible frequencies in dry air",
                uncertaintyNote: "ISO 2533 Standard Atmosphere",
                sourceCitation: "NIST Chemistry WebBook / ISO 2533 (293.15 K)"
            )
        }
        if map["OIL_SOY_GREAT_VALUE"] == nil {
            map["OIL_SOY_GREAT_VALUE"] = ReferencePhysicalProperties(
                substanceID: "OIL_SOY_GREAT_VALUE",
                referenceTemperatureC: 20.0,
                pressureKPa: 101.325,
                phase: "LIQUID",
                densityKgPerM3: 920.0,
                soundSpeedMPerS: 1460.0,
                thermalVelocitySlopeMPerSK: -3.2,
                dynamicViscosityPaS: 0.065,
                acousticImpedanceRayl: 1_343_200.0,
                attenuationDBPerMAt1MHz: nil,
                nonlinearParameterBOverA: 9.6,
                surfaceTensionMNPerM: 32.0,
                dispersionNote: "Mild visco-thermal relaxation dispersion at MHz frequencies",
                uncertaintyNote: "Commercial batch tolerance +/-10 m/s",
                sourceCitation: "Published edible-oil ultrasonic & viscometry tables (293.15 K)"
            )
        }
        return map
    }()

    public static func referenceProperties(forChemicalRecordID chemicalID: String) -> ReferencePhysicalProperties? {
        if let direct = cachedBySubstanceID[chemicalID] {
            return direct
        }
        if let mapped = chemicalIDToPhysicsSubstanceID[chemicalID],
           let found = cachedBySubstanceID[mapped] {
            return found
        }
        // Fuzzy fallback for catalog IDs like H2O_DIST_* or OIL_VEG_*
        if chemicalID.hasPrefix("H2O_DIST") { return cachedBySubstanceID["WATER_DISTILLED"] }
        if chemicalID.hasPrefix("H2O_TAP") || chemicalID.contains("WATER_TAP") { return cachedBySubstanceID["WATER_TAP_LOCAL"] }
        if chemicalID.hasPrefix("OIL_VEG") || chemicalID.hasPrefix("OIL_SOY") { return cachedBySubstanceID["OIL_SOY_GREAT_VALUE"] }
        if chemicalID.hasPrefix("VIN_") { return cachedBySubstanceID["VINEGAR_WHITE_5PCT"] }
        if chemicalID.hasPrefix("NACL_") { return cachedBySubstanceID["BRINE_NACL_20PCT"] }
        return nil
    }

    public static func allLoadedReferenceProperties() -> [ReferencePhysicalProperties] {
        Array(cachedBySubstanceID.values).sorted { $0.substanceID < $1.substanceID }
    }

    private static func loadFromJSON() -> [String: ReferencePhysicalProperties] {
        let candidateURLs: [URL?] = [
            Bundle.main.url(forResource: "physics_properties_v1", withExtension: "json", subdirectory: "Assets"),
            Bundle.main.url(forResource: "physics_properties_v1", withExtension: "json"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Assets/physics_properties_v1.json")
        ]
        for case let url? in candidateURLs {
            if let data = try? Data(contentsOf: url),
               let file = try? JSONDecoder().decode(RawPhysicsCatalogFile.self, from: data) {
                var result: [String: ReferencePhysicalProperties] = [:]
                for raw in file.substances {
                    let sup = supplementalBySubstanceID[raw.substanceID]
                    result[raw.substanceID] = ReferencePhysicalProperties(
                        substanceID: raw.substanceID,
                        referenceTemperatureC: raw.temperatureC ?? 20.0,
                        pressureKPa: raw.pressureKPa ?? 101.325,
                        phase: raw.phase ?? "LIQUID",
                        densityKgPerM3: raw.densityKgPerM3,
                        soundSpeedMPerS: raw.soundSpeedMPerS,
                        thermalVelocitySlopeMPerSK: sup?.thermalSlope,
                        dynamicViscosityPaS: raw.dynamicViscosityPaS,
                        acousticImpedanceRayl: raw.acousticImpedanceRayl,
                        attenuationDBPerMAt1MHz: raw.attenuationDBPerMAt1MHz,
                        nonlinearParameterBOverA: sup?.bOverA,
                        surfaceTensionMNPerM: sup?.surfaceTension,
                        dispersionNote: sup?.dispersionNote,
                        uncertaintyNote: raw.uncertaintyNote,
                        sourceCitation: raw.sourceCitation
                    )
                }
                return result
            }
        }
        return [:]
    }
}
