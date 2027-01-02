import AVFAudio
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// LA-BUILD63-UI-001 | Live Build 63 Views wiring:
//   - Guided Train Scan Assistant (LA-TRAIN-GUIDED-001 + Amendment A + Job B Visual Learning)
//   - Multimodal My Liquid Library (Versioned records, NIST/PubChem provenance, catalog links, photo attachment)
//   - Explainable 1-Scan Result & Conditional Eyes Sheet (TG09, TG11, TG14)
//
// Strictly preserves frozen Compiler rules, 3.33 ms broadband chirp, and non-destructive migration.

#if os(iOS)
public struct LABuild63CameraPhotoPicker: UIViewControllerRepresentable {
    public let onImageCaptured: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    public init(onImageCaptured: @escaping (UIImage) -> Void) {
        self.onImageCaptured = onImageCaptured
    }

    public func makeCoordinator() -> Coordinator { Coordinator(self) }

    public func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.delegate = context.coordinator
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.allowsEditing = false
        return picker
    }

    public func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    public final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let parent: LABuild63CameraPhotoPicker
        init(_ parent: LABuild63CameraPhotoPicker) { self.parent = parent }

        public func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage {
                parent.onImageCaptured(img)
            }
            parent.dismiss()
        }

        public func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
#endif

// MARK: - 1. Guided Train Scan Setup Sheet (Step 1: Name Liquid -> Step 2: Confirm & Start 20 Scans)

public struct LABuild63GuidedTrainSetupSheet: View {
    public let initialName: String
    public let onSpeak: (String) -> Void
    public let onStopSpeak: () -> Void
    public let onStart20Scans: (String, Bool) -> Void
    public let onOpenLegacyCompilerTrain: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var nameInput: String
    @State private var isConfirming: Bool = false
    @State private var voiceGuidanceEnabled: Bool = true
    @State private var isListeningVoice: Bool = false
    @State private var statusMessage: String?

    private let quickPicks: [String] = [
        "Tap Water", "Distilled Water", "Chocolate MOO-MOO", "Hydrogen Peroxide",
        "Milk", "Cooking Oil", "Vinegar", "Saline", "Coffee"
    ]

    public init(
        initialName: String = "",
        onSpeak: @escaping (String) -> Void = { _ in },
        onStopSpeak: @escaping () -> Void = {},
        onStart20Scans: @escaping (String, Bool) -> Void,
        onOpenLegacyCompilerTrain: @escaping () -> Void = {}
    ) {
        self.initialName = initialName
        self.onSpeak = onSpeak
        self.onStopSpeak = onStopSpeak
        self.onStart20Scans = onStart20Scans
        self.onOpenLegacyCompilerTrain = onOpenLegacyCompilerTrain
        self._nameInput = State(initialValue: initialName)
    }

    private var trimmedName: String {
        nameInput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var catalogLink: LACatalogLinkResolution {
        LACatalogIdentityLinker.resolve(forDisplayName: trimmedName)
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

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Header + Voice Guidance toggle (TG06)
                    HStack {
                        Label("Train Scan Assistant", systemImage: "graduationcap.fill")
                            .font(.title3.weight(.heavy))
                            .foregroundStyle(.white)
                        Spacer()
                        Button {
                            voiceGuidanceEnabled.toggle()
                            if !voiceGuidanceEnabled { onStopSpeak() }
                        } label: {
                            Label(voiceGuidanceEnabled ? "Voice On" : "Voice Off",
                                  systemImage: voiceGuidanceEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(voiceGuidanceEnabled ? Color(red: 0.12, green: 0.52, blue: 0.88) : Color.white.opacity(0.14)))
                        }
                        .buttonStyle(.plain)

                        Button("Cancel") {
                            onStopSpeak()
                            dismiss()
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                    }

                    // Step 1 or Step 2 prompt card
                    VStack(alignment: .leading, spacing: 12) {
                        Text(isConfirming
                             ? "You selected \(trimmedName). Shall we begin?"
                             : "What would you like to call this liquid?")
                            .font(.headline.weight(.heavy))
                            .foregroundStyle(.white)

                        if !isConfirming {
                            Text("Name any liquid you want — Tap Water, Chocolate MOO-MOO, or your own custom drink. Scientific validation is optional.")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.78))

                            HStack(spacing: 8) {
                                TextField("e.g., Tap Water, Chocolate MOO-MOO...", text: $nameInput)
                                    .textFieldStyle(.plain)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color(red: 0.08, green: 0.12, blue: 0.20))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 11)
                                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.96)))

                                Button {
                                    captureSpokenName()
                                } label: {
                                    Image(systemName: isListeningVoice ? "waveform.circle.fill" : "mic.fill")
                                        .font(.title3.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 44, height: 44)
                                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color(red: 0.40, green: 0.24, blue: 0.72)))
                                }
                                .buttonStyle(.plain)
                            }

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(quickPicks, id: \.self) { pick in
                                        Button {
                                            nameInput = pick
                                        } label: {
                                            Text(pick)
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(Capsule().fill(trimmedName.caseInsensitiveCompare(pick) == .orderedSame
                                                                           ? Color(red: 0.16, green: 0.64, blue: 0.96)
                                                                           : Color.white.opacity(0.12)))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            // Live Catalog Link Preview (LA-BUILD63-CATALOG-LINK-001)
                            if !trimmedName.isEmpty {
                                HStack(spacing: 10) {
                                    LAMolecular3DSceneView(molecule: catalogLink.molecule3D, allowsCameraControl: false)
                                        .frame(width: 58, height: 58)
                                    VStack(alignment: .leading, spacing: 3) {
                                        if catalogLink.isKnownCatalogIdentity {
                                            Text("Reusing Catalog Identity: \(catalogLink.formulaDisplay ?? "")")
                                                .font(.caption.weight(.heavy))
                                                .foregroundStyle(Color(red: 0.16, green: 0.88, blue: 0.52))
                                            Text("Reuses existing 3D model\(catalogLink.existingNoteDisplay.map { " • Note \($0)" } ?? "")\(catalogLink.publishedScientificReference != nil ? " • NIST/PubChem ref" : "")")
                                                .font(.caption2)
                                                .foregroundStyle(.white.opacity(0.80))
                                        } else {
                                            Text("Personal Library Liquid (User-Defined)")
                                                .font(.caption.weight(.heavy))
                                                .foregroundStyle(Color(red: 0.20, green: 0.82, blue: 0.98))
                                            Text("Saves your full 20-scan acoustic signature & optional photo. No molecular formula is fabricated.")
                                                .font(.caption2)
                                                .foregroundStyle(.white.opacity(0.78))
                                        }
                                    }
                                }
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
                            }

                            Button {
                                guard !trimmedName.isEmpty, !LAUserLibraryStore.isPlaceholderJunkName(trimmedName) else {
                                    statusMessage = "Please enter a liquid name (e.g., Tap Water or Chocolate MOO-MOO)."
                                    return
                                }
                                statusMessage = nil
                                isConfirming = true
                                if voiceGuidanceEnabled {
                                    onSpeak("You selected \(trimmedName). Shall we begin?")
                                }
                            } label: {
                                Label("Continue", systemImage: "arrow.right.circle.fill")
                                    .font(.headline.weight(.heavy))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 13)
                                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(red: 0.14, green: 0.58, blue: 0.94)))
                            }
                            .buttonStyle(.plain)
                        } else {
                            Text("I will take 20 acoustic measurements automatically. Please keep the phone and container stationary until all 20 scans complete.")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.82))

                            Button {
                                if voiceGuidanceEnabled {
                                    onSpeak("I will take 20 measurements. Please keep the phone and container stationary.")
                                }
                                let chosen = trimmedName
                                let voice = voiceGuidanceEnabled
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                    onStart20Scans(chosen, voice)
                                }
                            } label: {
                                Label("Start Training (20 Scans)", systemImage: "waveform.badge.plus")
                                    .font(.headline.weight(.heavy))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                                    .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(
                                        LinearGradient(colors: [Color(red: 0.08, green: 0.78, blue: 0.44), Color(red: 0.04, green: 0.54, blue: 0.34)], startPoint: .leading, endPoint: .trailing)
                                    ))
                            }
                            .buttonStyle(.plain)

                            Button("Change Name") {
                                isConfirming = false
                            }
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color(red: 0.20, green: 0.82, blue: 0.98))
                        }

                        if let msg = statusMessage {
                            Text(msg)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06)))

                    // Secondary access to untouched Scientific Compiler 20x training
                    Button {
                        onStopSpeak()
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            onOpenLegacyCompilerTrain()
                        }
                    } label: {
                        HStack {
                            Image(systemName: "checkmark.shield")
                            Text("Advanced: Scientific Compiler Training (Frozen Gate)")
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(16)
            }
        }
        .onAppear {
            if voiceGuidanceEnabled && trimmedName.isEmpty {
                onSpeak("What would you like to call this liquid?")
            }
        }
    }

    private func captureSpokenName() {
        #if os(iOS)
        guard !isListeningVoice else { return }
        isListeningVoice = true
        statusMessage = "Listening — say the liquid name..."
        Task { @MainActor in
            do {
                let text = try await LAAppleSpeechInput().transcribeOnce().trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    nameInput = text
                    statusMessage = "Heard: \"\(text)\""
                } else {
                    statusMessage = "No speech detected — please type or tap a quick pick."
                }
            } catch {
                statusMessage = "Speech unavailable — please type the liquid name."
            }
            isListeningVoice = false
        }
        #else
        statusMessage = "Speech capture requires iOS — please type the liquid name."
        #endif
    }
}

// MARK: - 2. Guided Train Completion & Job B Visual Learning Sheet (Steps 3–6)

public struct LABuild63GuidedTrainCompleteSheet: View {
    public let liquidName: String
    public let snapshots: [LAFullSignalAcousticSnapshot]
    public let representativeWAVData: Data?
    public let voiceGuidanceEnabled: Bool
    public let multimodalStore: LAMultimodalLibraryStore
    public let onSpeak: (String) -> Void
    public let onStopSpeak: () -> Void
    public let onOpenScientificValidation: () -> Void
    public let onSavedRefresh: () -> Void
    public let onTestOneScanNow: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var savedRecord: LAMultimodalLiquidRecord?
    @State private var showVisualCamera: Bool = false
    @State private var visualAddedNotice: String?

    private var previewRecord: LAMultimodalLiquidRecord {
        LACatalogIdentityLinker.createLinkedRecord(displayName: liquidName, snapshots: snapshots)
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

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Label(savedRecord != nil ? "Saved to Personal Library" : "Training Completed",
                              systemImage: savedRecord != nil ? "checkmark.seal.fill" : "waveform.circle.fill")
                            .font(.title3.weight(.heavy))
                            .foregroundStyle(Color(red: 0.16, green: 0.88, blue: 0.52))
                        Spacer()
                        Button("Done") {
                            onStopSpeak()
                            dismiss()
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.white.opacity(0.14)))
                    }

                    let activeRec = savedRecord ?? previewRecord
                    let summary = activeRec.acousticSummary

                    // Summary Card (Explicit units + Catalog link + Readiness)
                    HStack(spacing: 12) {
                        LAMolecular3DSceneView(molecule: LAMolecule3DKind(rawValue: activeRec.personalRangeProfile.molecule3DRawValue) ?? .unknown, allowsCameraControl: false)
                            .frame(width: 78, height: 78)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(activeRec.displayName)
                                .font(.headline.weight(.heavy))
                                .foregroundStyle(.white)
                            Text("\(activeRec.acousticSnapshots.count) scans • v\(activeRec.versionNumber)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color(red: 0.20, green: 0.82, blue: 0.98))
                            Text(String(format: "Peak: %.0f–%.0f Hz • Centroid: %.0f Hz",
                                        summary.peakFrequencyHz.range.minVal, summary.peakFrequencyHz.range.maxVal,
                                        summary.spectralCentroidHz.range.median))
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.84))
                            Text(String(format: "RMS: %.1f dBFS • Decay: %.0f dB/s",
                                        summary.intensityRMSDBFS.range.median, summary.decayRateDBPerSec.range.median))
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.75))
                            if let note = activeRec.assignedMusicalNoteDisplay {
                                Text("Reused Catalog Note: \(note)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(Color(red: 0.72, green: 0.56, blue: 1.0))
                            }
                        }
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06)))

                    if let saved = savedRecord {
                        // Step 5–6: Saved + Clarification A Readiness + Job B Visual Learning!
                        VStack(alignment: .leading, spacing: 10) {
                            Text(saved.personalRangeProfile.readinessMessage)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(saved.personalRangeProfile.readiness == .readyForRecognition ? Color(red: 0.16, green: 0.88, blue: 0.52) : .orange)

                            Divider().background(Color.white.opacity(0.15))

                            Text(LAConditionalEyesCoordinator.postTrainingVisualLearningPrompt(for: saved.displayName))
                                .font(.subheadline.weight(.heavy))
                                .foregroundStyle(.white)
                            Text("Optional: Take a photo of \(saved.displayName) so Eyes can compare visual appearance later when appropriate.")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.75))

                            if let visMsg = visualAddedNotice {
                                Text(visMsg)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Color(red: 0.16, green: 0.88, blue: 0.52))
                            }

                            #if os(iOS)
                            Button {
                                showVisualCamera = true
                            } label: {
                                Label(saved.visualReferences.isEmpty ? "Add Visual Identity (Take Photo)" : "Add Another Visual Photo (v\(saved.versionNumber + 1))",
                                      systemImage: "camera.fill")
                                    .font(.subheadline.weight(.heavy))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color(red: 0.14, green: 0.56, blue: 0.94)))
                            }
                            .buttonStyle(.plain)
                            #endif

                            Button {
                                onStopSpeak()
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                    onTestOneScanNow()
                                }
                            } label: {
                                Label("Test '\(saved.displayName)' with 1 Scan Now", systemImage: "waveform.path.ecg")
                                    .font(.headline.weight(.heavy))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 13)
                                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(
                                        LinearGradient(colors: [Color(red: 0.08, green: 0.78, blue: 0.44), Color(red: 0.04, green: 0.54, blue: 0.34)], startPoint: .leading, endPoint: .trailing)
                                    ))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06)))
                    } else {
                        // Step 3: Explicit User Choice (Save to Personal Library | Validate Scientifically | Cancel)
                        VStack(alignment: .leading, spacing: 12) {
                            Text("I've recorded \(liquidName) (\(snapshots.count) scans). Would you like to save it to your personal library?")
                                .font(.headline.weight(.heavy))
                                .foregroundStyle(.white)

                            if previewRecord.personalRangeProfile.readiness == .variableProfileSaved {
                                Text("Note: These measurements have higher scan-to-scan variation. You can still save '\(liquidName)' to your personal library and improve it later.")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }

                            Button {
                                savePersonalRecord()
                            } label: {
                                Label("Save '\(liquidName)' to My Personal Library", systemImage: "plus.circle.fill")
                                    .font(.headline.weight(.heavy))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                                    .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(
                                        LinearGradient(colors: [Color(red: 0.08, green: 0.78, blue: 0.44), Color(red: 0.04, green: 0.54, blue: 0.34)], startPoint: .leading, endPoint: .trailing)
                                    ))
                            }
                            .buttonStyle(.plain)

                            Button {
                                onStopSpeak()
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                    onOpenScientificValidation()
                                }
                            } label: {
                                Label("Validate Scientifically (Optional Frozen Compiler)", systemImage: "checkmark.shield.fill")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color(red: 0.34, green: 0.20, blue: 0.64)))
                            }
                            .buttonStyle(.plain)

                            Button("Cancel — Discard Scans") {
                                onStopSpeak()
                                dismiss()
                            }
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.red.opacity(0.9))
                            .frame(maxWidth: .infinity)
                            .padding(.top, 4)
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06)))
                    }
                }
                .padding(16)
            }
        }
        .onAppear {
            if voiceGuidanceEnabled {
                onSpeak("I've recorded \(liquidName), \(snapshots.count) scans. Would you like to save it to your personal library?")
            }
        }
        #if os(iOS)
        .sheet(isPresented: $showVisualCamera) {
            LABuild63CameraPhotoPicker { img in
                guard let current = savedRecord else { return }
                let vis = LAMultimodalExtractorBridge.makeVisualSignature(
                    from: img,
                    userConfirmedLabel: current.displayName,
                    store: multimodalStore,
                    associatedLiquidTempC: current.acousticSummary.liquidTempC?.range.median
                )
                if let updated = multimodalStore.attachVisualIdentity(toLiquidNamed: current.displayName, visual: vis) {
                    savedRecord = updated
                    visualAddedNotice = "Visual identity saved (v\(updated.versionNumber) • \(vis.clarity.rawValue))."
                    onSavedRefresh()
                    if voiceGuidanceEnabled {
                        onSpeak("Visual identity saved for \(updated.displayName).")
                    }
                }
            }
        }
        #endif
    }

    private func savePersonalRecord() {
        var finalSnapshots = snapshots
        if let wavData = representativeWAVData, !finalSnapshots.isEmpty {
            let wavFile = "mm_\(UUID().uuidString).wav"
            if let savedName = multimodalStore.saveWAVData(wavData, fileName: wavFile), let last = finalSnapshots.last {
                finalSnapshots[finalSnapshots.count - 1] = LAFullSignalAcousticSnapshot(
                    snapshotID: last.snapshotID,
                    capturedAt: last.capturedAt,
                    observation: last.observation,
                    peakAmplitudeDBFS: last.peakAmplitudeDBFS,
                    rmsAmplitudeDBFS: last.rmsAmplitudeDBFS,
                    lowerBandPowerDB: last.lowerBandPowerDB,
                    midBandPowerDB: last.midBandPowerDB,
                    upperBandPowerDB: last.upperBandPowerDB,
                    secondaryPeaksHz: last.secondaryPeaksHz,
                    spectralFlatness: last.spectralFlatness,
                    activeSNRDB: last.activeSNRDB,
                    wavFileName: savedName,
                    rawWavSHA256: last.rawWavSHA256,
                    geometryNote: last.geometryNote
                )
            }
        }
        let rec = LACatalogIdentityLinker.createLinkedRecord(displayName: liquidName, snapshots: finalSnapshots)
        let saved = multimodalStore.saveOrAppendVersion(rec)
        savedRecord = saved
        onSavedRefresh()
        if voiceGuidanceEnabled {
            onSpeak(saved.personalRangeProfile.readinessMessage)
        }
    }
}

// MARK: - 3. Multimodal My Liquid Library View (Versioned Records + Catalog Links + Photo Attachment)

public struct LABuild63MultimodalLibraryView: View {
    @ObservedObject var coordinator: ConsumerScanCoordinator
    public let multimodalStore: LAMultimodalLibraryStore
    public let onRefreshCount: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var records: [LAMultimodalLiquidRecord] = []
    @State private var selected3DMolecule: LAMolecule3DKind?
    @State private var activeAudioPlayer: AVAudioPlayer?
    @State private var playingLabel: String?
    @State private var photoTargetLiquidName: String?
    @State private var renameTarget: LAMultimodalLiquidRecord?
    @State private var renameText: String = ""

    private let noteLibrary = LAExistingMolecularNoteLibraryAdapter()

    public init(
        coordinator: ConsumerScanCoordinator,
        multimodalStore: LAMultimodalLibraryStore,
        onRefreshCount: @escaping () -> Void = {}
    ) {
        self.coordinator = coordinator
        self.multimodalStore = multimodalStore
        self.onRefreshCount = onRefreshCount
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

            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("My Liquid Library")
                            .font(.title2.weight(.heavy))
                            .foregroundStyle(.white)
                        Text("Multimodal ranges, visual IDs, NIST/PubChem refs & notes")
                            .font(.caption)
                            .foregroundStyle(Color(red: 0.20, green: 0.82, blue: 0.98))
                    }
                    Spacer()
                    Button("Done") {
                        activeAudioPlayer?.stop()
                        dismiss()
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color(red: 0.20, green: 0.82, blue: 0.98)))
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 10)

                if let playing = playingLabel {
                    HStack(spacing: 8) {
                        Image(systemName: "speaker.wave.2.fill")
                            .foregroundStyle(Color(red: 0.20, green: 0.82, blue: 0.98))
                        Text(playing)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                        Spacer()
                        Button("Stop") {
                            activeAudioPlayer?.stop()
                            playingLabel = nil
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.orange)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.08))
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Saved on This iPhone (\(records.count))")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)

                        if records.isEmpty {
                            Text("No liquids saved yet. Tap Train Scan on the home screen to teach Tap Water or your own personal drink.")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.75))
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.05)))
                        } else {
                            ForEach(records) { rec in
                                multimodalRow(rec)
                            }
                        }

                        Text("Built-In Molecular & Note Catalog (\(LAMolecule3DKind.chemicalCatalogCases.count))")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.top, 8)

                        ForEach(LAMolecule3DKind.chemicalCatalogCases) { mol in
                            catalogRow(mol)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 28)
                }
            }
        }
        .onAppear { reload() }
        .sheet(item: $selected3DMolecule) { mol in
            LAMolecular3DViewerSheet(initialMolecule: mol)
        }
        #if os(iOS)
        .sheet(isPresented: Binding(get: { photoTargetLiquidName != nil }, set: { if !$0 { photoTargetLiquidName = nil } })) {
            LABuild63CameraPhotoPicker { img in
                if let target = photoTargetLiquidName {
                    let vis = LAMultimodalExtractorBridge.makeVisualSignature(from: img, userConfirmedLabel: target, store: multimodalStore)
                    _ = multimodalStore.attachVisualIdentity(toLiquidNamed: target, visual: vis)
                    reload()
                }
                photoTargetLiquidName = nil
            }
        }
        #endif
        .alert("Rename Liquid", isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
            TextField("New name", text: $renameText)
            Button("Save") {
                if let t = renameTarget {
                    _ = multimodalStore.rename(id: t.id, newName: renameText, userAuthorized: true)
                    reload()
                }
                renameTarget = nil
            }
            Button("Cancel", role: .cancel) { renameTarget = nil }
        }
    }

    private func reload() {
        records = multimodalStore.loadAll()
        onRefreshCount()
    }

    private func multimodalRow(_ rec: LAMultimodalLiquidRecord) -> some View {
        let mol = LAMolecule3DKind(rawValue: rec.personalRangeProfile.molecule3DRawValue) ?? .unknown
        let wavURL = multimodalStore.wavURL(for: rec)
        let s = rec.acousticSummary

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                LAMolecular3DSceneView(molecule: mol, allowsCameraControl: false)
                    .frame(width: 64, height: 64)
                    .onTapGesture { selected3DMolecule = mol }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(rec.displayName)
                            .font(.subheadline.weight(.heavy))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if let formula = rec.personalRangeProfile.formulaHint {
                            Text(formula)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Color(red: 0.20, green: 0.82, blue: 0.98))
                        }
                        Spacer()
                        Button {
                            renameTarget = rec
                            renameText = rec.displayName
                        } label: {
                            Image(systemName: "pencil")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        .buttonStyle(.plain)
                        Button {
                            _ = multimodalStore.delete(id: rec.id, userAuthorized: true)
                            reload()
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                                .foregroundStyle(.red.opacity(0.85))
                        }
                        .buttonStyle(.plain)
                    }

                    Text("v\(rec.versionNumber) • \(rec.acousticSnapshots.count) scan(s) • \(rec.visualReferences.count) visual ref(s)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(rec.personalRangeProfile.readiness == .readyForRecognition ? Color(red: 0.16, green: 0.88, blue: 0.52) : .orange)

                    Text(String(format: "Peak %.0f Hz • Centroid %.0f Hz • %.1f dBFS%@",
                                s.peakFrequencyHz.range.median,
                                s.spectralCentroidHz.range.median,
                                s.intensityRMSDBFS.range.median,
                                s.acousticDistanceMM.map { String(format: " • %.1f mm", $0.range.median) } ?? ""))
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.80))

                    Text(rec.provenance.rawValue)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.65))

                    if let sci = rec.publishedScientificReference {
                        Text("Ref: \(sci.canonicalName) • CID \(sci.pubChemCID ?? 0) • \(sci.concentrationCondition)")
                            .font(.system(size: 9))
                            .foregroundStyle(Color(red: 0.58, green: 0.86, blue: 1.0))
                            .lineLimit(2)
                    }
                }
            }

            HStack(spacing: 6) {
                if let url = wavURL {
                    pill(title: "Acoustic ✓", icon: "waveform", tint: Color(red: 0.18, green: 0.68, blue: 0.98)) {
                        playWAV(url: url, label: "\(rec.displayName) Acoustic Sound")
                    }
                }
                if let noteName = rec.assignedMusicalNoteDisplay, !rec.personalRangeProfile.noteFrequenciesHz.isEmpty {
                    pill(title: "Note: \(noteName)", icon: "music.note", tint: Color(red: 0.62, green: 0.42, blue: 1.0)) {
                        playFrequencies(rec.personalRangeProfile.noteFrequenciesHz, label: "\(rec.displayName) (\(noteName))")
                    }
                }
                #if os(iOS)
                pill(title: rec.visualReferences.isEmpty ? "Add Photo" : "Photo ✓", icon: "camera", tint: Color(red: 0.12, green: 0.72, blue: 0.54)) {
                    photoTargetLiquidName = rec.displayName
                }
                #endif
                pill(title: "3D", icon: "cube.transparent", tint: Color(red: 0.20, green: 0.82, blue: 0.98)) {
                    selected3DMolecule = mol
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(red: 0.06, green: 0.14, blue: 0.28).opacity(0.90))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color(red: 0.20, green: 0.82, blue: 0.98).opacity(0.45), lineWidth: 1))
        )
    }

    private func catalogRow(_ mol: LAMolecule3DKind) -> some View {
        let noteDesc: LAExistingNoteDescriptor? = {
            if case .found(let d) = noteLibrary.lookupNote(forCompositionKey: mol.canonicalReferenceID) { return d }
            return nil
        }()
        return HStack(spacing: 12) {
            LAMolecular3DSceneView(molecule: mol, allowsCameraControl: false)
                .frame(width: 52, height: 52)
                .onTapGesture { selected3DMolecule = mol }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(mol.displayName) (\(mol.rawValue))")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Text("Catalog 3D & Note Reference (not measured iPhone audio)")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.60))
                if let note = noteDesc {
                    pill(title: "Note: \(note.displayNoteName)", icon: "music.note", tint: Color(red: 0.62, green: 0.42, blue: 1.0)) {
                        playFrequencies(note.baseFrequenciesHz, label: "\(mol.displayName) (\(note.displayNoteName))")
                    }
                }
            }
            Spacer()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.05)))
    }

    private func pill(title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10, weight: .bold))
                Text(title).font(.system(size: 10, weight: .bold)).lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Capsule().fill(tint.opacity(0.32)))
            .overlay(Capsule().stroke(tint.opacity(0.75), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }

    private func activateSpeaker() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.overrideOutputAudioPort(.none)
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
        #endif
    }

    private func playWAV(url: URL, label: String) {
        activeAudioPlayer?.stop()
        activateSpeaker()
        if let p = try? AVAudioPlayer(contentsOf: url) {
            p.volume = 1.0; p.prepareToPlay(); p.play()
            activeAudioPlayer = p
            playingLabel = "Playing: \(label)"
        }
    }

    private func playFrequencies(_ freqs: [Double], label: String) {
        activeAudioPlayer?.stop()
        activateSpeaker()
        let wav = LAMusicalReplayRecognizer.synthesizeNotePlaybackWAV(frequenciesHz: freqs, timbre: .warmBell, durationSeconds: 2.0)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("LA_MMNote_\(UUID().uuidString).wav")
        if (try? wav.write(to: tmp, options: .atomic)) != nil, let p = try? AVAudioPlayer(contentsOf: tmp) {
            p.volume = 1.0; p.prepareToPlay(); p.play()
            activeAudioPlayer = p
            playingLabel = "Playing: \(label)"
        }
    }
}

// MARK: - 4. Explainable 1-Scan Result & Conditional Eyes Sheet (TG09, TG11, TG14)

public struct LABuild63PostScanSheet: View {
    public let scanItem: ConsumerScanItem
    public let snapshot: LAFullSignalAcousticSnapshot
    public let acousticEvaluation: LAPersonalMatchEvaluation
    public let eyesOffer: LAEyesEscalationDecision
    public let autoDistanceAndTemp: LAAcousticDistanceAndTempReading
    public let measuredWAVURL: URL?
    public let measuredWAVData: Data?
    public let multimodalStore: LAMultimodalLibraryStore
    public let onSpeak: (String) -> Void
    public let onStopSpeak: () -> Void
    public let onSavedRefresh: () -> Void
    public let onTrainGuided: (String) -> Void
    public let onViewTechnicalReport: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var visualReport: LAVisualComparisonReport?
    @State private var showVisualCompareCamera: Bool = false
    @State private var quickSaveName: String = ""
    @State private var statusBanner: String?
    @State private var audioPlayer: AVAudioPlayer?
    @State private var didAnnounce: Bool = false

    private var catalogLink: LACatalogLinkResolution? {
        guard let name = acousticEvaluation.matchedProfileName else { return nil }
        return LACatalogIdentityLinker.resolve(forDisplayName: name)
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

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Header
                    HStack {
                        Label(
                            acousticEvaluation.status == .notIdentified ? "Liquid Not Identified" : "Acoustic Result",
                            systemImage: acousticEvaluation.status == .notIdentified ? "exclamationmark.triangle.fill" : "checkmark.seal.fill"
                        )
                        .font(.title3.weight(.heavy))
                        .foregroundStyle(acousticEvaluation.status == .notIdentified ? .orange : Color(red: 0.16, green: 0.88, blue: 0.52))
                        Spacer()
                        Button("Close") {
                            audioPlayer?.stop()
                            onStopSpeak()
                            dismiss()
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.white.opacity(0.14)))
                    }

                    // 1. Acoustic Result First (TG14 + TG09 Plain-English Explanation)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            LAMolecular3DSceneView(molecule: catalogLink?.molecule3D ?? .unknown, allowsCameraControl: false)
                                .frame(width: 78, height: 78)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(acousticEvaluation.screenHeadline)
                                    .font(.headline.weight(.heavy))
                                    .foregroundStyle(.white)
                                Text(acousticEvaluation.provenanceBadge)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(Color(red: 0.20, green: 0.82, blue: 0.98))
                                if autoDistanceAndTemp.distanceMM > 0 {
                                    Text(String(format: "Acoustic Distance: %.1f mm (±%.1f mm)", autoDistanceAndTemp.distanceMM, autoDistanceAndTemp.distanceUncertaintyMM))
                                        .font(.caption2)
                                        .foregroundStyle(.white.opacity(0.85))
                                }
                            }
                        }

                        Divider().background(Color.white.opacity(0.15))

                        Text(acousticEvaluation.plainEnglishReason)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.90))
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06)))

                    // 2. Sound Playback Row
                    HStack(spacing: 10) {
                        Button {
                            playMeasuredWAV()
                        } label: {
                            Label("Hear Acoustic Sound", systemImage: "waveform")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(red: 0.12, green: 0.36, blue: 0.66)))
                        }
                        .buttonStyle(.plain)
                        .disabled(measuredWAVURL == nil)

                        if let link = catalogLink, let noteName = link.existingNoteDisplay, !link.existingNoteFrequenciesHz.isEmpty {
                            Button {
                                playNote(freqs: link.existingNoteFrequenciesHz)
                            } label: {
                                Label("Note: \(noteName)", systemImage: "music.note")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(red: 0.34, green: 0.20, blue: 0.64)))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // 3. Conditional Eyes Section (TG11 / TG14 — NEVER pretends to verify without visual reference!)
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Eyes (Conditional Visual Verification)", systemImage: "eye.fill")
                            .font(.subheadline.weight(.heavy))
                            .foregroundStyle(Color(red: 0.20, green: 0.82, blue: 0.98))

                        if let vr = visualReport {
                            Text(vr.plainEnglishExplanation)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(vr.verdict == .supportsCandidate ? Color(red: 0.16, green: 0.88, blue: 0.52) : (vr.verdict == .contradictsCandidate ? .red : .orange))
                        } else if eyesOffer.shouldOfferVisualComparison {
                            Text(eyesOffer.promptMessage)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.88))
                            #if os(iOS)
                            Button {
                                showVisualCompareCamera = true
                            } label: {
                                Label("Compare Visually (Eyes)", systemImage: "camera.viewfinder")
                                    .font(.subheadline.weight(.heavy))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(red: 0.12, green: 0.52, blue: 0.88)))
                            }
                            .buttonStyle(.plain)
                            #endif
                        } else {
                            Text(eyesOffer.promptMessage)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.76))
                        }
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.05)))

                    // 4. Learn / Append / Train Actions
                    VStack(alignment: .leading, spacing: 10) {
                        if let matchedName = acousticEvaluation.matchedProfileName {
                            Button {
                                appendThisScan(to: matchedName)
                            } label: {
                                Label("Add This Scan to '\(matchedName)' (Version +1)", systemImage: "plus.circle.fill")
                                    .font(.subheadline.weight(.heavy))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color(red: 0.08, green: 0.72, blue: 0.42)))
                            }
                            .buttonStyle(.plain)
                        } else {
                            Text("Want to teach the Brain this liquid?")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                            TextField("Liquid name (e.g., Tap Water, Chocolate MOO-MOO)...", text: $quickSaveName)
                                .textFieldStyle(.plain)
                                .font(.subheadline)
                                .foregroundStyle(Color(red: 0.08, green: 0.12, blue: 0.20))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.95)))

                            Button {
                                let name = quickSaveName.trimmingCharacters(in: .whitespacesAndNewlines)
                                onStopSpeak()
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                    onTrainGuided(name)
                                }
                            } label: {
                                Label("Train This Liquid (20 Scans — Recommended)", systemImage: "graduationcap.fill")
                                    .font(.subheadline.weight(.heavy))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color(red: 0.14, green: 0.56, blue: 0.94)))
                            }
                            .buttonStyle(.plain)

                            Button {
                                let name = quickSaveName.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !name.isEmpty, !LAUserLibraryStore.isPlaceholderJunkName(name) else {
                                    statusBanner = "Please type a liquid name first (unknown liquids cannot be saved)."
                                    return
                                }
                                appendThisScan(to: name)
                            } label: {
                                Label("Quick-Save 1 Scan to Personal Library", systemImage: "square.and.arrow.down")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.12)))
                            }
                            .buttonStyle(.plain)
                        }

                        if let msg = statusBanner {
                            Text(msg)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color(red: 0.16, green: 0.88, blue: 0.52))
                        }

                        Button {
                            onStopSpeak()
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                onViewTechnicalReport()
                            }
                        } label: {
                            Label("Full Technical Report", systemImage: "doc.text.magnifyingglass")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white.opacity(0.85))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.05)))
                }
                .padding(16)
            }
        }
        .onAppear {
            if !didAnnounce {
                didAnnounce = true
                onSpeak(acousticEvaluation.spokenAnnouncement)
            }
        }
        #if os(iOS)
        .sheet(isPresented: $showVisualCompareCamera) {
            LABuild63CameraPhotoPicker { img in
                let liveVis = LAMultimodalExtractorBridge.makeVisualSignature(from: img, userConfirmedLabel: nil, store: multimodalStore)
                let allRecords = multimodalStore.loadAll()
                let rep = LAConditionalEyesCoordinator.buildExplainableReport(
                    acousticResult: acousticEvaluation,
                    records: allRecords,
                    optionalLiveVisual: liveVis
                )
                visualReport = rep.visualReport
                if let vr = rep.visualReport {
                    onSpeak(vr.plainEnglishExplanation)
                }
            }
        }
        #endif
    }

    private func appendThisScan(to name: String) {
        var finalSnap = snapshot
        if let wavData = measuredWAVData {
            let wavFile = "mm_\(UUID().uuidString).wav"
            if let savedName = multimodalStore.saveWAVData(wavData, fileName: wavFile) {
                finalSnap = LAFullSignalAcousticSnapshot(
                    snapshotID: finalSnap.snapshotID,
                    capturedAt: finalSnap.capturedAt,
                    observation: finalSnap.observation,
                    peakAmplitudeDBFS: finalSnap.peakAmplitudeDBFS,
                    rmsAmplitudeDBFS: finalSnap.rmsAmplitudeDBFS,
                    lowerBandPowerDB: finalSnap.lowerBandPowerDB,
                    midBandPowerDB: finalSnap.midBandPowerDB,
                    upperBandPowerDB: finalSnap.upperBandPowerDB,
                    secondaryPeaksHz: finalSnap.secondaryPeaksHz,
                    spectralFlatness: finalSnap.spectralFlatness,
                    activeSNRDB: finalSnap.activeSNRDB,
                    wavFileName: savedName,
                    rawWavSHA256: finalSnap.rawWavSHA256,
                    geometryNote: finalSnap.geometryNote
                )
            }
        }
        let rec = LACatalogIdentityLinker.createLinkedRecord(displayName: name, snapshots: [finalSnap])
        let saved = multimodalStore.saveOrAppendVersion(rec)
        statusBanner = "Saved to '\(saved.displayName)' (v\(saved.versionNumber) • \(saved.acousticSnapshots.count) scan(s))."
        onSavedRefresh()
    }

    private func activateSpeaker() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.overrideOutputAudioPort(.none)
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
        #endif
    }

    private func playMeasuredWAV() {
        guard let url = measuredWAVURL else { return }
        audioPlayer?.stop()
        activateSpeaker()
        if let p = try? AVAudioPlayer(contentsOf: url) {
            p.volume = 1.0; p.prepareToPlay(); p.play()
            audioPlayer = p
        }
    }

    private func playNote(freqs: [Double]) {
        audioPlayer?.stop()
        activateSpeaker()
        let wav = LAMusicalReplayRecognizer.synthesizeNotePlaybackWAV(frequenciesHz: freqs, timbre: .warmBell, durationSeconds: 2.0)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("LA_PostScanNote_\(UUID().uuidString).wav")
        if (try? wav.write(to: tmp, options: .atomic)) != nil, let p = try? AVAudioPlayer(contentsOf: tmp) {
            p.volume = 1.0; p.prepareToPlay(); p.play()
            audioPlayer = p
        }
    }
}
