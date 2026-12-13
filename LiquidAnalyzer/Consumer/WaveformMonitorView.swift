import SwiftUI
import UniformTypeIdentifiers

/// JSON document wrapper for exporting diagnostic oscilloscope records without modifying raw buffers.
public struct WaveformExportJSONDocument: FileDocument {
    public static var readableContentTypes: [UTType] { [.json] }
    public var data: Data

    public init(data: Data = Data()) {
        self.data = data
    }

    public init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Synchronized 4-Panel Read-Only Waveform Monitor / Oscilloscope Screen.
public struct WaveformMonitorView: View {
    @StateObject private var controller: WaveformMonitorLiveController
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    @State private var horizontalZoom: Double = 1.0
    @State private var horizontalPanFraction: Double = 0.0
    @State private var rxBoundaryZoom: Double = 1.0
    @State private var rxBoundaryPanFraction: Double = 0.0
    @State private var showExporter: Bool = false
    @State private var exportDocument = WaveformExportJSONDocument()
    @State private var exportErrorMessage: String?

    public init(
        initialRecord: WaveformMonitorCaptureRecord,
        libraryReferences: [WaveformLibraryReference]? = nil
    ) {
        let resolvedRefs = libraryReferences ?? WaveformMonitorLiveController.defaultLibraryReferences()
        _controller = StateObject(
            wrappedValue: WaveformMonitorLiveController(
                initialRecord: initialRecord,
                libraryReferences: resolvedRefs
            )
        )
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    scopeAndLifecycleBanner
                    signalHandshakePanel
                    rxHandshakeOscilloscopePanel
                    controlDeckCard
                    timeDomainPanel
                    frequencySpectrumPanel
                    insertionLossPanel
                    sentVsReturnedStrengthPanel
                    diagnosticComparisonPanel
                    librarySearchReceiptPanel
                }
                .padding()
            }
            .navigationTitle("Waveform Monitor")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        controller.stopMonitoring()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        prepareExport()
                    } label: {
                        Label("Export Raw JSON", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .background || newPhase == .inactive {
                    controller.handleSceneBackgrounded()
                }
            }
            .onDisappear {
                controller.stopMonitoring()
            }
            .fileExporter(
                isPresented: $showExporter,
                document: exportDocument,
                contentType: .json,
                defaultFilename: "LiquidAnalyzer_WaveformMonitor_\(controller.currentRecord.sampleID)"
            ) { result in
                if case .failure(let err) = result {
                    exportErrorMessage = err.localizedDescription
                }
            }
            .alert("Export Error", isPresented: Binding(
                get: { exportErrorMessage != nil },
                set: { if !$0 { exportErrorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(exportErrorMessage ?? "")
            }
        }
    }

    // MARK: - Top Diagnostic Scope & Lifecycle Banner

    private var scopeAndLifecycleBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("READ-ONLY DIAGNOSTIC MONITOR", systemImage: "waveform.path.ecg")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                Spacer()
                Text(controller.lifecycleState.statusBadgeText)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(lifecycleBadgeColor.opacity(0.25))
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
            }
            Text("Observes digital TX reference, recorded RX waveform, and library profiles without altering classifier weights, thresholds, or library data.")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.85))
            Text("P2-G0: NOT_RUN • Ultrasonic Hardware: UNAUTHORIZED • Not a calibrated acoustic power meter.")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(LiquidAnalyzerPalette.scanCyan)
            let rec = controller.currentRecord
            Text("Scan \(rec.sampleID) (\(rec.id.uuidString.prefix(8))) • Run: \(rec.runID) • TX Provenance: \(rec.txBufferProvenance.rawValue) • Pair SHA: \(rec.capturePairDigestSHA256.prefix(12))")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.white.opacity(0.78))
            if controller.currentRecord.discontinuityFlagged {
                Text("Buffer Discontinuity Flagged: \(controller.currentRecord.droppedBufferCount) overwritten/dropped frames.")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.yellow)
            }
        }
        .padding(12)
        .background(LiquidAnalyzerPalette.headerNavy)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var lifecycleBadgeColor: Color {
        switch controller.lifecycleState {
        case .active: return .green
        case .permissionDenied, .unavailable: return .red
        case .interrupted: return .orange
        case .idle, .stopped: return .blue
        }
    }

    // MARK: - Controls Deck

    private var controlDeckCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    Task {
                        if case .active = controller.lifecycleState {
                            controller.stopMonitoring()
                        } else {
                            await controller.startMonitoring()
                        }
                    }
                } label: {
                    let isActive: Bool = {
                        if case .active = controller.lifecycleState { return true }
                        return false
                    }()
                    Label(isActive ? "Stop Monitoring" : "Start Live Monitoring", systemImage: isActive ? "stop.circle.fill" : "mic.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint({
                    if case .active = controller.lifecycleState { return Color.red }
                    return LiquidAnalyzerPalette.scanBlue
                }())

                Button("Saved Capture") {
                    controller.restoreSavedCapture()
                }
                .buttonStyle(.bordered)
            }

            Text(controller.lifecycleState.detailMessage)
                .font(.caption2)
                .foregroundStyle(.secondary)

            Picker("Library Reference Overlay", selection: $controller.selectedLibraryID) {
                Text("None").tag(String?.none)
                ForEach(controller.libraryReferences) { ref in
                    Text(ref.displayName).tag(Optional(ref.id))
                }
            }
            .pickerStyle(.menu)

            if let selected = controller.selectedLibraryReference {
                Text("Overlay provenance: \(selected.categoryLabel)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Picker("Scale", selection: $controller.displayScaleMode) {
                    ForEach(WaveformDisplayScaleMode.allCases, id: \.self) { mode in
                        Text(mode.displayTitle).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            Picker("Trigger / Align", selection: $controller.alignMode) {
                ForEach(WaveformAlignMode.allCases, id: \.self) { mode in
                    Text(mode.displayTitle).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            HStack(spacing: 12) {
                Toggle("TX Ref", isOn: $controller.showTXTrace).tint(.cyan)
                Toggle("RX Mic", isOn: $controller.showRXTrace).tint(.blue)
                Toggle("Library", isOn: $controller.showLibraryTrace).tint(.orange)
            }
            .font(.caption.weight(.medium))
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Panel 1: Time Domain Oscilloscope

    private var timeDomainPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("1. Time Domain Oscilloscope")
                    .font(.headline)
                Spacer()
                Text(controller.displayScaleMode.displayTitle)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Text("Digital TX Reference = commanded digital buffer samples, NOT calibrated acoustic pressure at the sample.")
                .font(.caption2)
                .foregroundStyle(.secondary)

            if controller.snapshot.metrics.isRXClipped {
                Text("CLIPPING DETECTED: \(controller.snapshot.metrics.rxClippedSampleCount) samples >= \(String(format: "%.3f", WaveformMonitorDSP.clippingThresholdFS)) FS (\(String(format: "%.2f%%", controller.snapshot.metrics.rxClippingFraction * 100.0)))")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.red)
            }

            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black.opacity(0.92))

                if let unavailable = controller.snapshot.rxUnavailableReason, !controller.showTXTrace && !controller.showLibraryTrace {
                    Text("RX Unavailable: \(unavailable)")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Canvas { ctx, size in
                        drawGrid(ctx: ctx, size: size)
                        let window = zoomedTimeRange()
                        if controller.showLibraryTrace {
                            drawBand(ctx: ctx, size: size, upper: controller.snapshot.libraryVariabilityUpper, lower: controller.snapshot.libraryVariabilityLower, window: window, color: .orange.opacity(0.22))
                            drawWaveform(ctx: ctx, size: size, series: controller.snapshot.libraryTimeSeries, window: window, color: .orange, lineWidth: 1.4)
                        }
                        if controller.showTXTrace {
                            drawWaveform(ctx: ctx, size: size, series: controller.snapshot.txTimeSeries, window: window, color: .cyan, lineWidth: 1.3)
                        }
                        if controller.showRXTrace {
                            drawWaveform(ctx: ctx, size: size, series: controller.snapshot.rxTimeSeries, window: window, color: .green, lineWidth: 1.5, highlightClipped: true)
                        }
                    }
                }
            }
            .frame(height: 190)

            HStack {
                Text("Zoom \(String(format: "%.1fx", horizontalZoom))")
                    .font(.caption2)
                Slider(value: $horizontalZoom, in: 1.0...8.0, step: 0.5)
                if horizontalZoom > 1.0 {
                    Text("Pan")
                        .font(.caption2)
                    Slider(value: $horizontalPanFraction, in: 0.0...1.0)
                }
            }

            HStack(spacing: 12) {
                legendDot(color: .cyan, title: "Digital TX Ref")
                legendDot(color: .green, title: "Recorded RX Waveform")
                legendDot(color: .orange, title: "Library Ref Mean")
                legendDot(color: .red, title: "Clipped Marker")
            }
            .font(.caption2)

            let m = controller.snapshot.metrics
            Text(String(format: "%.0f Hz • %d ch • %d frames • %.1f ms • Normalization affects display only", m.sampleRateHz, m.channelCount, m.rxFrameCount, m.captureDurationMs))
                .font(.caption2)
                .foregroundStyle(.secondary)

            Text("Expected Echo Window / Picker Overlay: \(controller.currentRecord.pickerGateStatus.displayText)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Panel 2: Frequency Spectrum

    private var frequencySpectrumPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            let m = controller.snapshot.metrics
            HStack {
                Text("2. Frequency Spectrum")
                    .font(.headline)
                Spacer()
                Text("Nyquist Limit: \(String(format: "%.1f kHz", m.nyquistHz / 1_000.0))")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Text("FFT Size: \(m.fftSize) • Window: \(m.windowName) • Unit: dBFS (Capped at recorded Nyquist \(String(format: "%.1f kHz", m.nyquistHz / 1_000.0)))")
                .font(.caption2)
                .foregroundStyle(.secondary)

            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black.opacity(0.92))

                if let reason = controller.snapshot.spectrumUnavailableReason {
                    Text("Spectrum Unavailable: \(reason)")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding()
                } else {
                    Canvas { ctx, size in
                        drawGrid(ctx: ctx, size: size)
                        let maxFreq = m.nyquistHz
                        if controller.showTXTrace {
                            drawSpectrum(ctx: ctx, size: size, bins: controller.snapshot.txSpectrum, maxFreqHz: maxFreq, minDB: -100, maxDB: 0, color: .cyan)
                        }
                        if controller.showRXTrace {
                            drawSpectrum(ctx: ctx, size: size, bins: controller.snapshot.rxSpectrum, maxFreqHz: maxFreq, minDB: -100, maxDB: 0, color: .green)
                        }
                        if controller.showLibraryTrace {
                            drawSpectrum(ctx: ctx, size: size, bins: controller.snapshot.librarySpectrum, maxFreqHz: maxFreq, minDB: -100, maxDB: 0, color: .orange)
                        }
                    }
                }
            }
            .frame(height: 170)

            HStack {
                Text("0 kHz")
                Spacer()
                Text("\(String(format: "%.1f", m.nyquistHz / 2_000.0)) kHz")
                Spacer()
                Text("\(String(format: "%.1f", m.nyquistHz / 1_000.0)) kHz (Nyquist)")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Panel 3: Complete-Path Insertion Loss

    private var insertionLossPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            let m = controller.snapshot.metrics
            HStack {
                Text("3. Complete-Path Insertion Loss")
                    .font(.headline)
                Spacer()
                Text("\(m.usableBinCount)/\(m.totalBinCount) bins (\(String(format: "%.0f%%", m.usableBinPercentage)))")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Text(WaveformSignalMetrics.insertionLossDisclaimer)
                .font(.caption2)
                .foregroundStyle(.secondary)

            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black.opacity(0.92))

                if controller.snapshot.insertionLossCurve.isEmpty || m.usableBinCount == 0 {
                    Text("Insertion-loss curve unavailable (no aligned TX/RX bins above floor).")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding()
                } else {
                    Canvas { ctx, size in
                        drawGrid(ctx: ctx, size: size)
                        drawInsertionLoss(ctx: ctx, size: size, bins: controller.snapshot.insertionLossCurve, maxFreqHz: m.nyquistHz)
                    }
                }
            }
            .frame(height: 170)

            HStack(spacing: 12) {
                legendDot(color: .yellow, title: "Complete-Path Loss (dB)")
                legendDot(color: .orange, title: "Library Expected Loss")
                legendDot(color: .gray, title: "Low-Quality / Unusable Bin")
            }
            .font(.caption2)
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Panel 4: Sent-vs-Returned Strength & Metrics

    private var sentVsReturnedStrengthPanel: some View {
        let m = controller.snapshot.metrics
        return VStack(alignment: .leading, spacing: 8) {
            Text("4. Sent-vs-Returned Signal Metrics")
                .font(.headline)
            Text(WaveformSignalMetrics.strengthDisclaimer)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.orange)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                metricCell("Digital TX Peak (Commanded)", formatOpt(m.digitalTXPeakFS, fmt: "%.4f FS"))
                metricCell("Recorded RX Peak", formatOpt(m.recordedRXPeakFS, fmt: "%.4f FS"))
                metricCell("Digital TX RMS (Commanded)", formatOpt(m.digitalTXRMSFS, fmt: "%.4f FS"))
                metricCell("Recorded RX RMS", formatOpt(m.recordedRXRMSFS, fmt: "%.4f FS"))
                metricCell("Relative RX/TX Level", formatOpt(m.relativeRXToTXLevelDB, fmt: "%.2f dB"))
                metricCell("SNR (Software Def.)", formatOpt(m.snrDB, fmt: "%.1f dB"))
                metricCell("Clipping Fraction", String(format: "%.3f%% (%d)", m.rxClippingFraction * 100.0, m.rxClippedSampleCount))
                metricCell("Usable Aligned Bins", "\(m.usableBinCount) / \(m.totalBinCount) (\(String(format: "%.0f%%", m.usableBinPercentage)))")
                metricCell("Sample Rate / Dur.", String(format: "%.0f Hz / %.1f ms", m.sampleRateHz, m.captureDurationMs))
                metricCell("Audio Route / Gain", "\(controller.currentRecord.audioRouteSummary) (\(controller.currentRecord.outputGainSetting.map { String(format: "%.2f", $0) } ?? "N/A"))")
            }

            HStack {
                Text("Temperature Status:")
                    .font(.caption.weight(.semibold))
                if let tempAssessment = controller.currentRecord.temperatureInsignia {
                    TemperatureInsigniaBadgeView(assessment: tempAssessment)
                } else {
                    Text(TemperatureInsigniaState.notCalibrated.badgeText)
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.secondary.opacity(0.2))
                        .clipShape(Capsule())
                }
            }

            if let geom = controller.currentRecord.geometryCondition {
                Text("Geometry / Fixture Context: \(geom)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text("A lower returned amplitude can result from speaker response, microphone sensitivity, gain, coupling, geometry, and path losses — not absorption by liquid alone.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Diagnostic Similarity Section (Explicitly Separated from Classifier Verdict)

    private var diagnosticComparisonPanel: some View {
        let comp = controller.snapshot.diagnosticComparison
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Diagnostic Overlay Metrics (Non-Classifying)")
                    .font(.headline)
                Spacer()
                Text(comp.observationalSummary.rawValue)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.blue.opacity(0.18))
                    .clipShape(Capsule())
            }

            Text(comp.observationalSummary.disclaimerText)
                .font(.caption2)
                .foregroundStyle(.secondary)

            if let alignMsg = comp.alignmentStatusMessage {
                Text("Alignment Notice: \(alignMsg)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                metricCell("Waveform-Shape Similarity", formatOpt(comp.waveformShapeSimilarity, fmt: "%.3f"))
                metricCell("Insertion-Loss Similarity", formatOpt(comp.attenuationSpectrumSimilarity, fmt: "%.3f"))
                metricCell("Normalized-Amp Similarity", formatOpt(comp.normalizedAmplitudeSimilarity, fmt: "%.3f"))
                metricCell("Time-of-Flight (Gated)", comp.timeOfFlightDisplay)
            }

            if !comp.criticalFailureFlags.isEmpty {
                Text("Critical / Quality Flags: \(comp.criticalFailureFlags.joined(separator: ", "))")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.red)
            }

            Text("Note: Attenuation curve contributes at most one diagnostic feature-family score and never modifies frozen classifier weights or library entries.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Stage 1 & 2 Signal Handshake Panel

    private var signalHandshakePanel: some View {
        let rec = controller.currentRecord
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("0. End-to-End Digital Signal Handshakes")
                    .font(.headline)
                Spacer()
                Text("TX != RX Physical Transform Allowed")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            if let txH = rec.txHandshake {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Handshake 1: TX Integrity")
                            .font(.caption.weight(.bold))
                        Spacer()
                        Text(txH.status.rawValue)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background((txH.isVerified ? Color.green : Color.red).opacity(0.20))
                            .foregroundStyle(txH.isVerified ? Color.green : Color.red)
                            .clipShape(Capsule())
                    }
                    Text("TX GENERATED SHA-256: \(txH.txGenerated.sha256.prefix(12))... • Samples: \(txH.txGenerated.sampleCount) • Rate: \(String(format: "%.0f Hz", txH.txGenerated.sampleRateHz))")
                        .font(.caption2.monospacedDigit())
                    Text("TX SCHEDULED SHA-256: \(txH.txScheduled.sha256.prefix(12))... • Samples: \(txH.txScheduled.sampleCount) • Rate: \(String(format: "%.0f Hz", txH.txScheduled.sampleRateHz))")
                        .font(.caption2.monospacedDigit())
                    if !txH.failureReasons.isEmpty {
                        Text("Failures: \(txH.failureReasons.joined(separator: ", "))")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.red)
                    }
                }
                .padding(8)
                .background(Color.secondary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                Text("Handshake 1 (TX): \(TXHandshakeStatus.notEvaluatedNoTX.rawValue) — TX Provenance: \(rec.txBufferProvenance.rawValue)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let rxH = rec.rxHandshake {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Handshake 2: RX-to-Library Integrity")
                            .font(.caption.weight(.bold))
                        Spacer()
                        Text(rxH.status.rawValue)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background((rxH.isVerified ? Color.green : Color.red).opacity(0.20))
                            .foregroundStyle(rxH.isVerified ? Color.green : Color.red)
                            .clipShape(Capsule())
                    }
                    Text("RX CAPTURED SHA-256:      \(rxH.rxCapturedSHA256.prefix(12))... (\(rxH.rxCapturedSampleCount) samples @ \(String(format: "%.0f Hz", rxH.rxCapturedSampleRateHz)))")
                        .font(.caption2.monospacedDigit())
                    Text("RX ANALYZED SHA-256:      \(rxH.rxAnalyzedSHA256.prefix(12))... (\(rxH.rxAnalyzedSampleCount) samples @ \(String(format: "%.0f Hz", rxH.rxAnalyzedSampleRateHz)))")
                        .font(.caption2.monospacedDigit())
                    Text("RX LIBRARY INPUT SHA-256: \(rxH.rxLibraryInputSHA256.prefix(12))... (\(rxH.rxLibraryInputSampleCount) samples • Schema: \(rxH.librarySchemaVersion))")
                        .font(.caption2.monospacedDigit())
                    if !rxH.failureReasons.isEmpty {
                        Text("Failures: \(rxH.failureReasons.joined(separator: ", "))")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.red)
                    }
                }
                .padding(8)
                .background(Color.secondary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                Text("Handshake 2 (RX -> Library): RAW RX SHA-256 \(rec.rxSamplesSHA256.prefix(12))... (\(rec.rxSamples.count) samples)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Test 3A: RX Before/After Handshake Oscilloscope

    private var rxHandshakeOscilloscopePanel: some View {
        let rxB = controller.snapshot.rxBoundaryComparison
        let badgeColor: Color = {
            switch rxB.status {
            case .identical: return .green
            case .mismatch: return .red
            case .unavailable: return .orange
            }
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Test 3A: RX Before / After Handshake")
                    .font(.headline)
                Spacer()
                Text(rxB.status.rawValue)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(badgeColor.opacity(0.20))
                    .foregroundStyle(badgeColor)
                    .clipShape(Capsule())
            }

            Text("Trace A (RX Before Handshake) = raw mic capture in memory. Trace B (RX After Storage/Reload, Before Brain) = WAV buffer reloaded immediately before feature extraction. Trace C = B − A.")
                .font(.caption2)
                .foregroundStyle(.secondary)

            Picker("RX Boundary Trace", selection: $controller.rxBoundaryTraceMode) {
                ForEach(RXBoundaryTraceMode.allCases, id: \.self) { mode in
                    Text(mode.shortTabTitle).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black.opacity(0.92))

                if rxB.status == .unavailable && (controller.rxBoundaryTraceMode == .traceB || controller.rxBoundaryTraceMode == .traceC) {
                    Text("Trace B / Diff Unavailable: \(rxB.statusDetail)")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(8)
                } else if controller.snapshot.rxCapturedBoundarySeries.isEmpty && controller.snapshot.rxAnalyzedBoundarySeries.isEmpty {
                    Text("No RX boundary samples recorded yet.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Canvas { ctx, size in
                        drawGrid(ctx: ctx, size: size)
                        let window = rxBoundaryZoomedTimeRange()
                        switch controller.rxBoundaryTraceMode {
                        case .overlayAB:
                            drawWaveform(ctx: ctx, size: size, series: controller.snapshot.rxCapturedBoundarySeries, window: window, color: .green, lineWidth: 1.6)
                            drawWaveform(ctx: ctx, size: size, series: controller.snapshot.rxAnalyzedBoundarySeries, window: window, color: .yellow.opacity(0.88), lineWidth: 1.3)
                        case .traceA:
                            drawWaveform(ctx: ctx, size: size, series: controller.snapshot.rxCapturedBoundarySeries, window: window, color: .green, lineWidth: 1.6)
                        case .traceB:
                            drawWaveform(ctx: ctx, size: size, series: controller.snapshot.rxAnalyzedBoundarySeries, window: window, color: .yellow, lineWidth: 1.6)
                        case .traceC:
                            drawWaveform(ctx: ctx, size: size, series: controller.snapshot.rxDifferenceBoundarySeries, window: window, color: .red, lineWidth: 1.6)
                        }
                        if let mismatchIdx = rxB.firstMismatchSampleIndex, rxB.sampleRateHz > 0 {
                            let mismatchMs = (Double(mismatchIdx) / rxB.sampleRateHz) * 1_000.0
                            if window.contains(mismatchMs) {
                                let span = max(1e-6, window.upperBound - window.lowerBound)
                                let x = ((mismatchMs - window.lowerBound) / span) * size.width
                                var marker = Path()
                                marker.move(to: CGPoint(x: x, y: 0))
                                marker.addLine(to: CGPoint(x: x, y: size.height))
                                ctx.stroke(marker, with: .color(.red.opacity(0.85)), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                            }
                        }
                    }
                }
            }
            .frame(height: 170)

            HStack {
                Text("Zoom \(String(format: "%.1fx", rxBoundaryZoom))")
                    .font(.caption2)
                Slider(value: $rxBoundaryZoom, in: 1.0...16.0, step: 0.5)
                if rxBoundaryZoom > 1.0 {
                    Text("Pan")
                        .font(.caption2)
                    Slider(value: $rxBoundaryPanFraction, in: 0.0...1.0)
                }
            }

            HStack(spacing: 12) {
                legendDot(color: .green, title: "Trace A: RX Captured")
                legendDot(color: .yellow, title: "Trace B: RX Analyzed")
                legendDot(color: .red, title: "Trace C: Diff (B − A)")
            }
            .font(.caption2)

            VStack(alignment: .leading, spacing: 3) {
                rxMetricRow("Handshake Result", rxB.status.rawValue, valueColor: badgeColor)
                rxMetricRow("Captured Sample Count", "\(rxB.capturedSampleCount)")
                rxMetricRow("Analyzed Sample Count", rxB.analyzedSampleCount.map(String.init) ?? "Unavailable")
                rxMetricRow(
                    "Sample Rate",
                    rxB.analyzedSampleRateHz.map { String(format: "%.0f Hz (Analyzed: %.0f Hz)", rxB.sampleRateHz, $0) }
                        ?? String(format: "%.0f Hz", rxB.sampleRateHz)
                )
                rxMetricRow("Captured SHA-256 Prefix", String(rxB.capturedSHA256.prefix(16)))
                rxMetricRow("Analyzed SHA-256 Prefix", rxB.analyzedSHA256.map { String($0.prefix(16)) } ?? "Unavailable")
                rxMetricRow("First Mismatch Sample Index", rxB.firstMismatchSampleIndex.map(String.init) ?? "None")
                rxMetricRow(
                    "Max Absolute Difference",
                    rxB.maxAbsoluteDifference.map { String(format: "%.6g FS", $0) } ?? "Unavailable"
                )
                rxMetricRow(
                    "Waveform Duration",
                    rxB.analyzedDurationMs.map { String(format: "%.2f ms (Analyzed: %.2f ms)", rxB.capturedDurationMs, $0) }
                        ?? String(format: "%.2f ms", rxB.capturedDurationMs)
                )
            }
            .padding(8)
            .background(Color.secondary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Text(rxB.statusDetail)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(badgeColor)
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func rxMetricRow(_ label: String, _ value: String, valueColor: Color = .primary) -> some View {
        HStack {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(valueColor)
        }
    }

    // MARK: - Stage 5 Library Input & Search Receipt Panel

    private var librarySearchReceiptPanel: some View {
        let rec = controller.currentRecord
        return VStack(alignment: .leading, spacing: 8) {
            Text("5. Library Input & Search Receipt")
                .font(.headline)

            if let receipt = rec.librarySearchReceipt {
                Text(receipt.receiptOutcomeBanner)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(receipt.finalDisposition == .identified ? .green : .orange)

                Text("Schema: \(receipt.inputSchemaVersion) • Received: \(receipt.requiredFieldsReceived.count) • Accepted: \(receipt.fieldsAccepted.count) • Missing: \(receipt.missingFields.count) • Compatible: \(receipt.totalCompatibleProfilesCount) • Searched: \(receipt.profilesSearchedCount) • Skipped: \(receipt.profilesSkippedCount)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("Contributed to Scoring: \(receipt.fieldsContributedToScoring.joined(separator: ", "))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if !receipt.criticalFeaturesDesignated.isEmpty {
                    Text("Critical Features Designated: \(receipt.criticalFeaturesDesignated.joined(separator: ", "))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if !receipt.missingFields.isEmpty {
                    Text("Missing Features: \(receipt.missingFields.joined(separator: ", "))")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                }
                if !receipt.qualityFailures.isEmpty {
                    Text("Quality / Handshake Rejections: \(receipt.qualityFailures.joined(separator: ", "))")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.red)
                }

                ForEach(receipt.extractedFeatureFamilies) { feat in
                    HStack {
                        Text(feat.displayName)
                            .font(.caption2.weight(.semibold))
                        Spacer()
                        Text("\(feat.numericSummary) • \(feat.qualityGateStatus)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(feat.present ? Color.primary : Color.orange)
                    }
                }

                if !receipt.compatibleProfilesSearched.isEmpty {
                    Divider()
                    Text("Per-Profile Library Search Explanation")
                        .font(.caption.weight(.bold))
                    ForEach(receipt.compatibleProfilesSearched) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("#\(entry.rank) \(entry.liquidLabel) (\(entry.profileID))")
                                    .font(.caption.weight(.bold))
                                Spacer()
                                Text(String(format: "Score %.3f • Temp %@", entry.totalScore, entry.temperatureInsigniaState.badgeText))
                                    .font(.caption2.monospacedDigit())
                            }
                            ForEach(entry.featureExplanations) { row in
                                HStack {
                                    Text("  \(row.featureKey)")
                                        .font(.caption2)
                                    Spacer()
                                    Text("\(row.similarityScore.map { String(format: "%.3f", $0) } ?? "N/A") • \(row.statusLabel)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(row.passed ? Color.green : Color.red)
                                }
                            }
                            if !entry.criticalFailures.isEmpty {
                                Text("Critical Failures: \(entry.criticalFailures.joined(separator: ", "))")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.red)
                            }
                        }
                        .padding(8)
                        .background(Color.secondary.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }

                if !receipt.profilesSkipped.isEmpty {
                    Divider()
                    Text("Skipped Profiles")
                        .font(.caption.weight(.bold))
                    ForEach(receipt.profilesSkipped) { skip in
                        Text("\(skip.liquidLabel) (\(skip.profileID)): \(skip.skipReason)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Divider()
                Text("Top: \(receipt.topCandidateLabel ?? "None") (\(receipt.topCandidateScore.map { String(format: "%.3f", $0) } ?? "N/A")) • Runner-Up: \(receipt.runnerUpLabel ?? "None") (\(receipt.runnerUpScore.map { String(format: "%.3f", $0) } ?? "N/A")) • Separation: \(receipt.scoreSeparation.map { String(format: "%.3f", $0) } ?? "N/A")")
                    .font(.caption2)
                Text("Final Disposition: \(receipt.finalDisposition.rawValue) • Reasons: \(receipt.reasonCodes.joined(separator: ", "))")
                    .font(.caption2.weight(.semibold))
            } else {
                Text("No LibrarySearchReceipt attached for this idle or RX-only preview.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Helpers & Export

    private func metricCell(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func legendDot(color: Color, title: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title)
        }
    }

    private func formatOpt(_ val: Double?, fmt: String) -> String {
        guard let val, val.isFinite else { return "Unavailable" }
        return String(format: fmt, val)
    }

    private func prepareExport() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(controller.exportBundle())
            exportDocument = WaveformExportJSONDocument(data: data)
            showExporter = true
        } catch {
            exportErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Canvas Drawing Primitives

    private func zoomedTimeRange() -> ClosedRange<Double> {
        let allTimes = controller.snapshot.txTimeSeries.map(\.timeMs) + controller.snapshot.rxTimeSeries.map(\.timeMs) + controller.snapshot.libraryTimeSeries.map(\.timeMs)
        let minT = allTimes.min() ?? 0.0
        let maxT = max(minT + 0.1, allTimes.max() ?? 10.0)
        let fullSpan = maxT - minT
        let visibleSpan = fullSpan / max(1.0, horizontalZoom)
        let maxStart = max(minT, maxT - visibleSpan)
        let start = minT + (maxStart - minT) * min(1.0, max(0.0, horizontalPanFraction))
        return start...(start + visibleSpan)
    }

    private func rxBoundaryZoomedTimeRange() -> ClosedRange<Double> {
        let allTimes = controller.snapshot.rxCapturedBoundarySeries.map(\.timeMs)
            + controller.snapshot.rxAnalyzedBoundarySeries.map(\.timeMs)
            + controller.snapshot.rxDifferenceBoundarySeries.map(\.timeMs)
        let minT = allTimes.min() ?? 0.0
        let maxT = max(minT + 0.1, allTimes.max() ?? 10.0)
        let fullSpan = maxT - minT
        let visibleSpan = fullSpan / max(1.0, rxBoundaryZoom)
        let maxStart = max(minT, maxT - visibleSpan)
        let start = minT + (maxStart - minT) * min(1.0, max(0.0, rxBoundaryPanFraction))
        return start...(start + visibleSpan)
    }

    private func drawGrid(ctx: GraphicsContext, size: CGSize) {
        var gridPath = Path()
        for frac in [0.25, 0.5, 0.75] {
            let y = size.height * frac
            gridPath.move(to: CGPoint(x: 0, y: y))
            gridPath.addLine(to: CGPoint(x: size.width, y: y))
            let x = size.width * frac
            gridPath.move(to: CGPoint(x: x, y: 0))
            gridPath.addLine(to: CGPoint(x: x, y: size.height))
        }
        ctx.stroke(gridPath, with: .color(.white.opacity(0.12)), lineWidth: 0.75)
    }

    private func drawBand(
        ctx: GraphicsContext,
        size: CGSize,
        upper: [TimeSeriesPoint],
        lower: [TimeSeriesPoint],
        window: ClosedRange<Double>,
        color: Color
    ) {
        guard upper.count == lower.count, !upper.isEmpty else { return }
        let span = max(1e-6, window.upperBound - window.lowerBound)
        var path = Path()
        var started = false
        for pt in upper where window.contains(pt.timeMs) {
            let x = ((pt.timeMs - window.lowerBound) / span) * size.width
            let y = (0.5 - max(-1.0, min(1.0, pt.maxVal)) * 0.45) * size.height
            if !started { path.move(to: CGPoint(x: x, y: y)); started = true } else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        for pt in lower.reversed() where window.contains(pt.timeMs) {
            let x = ((pt.timeMs - window.lowerBound) / span) * size.width
            let y = (0.5 - max(-1.0, min(1.0, pt.minVal)) * 0.45) * size.height
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.closeSubpath()
        ctx.fill(path, with: .color(color))
    }

    private func drawWaveform(
        ctx: GraphicsContext,
        size: CGSize,
        series: [TimeSeriesPoint],
        window: ClosedRange<Double>,
        color: Color,
        lineWidth: CGFloat,
        highlightClipped: Bool = false
    ) {
        let filtered = series.filter { window.contains($0.timeMs) }
        guard !filtered.isEmpty else { return }
        let span = max(1e-6, window.upperBound - window.lowerBound)
        var path = Path()
        for (idx, pt) in filtered.enumerated() {
            let x = ((pt.timeMs - window.lowerBound) / span) * size.width
            let yTop = (0.5 - max(-1.0, min(1.0, pt.maxVal)) * 0.45) * size.height
            let yBot = (0.5 - max(-1.0, min(1.0, pt.minVal)) * 0.45) * size.height
            if idx == 0 {
                path.move(to: CGPoint(x: x, y: yTop))
            } else {
                path.addLine(to: CGPoint(x: x, y: yTop))
            }
            path.addLine(to: CGPoint(x: x, y: yBot))

            if highlightClipped && pt.isClipped {
                let markerRect = CGRect(x: x - 2, y: 2, width: 4, height: 6)
                ctx.fill(Path(markerRect), with: .color(.red))
            }
        }
        ctx.stroke(path, with: .color(color), lineWidth: lineWidth)
    }

    private func drawSpectrum(
        ctx: GraphicsContext,
        size: CGSize,
        bins: [SpectrumBin],
        maxFreqHz: Double,
        minDB: Double,
        maxDB: Double,
        color: Color
    ) {
        let valid = bins.filter { $0.frequencyHz >= 0 && $0.frequencyHz <= maxFreqHz + 1e-6 }
        guard !valid.isEmpty, maxFreqHz > 0 else { return }
        let dbSpan = max(1.0, maxDB - minDB)
        var path = Path()
        for (idx, bin) in valid.enumerated() {
            let x = (bin.frequencyHz / maxFreqHz) * size.width
            let clampedDB = max(minDB, min(maxDB, bin.magnitudeDBFS))
            let y = (1.0 - (clampedDB - minDB) / dbSpan) * size.height
            if idx == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        ctx.stroke(path, with: .color(color), lineWidth: 1.4)
    }

    private func drawInsertionLoss(
        ctx: GraphicsContext,
        size: CGSize,
        bins: [InsertionLossBin],
        maxFreqHz: Double
    ) {
        guard !bins.isEmpty, maxFreqHz > 0 else { return }
        let minLoss = -10.0
        let maxLoss = 40.0
        let lossSpan = maxLoss - minLoss
        var path = Path()
        var started = false
        var libPath = Path()
        var libStarted = false

        for bin in bins {
            let x = (bin.frequencyHz / maxFreqHz) * size.width
            if let expLoss = bin.libraryExpectedLossDB, expLoss.isFinite {
                let clamped = max(minLoss, min(maxLoss, expLoss))
                let y = (1.0 - (clamped - minLoss) / lossSpan) * size.height
                if !libStarted { libPath.move(to: CGPoint(x: x, y: y)); libStarted = true } else { libPath.addLine(to: CGPoint(x: x, y: y)) }
            }
            if bin.isUsable, let loss = bin.insertionLossDB, loss.isFinite {
                let clamped = max(minLoss, min(maxLoss, loss))
                let y = (1.0 - (clamped - minLoss) / lossSpan) * size.height
                if !started { path.move(to: CGPoint(x: x, y: y)); started = true } else { path.addLine(to: CGPoint(x: x, y: y)) }
            } else {
                started = false
                let dotRect = CGRect(x: x - 1.5, y: size.height - 8, width: 3, height: 6)
                ctx.fill(Path(dotRect), with: .color(.gray.opacity(0.65)))
            }
        }
        ctx.stroke(libPath, with: .color(.orange), style: StrokeStyle(lineWidth: 1.3, dash: [4, 3]))
        ctx.stroke(path, with: .color(.yellow), lineWidth: 1.6)
    }
}
