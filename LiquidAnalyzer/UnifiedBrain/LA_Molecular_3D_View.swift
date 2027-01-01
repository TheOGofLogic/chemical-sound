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

// LA-FRONT-PANEL-3D-001 | Real Interactive SceneKit 3D Molecular Structure Renderer
// Renders glossy, physically lit, smoothly rotating 3D ball-and-stick molecular models
// directly inside the Liquid Analyzer Results & Actions card and full-screen 3D View sheet.
// Clearly labeled as molecular structure reference — spatial 3D acoustic tomography remains
// a separate multi-path research track (LA-ACOUSTIC-3D-001).

public enum LAMolecule3DKind: String, CaseIterable, Identifiable, Sendable {
    case water = "H₂O"
    case hydrogenPeroxide = "H₂O₂"
    case saline = "H₂O + NaCl"
    case vinegar = "CH₃COOH"
    case alcohol = "C₃H₈O"
    case sucrose = "C₁₂H₂₂O₁₁"
    case oil = "Triglyceride"
    case milk = "H₂O + Lipids"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .water: return "Water"
        case .hydrogenPeroxide: return "Hydrogen Peroxide"
        case .saline: return "Saline Solution"
        case .vinegar: return "Acetic Acid (Vinegar)"
        case .alcohol: return "Isopropyl Alcohol"
        case .sucrose: return "Sucrose Solution"
        case .oil: return "Vegetable Oil"
        case .milk: return "Milk Emulsion"
        }
    }

    public var geometrySummary: String {
        switch self {
        case .water: return "Bent polar geometry • H–O–H bond angle 104.5°"
        case .hydrogenPeroxide: return "Skewed O–O peroxide bridge • dihedral angle ~111.5°"
        case .saline: return "Hydrated Na⁺ / Cl⁻ ionic pair with polar H₂O shell"
        case .vinegar: return "Methyl group bonded to planar carboxyl (–COOH)"
        case .alcohol: return "Tetrahedral C₃ backbone with polar –OH hydroxyl"
        case .sucrose: return "Pyranose carbohydrate ring with hydroxyl branches"
        case .oil: return "Hydrocarbon chain esterified on glycerol backbone"
        case .milk: return "Aqueous H₂O matrix with colloidal lipid/lactose phase"
        }
    }

    public static func resolve(title: String?, formula: String?) -> LAMolecule3DKind {
        let key = "\(title ?? "") \(formula ?? "")".lowercased()
        if key.contains("peroxide") || key.contains("h2o2") || key.contains("h₂o₂") { return .hydrogenPeroxide }
        if key.contains("saline") || key.contains("salt") || key.contains("nacl") { return .saline }
        if key.contains("vinegar") || key.contains("acetic") || key.contains("ch3cooh") { return .vinegar }
        if key.contains("alcohol") || key.contains("isopropyl") || key.contains("ethanol") || key.contains("c3h8o") { return .alcohol }
        if key.contains("syrup") || key.contains("sucrose") || key.contains("sugar") || key.contains("c12h22o11") { return .sucrose }
        if key.contains("oil") || key.contains("lipid") || key.contains("triglyceride") { return .oil }
        if key.contains("milk") { return .milk }
        return .water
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

    public static func makeScene(for kind: LAMolecule3DKind, interactive: Bool = false) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = PlatformColor.clear

        // Camera
        let cameraNode = SCNNode()
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.fieldOfView = interactive ? 40 : 38
        cameraNode.position = SCNVector3(0, 0, interactive ? 4.8 : 3.9)
        scene.rootNode.addChildNode(cameraNode)

        // Key light (warm studio specular)
        let keyLight = SCNNode()
        keyLight.light = SCNLight()
        keyLight.light?.type = .omni
        keyLight.light?.intensity = 1_300
        keyLight.position = SCNVector3(3.5, 4.5, 5.5)
        scene.rootNode.addChildNode(keyLight)

        // Cool cyan rim light to match the Liquid Analyzer dark glass UI
        let rimLight = SCNNode()
        rimLight.light = SCNLight()
        rimLight.light?.type = .omni
        rimLight.light?.intensity = 700
        rimLight.light?.color = PlatformColor(red: 0.35, green: 0.85, blue: 1.0, alpha: 1.0)
        rimLight.position = SCNVector3(-4.0, -2.5, 3.0)
        scene.rootNode.addChildNode(rimLight)

        // Soft ambient fill
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 320
        ambient.light?.color = PlatformColor(white: 0.85, alpha: 1.0)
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
            mat.metalness.contents = 0.12
            mat.roughness.contents = 0.18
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
                radius: 0.11
            )
            rootMolecule.addChildNode(bondNode)
        }

        // Gentle continuous 3D rotation
        let spin = SCNAction.repeatForever(
            SCNAction.rotateBy(x: 0.25, y: CGFloat.pi * 2.0, z: 0.08, duration: 9.0)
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
        mat.diffuse.contents = PlatformColor(red: 0.78, green: 0.84, blue: 0.92, alpha: 1.0)
        mat.metalness.contents = 0.25
        mat.roughness.contents = 0.28
        cyl.materials = [mat]

        let node = SCNNode(geometry: cyl)
        node.position = SCNVector3(
            LASCNFloat((Double(from.x) + Double(to.x)) * 0.5),
            LASCNFloat((Double(from.y) + Double(to.y)) * 0.5),
            LASCNFloat((Double(from.z) + Double(to.z)) * 0.5)
        )

        // Align cylinder local Y axis (0, 1, 0) with normalized vector (to - from)
        let safeDist = max(dist, 1e-5)
        let dirX = dx / safeDist
        let dirY = dy / safeDist
        let dirZ = dz / safeDist
        // cross((0,1,0), dir) = (dirZ, 0, -dirX)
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
        // Atom colors: O = crimson red, H = pearl white, C = graphite gray, Na = violet, Cl = emerald
        switch kind {
        case .water:
            // True 104.5 deg bent H2O
            let halfAngle: Float = (104.5 * .pi / 180.0) * 0.5
            let bondLen: Float = 1.05
            return (
                [
                    LAAtomSpec(x: 0, y: 0.35, z: 0, radius: 0.52, r: 0.92, g: 0.14, b: 0.12),
                    LAAtomSpec(x: -bondLen * sin(halfAngle), y: 0.35 - bondLen * cos(halfAngle), z: 0, radius: 0.34, r: 0.95, g: 0.97, b: 1.0),
                    LAAtomSpec(x: bondLen * sin(halfAngle), y: 0.35 - bondLen * cos(halfAngle), z: 0, radius: 0.34, r: 0.95, g: 0.97, b: 1.0)
                ],
                [LABondSpec(from: 0, to: 1), LABondSpec(from: 0, to: 2)]
            )
        case .hydrogenPeroxide:
            return (
                [
                    LAAtomSpec(x: -0.58, y: 0.08, z: 0.0, radius: 0.46, r: 0.92, g: 0.14, b: 0.12),
                    LAAtomSpec(x: 0.58, y: -0.08, z: 0.0, radius: 0.46, r: 0.92, g: 0.14, b: 0.12),
                    LAAtomSpec(x: -0.95, y: 0.80, z: 0.38, radius: 0.30, r: 0.95, g: 0.97, b: 1.0),
                    LAAtomSpec(x: 0.95, y: -0.80, z: -0.38, radius: 0.30, r: 0.95, g: 0.97, b: 1.0)
                ],
                [LABondSpec(from: 0, to: 1), LABondSpec(from: 0, to: 2), LABondSpec(from: 1, to: 3)]
            )
        case .saline:
            return (
                [
                    LAAtomSpec(x: -0.68, y: 0.18, z: 0.0, radius: 0.46, r: 0.56, g: 0.36, b: 0.96), // Na+
                    LAAtomSpec(x: 0.68, y: -0.18, z: 0.0, radius: 0.54, r: 0.14, g: 0.82, b: 0.42),  // Cl-
                    LAAtomSpec(x: -0.95, y: -0.80, z: 0.42, radius: 0.30, r: 0.92, g: 0.14, b: 0.12),
                    LAAtomSpec(x: -1.35, y: -1.05, z: 0.65, radius: 0.20, r: 0.95, g: 0.97, b: 1.0),
                    LAAtomSpec(x: -0.62, y: -1.12, z: 0.72, radius: 0.20, r: 0.95, g: 0.97, b: 1.0)
                ],
                [LABondSpec(from: 0, to: 1), LABondSpec(from: 2, to: 3), LABondSpec(from: 2, to: 4)]
            )
        case .vinegar:
            return (
                [
                    LAAtomSpec(x: -0.78, y: 0.0, z: 0.0, radius: 0.38, r: 0.30, g: 0.34, b: 0.42), // C1
                    LAAtomSpec(x: 0.35, y: 0.0, z: 0.0, radius: 0.38, r: 0.30, g: 0.34, b: 0.42),  // C2
                    LAAtomSpec(x: 0.90, y: 0.82, z: 0.0, radius: 0.40, r: 0.92, g: 0.14, b: 0.12), // =O
                    LAAtomSpec(x: 0.90, y: -0.82, z: 0.0, radius: 0.40, r: 0.92, g: 0.14, b: 0.12), // -O
                    LAAtomSpec(x: 1.55, y: -0.62, z: 0.20, radius: 0.24, r: 0.95, g: 0.97, b: 1.0), // H
                    LAAtomSpec(x: -1.25, y: 0.65, z: 0.30, radius: 0.24, r: 0.95, g: 0.97, b: 1.0),
                    LAAtomSpec(x: -1.25, y: -0.65, z: 0.30, radius: 0.24, r: 0.95, g: 0.97, b: 1.0),
                    LAAtomSpec(x: -1.10, y: 0.0, z: -0.72, radius: 0.24, r: 0.95, g: 0.97, b: 1.0)
                ],
                [
                    LABondSpec(from: 0, to: 1), LABondSpec(from: 1, to: 2), LABondSpec(from: 1, to: 3),
                    LABondSpec(from: 3, to: 4), LABondSpec(from: 0, to: 5), LABondSpec(from: 0, to: 6), LABondSpec(from: 0, to: 7)
                ]
            )
        case .alcohol:
            return (
                [
                    LAAtomSpec(x: -0.95, y: -0.25, z: 0.0, radius: 0.36, r: 0.30, g: 0.34, b: 0.42),
                    LAAtomSpec(x: 0.0, y: 0.32, z: 0.0, radius: 0.38, r: 0.30, g: 0.34, b: 0.42),
                    LAAtomSpec(x: 0.95, y: -0.25, z: 0.0, radius: 0.36, r: 0.30, g: 0.34, b: 0.42),
                    LAAtomSpec(x: 0.0, y: 1.25, z: 0.25, radius: 0.40, r: 0.92, g: 0.14, b: 0.12),
                    LAAtomSpec(x: 0.55, y: 1.60, z: 0.45, radius: 0.24, r: 0.95, g: 0.97, b: 1.0)
                ],
                [LABondSpec(from: 0, to: 1), LABondSpec(from: 1, to: 2), LABondSpec(from: 1, to: 3), LABondSpec(from: 3, to: 4)]
            )
        case .sucrose, .oil, .milk:
            return (
                [
                    LAAtomSpec(x: -0.95, y: 0.35, z: 0.15, radius: 0.34, r: 0.30, g: 0.34, b: 0.42),
                    LAAtomSpec(x: 0.0, y: 0.85, z: -0.15, radius: 0.34, r: 0.30, g: 0.34, b: 0.42),
                    LAAtomSpec(x: 0.95, y: 0.35, z: 0.15, radius: 0.38, r: 0.92, g: 0.14, b: 0.12),
                    LAAtomSpec(x: 0.95, y: -0.55, z: -0.15, radius: 0.34, r: 0.30, g: 0.34, b: 0.42),
                    LAAtomSpec(x: 0.0, y: -0.95, z: 0.15, radius: 0.34, r: 0.30, g: 0.34, b: 0.42),
                    LAAtomSpec(x: -0.95, y: -0.55, z: -0.15, radius: 0.34, r: 0.30, g: 0.34, b: 0.42),
                    LAAtomSpec(x: 0.0, y: 1.55, z: -0.25, radius: 0.24, r: 0.95, g: 0.97, b: 1.0),
                    LAAtomSpec(x: 0.0, y: -1.62, z: 0.28, radius: 0.24, r: 0.95, g: 0.97, b: 1.0)
                ],
                [
                    LABondSpec(from: 0, to: 1), LABondSpec(from: 1, to: 2), LABondSpec(from: 2, to: 3),
                    LABondSpec(from: 3, to: 4), LABondSpec(from: 4, to: 5), LABondSpec(from: 5, to: 0),
                    LABondSpec(from: 1, to: 6), LABondSpec(from: 4, to: 7)
                ]
            )
        }
    }
}

/// Embedded live rotating 3D SceneKit molecular graphic for Card 4 & Full-Screen 3D Viewer.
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
        .background(Color.clear)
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
            // Subtle radial blue glow behind beaker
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

            // Beaker body & glowing liquid
            Canvas { context, size in
                let w = size.width
                let h = size.height
                let topInset: CGFloat = w * 0.14
                let botInset: CGFloat = w * 0.20
                let topY: CGFloat = h * 0.14
                let botY: CGFloat = h * 0.88
                let liquidY: CGFloat = h * 0.42

                // Liquid fill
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

                // Liquid meniscus ellipse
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

                // Outer glass cylinder walls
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

                // Top glass rim ellipse
                let rimRect = CGRect(x: topInset - 1, y: topY - 4.5, width: w - 2 * (topInset - 1), height: 9)
                context.stroke(
                    Path(ellipseIn: rimRect),
                    with: .color(Color.white.opacity(0.85)),
                    lineWidth: 1.6
                )

                // Specular glass highlight streak on left wall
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
        self._selectedMolecule = State(initialValue: initialMolecule)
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

                // Interactive drag-to-rotate + pinch-to-zoom SceneKit 3D Viewport
                LAMolecular3DSceneView(molecule: selectedMolecule, allowsCameraControl: true)
                    .frame(maxWidth: .infinity)
                    .frame(height: 320)
                    .background(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(Color.white.opacity(0.05))
                            .overlay(
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .stroke(Color(red: 0.20, green: 0.82, blue: 0.98).opacity(0.45), lineWidth: 1.2)
                            )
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

                // Reference Molecule Selector Strip
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(LAMolecule3DKind.allCases) { mol in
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

                Text("Reference molecular visualization linked to composition identity. Spatial 3D acoustic tomography (LA-ACOUSTIC-3D-001) remains a separate multi-path research track.")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 16)
            }
        }
    }
}
