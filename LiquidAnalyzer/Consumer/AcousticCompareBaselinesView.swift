import SwiftUI

/// Consumer Compare / Baselines tab replacing the legacy chemical library.
/// Displays the saved Reference Baseline, recorded scans, and side-by-side measured acoustic differences.
public struct AcousticCompareBaselinesView: View {
    @ObservedObject var coordinator: ConsumerScanCoordinator
    @State private var selectedMode: Int = 0 // 0 = Train & Library (Compiler), 1 = Compare & Baselines
    @State private var selectedReferenceID: String = AcousticCompareBaselinesView.savedBaselineSelectionKey
    @State private var selectedComparisonScanID: UUID?

    private static let savedBaselineSelectionKey = "SAVED_REFERENCE_BASELINE"

    public init(coordinator: ConsumerScanCoordinator) {
        self.coordinator = coordinator
    }

    private var savedBaselineResponse: AcousticResponseResult? {
        guard let proto = coordinator.activeReferenceBaseline else { return nil }
        return AcousticResponseResult.from(prototype: proto)
    }

    private var resolvedReference: (label: String, response: AcousticResponseResult)? {
        if selectedReferenceID == Self.savedBaselineSelectionKey, let base = savedBaselineResponse {
            return ("Reference Baseline", base)
        }
        if let uuid = UUID(uuidString: selectedReferenceID),
           let item = coordinator.history.first(where: { $0.id == uuid }) {
            let res = AcousticResponseResult.from(scanItem: item)
            return ("Scan #\(res.scanNumber)", res)
        }
        if let base = savedBaselineResponse {
            return ("Reference Baseline", base)
        }
        if coordinator.history.count >= 2 {
            let older = coordinator.history[1]
            let res = AcousticResponseResult.from(scanItem: older)
            return ("Scan #\(res.scanNumber)", res)
        }
        return nil
    }

    private var resolvedComparison: (label: String, response: AcousticResponseResult)? {
        if let selID = selectedComparisonScanID,
           let item = coordinator.history.first(where: { $0.id == selID }) {
            let res = AcousticResponseResult.from(scanItem: item)
            return ("Scan #\(res.scanNumber)", res)
        }
        if let latest = coordinator.history.first {
            let res = AcousticResponseResult.from(scanItem: latest)
            return ("Scan #\(res.scanNumber)", res)
        }
        return nil
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Picker("Workspace", selection: $selectedMode) {
                        Text("Train & Library").tag(0)
                        Text("Compare & Baselines").tag(1)
                    }
                    .pickerStyle(.segmented)

                    if selectedMode == 0 {
                        AcousticCompilerLabView(coordinator: coordinator)
                    } else {
                        savedBaselineSection
                        sideBySideComparisonSection
                        recentScansSection
                    }
                }
                .padding(16)
                .padding(.bottom, 24)
            }
            .background(Color(red: 0.94, green: 0.96, blue: 0.99))
            .navigationTitle(selectedMode == 0 ? "Train & Library" : "Compare & Baselines")
        }
    }

    // MARK: - 1. Saved Reference Baseline Card

    private var savedBaselineSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Saved Reference Baseline", systemImage: "bookmark.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
                Spacer()
                if savedBaselineResponse != nil {
                    Button(role: .destructive) {
                        coordinator.clearReferenceBaseline()
                    } label: {
                        Text("Clear")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.red)
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            if let base = savedBaselineResponse {
                HStack(spacing: 10) {
                    baselineMetricTile(
                        label: "Dominant Peak",
                        value: base.dominantPeakFrequencyHz.map { String(format: "%.1f Hz", $0) } ?? "N/A"
                    )
                    baselineMetricTile(
                        label: "Decay Slope",
                        value: base.measuredDecaySlopeDBPerSec.map { String(format: "%.0f dB/s", $0) } ?? "N/A"
                    )
                    baselineMetricTile(
                        label: "Centroid",
                        value: base.spectralCentroidHz.map { String(format: "%.0f Hz", $0) } ?? "N/A"
                    )
                }

                HStack {
                    Text(base.measurementGeometry)
                    Spacer()
                    Text(base.timestamp, style: .time)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            } else {
                Text("No Reference Baseline is saved yet. Scan your empty cup or starting setup in the Scan tab, then tap Set as Reference Baseline to measure changes on subsequent scans.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let latest = coordinator.history.first, latest.measuredFeatures != nil {
                    Button(action: {
                        coordinator.setReferenceBaseline(from: latest)
                        selectedReferenceID = Self.savedBaselineSelectionKey
                    }) {
                        Label("Use Latest Scan as Reference Baseline", systemImage: "bookmark.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(LiquidAnalyzerPalette.scanBlue)
                            )
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    // MARK: - 2. Side-by-Side Comparison Section

    private var sideBySideComparisonSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Compare Two Measurements", systemImage: "arrow.left.arrow.right")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))

            if coordinator.history.isEmpty {
                Text("Record at least one scan to compare measurements against a baseline or against another scan.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 8) {
                    HStack {
                        Text("Reference (A)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("Reference", selection: $selectedReferenceID) {
                            if savedBaselineResponse != nil {
                                Text("Saved Reference Baseline").tag(Self.savedBaselineSelectionKey)
                            }
                            ForEach(coordinator.history.prefix(25)) { item in
                                let r = AcousticResponseResult.from(scanItem: item)
                                Text(scanPickerLabel(r)).tag(item.id.uuidString)
                            }
                        }
                        .pickerStyle(.menu)
                        .font(.caption)
                    }

                    HStack {
                        Text("Compare (B)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker(
                            "Compare",
                            selection: Binding<UUID>(
                                get: { selectedComparisonScanID ?? coordinator.history.first?.id ?? UUID() },
                                set: { selectedComparisonScanID = $0 }
                            )
                        ) {
                            ForEach(coordinator.history.prefix(25)) { item in
                                let r = AcousticResponseResult.from(scanItem: item)
                                Text(scanPickerLabel(r)).tag(item.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .font(.caption)
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(red: 0.96, green: 0.97, blue: 0.99))
                )

                if let ref = resolvedReference, let comp = resolvedComparison {
                    let summary = BaselineComparisonSummary.compare(
                        reference: ref.response,
                        current: comp.response,
                        referenceLabel: ref.label,
                        currentLabel: comp.label
                    )
                    BaselineComparisonCardView(comparison: summary)
                } else {
                    Text("Record a second scan or set a Reference Baseline to view measured differences.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    // MARK: - 3. Recorded Scans List

    private var recentScansSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Recorded Scans", systemImage: "waveform")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
                Spacer()
                Text("\(coordinator.history.count) total")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            if coordinator.history.isEmpty {
                Text("Scans you capture in the Scan tab will appear here for baseline selection and side-by-side comparison.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                ForEach(coordinator.history.prefix(20)) { item in
                    let res = AcousticResponseResult.from(scanItem: item)
                    let isSavedBaseline = (coordinator.activeReferenceBaseline?.id == item.id)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .center, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("Scan #\(res.scanNumber)")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
                                    if isSavedBaseline {
                                        Text("BASELINE")
                                            .font(.system(size: 9, weight: .heavy))
                                            .foregroundStyle(LiquidAnalyzerPalette.resultGreenStart)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(
                                                Capsule(style: .continuous)
                                                    .fill(LiquidAnalyzerPalette.resultGreenStart.opacity(0.14))
                                            )
                                    }
                                }
                                Text(
                                    String(
                                        format: "Peak %@ • Decay %@ • %@",
                                        res.dominantPeakFrequencyHz.map { String(format: "%.0f Hz", $0) } ?? "N/A",
                                        res.measuredDecaySlopeDBPerSec.map { String(format: "%.0f dB/s", $0) } ?? "N/A",
                                        res.overallValidity.displayLabel
                                    )
                                )
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Compare") {
                                selectedComparisonScanID = item.id
                            }
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(LiquidAnalyzerPalette.scanBlue.opacity(0.12))
                            )
                            .buttonStyle(.plain)

                            if !isSavedBaseline && item.measuredFeatures != nil {
                                Button("Set Base") {
                                    coordinator.setReferenceBaseline(from: item)
                                    selectedReferenceID = Self.savedBaselineSelectionKey
                                }
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(LiquidAnalyzerPalette.resultGreenStart)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(LiquidAnalyzerPalette.resultGreenStart.opacity(0.12))
                                )
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    if item.id != coordinator.history.prefix(20).last?.id {
                        Divider()
                    }
                }
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    // MARK: - Helpers

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color.white)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.black.opacity(0.06), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.03), radius: 6, y: 2)
    }

    private func baselineMetricTile(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(red: 0.96, green: 0.97, blue: 0.99))
        )
    }

    private func scanPickerLabel(_ r: AcousticResponseResult) -> String {
        let hz = r.dominantPeakFrequencyHz.map { String(format: "%.0f Hz", $0) } ?? "N/A"
        return "Scan #\(r.scanNumber) (\(hz))"
    }
}
