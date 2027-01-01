import CoreGraphics
import Foundation
import SwiftUI
import Vision
#if os(iOS)
import UIKit
#endif

// LA-FRONT-PANEL-CAMERA-001 | Live iOS Camera Product Label & Barcode Scanner Sheet
// Uses native iOS camera capture + Apple Vision (VNRecognizeTextRequest & VNDetectBarcodesRequest)
// + existing LAEyesTextParser so "Scan Label / Barcode" works end-to-end on real iPhones.
// Strictly returns an optional pre-scan hint — never overrides physical liquid measurement.

public struct LALabelScanResult: Equatable, Sendable {
    public let rawText: String
    public let barcodePayload: String?
    public let suggestedLiquidHint: String?
    public let extractedIngredients: [String]
}

public enum LALabelVisionExtractor {
    public static func extract(from cgImage: CGImage) -> LALabelScanResult {
        let textReq = VNRecognizeTextRequest()
        textReq.recognitionLevel = .accurate
        textReq.usesLanguageCorrection = true

        let barcodeReq = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([textReq, barcodeReq])

        let lines = (textReq.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        let combined = lines.joined(separator: " ")
        let barcode = barcodeReq.results?.first?.payloadStringValue
        let ingredients = LAEyesTextParser.extractIngredients(from: combined)
        let primaryHint = ingredients.first ?? lines.first(where: { $0.count >= 3 }) ?? barcode

        return LALabelScanResult(
            rawText: combined,
            barcodePayload: barcode,
            suggestedLiquidHint: primaryHint,
            extractedIngredients: ingredients
        )
    }
}

#if os(iOS)
private struct NativeCameraPicker: UIViewControllerRepresentable {
    let onImageCaptured: (UIImage) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onImageCaptured: onImageCaptured, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let onImageCaptured: (UIImage) -> Void
        let onCancel: () -> Void

        init(onImageCaptured: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) {
            self.onImageCaptured = onImageCaptured
            self.onCancel = onCancel
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage {
                onImageCaptured(img)
            } else {
                onCancel()
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onCancel()
        }
    }
}
#endif

public struct LALabelAndBarcodeScannerSheet: View {
    public let onResult: (LALabelScanResult) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var manualFallbackText: String = ""
    @State private var statusText: String = "Point camera at a bottle label or barcode to capture an optional pre-scan hint."
    @State private var showCameraPicker: Bool = false

    public init(onResult: @escaping (LALabelScanResult) -> Void) {
        self.onResult = onResult
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image(systemName: "barcode.viewfinder")
                    .font(.system(size: 52, weight: .semibold))
                    .foregroundStyle(Color(red: 0.16, green: 0.78, blue: 0.96))
                    .padding(.top, 16)

                Text("Scan Label / Barcode (Eyes)")
                    .font(.title3.weight(.bold))

                Text(statusText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                #if os(iOS)
                Button {
                    showCameraPicker = true
                } label: {
                    Label("Open iPhone Camera to Scan Label", systemImage: "camera.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal, 24)
                .fullScreenCover(isPresented: $showCameraPicker) {
                    NativeCameraPicker(
                        onImageCaptured: { image in
                            showCameraPicker = false
                            if let cg = image.cgImage {
                                let res = LALabelVisionExtractor.extract(from: cg)
                                onResult(res)
                                dismiss()
                            } else {
                                statusText = "Could not decode camera frame — try again or type label text below."
                            }
                        },
                        onCancel: {
                            showCameraPicker = false
                        }
                    )
                }
                #endif

                Divider().padding(.horizontal, 24)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Or enter label / barcode text manually:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("e.g., Distilled Water, 3% Hydrogen Peroxide...", text: $manualFallbackText)
                        .textFieldStyle(.roundedBorder)
                    Button("Use as Optional Hint") {
                        let trimmed = manualFallbackText.trimmingCharacters(in: .whitespacesAndNewlines)
                        let ingredients = LAEyesTextParser.extractIngredients(from: trimmed)
                        onResult(LALabelScanResult(
                            rawText: trimmed,
                            barcodePayload: nil,
                            suggestedLiquidHint: ingredients.first ?? (trimmed.isEmpty ? nil : trimmed),
                            extractedIngredients: ingredients
                        ))
                        dismiss()
                    }
                    .buttonStyle(.bordered)
                    .disabled(manualFallbackText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal, 24)

                Spacer()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
