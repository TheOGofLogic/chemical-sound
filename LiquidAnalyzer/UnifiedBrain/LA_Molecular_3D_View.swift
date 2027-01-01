import Foundation
import SceneKit
import SwiftUI
#if canImport(UIKit)
import UIKit
private typealias LASCNFloat = Float
#elseif canImport(AppKit)
import AppKit
private typealias LASCNFloat = CGFloat
#endif

// LA-FRONT-PANEL-3D-001 | Real Interactive SceneKit 3D Molecular Structure Renderer (Build 59)
// Renders glossy, physically lit, smoothly rotating 3D ball-and-stick molecular models
// directly inside the Liquid Analyzer Results & Actions card, My Liquid Library, and Full-Screen 3D Viewer.
// Every chemical in the library has its own unique 3D geometry, and Unknown Liquid displays a distinct
// neutral geometric acoustic crystal so an unidentified sample never falsely shows H2O.

public enum LAMolecule3DKind: String, CaseIterable, Identifiable, Sendable {
    case water = "H₂O"
    case hydrogenPeroxide = "H₂O₂"
    case saline = "H₂O + NaCl"
    case vinegar = "CH₃COOH"
    case alcohol = "C₃H₈O"
    case ethanol = "C₂H₅OH"
    case sucrose = "C₁₂H₂₂O₁₁"
    case oil = "Triglyceride"
    case milk = "H₂O + Lipids"
    case coffee = "C₈H₁₀N₄O₂"
    case tea = "C₁₅H₁₄O₆"
    case citrus = "C₆H₈O₇"
    case seltzer = "H₂CO₃ / CO₂"
    case cola = "H₃PO₄ + CO₂"
    case surfactant = "C₁₂H₂₅SO₄Na"
    case unknown = "?"

    public var id: String { rawValue }

    /// Library chemical catalog entries (excludes `.unknown` placeholder).
    public static var chemicalCatalogCases: [LAMolecule3DKind] {
        allCases.filter { $0 != .unknown }
    }

    public var displayName: String {
        switch self {
        case .water: return "Water"
        case .hydrogenPeroxide: return "Hydrogen Peroxide"
        case .saline: return "Saline Solution"
        case .vinegar: return "Acetic Acid (Vinegar)"
        case .alcohol: return "Isopropyl Alcohol"
        case .ethanol: return "Ethanol / Wine"
        case .sucrose: return "Sucrose / Syrup"
        case .oil: return "Vegetable Oil"
        case .milk: return "Milk Emulsion"
        case .coffee: return "Coffee (Caffeine)"
        case .tea: return "Tea (Polyphenol)"
        case .citrus: return "Citrus (Citric Acid)"
        case .seltzer: return "Carbonated Seltzer"
        case .cola: return "Cola (Phosphoric + CO₂)"
        case .surfactant: return "Surfactant / Soap"
        case .unknown: return "Unknown Liquid"
        }
    }

    public var canonicalReferenceID: String {
        switch self {
        case .water: return "H2O_DIST"
        case .hydrogenPeroxide: return "H2O2_AQ"
        case .saline: return "NACL_AQ"
        case .vinegar: return "VIN_WHITE"
        case .alcohol: return "ISOPROPYL_ALC"
        case .ethanol: return "WINE_RED"
        case .sucrose: return "SUC_AQ"
        case .oil: return "OIL_VEG"
        case .milk: return "MILK_DAIRY"
        case .coffee: return "COFFEE_DARK"
        case .tea: return "TEA_AMBER"
        case .citrus: return "CITRUS_JUICE"
        case .seltzer: return "SELTZER_CARBONATED"
        case .cola: return "COLA_CARBONATED"
        case .surfactant: return "AQUA_SURFACTANT"
        case .unknown: return "UNKNOWN"
        }
    }

    public var geometrySummary: String {
        switch self {
        case .water: return "Bent polar geometry • H–O–H bond angle 104.5°"
        case .hydrogenPeroxide: return "Skewed O–O peroxide bridge • dihedral angle ~111.5°"
        case .saline: return "Hydrated Na⁺ / Cl⁻ ionic pair with polar H₂O shell"
        case .vinegar: return "Methyl group bonded to planar carboxyl (–COOH)"
        case .alcohol: return "Tetrahedral C₃ backbone with polar –OH hydroxyl"
        case .ethanol: return "Two-carbon ethyl backbone with polar –OH hydroxyl"
        case .sucrose: return "Linked pyranose-furanose disaccharide carbohydrate rings"
        case .oil: return "Glycerol ester head with three long fatty-acid hydrocarbon chains"
        case .milk: return "Aqueous H₂O matrix with colloidal casein/lipid micelle cluster"
        case .coffee: return "Purine xanthine bicyclic ring (C, N, O) with three methyl groups"
        case .tea: return "Bicyclic flavonoid catechin ring with phenolic –OH groups"
        case .citrus: return "Tricarboxylic branched organic acid with central hydroxyl"
        case .seltzer: return "Dissolved linear CO₂ equilibrium with planar H₂CO₃"
        case .cola: return "Tetrahedral phosphoric acid (H₃PO₄) with dissolved CO₂"
        case .surfactant: return "Amphiphilic sulfate head group with hydrophobic alkyl chain"
        case .unknown: return "Unidentified acoustic sample — identify, save to library, or train"
        }
    }

    public static func resolve(title: String?, formula: String?) -> LAMolecule3DKind {
        let key = "\(title ?? "") \(formula ?? "")".trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if key.isEmpty || key.contains("unknown") || key.contains("provisional") || key.contains("empty") || key.contains("ready to scan") {
            return .unknown
        }
        if key.contains("peroxide") || key.contains("h2o2") || key.contains("h₂o₂") { return .hydrogenPeroxide }
        if key.contains("saline") || key.contains("salt") || key.contains("nacl") { return .saline }
        if key.contains("vinegar") || key.contains("acetic") || key.contains("ch3cooh") || key.contains("ch₃cooh") { return .vinegar }
        if key.contains("isopropyl") || key.contains("rubbing") || key.contains("c3h8o") || key.contains("c₃h₈o") { return .alcohol }
        if key.contains("wine") || key.contains("ethanol") || key.contains("vodka") || key.contains("c2h5oh") || key.contains("c₂h₅oh") { return .ethanol }
        if key.contains("alcohol") { return .alcohol }
        if key.contains("syrup") || key.contains("sucrose") || key.contains("sugar") || key.contains("honey") || key.contains("c12h22o11") { return .sucrose }
        if key.contains("oil") || key.contains("lipid") || key.contains("triglyceride") || key.contains("olive") || key.contains("canola") || key.contains("soy") { return .oil }
        if key.contains("milk") || key.contains("dairy") || key.contains("cream") { return .milk }
        if key.contains("coffee") || key.contains("espresso") || key.contains("caffeine") { return .coffee }
        if key.contains("tea") || key.contains("polyphenol") || key.contains("matcha") { return .tea }
        if key.contains("citrus") || key.contains("lemon") || key.contains("orange") || key.contains("lime") || key.contains("juice") || key.contains("citric") { return .citrus }
        if key.contains("cola") || key.contains("soda") || key.contains("pepsi") || key.contains("coke") || key.contains("phosphoric") { return .cola }
        if key.contains("seltzer") || key.contains("sparkling") || key.contains("carbonated") || key.contains("club") || key.contains("co2") || key.contains("co₂") { return .seltzer }
        if key.contains("soap") || key.contains("detergent") || key.contains("surfactant") || key.contains("dish") { return .surfactant }
        if key.contains("water") || key.contains("h2o") || key.contains("h₂o") || key.contains("distilled") || key.contains("deionized") { return .water }
        return .unknown
    }
}

private struct LAAtomSpec {
    let x: Float
    let y: Float
    let z: Float
    let radius: CGFloat
    let r: CGFloat
    let g: CGFloat
    let b: CGFloat
}

private struct LABondSpec {
    let from: Int
    let to: Int
}

public enum LAMolecular3DSceneBuilder {
    #if canImport(UIKit)
    private typealias PlatformColor = UIColor
    #else
    private typealias PlatformColor = NSColor
    #endif

    /// Deep dark navy matching the Liquid Analyzer dark glass UI (eliminates white iOS SceneKit surface box).
    public static var darkNavyBackground: Any {
        PlatformColor(red: 0.04, green: 0.09, blue: 0.19, alpha: 1.0)
    }

    public static func makeScene(for kind: LAMolecule3DKind, interactive: Bool = false) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = darkNavyBackground

        // Camera
        let cameraNode = SCNNode()
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.fieldOfView = interactive ? 40 : 38
        cameraNode.position = SCNVector3(0, 0, interactive ? 5.2 : 4.2)
        scene.rootNode.addChildNode(cameraNode)

        // Key light (warm studio specular)
        let keyLight = SCNNode()
        keyLight.light = SCNLight()
        keyLight.light?.type = .omni
        keyLight.light?.intensity = 1_450
        keyLight.position = SCNVector3(3.5, 4.5, 5.5)
        scene.rootNode.addChildNode(keyLight)

        // Cool cyan rim light to match the Liquid Analyzer dark glass UI
        let rimLight = SCNNode()
        rimLight.light = SCNLight()
        rimLight.light?.type = .omni
        rimLight.light?.intensity = 820
        rimLight.light?.color = PlatformColor(red: 0.35, green: 0.85, blue: 1.0, alpha: 1.0)
        rimLight.position = SCNVector3(-4.0, -2.5, 3.0)
        scene.rootNode.addChildNode(rimLight)

        // Soft ambient fill
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 380
        ambient.light?.color = PlatformColor(white: 0.88, alpha: 1.0)
        scene.rootNode.addChildNode(ambient)

        // Build molecular assembly
        let rootMolecule = SCNNode()
        let (atoms, bonds) = geometry(for: kind)

        for atom in atoms {
            let sphere = SCNSphere(radius: atom.radius)
            sphere.segmentCount = 40
            let mat = SCNMaterial()
            mat.lightingModel = .physicallyBased
            mat.diffuse.contents = PlatformColor(red: atom.r, green: atom.g, blue: atom.b, alpha: 1.0)
            mat.metalness.contents = 0.14
            mat.roughness.contents = 0.16
            sphere.materials = [mat]

            let node = SCNNode(geometry: sphere)
            node.position = SCNVector3(atom.x, atom.y, atom.z)
            rootMolecule.addChildNode(node)
        }

        for bond in bonds {
            guard bond.from < atoms.count, bond.to < atoms.count else { continue }
            let a = atoms[bond.from]
            let b = atoms[bond.to]
            let bondNode = makeCylinderBond(
                from: SCNVector3(a.x, a.y, a.z),
                to: SCNVector3(b.x, b.y, b.z),
                radius: kind == .unknown ? 0.08 : 0.10
            )
            rootMolecule.addChildNode(bondNode)
        }

        // Gentle continuous 3D rotation
        let spin = SCNAction.repeatForever(
            SCNAction.rotateBy(x: 0.22, y: CGFloat.pi * 2.0, z: 0.06, duration: 9.0)
        )
        rootMolecule.runAction(spin)
        scene.rootNode.addChildNode(rootMolecule)
        return scene
    }

    private static func makeCylinderBond(from: SCNVector3, to: SCNVector3, radius: CGFloat) -> SCNNode {
        let dx = Double(to.x) - Double(from.x)
        let dy = Double(to.y) - Double(from.y)
        let dz = Double(to.z) - Double(from.z)
        let dist = sqrt(dx * dx + dy * dy + dz * dz)

        let cyl = SCNCylinder(radius: radius, height: CGFloat(max(dist, 0.01)))
        cyl.radialSegmentCount = 24
        let mat = SCNMaterial()
        mat.lightingModel = .physicallyBased
        mat.diffuse.contents = PlatformColor(red: 0.78, green: 0.86, blue: 0.96, alpha: 1.0)
        mat.metalness.contents = 0.28
        mat.roughness.contents = 0.25
        cyl.materials = [mat]

        let node = SCNNode(geometry: cyl)
        node.position = SCNVector3(
            LASCNFloat((Double(from.x) + Double(to.x)) * 0.5),
            LASCNFloat((Double(from.y) + Double(to.y)) * 0.5),
            LASCNFloat((Double(from.z) + Double(to.z)) * 0.5)
        )

        let safeDist = max(dist, 1e-5)
        let dirX = dx / safeDist
        let dirY = dy / safeDist
        let dirZ = dz / safeDist
        let crossX = dirZ
        let crossY = 0.0
        let crossZ = -dirX
        let dot = max(-1.0, min(1.0, dirY))
        let angle = acos(dot)
        let crossLen = sqrt(crossX * crossX + crossY * crossY + crossZ * crossZ)
        if crossLen > 1e-5 {
            node.rotation = SCNVector4(
                LASCNFloat(crossX / crossLen),
                LASCNFloat(crossY / crossLen),
                LASCNFloat(crossZ / crossLen),
                LASCNFloat(angle)
            )
        } else if dot < 0 {
            node.rotation = SCNVector4(LASCNFloat(1), LASCNFloat(0), LASCNFloat(0), LASCNFloat(Double.pi))
        }
        return node
    }

    private static func geometry(for kind: LAMolecule3DKind) -> ([LAAtomSpec], [LABondSpec]) {
        // CPK-inspired colors: O = red, H = pearl white, C = slate gray, N = royal blue, Na = violet, Cl = green, P = orange, S = gold
        switch kind {
        case .water:
            let halfAngle: Float = (104.5 * .pi / 180.0) * 0.5
            let bondLen: Float = 1.05
            return (
                [
                    LAAtomSpec(x: 0, y: 0.35, z: 0, radius: 0.54, r: 0.94, g: 0.16, b: 0.14),
                    LAAtomSpec(x: -bondLen * sin(halfAngle), y: 0.35 - bondLen * cos(halfAngle), z: 0, radius: 0.35, r: 0.96, g: 0.98, b: 1.0),
                    LAAtomSpec(x: bondLen * sin(halfAngle), y: 0.35 - bondLen * cos(halfAngle), z: 0, radius: 0.35, r: 0.96, g: 0.98, b: 1.0)
                ],
                [LABondSpec(from: 0, to: 1), LABondSpec(from: 0, to: 2)]
            )
        case .hydrogenPeroxide:
            return (
                [
                    LAAtomSpec(x: -0.58, y: 0.08, z: 0.0, radius: 0.48, r: 0.94, g: 0.16, b: 0.14),
                    LAAtomSpec(x: 0.58, y: -0.08, z: 0.0, radius: 0.48, r: 0.94, g: 0.16, b: 0.14),
                    LAAtomSpec(x: -0.98, y: 0.84, z: 0.42, radius: 0.31, r: 0.96, g: 0.98, b: 1.0),
                    LAAtomSpec(x: 0.98, y: -0.84, z: -0.42, radius: 0.31, r: 0.96, g: 0.98, b: 1.0)
                ],
                [LABondSpec(from: 0, to: 1), LABondSpec(from: 0, to: 2), LABondSpec(from: 1, to: 3)]
            )
        case .saline:
            return (
                [
                    LAAtomSpec(x: -0.68, y: 0.22, z: 0.0, radius: 0.46, r: 0.60, g: 0.38, b: 0.98), // Na+
                    LAAtomSpec(x: 0.68, y: -0.18, z: 0.0, radius: 0.56, r: 0.14, g: 0.84, b: 0.44),  // Cl-
                    LAAtomSpec(x: -0.92, y: -0.84, z: 0.42, radius: 0.32, r: 0.94, g: 0.16, b: 0.14),
                    LAAtomSpec(x: -1.34, y: -1.08, z: 0.66, radius: 0.22, r: 0.96, g: 0.98, b: 1.0),
                    LAAtomSpec(x: -0.58, y: -1.16, z: 0.72, radius: 0.22, r: 0.96, g: 0.98, b: 1.0)
                ],
                [LABondSpec(from: 0, to: 1), LABondSpec(from: 2, to: 3), LABondSpec(from: 2, to: 4)]
            )
        case .vinegar:
            return (
                [
                    LAAtomSpec(x: -0.82, y: 0.0, z: 0.0, radius: 0.38, r: 0.34, g: 0.39, b: 0.48),
                    LAAtomSpec(x: 0.34, y: 0.0, z: 0.0, radius: 0.38, r: 0.34, g: 0.39, b: 0.48),
                    LAAtomSpec(x: 0.92, y: 0.84, z: 0.0, radius: 0.42, r: 0.94, g: 0.16, b: 0.14),
                    LAAtomSpec(x: 0.92, y: -0.84, z: 0.0, radius: 0.42, r: 0.94, g: 0.16, b: 0.14),
                    LAAtomSpec(x: 1.56, y: -0.64, z: 0.20, radius: 0.25, r: 0.96, g: 0.98, b: 1.0),
                    LAAtomSpec(x: -1.28, y: 0.66, z: 0.30, radius: 0.25, r: 0.96, g: 0.98, b: 1.0),
                    LAAtomSpec(x: -1.28, y: -0.66, z: 0.30, radius: 0.25, r: 0.96, g: 0.98, b: 1.0),
                    LAAtomSpec(x: -1.14, y: 0.0, z: -0.74, radius: 0.25, r: 0.96, g: 0.98, b: 1.0)
                ],
                [
                    LABondSpec(from: 0, to: 1), LABondSpec(from: 1, to: 2), LABondSpec(from: 1, to: 3),
                    LABondSpec(from: 3, to: 4), LABondSpec(from: 0, to: 5), LABondSpec(from: 0, to: 6), LABondSpec(from: 0, to: 7)
                ]
            )
        case .alcohol:
            return (
                [
                    LAAtomSpec(x: -0.96, y: -0.28, z: 0.0, radius: 0.38, r: 0.34, g: 0.39, b: 0.48),
                    LAAtomSpec(x: 0.0, y: 0.32, z: 0.0, radius: 0.40, r: 0.34, g: 0.39, b: 0.48),
                    LAAtomSpec(x: 0.96, y: -0.28, z: 0.0, radius: 0.38, r: 0.34, g: 0.39, b: 0.48),
                    LAAtomSpec(x: 0.0, y: 1.24, z: 0.26, radius: 0.42, r: 0.94, g: 0.16, b: 0.14),
                    LAAtomSpec(x: 0.56, y: 1.58, z: 0.46, radius: 0.26, r: 0.96, g: 0.98, b: 1.0)
                ],
                [LABondSpec(from: 0, to: 1), LABondSpec(from: 1, to: 2), LABondSpec(from: 1, to: 3), LABondSpec(from: 3, to: 4)]
            )
        case .ethanol:
            return (
                [
                    LAAtomSpec(x: -0.96, y: -0.18, z: 0.0, radius: 0.40, r: 0.34, g: 0.39, b: 0.48),
                    LAAtomSpec(x: 0.10, y: 0.28, z: 0.0, radius: 0.40, r: 0.34, g: 0.39, b: 0.48),
                    LAAtomSpec(x: 1.08, y: -0.18, z: 0.18, radius: 0.44, r: 0.94, g: 0.16, b: 0.14),
                    LAAtomSpec(x: 1.58, y: 0.42, z: 0.32, radius: 0.26, r: 0.96, g: 0.98, b: 1.0),
                    LAAtomSpec(x: -1.48, y: 0.44, z: 0.34, radius: 0.25, r: 0.96, g: 0.98, b: 1.0),
                    LAAtomSpec(x: -1.36, y: -0.82, z: 0.34, radius: 0.25, r: 0.96, g: 0.98, b: 1.0),
                    LAAtomSpec(x: -1.16, y: -0.22, z: -0.78, radius: 0.25, r: 0.96, g: 0.98, b: 1.0)
                ],
                [
                    LABondSpec(from: 0, to: 1), LABondSpec(from: 1, to: 2), LABondSpec(from: 2, to: 3),
                    LABondSpec(from: 0, to: 4), LABondSpec(from: 0, to: 5), LABondSpec(from: 0, to: 6)
                ]
            )
        case .sucrose:
            // Linked pyranose + furanose double ring with oxygen bridge
            return (
                [
                    LAAtomSpec(x: -1.35, y: 0.40, z: 0.12, radius: 0.30, r: 0.34, g: 0.39, b: 0.48),
                    LAAtomSpec(x: -0.70, y: 0.85, z: -0.12, radius: 0.30, r: 0.34, g: 0.39, b: 0.48),
                    LAAtomSpec(x: -0.15, y: 0.35, z: 0.12, radius: 0.34, r: 0.94, g: 0.16, b: 0.14), // O bridge
                    LAAtomSpec(x: -0.70, y: -0.55, z: -0.12, radius: 0.30, r: 0.34, g: 0.39, b: 0.48),
                    LAAtomSpec(x: -1.35, y: -0.35, z: 0.12, radius: 0.30, r: 0.34, g: 0.39, b: 0.48),
                    LAAtomSpec(x: 0.65, y: 0.60, z: -0.15, radius: 0.30, r: 0.34, g: 0.39, b: 0.48),
                    LAAtomSpec(x: 1.35, y: 0.15, z: 0.15, radius: 0.34, r: 0.94, g: 0.16, b: 0.14),
                    LAAtomSpec(x: 1.15, y: -0.65, z: -0.12, radius: 0.30, r: 0.34, g: 0.39, b: 0.48),
                    LAAtomSpec(x: 0.40, y: -0.55, z: 0.15, radius: 0.30, r: 0.34, g: 0.39, b: 0.48)
                ],
                [
                    LABondSpec(from: 0, to: 1), LABondSpec(from: 1, to: 2), LABondSpec(from: 2, to: 3),
                    LABondSpec(from: 3, to: 4), LABondSpec(from: 4, to: 0),
                    LABondSpec(from: 2, to: 5), LABondSpec(from: 5, to: 6), LABondSpec(from: 6, to: 7),
                    LABondSpec(from: 7, to: 8), LABondSpec(from: 8, to: 5)
                ]
            )
        case .oil:
            // Distinct glycerol ester backbone + 3 golden-tinted hydrocarbon fatty chains
            return (
                [
                    LAAtomSpec(x: -1.05, y: 0.72, z: 0.0, radius: 0.34, r: 0.94, g: 0.16, b: 0.14),
                    LAAtomSpec(x: -1.05, y: 0.0, z: 0.0, radius: 0.34, r: 0.94, g: 0.16, b: 0.14),
                    LAAtomSpec(x: -1.05, y: -0.72, z: 0.0, radius: 0.34, r: 0.94, g: 0.16, b: 0.14),
                    LAAtomSpec(x: -0.15, y: 0.88, z: 0.20, radius: 0.30, r: 0.88, g: 0.70, b: 0.20),
                    LAAtomSpec(x: 0.75, y: 0.72, z: -0.18, radius: 0.30, r: 0.88, g: 0.70, b: 0.20),
                    LAAtomSpec(x: -0.15, y: 0.0, z: -0.22, radius: 0.30, r: 0.88, g: 0.70, b: 0.20),
                    LAAtomSpec(x: 0.75, y: 0.0, z: 0.22, radius: 0.30, r: 0.88, g: 0.70, b: 0.20),
                    LAAtomSpec(x: -0.15, y: -0.88, z: 0.20, radius: 0.30, r: 0.88, g: 0.70, b: 0.20),
                    LAAtomSpec(x: 0.75, y: -0.72, z: -0.18, radius: 0.30, r: 0.88, g: 0.70, b: 0.20)
                ],
                [
                    LABondSpec(from: 0, to: 1), LABondSpec(from: 1, to: 2),
                    LABondSpec(from: 0, to: 3), LABondSpec(from: 3, to: 4),
                    LABondSpec(from: 1, to: 5), LABondSpec(from: 5, to: 6),
                    LABondSpec(from: 2, to: 7), LABondSpec(from: 7, to: 8)
                ]
            )
        case .milk:
            // Creamy pearl lipid/casein micelle core surrounded by polar water shell
            return (
                [
                    LAAtomSpec(x: 0.0, y: 0.0, z: 0.0, radius: 0.56, r: 0.96, g: 0.95, b: 0.88),
                    LAAtomSpec(x: 1.05, y: 0.48, z: 0.18, radius: 0.32, r: 0.28, g: 0.78, b: 0.98),
                    LAAtomSpec(x: -1.05, y: 0.42, z: -0.22, radius: 0.32, r: 0.28, g: 0.78, b: 0.98),
                    LAAtomSpec(x: 0.15, y: -1.08, z: 0.30, radius: 0.32, r: 0.28, g: 0.78, b: 0.98),
                    LAAtomSpec(x: -0.28, y: 0.96, z: 0.55, radius: 0.30, r: 0.94, g: 0.16, b: 0.14),
                    LAAtomSpec(x: 0.45, y: -0.25, z: -1.02, radius: 0.30, r: 0.94, g: 0.16, b: 0.14)
                ],
                [
                    LABondSpec(from: 0, to: 1), LABondSpec(from: 0, to: 2),
                    LABondSpec(from: 0, to: 3), LABondSpec(from: 0, to: 4), LABondSpec(from: 0, to: 5)
                ]
            )
        case .coffee:
            // Caffeine fused 6+5 purine ring with royal-blue Nitrogen + red Oxygen carbonyls
            return (
                [
                    LAAtomSpec(x: -0.95, y: 0.50, z: 0.0, radius: 0.34, r: 0.20, g: 0.46, b: 0.98), // N1
                    LAAtomSpec(x: -0.18, y: 0.92, z: 0.0, radius: 0.32, r: 0.34, g: 0.39, b: 0.48), // C2
                    LAAtomSpec(x: 0.58, y: 0.48, z: 0.0, radius: 0.32, r: 0.34, g: 0.39, b: 0.48),  // C3
                    LAAtomSpec(x: 0.58, y: -0.45, z: 0.0, radius: 0.32, r: 0.34, g: 0.39, b: 0.48), // C4
                    LAAtomSpec(x: -0.18, y: -0.90, z: 0.0, radius: 0.34, r: 0.20, g: 0.46, b: 0.98), // N5
                    LAAtomSpec(x: -0.95, y: -0.45, z: 0.0, radius: 0.32, r: 0.34, g: 0.39, b: 0.48), // C6
                    LAAtomSpec(x: 1.32, y: 0.0, z: 0.12, radius: 0.34, r: 0.20, g: 0.46, b: 0.98),  // N7
                    LAAtomSpec(x: -0.18, y: 1.62, z: 0.15, radius: 0.34, r: 0.94, g: 0.16, b: 0.14), // =O
                    LAAtomSpec(x: -1.62, y: -0.82, z: -0.12, radius: 0.34, r: 0.94, g: 0.16, b: 0.14) // =O
                ],
                [
                    LABondSpec(from: 0, to: 1), LABondSpec(from: 1, to: 2), LABondSpec(from: 2, to: 3),
                    LABondSpec(from: 3, to: 4), LABondSpec(from: 4, to: 5), LABondSpec(from: 5, to: 0),
                    LABondSpec(from: 2, to: 6), LABondSpec(from: 3, to: 6),
                    LABondSpec(from: 1, to: 7), LABondSpec(from: 5, to: 8)
                ]
            )
        case .tea:
            // Amber polyphenol flavonoid ring
            return (
                [
                    LAAtomSpec(x: -1.05, y: 0.45, z: 0.0, radius: 0.32, r: 0.85, g: 0.52, b: 0.18),
                    LAAtomSpec(x: -0.25, y: 0.88, z: 0.10, radius: 0.32, r: 0.85, g: 0.52, b: 0.18),
                    LAAtomSpec(x: 0.55, y: 0.45, z: 0.0, radius: 0.34, r: 0.94, g: 0.16, b: 0.14),
                    LAAtomSpec(x: 0.55, y: -0.45, z: -0.10, radius: 0.32, r: 0.85, g: 0.52, b: 0.18),
                    LAAtomSpec(x: -0.25, y: -0.88, z: 0.0, radius: 0.32, r: 0.85, g: 0.52, b: 0.18),
                    LAAtomSpec(x: -1.05, y: -0.45, z: 0.10, radius: 0.32, r: 0.85, g: 0.52, b: 0.18),
                    LAAtomSpec(x: 1.35, y: -0.78, z: 0.18, radius: 0.34, r: 0.94, g: 0.16, b: 0.14)
                ],
                [
                    LABondSpec(from: 0, to: 1), LABondSpec(from: 1, to: 2), LABondSpec(from: 2, to: 3),
                    LABondSpec(from: 3, to: 4), LABondSpec(from: 4, to: 5), LABondSpec(from: 5, to: 0),
                    LABondSpec(from: 3, to: 6)
                ]
            )
        case .citrus:
            // Citric acid 3-carboxyl branched star
            return (
                [
                    LAAtomSpec(x: 0.0, y: 0.0, z: 0.0, radius: 0.40, r: 0.34, g: 0.39, b: 0.48),
                    LAAtomSpec(x: 0.0, y: 1.05, z: 0.15, radius: 0.38, r: 0.98, g: 0.72, b: 0.12),
                    LAAtomSpec(x: -0.98, y: -0.56, z: 0.22, radius: 0.38, r: 0.98, g: 0.72, b: 0.12),
                    LAAtomSpec(x: 0.98, y: -0.56, z: -0.22, radius: 0.38, r: 0.98, g: 0.72, b: 0.12),
                    LAAtomSpec(x: 0.0, y: 0.0, z: -0.96, radius: 0.36, r: 0.94, g: 0.16, b: 0.14)
                ],
                [
                    LABondSpec(from: 0, to: 1), LABondSpec(from: 0, to: 2),
                    LABondSpec(from: 0, to: 3), LABondSpec(from: 0, to: 4)
                ]
            )
        case .seltzer:
            // Linear CO2 paired with sparkling cyan bubble spheres
            return (
                [
                    LAAtomSpec(x: 0.0, y: 0.22, z: 0.0, radius: 0.40, r: 0.34, g: 0.39, b: 0.48), // C
                    LAAtomSpec(x: -1.08, y: 0.22, z: 0.0, radius: 0.44, r: 0.94, g: 0.16, b: 0.14), // O
                    LAAtomSpec(x: 1.08, y: 0.22, z: 0.0, radius: 0.44, r: 0.94, g: 0.16, b: 0.14), // O
                    LAAtomSpec(x: -0.45, y: -0.82, z: 0.45, radius: 0.26, r: 0.28, g: 0.88, b: 1.0),
                    LAAtomSpec(x: 0.55, y: -0.70, z: -0.40, radius: 0.22, r: 0.28, g: 0.88, b: 1.0)
                ],
                [LABondSpec(from: 0, to: 1), LABondSpec(from: 0, to: 2)]
            )
        case .cola:
            // Tetrahedral H3PO4 (orange phosphorus center + 4 red oxygens)
            return (
                [
                    LAAtomSpec(x: 0.0, y: 0.0, z: 0.0, radius: 0.48, r: 0.98, g: 0.52, b: 0.10), // P
                    LAAtomSpec(x: 0.0, y: 1.05, z: 0.0, radius: 0.38, r: 0.94, g: 0.16, b: 0.14),
                    LAAtomSpec(x: -0.96, y: -0.44, z: 0.48, radius: 0.38, r: 0.94, g: 0.16, b: 0.14),
                    LAAtomSpec(x: 0.96, y: -0.44, z: 0.48, radius: 0.38, r: 0.94, g: 0.16, b: 0.14),
                    LAAtomSpec(x: 0.0, y: -0.44, z: -0.96, radius: 0.38, r: 0.94, g: 0.16, b: 0.14)
                ],
                [
                    LABondSpec(from: 0, to: 1), LABondSpec(from: 0, to: 2),
                    LABondSpec(from: 0, to: 3), LABondSpec(from: 0, to: 4)
                ]
            )
        case .surfactant:
            // Yellow sulfate head + amphiphilic chain
            return (
                [
                    LAAtomSpec(x: -0.95, y: 0.0, z: 0.0, radius: 0.48, r: 0.96, g: 0.84, b: 0.16), // S
                    LAAtomSpec(x: -1.45, y: 0.72, z: 0.25, radius: 0.32, r: 0.94, g: 0.16, b: 0.14),
                    LAAtomSpec(x: -1.45, y: -0.72, z: -0.25, radius: 0.32, r: 0.94, g: 0.16, b: 0.14),
                    LAAtomSpec(x: -0.05, y: 0.25, z: 0.0, radius: 0.32, r: 0.34, g: 0.39, b: 0.48),
                    LAAtomSpec(x: 0.72, y: -0.25, z: 0.18, radius: 0.32, r: 0.34, g: 0.39, b: 0.48),
                    LAAtomSpec(x: 1.45, y: 0.22, z: -0.18, radius: 0.32, r: 0.34, g: 0.39, b: 0.48)
                ],
                [
                    LABondSpec(from: 0, to: 1), LABondSpec(from: 0, to: 2), LABondSpec(from: 0, to: 3),
                    LABondSpec(from: 3, to: 4), LABondSpec(from: 4, to: 5)
                ]
            )
        case .unknown:
            // Sleek cyan/amber geometric acoustic octahedron (distinct from any chemical molecule)
            return (
                [
                    LAAtomSpec(x: 0.0, y: 0.0, z: 0.0, radius: 0.42, r: 0.96, g: 0.72, b: 0.18),
                    LAAtomSpec(x: 0.0, y: 1.05, z: 0.0, radius: 0.24, r: 0.20, g: 0.82, b: 0.98),
                    LAAtomSpec(x: 0.0, y: -1.05, z: 0.0, radius: 0.24, r: 0.20, g: 0.82, b: 0.98),
                    LAAtomSpec(x: 1.05, y: 0.0, z: 0.0, radius: 0.24, r: 0.20, g: 0.82, b: 0.98),
                    LAAtomSpec(x: -1.05, y: 0.0, z: 0.0, radius: 0.24, r: 0.20, g: 0.82, b: 0.98),
                    LAAtomSpec(x: 0.0, y: 0.0, z: 1.05, radius: 0.24, r: 0.20, g: 0.82, b: 0.98),
                    LAAtomSpec(x: 0.0, y: 0.0, z: -1.05, radius: 0.24, r: 0.20, g: 0.82, b: 0.98)
                ],
                [
                    LABondSpec(from: 1, to: 3), LABondSpec(from: 1, to: 4), LABondSpec(from: 1, to: 5), LABondSpec(from: 1, to: 6),
                    LABondSpec(from: 2, to: 3), LABondSpec(from: 2, to: 4), LABondSpec(from: 2, to: 5), LABondSpec(from: 2, to: 6),
                    LABondSpec(from: 3, to: 5), LABondSpec(from: 5, to: 4), LABondSpec(from: 4, to: 6), LABondSpec(from: 6, to: 3)
                ]
            )
        }
    }
}

/// Embedded live rotating 3D SceneKit molecular graphic for Card 4, Library Cards & Full-Screen 3D Viewer.
public struct LAMolecular3DSceneView: View {
    public let molecule: LAMolecule3DKind
    public let allowsCameraControl: Bool

    public init(molecule: LAMolecule3DKind, allowsCameraControl: Bool = false) {
        self.molecule = molecule
        self.allowsCameraControl = allowsCameraControl
    }

    public var body: some View {
        SceneView(
            scene: LAMolecular3DSceneBuilder.makeScene(for: molecule, interactive: allowsCameraControl),
            options: allowsCameraControl
                ? [.allowsCameraControl, .autoenablesDefaultLighting]
                : [.autoenablesDefaultLighting]
        )
        .id(molecule.id)
        .background(Color(red: 0.04, green: 0.09, blue: 0.19))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Glossy 3D-shaded glass beaker graphic with glowing blue liquid for Section 3 ("Analyze the Liquid").
public struct LAGlossyBeakerGraphicView: View {
    public let isScanning: Bool

    public init(isScanning: Bool = false) {
        self.isScanning = isScanning
    }

    public var body: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(red: 0.16, green: 0.72, blue: 1.0).opacity(isScanning ? 0.35 : 0.18),
                            Color.clear
                        ],
                        center: .center,
                        startRadius: 4,
                        endRadius: 42
                    )
                )

            Canvas { context, size in
                let w = size.width
                let h = size.height
                let topInset: CGFloat = w * 0.14
                let botInset: CGFloat = w * 0.20
                let topY: CGFloat = h * 0.14
                let botY: CGFloat = h * 0.88
                let liquidY: CGFloat = h * 0.42

                var liquidPath = Path()
                let liqLeftX = topInset + (botInset - topInset) * ((liquidY - topY) / (botY - topY))
                liquidPath.move(to: CGPoint(x: liqLeftX, y: liquidY))
                liquidPath.addLine(to: CGPoint(x: botInset, y: botY - 4))
                liquidPath.addQuadCurve(
                    to: CGPoint(x: w - botInset, y: botY - 4),
                    control: CGPoint(x: w * 0.5, y: botY + 4)
                )
                liquidPath.addLine(to: CGPoint(x: w - liqLeftX, y: liquidY))
                liquidPath.closeSubpath()

                context.fill(
                    liquidPath,
                    with: .linearGradient(
                        Gradient(colors: [
                            Color(red: 0.22, green: 0.68, blue: 0.96).opacity(0.62),
                            Color(red: 0.08, green: 0.34, blue: 0.68).opacity(0.84)
                        ]),
                        startPoint: CGPoint(x: w * 0.5, y: liquidY),
                        endPoint: CGPoint(x: w * 0.5, y: botY)
                    )
                )

                let meniscusRect = CGRect(
                    x: liqLeftX,
                    y: liquidY - 4.5,
                    width: w - 2 * liqLeftX,
                    height: 9
                )
                context.fill(
                    Path(ellipseIn: meniscusRect),
                    with: .color(Color(red: 0.55, green: 0.88, blue: 1.0).opacity(0.68))
                )
                context.stroke(
                    Path(ellipseIn: meniscusRect),
                    with: .color(Color.white.opacity(0.55)),
                    lineWidth: 1.0
                )

                var glassPath = Path()
                glassPath.move(to: CGPoint(x: topInset, y: topY))
                glassPath.addLine(to: CGPoint(x: botInset, y: botY - 4))
                glassPath.addQuadCurve(
                    to: CGPoint(x: w - botInset, y: botY - 4),
                    control: CGPoint(x: w * 0.5, y: botY + 5)
                )
                glassPath.addLine(to: CGPoint(x: w - topInset, y: topY))
                context.stroke(
                    glassPath,
                    with: .color(Color.white.opacity(0.75)),
                    lineWidth: 1.6
                )

                let rimRect = CGRect(x: topInset - 1, y: topY - 4.5, width: w - 2 * (topInset - 1), height: 9)
                context.stroke(
                    Path(ellipseIn: rimRect),
                    with: .color(Color.white.opacity(0.85)),
                    lineWidth: 1.6
                )

                var hlPath = Path()
                hlPath.move(to: CGPoint(x: topInset + 5, y: topY + 6))
                hlPath.addLine(to: CGPoint(x: botInset + 4, y: botY - 12))
                context.stroke(hlPath, with: .color(Color.white.opacity(0.42)), lineWidth: 2.2)
            }
        }
    }
}

/// Full-Screen Interactive 3D Molecular Structure Viewer Sheet ("View 3D Model" / "3D View" tab button).
public struct LAMolecular3DViewerSheet: View {
    @State private var selectedMolecule: LAMolecule3DKind
    @Environment(\.dismiss) private var dismiss

    public init(initialMolecule: LAMolecule3DKind) {
        self._selectedMolecule = State(initialValue: initialMolecule == .unknown ? .water : initialMolecule)
    }

    public var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.03, green: 0.07, blue: 0.17),
                    Color(red: 0.05, green: 0.12, blue: 0.27),
                    Color(red: 0.02, green: 0.05, blue: 0.12)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("3D Molecular Structure")
                            .font(.title3.weight(.heavy))
                            .foregroundStyle(.white)
                        Text("\(selectedMolecule.displayName) (\(selectedMolecule.rawValue))")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color(red: 0.20, green: 0.82, blue: 0.98))
                    }
                    Spacer()
                    Button("Done") { dismiss() }
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color(red: 0.20, green: 0.82, blue: 0.98)))
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)

                LAMolecular3DSceneView(molecule: selectedMolecule, allowsCameraControl: true)
                    .frame(maxWidth: .infinity)
                    .frame(height: 320)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color(red: 0.20, green: 0.82, blue: 0.98).opacity(0.45), lineWidth: 1.2)
                    )
                    .padding(.horizontal, 16)

                Text("Drag to rotate 360° • Pinch to zoom")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.65))

                Text(selectedMolecule.geometrySummary)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(LAMolecule3DKind.chemicalCatalogCases) { mol in
                            let active = mol == selectedMolecule
                            Button {
                                selectedMolecule = mol
                            } label: {
                                VStack(spacing: 2) {
                                    Text(mol.rawValue)
                                        .font(.caption.weight(.bold))
                                    Text(mol.displayName)
                                        .font(.system(size: 10))
                                        .opacity(0.8)
                                }
                                .foregroundStyle(active ? .black : .white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(active ? Color(red: 0.20, green: 0.82, blue: 0.98) : Color.white.opacity(0.08))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }

                Text("Each identified liquid maps to its own molecular structure reference. Spatial 3D acoustic tomography (LA-ACOUSTIC-3D-001) remains a separate multi-path research track.")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 16)
            }
        }
    }
}
