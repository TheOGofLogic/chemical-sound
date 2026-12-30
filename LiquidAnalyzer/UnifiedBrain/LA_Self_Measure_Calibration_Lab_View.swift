import SwiftUI
#if os(iOS)
import AVFoundation
#endif

// LA-SELF-MEASURE-UI-001 | Isolated Diagnostic Self-Measure Calibration Lab UI.
// Reached only from More -> Advanced. Never auto-captures on open and never activates any Library signature.

public struct SelfMeasureCalibrationLabView: View {
    @StateObject private var controller = SelfMeasureCalibrationLabController()
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
    private let probe = IOSActiveAcousticProbe()
    #endif

    public init() {}

    public var body: some View {
        let summary = controller.computeSummary()

        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Diagnostic Calibration Lab Only (Isolated)", systemImage: "exclamationmark.shield.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.orange)
                        Text("Measures air-path distance timing only. Does NOT alter frozen validation thresholds, chemical scoring, or activate any Library signature. All failed captures and abstentions are preserved.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }

                Section("1. Waveform & Target Setup") {
                    Picker("Diagnostic Waveform", selection: $controller.selectedWaveform) {
                        ForEach(DiagnosticProbeWaveform.allCases) { wf in
                            Text(wf.displayTitle).tag(wf)
                        }
                    }

                    Picker("Capture Role", selection: Binding(
                        get: { controller.selectedRole },
                        set: { controller.applyDefaultDistance(for: $0) }
                    )) {
                        ForEach(CalibrationCaptureRole.allCases) { role in
                            Text(role.displayTitle).tag(role)
                        }
                    }

                    HStack {
                        Text("Operator Distance (mm)")
                        Spacer()
                        TextField("300", text: $controller.operatorDistanceText)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }

                    HStack {
                        Text("Ambient Room Temp (°C)")
                        Spacer()
                        TextField("21.0", text: $controller.ambientTempText)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }

                    TextField("Thermometer Source", text: $controller.thermometerSource)
                    TextField("Reflector Setup Note", text: $controller.reflectorNote)

                    HStack {
                        Text("iPhone Thermal State")
                        Spacer()
                        Text(controller.currentThermalState.uppercased())
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(thermalColor(controller.currentThermalState))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(thermalColor(controller.currentThermalState).opacity(0.14)))
                    }
                }

                Section("2. User-Triggered Active Probe") {
                    Button {
                        triggerCapture(asOpenAirReference: true)
                    } label: {
                        Label(
                            controller.hasOpenAirReferenceForSelectedWaveform
                                ? "Recapture Open-Air Reference (\(controller.selectedWaveform.shortCode) Ready)"
                                : "Capture Open-Air Reference (No Reflector)",
                            systemImage: "wind"
                        )
                    }
                    .disabled(controller.isCapturing)

                    Button {
                        triggerCapture(asOpenAirReference: false)
                    } label: {
                        HStack {
                            if controller.isCapturing {
                                ProgressView()
                                    .padding(.trailing, 6)
                            }
                            Label(
                                controller.isCapturing
                                    ? "Capturing Active Probe..."
                                    : "Run Single Probe (\(controller.selectedWaveform.shortCode) • \(controller.selectedRole.displayTitle))",
                                systemImage: "waveform.and.mic"
                            )
                            .font(.subheadline.weight(.bold))
                        }
                    }
                    .disabled(controller.isCapturing)

                    if let msg = controller.statusMessage {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let latest = controller.latestEntry {
                    Section("3. Latest Capture Diagnostics (#\(latest.sequenceNumber))") {
                        HStack {
                            Text("Status")
                            Spacer()
                            Text(latest.status.rawValue.uppercased())
                                .font(.caption.weight(.heavy))
                                .foregroundStyle(statusColor(latest.status))
                        }
                        LabeledContent("Reason", value: latest.reason)
                        if let prompt = latest.userPrompt {
                            Text("Optical Escalation Prompt: \"\(prompt)\"")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.orange)
                        }
                        LabeledContent("Operator Distance", value: formatOpt(latest.operatorDistanceMM, "%.1f mm"))
                        LabeledContent("Acoustic Distance", value: formatOpt(latest.acousticDistanceMM, "%.2f mm"))
                        LabeledContent("Signed Error (Acoustic − Op)", value: formatOpt(latest.signedErrorMM, "%+.2f mm"))
                        LabeledContent("Predicted / Observed Echo", value: "\(formatOpt(latest.predictedEchoMS, "%.3f")) / \(formatOpt(latest.observedEchoMS, "%.3f")) ms")
                        LabeledContent("Timing Residual", value: formatOpt(latest.residualMS, "%+.4f ms"))
                        LabeledContent("Direct / Primary Echo Corr", value: "\(formatOpt(latest.directCorrelation, "%.3f")) / \(formatOpt(latest.echoCorrelation, "%.3f"))")
                        LabeledContent("Competing Echo Candidates", value: "\(latest.competingEchoCount)")
                        LabeledContent("Speaker Ringing Flag", value: latest.ringingDetected ? "DETECTED (\(formatOpt(latest.ringingTailDB, "%.1f dB")))" : "None (\(formatOpt(latest.ringingTailDB, "%.1f dB")))")
                        LabeledContent("Direct Subtraction", value: latest.usedDirectSubtraction ? "Applied" : "Off")
                        LabeledContent("Audio Route", value: "\(latest.routeID) @ \(Int(latest.sampleRate)) Hz")
                        LabeledContent("Recorded Samples", value: "\(latest.recordedSamples)")
                        LabeledContent("Clipped Samples", value: "\(latest.clippedSamples)")
                    }
                }

                Section("4. Two-Distance Calibration & Held-Out d₃ Summary") {
                    if let cal = controller.activeCalibration {
                        LabeledContent("Calibration Status", value: "FITTED (Diagnostic Only)")
                        LabeledContent("Calibrated Latency t₀", value: String(format: "%.4f ms", cal.calibratedLatencyMS))
                        LabeledContent("Anchors (d₁ / d₂)", value: String(format: "%.0f / %.0f mm", cal.knownDistance1MM, cal.knownDistance2MM))
                        LabeledContent("Provisional Residual Limit", value: String(format: "≤ %.2f ms", cal.maximumPathResidualMS))
                        Button("Clear Diagnostic Calibration", role: .destructive) {
                            controller.clearActiveCalibration()
                        }
                    } else {
                        Text("No diagnostic calibration fitted yet. Capture valid Anchor 1 (d₁) and Anchor 2 (d₂) probes, then tap Fit.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        _ = controller.fitTwoDistanceCalibration()
                    } label: {
                        Label("Fit Two-Distance Calibration (\(controller.selectedWaveform.shortCode))", systemImage: "ruler.fill")
                            .font(.subheadline.weight(.bold))
                    }

                    LabeledContent("Anchor 1 (d₁) Valid / Total", value: "\(summary.d1Valid) / \(summary.d1Total) • SD \(formatOpt(summary.d1TimingSDMS, "%.4f ms"))")
                    LabeledContent("Anchor 2 (d₂) Valid / Total", value: "\(summary.d2Valid) / \(summary.d2Total) • SD \(formatOpt(summary.d2TimingSDMS, "%.4f ms"))")
                    LabeledContent("Held-Out (d₃) Valid / Total", value: "\(summary.d3Valid) / \(summary.d3Total) • Med Err \(formatOpt(summary.d3MedianSignedErrorMM, "%+.1f mm"))")
                    LabeledContent("Open-Air False Locks", value: "\(summary.openAirFalseLocks) / \(summary.openAirTotal)")
                }

                Section("5. Evidence Export & Recorded Captures (\(controller.entries.count))") {
                    Button {
                        do {
                            _ = try controller.exportEvidenceBundle()
                        } catch {
                            controller.recordCaptureFailure(errorDescription: error.localizedDescription)
                        }
                    } label: {
                        Label("Export CSV + JSON Calibration Report", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.bold))
                    }
                    .disabled(controller.entries.isEmpty)

                    if let art = controller.lastExportArtifacts {
                        ShareLink(item: art.csvURL) {
                            Label("Share CSV (\(art.csvURL.lastPathComponent))", systemImage: "tablecells")
                        }
                        ShareLink(item: art.jsonURL) {
                            Label("Share JSON (\(art.jsonURL.lastPathComponent))", systemImage: "doc.text")
                        }
                    }

                    ForEach(controller.entries.prefix(20)) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("#\(item.sequenceNumber) • \(item.waveform.shortCode) • \(item.role.rawValue)")
                                    .font(.caption.weight(.bold))
                                Spacer()
                                Text(item.status.rawValue)
                                    .font(.caption2.weight(.heavy))
                                    .foregroundStyle(statusColor(item.status))
                            }
                            Text("Op: \(formatOpt(item.operatorDistanceMM, "%.0f mm")) • Ac: \(formatOpt(item.acousticDistanceMM, "%.1f mm")) • Delay: \(formatOpt(item.observedEchoMS, "%.3f ms")) • \(item.reason)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .navigationTitle("Self-Measure Cal Lab")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                controller.refreshThermalState()
            }
        }
    }

    private func triggerCapture(asOpenAirReference: Bool) {
        controller.refreshThermalState()
        #if os(iOS)
        let role: CalibrationCaptureRole = asOpenAirReference ? .openAirControl : controller.selectedRole
        let wf = controller.selectedWaveform
        controller.setCapturing(true)

        let runProbe: () -> Void = {
            self.probe.capture(signal: wf.signal) { result in
                Task { @MainActor in
                    self.controller.setCapturing(false)
                    switch result {
                    case .success(let cap):
                        _ = self.controller.ingestCapture(
                            cap,
                            roleOverride: role,
                            waveformOverride: wf,
                            storeAsOpenAirReference: asOpenAirReference
                        )
                    case .failure(let err):
                        if let hwErr = err as? ActiveProbeHardwareError {
                            let sampleCount: Int
                            if case .insufficientCaptureSamples(let recorded, _) = hwErr {
                                sampleCount = recorded
                            } else {
                                sampleCount = 0
                            }
                            self.controller.recordCaptureFailure(
                                errorDescription: hwErr.description,
                                recordedSamples: sampleCount
                            )
                        } else {
                            self.controller.recordCaptureFailure(errorDescription: "\(err)")
                        }
                    }
                }
            }
        }

        if AVAudioApplication.shared.recordPermission == .granted {
            runProbe()
        } else {
            AVAudioApplication.requestRecordPermission { granted in
                Task { @MainActor in
                    if granted {
                        runProbe()
                    } else {
                        self.controller.setCapturing(false)
                        self.controller.recordCaptureFailure(errorDescription: "MICROPHONE_PERMISSION_DENIED")
                    }
                }
            }
        }
        #else
        controller.recordCaptureFailure(errorDescription: "ACTIVE_PROBE_REQUIRES_IOS_HARDWARE")
        #endif
    }

    private func formatOpt(_ val: Double?, _ spec: String) -> String {
        guard let val, val.isFinite else { return "—" }
        return String(format: spec, val)
    }

    private func statusColor(_ status: ProbeStatus) -> Color {
        switch status {
        case .consistent: return .green
        case .disagreement, .requestVision: return .orange
        case .insufficientEvidence: return .red
        }
    }

    private func thermalColor(_ state: String) -> Color {
        switch state {
        case "nominal": return .green
        case "fair": return .orange
        case "serious", "critical": return .red
        default: return .secondary
        }
    }
}
