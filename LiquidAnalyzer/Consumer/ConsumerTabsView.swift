import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

/// Unlocked in-memory UTF-8 CSV document for native `fileExporter` ("Save to Files / Downloads") without sandbox tmp locks.
public struct CSVTextDocument: FileDocument {
    public static var readableContentTypes: [UTType] { [.commaSeparatedText, .plainText] }
    public var text: String

    public init(text: String = "") {
        self.text = text
    }

    public init(configuration: ReadConfiguration) throws {
        if let data = configuration.file.regularFileContents,
           let decoded = String(data: data, encoding: .utf8) {
            self.text = decoded
        } else {
            self.text = ""
        }
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

/// Primary consumer navigation shell (`Scan | History | Learn | More`).
public struct ConsumerRootView: View {
    @ObservedObject var appCoordinator: AppCoordinator
    @ObservedObject private var consumer: ConsumerScanCoordinator

    public init(appCoordinator: AppCoordinator) {
        self.appCoordinator = appCoordinator
        self.consumer = appCoordinator.consumerCoordinator
    }

    public var body: some View {
        TabView(selection: $consumer.selectedTab) {
            ConsumerScanFlowView(coordinator: consumer)
                .tabItem {
                    Label("Scan", systemImage: "waveform")
                }
                .tag(ConsumerTab.scan)

            ConsumerHistoryView(coordinator: consumer)
                .tabItem {
                    Label("History", systemImage: "clock.arrow.circlepath")
                }
                .tag(ConsumerTab.history)

            ActiveLibraryBrowserView(consumer: consumer, itemsToPair: nil, isPresentedAsSheet: false)
                .tabItem {
                    Label("Library", systemImage: "books.vertical.fill")
                }
                .tag(ConsumerTab.library)

            ConsumerLearnView()
                .tabItem {
                    Label("Learn", systemImage: "book.pages")
                }
                .tag(ConsumerTab.learn)

            ConsumerMoreView(appCoordinator: appCoordinator, consumer: consumer)
                .tabItem {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .tag(ConsumerTab.more)
        }
        .tint(LiquidAnalyzerPalette.scanBlue)
        .sheet(isPresented: $consumer.isResearchConsolePresented) {
            ResearchConsoleView(
                appCoordinator: appCoordinator,
                onClose: { consumer.isResearchConsolePresented = false }
            )
        }
    }
}

// MARK: - Tab 2: History

private struct R1HistoryCohort: Identifiable, Equatable {
    let id: String
    let label: String
    let items: [ConsumerScanItem]
}

public struct ConsumerHistoryView: View {
    @ObservedObject var coordinator: ConsumerScanCoordinator
    @State private var selectedTuneItem: ConsumerScanItem?
    @State private var selectedCohortID: String = ""
    @State private var exporterPresented: Bool = false
    @State private var exporterDocument: CSVTextDocument = CSVTextDocument()
    @State private var exporterFilename: String = "LiquidAnalyzer_R1_cohort.csv"
    @State private var copyStatusBanner: String?
    @State private var showLibraryBrowser: Bool = false

    public init(coordinator: ConsumerScanCoordinator) {
        self.coordinator = coordinator
    }

    private var isolatedCohorts: [R1HistoryCohort] {
        var cohorts: [R1HistoryCohort] = []
        var seenBatchIDs: Set<String> = []

        // 1. Dedicated R1 multi-scan batches (each strictly fixed-geometry)
        for item in coordinator.history {
            if let bID = item.batchRunID, bID.hasPrefix("R1_"), !seenBatchIDs.contains(bID) {
                seenBatchIDs.insert(bID)
                let members = coordinator.history.filter { $0.batchRunID == bID }
                let geomRaw = item.geometryCondition ?? GeometryTestCondition.stationary15InBaseline.rawValue
                let geomTitle = GeometryTestCondition(rawValue: geomRaw)?.displayLabel ?? geomRaw
                let ctrlRaw = item.controlSeriesTag ?? ControlSeriesTag.unlabeledBlind.rawValue
                let ctrlSuffix: String
                if let tag = ControlSeriesTag(rawValue: ctrlRaw), tag != .unlabeledBlind {
                    ctrlSuffix = " • \(tag.displayLabel)"
                } else {
                    ctrlSuffix = ""
                }
                cohorts.append(
                    R1HistoryCohort(
                        id: "BATCH_\(bID)",
                        label: "\(bID) (\(geomTitle)\(ctrlSuffix), \(members.count) scans)",
                        items: members
                    )
                )
            }
        }

        // 2. Geometry-segregated cohorts (NEVER pools 15-in Stationary Baseline with Close-Range or Handheld!)
        for cond in GeometryTestCondition.allCases {
            let matching = coordinator.history.filter {
                ($0.geometryCondition ?? GeometryTestCondition.handheldGeneral.rawValue) == cond.rawValue
            }
            if matching.count >= 2 {
                cohorts.append(
                    R1HistoryCohort(
                        id: "GEOM_\(cond.rawValue)",
                        label: "All \(cond.displayLabel) (\(matching.count) scans)",
                        items: matching
                    )
                )
            }
        }

        return cohorts
    }

    private var activeCohort: R1HistoryCohort? {
        let all = isolatedCohorts
        if let match = all.first(where: { $0.id == selectedCohortID }) {
            return match
        }
        return all.first
    }

    public var body: some View {
        NavigationStack {
            Group {
                if coordinator.history.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "waveform.and.magnifyingglass")
                            .font(.system(size: 46))
                            .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                        Text("No Scans Yet")
                            .font(.title3.weight(.bold))
                        Text("Place your iPhone beside a container setup in the Scan tab and tap SCAN to record your first coupled acoustic response.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 36)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        if let cohort = activeCohort {
                            Section("Repeatability Gate R1 Summary (Geometry-Isolated)") {
                                if isolatedCohorts.count > 1 {
                                    Picker(
                                        "Cohort",
                                        selection: Binding(
                                            get: { cohort.id },
                                            set: { selectedCohortID = $0 }
                                        )
                                    ) {
                                        ForEach(isolatedCohorts) { c in
                                            Text(c.label).tag(c.id)
                                        }
                                    }
                                    .font(.caption)
                                }

                                RepeatabilityGateSummaryCard(
                                    items: cohort.items,
                                    copyStatusBanner: copyStatusBanner,
                                    onOpenLibraryToPair: {
                                        showLibraryBrowser = true
                                    },
                                    onSaveBatchBaseline: { targetID, targetLabel in
                                        if let saved = coordinator.teachCalibratedBatchBaseline(items: cohort.items, targetID: targetID) {
                                            let nSweeps = saved.steadyStateSweepCount ?? cohort.items.count
                                            copyStatusBanner = "Saved \(targetLabel) baseline (\(nSweeps) steady-state sweeps) & updated shifts ✓"
                                        }
                                    },
                                    onSaveCohortToFiles: {
                                        _ = coordinator.exportRepeatabilityCSVURL(items: cohort.items, filenameSuffix: cohort.id)
                                        exporterDocument = CSVTextDocument(
                                            text: coordinator.exportRepeatabilityCSVText(items: cohort.items)
                                        )
                                        exporterFilename = ConsumerScanCoordinator.sanitizedCSVFilename(suffix: cohort.id)
                                        exporterPresented = true
                                    },
                                    onCopyCohortCSV: {
                                        let count = coordinator.copyRepeatabilityCSVToClipboard(items: cohort.items)
                                        copyStatusBanner = "Copied \(count) scans to clipboard — paste anywhere ✓"
                                    },
                                    onShareCohortCSV: {
                                        coordinator.presentNativeCSVShareSheet(items: cohort.items, filenameSuffix: cohort.id)
                                    },
                                    onSaveFullHistoryToFiles: coordinator.history.count > cohort.items.count ? {
                                        _ = coordinator.exportRepeatabilityCSVURL(items: nil, filenameSuffix: "full_history")
                                        exporterDocument = CSVTextDocument(
                                            text: coordinator.exportRepeatabilityCSVText(items: nil)
                                        )
                                        exporterFilename = ConsumerScanCoordinator.sanitizedCSVFilename(suffix: "full_history")
                                        exporterPresented = true
                                    } : nil
                                )
                            }

                            if !cohort.items.isEmpty {
                                Section("Active Library Comparison (Sweeps 3–20 Median)") {
                                    BurstLibraryComparisonCard(
                                        items: cohort.items,
                                        prototypes: coordinator.calibratedPrototypes,
                                        onOpenLibrary: { showLibraryBrowser = true }
                                    )
                                }
                            }

                            if cohort.items.count >= 2 {
                                Section("Peak-Stability Test (\(cohort.items.count) Scans • Modal Only)") {
                                    PeakStabilitySummaryCard(
                                        report: RepeatabilityPeakStabilityAnalyzer.analyze(items: cohort.items)
                                    )
                                }
                            }
                        } else if !coordinator.history.isEmpty {
                            Section("Pair Scan with Library") {
                                Button {
                                    showLibraryBrowser = true
                                } label: {
                                    Label("Pair Latest Scan with Library (Empty / Water / Oil...)", systemImage: "link.badge.plus")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .fill(LiquidAnalyzerPalette.resultGreenStart)
                                        )
                                }
                                .buttonStyle(.borderless)
                            }

                            Section("Export Repeatability Gate R1 CSV") {
                                Button {
                                    _ = coordinator.exportRepeatabilityCSVURL(items: nil, filenameSuffix: "single_scan")
                                    exporterDocument = CSVTextDocument(
                                        text: coordinator.exportRepeatabilityCSVText(items: nil)
                                    )
                                    exporterFilename = ConsumerScanCoordinator.sanitizedCSVFilename(suffix: "single_scan")
                                    exporterPresented = true
                                } label: {
                                    Label("Download / Save R1 CSV to Files", systemImage: "arrow.down.doc.fill")
                                        .font(.caption.weight(.bold))
                                }
                                .buttonStyle(.borderless)

                                Button {
                                    let count = coordinator.copyRepeatabilityCSVToClipboard(items: nil)
                                    copyStatusBanner = "Copied \(count) scan(s) to clipboard — paste anywhere ✓"
                                } label: {
                                    Label("Copy R1 CSV to Clipboard", systemImage: "doc.on.doc.fill")
                                        .font(.caption.weight(.bold))
                                }
                                .buttonStyle(.borderless)

                                Button {
                                    coordinator.presentNativeCSVShareSheet(items: nil, filenameSuffix: "single_scan")
                                } label: {
                                    Label("Share R1 CSV...", systemImage: "square.and.arrow.up")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.borderless)

                                if let copyStatusBanner {
                                    Text(copyStatusBanner)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(LiquidAnalyzerPalette.resultGreenStart)
                                }
                            }
                        }

                        Section("Recorded Scans (\(coordinator.history.count))") {
                            ForEach(coordinator.history) { item in
                                Button(action: {
                                    coordinator.openHistoryItem(item)
                                }) {
                                    HStack(spacing: 14) {
                                        ZStack {
                                            Circle()
                                                .fill(
                                                    statusAccentColor(for: item.status).opacity(0.14)
                                                )
                                                .frame(width: 46, height: 46)

                                            Image(systemName: statusIconName(for: item.status))
                                                .font(.system(size: 20, weight: .semibold))
                                                .foregroundStyle(statusAccentColor(for: item.status))
                                        }

                                        VStack(alignment: .leading, spacing: 3) {
                                            let isValidatedMatch = (item.status == .referenceMatch)
                                            let isEmptyMatch = (item.status == .emptyContainer)
                                            let isAmbiguous = (item.gateDecision == "LSL_AMBIGUOUS")
                                                || item.title.localizedCaseInsensitiveContains("ambiguous")
                                            let displayTitle: String = {
                                                if isValidatedMatch || isEmptyMatch { return item.title }
                                                if item.status == .unclearScan { return "Invalid Measurement" }
                                                if isAmbiguous { return "Ambiguous Result" }
                                                return "Material Unknown"
                                            }()

                                            HStack(spacing: 6) {
                                                if let seq = item.scanSequenceNumber {
                                                    Text("#\(seq)")
                                                        .font(.caption.weight(.bold).monospaced())
                                                        .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                                                }
                                                Text(displayTitle)
                                                    .font(.headline)
                                                    .foregroundStyle(.primary)
                                            }

                                            if isValidatedMatch {
                                                Text(
                                                    String(
                                                        format: "%@ • %.1f Hz pk • %.0f Hz cent • %@",
                                                        item.formulaDisplay,
                                                        item.measuredPeakHz,
                                                        item.measuredCentroidHz,
                                                        item.scannedAt.formatted(date: .omitted, time: .standard)
                                                    )
                                                )
                                                .font(.caption2.monospaced())
                                                .foregroundStyle(.secondary)
                                            } else if isEmptyMatch {
                                                Text(
                                                    String(
                                                        format: "Dry vessel baseline • %.1f Hz pk • %.0f Hz cent • %@",
                                                        item.measuredPeakHz,
                                                        item.measuredCentroidHz,
                                                        item.scannedAt.formatted(date: .omitted, time: .standard)
                                                    )
                                                )
                                                .font(.caption2.monospaced())
                                                .foregroundStyle(.secondary)
                                            } else if item.status == .unclearScan {
                                                Text("Please run a new scan • \(item.scannedAt.formatted(date: .omitted, time: .standard))")
                                                    .font(.caption2.monospaced())
                                                    .foregroundStyle(.secondary)
                                            } else {
                                                Text(isAmbiguous ? "No validated chemical composition" : "No validated library match")
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(LiquidAnalyzerPalette.compositionOrange)
                                                Text(
                                                    String(
                                                        format: "%.1f Hz pk • %.0f Hz cent • %@",
                                                        item.measuredPeakHz,
                                                        item.measuredCentroidHz,
                                                        item.scannedAt.formatted(date: .omitted, time: .standard)
                                                    )
                                                )
                                                .font(.caption2.monospaced())
                                                .foregroundStyle(.secondary)
                                                if item.topCandidateName != nil {
                                                    Text("Technical details: nearest rejected candidate available")
                                                        .font(.system(size: 9.5, design: .monospaced))
                                                        .foregroundStyle(.secondary)
                                                        .lineLimit(1)
                                                }
                                            }
                                        }

                                        Spacer()

                                        if item.status == .referenceMatch {
                                            Button(action: {
                                                selectedTuneItem = item
                                            }) {
                                                Image(systemName: "music.note")
                                                    .font(.system(size: 15, weight: .bold))
                                                    .foregroundStyle(.white)
                                                    .frame(width: 34, height: 34)
                                                    .background(
                                                        Circle()
                                                            .fill(
                                                                LinearGradient(
                                                                    colors: [
                                                                        LiquidAnalyzerPalette.scanBlue,
                                                                        LiquidAnalyzerPalette.tunePurple
                                                                    ],
                                                                    startPoint: .topLeading,
                                                                    endPoint: .bottomTrailing
                                                                )
                                                            )
                                                    )
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel("Play Musical Note for \(item.title)")
                                        }
                                    }
                                    .padding(.vertical, 4)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .navigationTitle("History")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            #endif
            .toolbar {
                if !coordinator.history.isEmpty {
                    ToolbarItem(placement: .automatic) {
                        Button("Clear", role: .destructive) {
                            coordinator.clearHistory()
                        }
                    }
                }
            }
            .sheet(item: $selectedTuneItem) { tuneItem in
                ChemicalTuneView(
                    item: tuneItem,
                    tunePlayer: coordinator.tunePlayer,
                    onBack: { selectedTuneItem = nil }
                )
            }
            .sheet(isPresented: $showLibraryBrowser) {
                ActiveLibraryBrowserView(
                    consumer: coordinator,
                    itemsToPair: activeCohort?.items,
                    isPresentedAsSheet: true
                )
            }
            .fileExporter(
                isPresented: $exporterPresented,
                document: exporterDocument,
                contentType: .commaSeparatedText,
                defaultFilename: exporterFilename
            ) { result in
                switch result {
                case .success(let savedURL):
                    copyStatusBanner = "Saved \(savedURL.lastPathComponent) ✓"
                case .failure(let error):
                    copyStatusBanner = "Use Copy CSV or Files -> Liquid Analyzer -> R1_Exports (\(error.localizedDescription))"
                }
            }
        }
    }

    private func statusIconName(for status: ConsumerMatchStatus) -> String {
        switch status {
        case .referenceMatch:
            return "checkmark.circle.fill"
        case .unmatchedSignature:
            return "waveform"
        case .emptyContainer:
            return "cup.and.saucer.fill"
        case .nonLiquidMaterial:
            return "cube.fill"
        case .unclearScan:
            return "exclamationmark.triangle.fill"
        }
    }

    private func statusAccentColor(for status: ConsumerMatchStatus) -> Color {
        switch status {
        case .referenceMatch:
            return LiquidAnalyzerPalette.resultGreenStart
        case .unmatchedSignature, .emptyContainer:
            return LiquidAnalyzerPalette.scanBlue
        case .nonLiquidMaterial, .unclearScan:
            return LiquidAnalyzerPalette.compositionOrange
        }
    }
}

private struct RepeatabilityGateSummaryCard: View {
    let items: [ConsumerScanItem]
    let copyStatusBanner: String?
    let onOpenLibraryToPair: () -> Void
    let onSaveBatchBaseline: (String, String) -> Void
    let onSaveCohortToFiles: () -> Void
    let onCopyCohortCSV: () -> Void
    let onShareCohortCSV: () -> Void
    let onSaveFullHistoryToFiles: (() -> Void)?

    var body: some View {
        let validItems = items.filter { $0.status != .unclearScan && $0.status != .nonLiquidMaterial }
        let rejectedCount = items.count - validItems.count
        let statSource = validItems.isEmpty ? items : validItems

        let peaks = statSource.map(\.measuredPeakHz)
        let centroids = statSource.map(\.measuredCentroidHz)
        let amps = statSource.compactMap { $0.measuredFeatures?.activeRMSDBFS }
        let echos = statSource.compactMap { $0.measuredFeatures?.echoReturnDB }
        let tailSNRs = statSource.compactMap { $0.measuredFeatures?.tailSNRDB }

        let (pkMean, pkSD, pkMin, pkMax) = Self.stats(peaks)
        let (ctMean, ctSD, _, _) = Self.stats(centroids)
        let (ampMean, ampSD, _, _) = Self.stats(amps)
        let (ecMean, ecSD, _, _) = Self.stats(echos)
        let (tsMean, _, _, _) = Self.stats(tailSNRs)

        var topCounts: [String: Int] = [:]
        for name in statSource.compactMap(\.topCandidateName) {
            topCounts[name, default: 0] += 1
        }
        let dominantTop = topCounts.max { $0.value < $1.value }

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Valid / Total Scans")
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(validItems.count) / \(items.count) valid (\(rejectedCount) rejected)")
                    .fontWeight(.semibold)
            }
            HStack {
                Text("Primary Peak Hz")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.1f ± %.1f Hz (%.0f–%.0f)", pkMean, pkSD, pkMin, pkMax))
                    .fontWeight(.semibold)
            }
            HStack {
                Text("Centroid Hz")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.1f ± %.1f Hz", ctMean, ctSD))
                    .fontWeight(.semibold)
            }
            if !amps.isEmpty {
                HStack {
                    Text("Amp / Echo / TailSNR")
                    .foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.1f±%.1f dBFS • %.1f±%.1f dB • %.1f dB", ampMean, ampSD, ecMean, ecSD, tsMean))
                        .fontWeight(.medium)
                }
            }
            if let dom = dominantTop {
                HStack {
                    Text("Top Raw Candidate")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(dom.key) (\(dom.value)/\(statSource.count) valid)")
                        .fontWeight(.semibold)
                }
            }
            VStack(spacing: 6) {
                Button(action: onOpenLibraryToPair) {
                    Label("Pair This Batch with Library (108 Liquids)", systemImage: "link.badge.plus")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(LiquidAnalyzerPalette.resultGreenStart)
                        )
                }
                .buttonStyle(.borderless)

                Button {
                    onSaveBatchBaseline(CalibratedAcousticPrototype.emptyContainerTargetID, "Empty Container")
                } label: {
                    Label("Quick Pair: Empty Container (ΔH Baseline)", systemImage: "cup.and.saucer")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(LiquidAnalyzerPalette.scanBlue.opacity(0.10))
                        )
                }
                .buttonStyle(.borderless)

                Button(action: onSaveCohortToFiles) {
                    Label("Download / Save Cohort R1 CSV", systemImage: "arrow.down.doc.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(LiquidAnalyzerPalette.scanBlue)
                        )
                }
                .buttonStyle(.borderless)

                HStack(spacing: 8) {
                    Button(action: onCopyCohortCSV) {
                        Label("Copy Cohort CSV", systemImage: "doc.on.doc.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(LiquidAnalyzerPalette.scanBlue.opacity(0.12))
                            )
                    }
                    .buttonStyle(.borderless)

                    Button(action: onShareCohortCSV) {
                        Label("Share CSV...", systemImage: "square.and.arrow.up")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(LiquidAnalyzerPalette.scanBlue.opacity(0.12))
                            )
                    }
                    .buttonStyle(.borderless)
                }

                if let onSaveFullHistoryToFiles {
                    Button(action: onSaveFullHistoryToFiles) {
                        Label("Save Full History CSV", systemImage: "folder.badge.plus")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                    }
                    .buttonStyle(.borderless)
                }

                if let copyStatusBanner {
                    Text(copyStatusBanner)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(LiquidAnalyzerPalette.resultGreenStart)
                        .frame(maxWidth: .infinity, alignment: .center)
                }

                Text("Unlocked CSVs are also auto-saved in Files → On My Device → Liquid Analyzer → R1_Exports")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .padding(.top, 4)
        }
        .font(.caption.monospaced())
        .padding(.vertical, 4)
    }

    private static func stats(_ values: [Double]) -> (mean: Double, sd: Double, min: Double, max: Double) {
        guard !values.isEmpty else { return (0, 0, 0, 0) }
        let n = Double(values.count)
        let mean = values.reduce(0.0, +) / n
        let variance = values.count > 1
            ? values.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) } / (n - 1.0)
            : 0.0
        return (mean, sqrt(max(0.0, variance)), values.min() ?? mean, values.max() ?? mean)
    }
}

private struct PeakStabilitySummaryCard: View {
    let report: RepeatabilityPeakStabilityReport

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Modal Stability")
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(report.stabilityDisposition) (CV \(String(format: "%.2f%%", report.primaryPeakCVPercent)))")
                    .fontWeight(.bold)
            }

            bandRow(
                title: "A. Persistent",
                bands: report.persistentBands
            )
            bandRow(
                title: "B. Intermittent",
                bands: report.intermittentBands
            )
            bandRow(
                title: "C. Harmonics",
                bands: report.harmonicOrSubharmonicBands
            )
            bandRow(
                title: "D. Transients",
                bands: report.isolatedTransientBands
            )

            HStack(alignment: .top) {
                Text("E. Low-SNR / QC")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(
                    report.lowConfidenceNoisyScans.isEmpty
                        ? "0 scans"
                        : "\(report.lowConfidenceNoisyScans.count) scan(s): " +
                          report.lowConfidenceNoisyScans.prefix(3).map { "#\($0.scanSequenceNumber ?? $0.batchScanIndex ?? 0) (\($0.reason))" }.joined(separator: "; ")
                )
                .multilineTextAlignment(.trailing)
            }

            Text("Modal persistence diagnostic only — never converted into chemical identity.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .padding(.top, 2)
        }
        .font(.caption2.monospaced())
        .padding(.vertical, 4)
    }

    private func bandRow(title: String, bands: [TrackedSpectralBand]) -> some View {
        HStack(alignment: .top) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            if bands.isEmpty {
                Text("None")
                    .foregroundStyle(.secondary)
            } else {
                Text(
                    bands.prefix(3).map { b in
                        let extra = b.harmonicRelationNote.map { " [\($0)]" } ?? ""
                        return String(format: "%.0f±%.0f Hz (%d/%d)%@", b.centerMeanHz, b.centerSDHz, b.presenceCount, b.validScanCount, extra)
                    }.joined(separator: "; ")
                )
                .multilineTextAlignment(.trailing)
            }
        }
    }
}

// MARK: - Tab 3: Learn

public struct ConsumerLearnView: View {
    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Explore acoustic peaks, decay, and repeatability.")
                        .font(.title2.weight(.bold))
                        .padding(.top, 4)

                    Text("Liquid Analyzer is an exploratory acoustic-response laboratory that plays controlled 48 kHz test signals and analyzes the recorded response of a container-and-contents setup.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    learnCard(
                        icon: "waveform",
                        accent: LiquidAnalyzerPalette.scanBlue,
                        title: "1. Coupled Measurement System",
                        bodyText: "Every recording measures the combined response of the phone speaker, air path, microphone, container wall, vessel geometry, fill level, contents, physical placement, and surrounding room reflections—not an isolated intrinsic property of a liquid."
                    )

                    learnCard(
                        icon: "chart.bar.fill",
                        accent: LiquidAnalyzerPalette.resultGreenStart,
                        title: "2. Detected Acoustic Peaks & Validity",
                        bodyText: "The app extracts a dominant peak and up to four candidate spectral peaks from the recorded response. Optional Q-factor and decay-fit metrics are shown only when their underlying validity masks pass."
                    )

                    learnCard(
                        icon: "timer",
                        accent: LiquidAnalyzerPalette.compositionOrange,
                        title: "3. Measured Decay Slope & Display Bands",
                        bodyText: "Measured decay slope (dB/s) describes how quickly recorded acoustic energy decreases over time. Slower, intermediate, and faster decay bands are app-defined visual scales—not material, fill-state, or viscosity classifications."
                    )

                    learnCard(
                        icon: "slider.horizontal.3",
                        accent: LiquidAnalyzerPalette.tunePurple,
                        title: "4. Signal Quality, Alignment & Phase",
                        bodyText: "Each scan reports active SNR, tail SNR, clipping count, accepted bursts, and acquisition provenance. Alignment correlation and circular phase concentration are tracked separately; phase displays as unavailable unless phase coherence criteria pass."
                    )

                    learnCard(
                        icon: "info.circle.fill",
                        accent: LiquidAnalyzerPalette.scanBlue,
                        title: "5. Educational Scope & Limitations",
                        bodyText: "Designed for education and exploratory container, fill-level, and placement experiments. This app does not identify chemical composition, detect contaminants, determine medical safety, or provide laboratory-grade material analysis."
                    )
                }
                .padding(18)
            }
            .background(Color(red: 0.95, green: 0.97, blue: 0.99))
            .navigationTitle("Learn")
        }
    }

    private func learnCard(
        icon: String,
        accent: Color,
        title: String,
        bodyText: String
    ) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(accent.opacity(0.14))
                    .frame(width: 48, height: 48)
                Image(systemName: icon)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(accent)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(bodyText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white)
                .shadow(color: Color.black.opacity(0.05), radius: 8, y: 3)
        )
    }
}

// MARK: - Tab 4: More (Settings, Scope & Protected Research Mode)

public struct ConsumerMoreView: View {
    @ObservedObject var appCoordinator: AppCoordinator
    @ObservedObject var consumer: ConsumerScanCoordinator
    @State private var showResearchConfirmation = false
    @State private var showModeBLab = false
    @State private var showLibraryBrowser = false

    public init(appCoordinator: AppCoordinator, consumer: ConsumerScanCoordinator) {
        self.appCoordinator = appCoordinator
        self.consumer = consumer
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("Experience") {
                    Toggle("Voice Result Announcements", isOn: $consumer.voiceAnnouncementsEnabled)
                    Toggle("Auto-Play Chemical Tune on Open", isOn: $consumer.autoPlayTunePreview)
                    Toggle("Vibration Feedback", isOn: $consumer.hapticsEnabled)
                }

                Section("Calibrated Standards") {
                    Picker("Inference Engine", selection: $consumer.selectedInferenceMode) {
                        ForEach(ConsumerInferenceMode.allCases, id: \.rawValue) { mode in
                            Text(mode.displayTitle).tag(mode)
                        }
                    }
                    LabeledContent("Saved Acoustic Standards", value: "\(consumer.calibratedPrototypes.count)")
                    Button {
                        showLibraryBrowser = true
                    } label: {
                        Label("Browse Active Library & 108-Liquid Catalog", systemImage: "books.vertical.fill")
                    }
                    if !consumer.calibratedPrototypes.isEmpty {
                        Button("Reset Calibrated Standards", role: .destructive) {
                            consumer.clearCalibratedStandards()
                        }
                    }
                }

                Section("For Research & Education") {
                    Text("Liquid Analyzer is an experimental acoustic liquid-analysis platform. Results reflect empirical similarity to reference profiles and must not be used to judge drinkability, chemical purity, medical suitability, or safety.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Advanced") {
                    Button {
                        showModeBLab = true
                    } label: {
                        Label("MODE_B Ultrasonic A-Scan Lab (Simulator)", systemImage: "waveform.path.ecg.rectangle")
                    }
                    Button {
                        showResearchConfirmation = true
                    } label: {
                        Label("Research & Developer Mode", systemImage: "flask")
                    }
                }

                Section("About") {
                    LabeledContent("Application", value: "Liquid Analyzer")
                    LabeledContent(
                        "Version",
                        value: "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.8.5") (Build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "38") • Pure Acoustic UI)"
                    )
                }
            }
            .navigationTitle("More")
            .sheet(isPresented: $showModeBLab) {
                ModeBAScanSimulatorView()
            }
            .sheet(isPresented: $showLibraryBrowser) {
                ActiveLibraryBrowserView(consumer: consumer, itemsToPair: nil, isPresentedAsSheet: true)
            }
            .confirmationDialog(
                "Open Research & Developer Mode?",
                isPresented: $showResearchConfirmation,
                titleVisibility: .visible
            ) {
                Button("Open Research Console") {
                    consumer.isResearchConsolePresented = true
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Research Mode exposes controlled bench calibration, fixture metadata, signal-quality diagnostics, and raw session export intended for laboratory validation studies.")
            }
        }
    }
}

// MARK: - Protected Layer 2 Research / Developer Mode Console

public struct ResearchConsoleView: View {
    @ObservedObject var appCoordinator: AppCoordinator
    public let onClose: () -> Void

    public init(appCoordinator: AppCoordinator, onClose: @escaping () -> Void) {
        self.appCoordinator = appCoordinator
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Research & Bench Mode", systemImage: "flask.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button("Exit") {
                    onClose()
                }
                .font(.subheadline.weight(.bold))
                .foregroundStyle(LiquidAnalyzerPalette.scanCyan)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(LiquidAnalyzerPalette.headerNavy)

            TabView(selection: $appCoordinator.selectedTab) {
                StudySetupView(appCoordinator: appCoordinator)
                    .tabItem { Label("Setup & Audio", systemImage: "slider.horizontal.3") }
                    .tag(AppCoordinator.TabSelection.setup)

                CalibrationView(appCoordinator: appCoordinator)
                    .tabItem { Label("Calibration", systemImage: "checkmark.shield") }
                    .tag(AppCoordinator.TabSelection.calibration)

                SampleSetupView(appCoordinator: appCoordinator)
                    .tabItem { Label("Sample", systemImage: "testtube.2") }
                    .tag(AppCoordinator.TabSelection.sample)

                AcquisitionView(appCoordinator: appCoordinator)
                    .tabItem { Label("Acquire", systemImage: "waveform.circle") }
                    .tag(AppCoordinator.TabSelection.acquisition)

                QualityReviewView(appCoordinator: appCoordinator)
                    .tabItem { Label("QC Audit", systemImage: "list.bullet.clipboard") }
                    .tag(AppCoordinator.TabSelection.audit)

                ExportView(appCoordinator: appCoordinator)
                    .tabItem { Label("Export", systemImage: "square.and.arrow.up") }
                    .tag(AppCoordinator.TabSelection.export)
            }
        }
    }
}

// MARK: - Burst-Level Deterministic Library Comparison & 108-Liquid Library Browser

private struct BurstLibraryComparisonCard: View {
    let items: [ConsumerScanItem]
    let prototypes: [CalibratedAcousticPrototype]
    let onOpenLibrary: () -> Void

    var body: some View {
        let geom = items.first?.geometryCondition ?? GeometryTestCondition.stationary15InBaseline.rawValue
        let eval = LSLSignatureLibraryEvaluator.evaluateCohortBurst(
            items: items,
            geometryCondition: geom,
            prototypes: prototypes
        )
        let activeCount = prototypes.filter { proto in
            let matchesGeom = (proto.geometryCondition?.isEmpty != false) || proto.geometryCondition == geom
            return matchesGeom
                && proto.targetID != CalibratedAcousticPrototype.emptyContainerTargetID
                && proto.targetID != CalibratedAcousticPrototype.solidSurfaceTargetID
        }.count

        VStack(alignment: .leading, spacing: 7) {
            if let eval {
                let verdictText: String = {
                    if eval.isEmptyContainer {
                        return "EMPTY CONTAINER (Dry Baseline)"
                    }
                    switch eval.result.identityResult.status {
                    case .match:
                        return "MATCH → \(eval.result.identityResult.matchedDisplayName ?? "Validated")"
                    case .ambiguous:
                        if eval.result.identityResult.plausibleCandidates.count <= 1 {
                            return "BORDERLINE (Single Class — Outside Match Bound)"
                        }
                        return "AMBIGUOUS (Multiple Classes)"
                    case .unknown:
                        return "UNKNOWN (Outside Active Library)"
                    case .invalid:
                        return "INVALID MEASUREMENT"
                    }
                }()
                let verdictColor: Color = {
                    if eval.isEmptyContainer { return LiquidAnalyzerPalette.scanBlue }
                    switch eval.result.identityResult.status {
                    case .match: return LiquidAnalyzerPalette.resultGreenStart
                    case .ambiguous: return LiquidAnalyzerPalette.compositionOrange
                    case .unknown, .invalid: return .secondary
                    }
                }()

                HStack {
                    Text("Burst Verdict")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(verdictText)
                        .fontWeight(.bold)
                        .foregroundStyle(verdictColor)
                        .multilineTextAlignment(.trailing)
                }

                HStack {
                    Text("Empty-Glass ΔH")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(eval.usesEmptySubtraction ? "Active (Subtracted)" : "Not Enrolled")
                        .fontWeight(.semibold)
                        .foregroundStyle(eval.usesEmptySubtraction ? LiquidAnalyzerPalette.resultGreenStart : .secondary)
                }

                HStack {
                    Text("Loaded Active Library")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(activeCount) Enrolled Model(s)")
                        .fontWeight(.semibold)
                }

                if !eval.result.diagnosticRankedCandidates.isEmpty {
                    Divider()
                    Text("Input Signal vs. Active Library (d ≤ 1.35 Match • ≤ 1.95 Borderline)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ForEach(Array(eval.result.diagnosticRankedCandidates.prefix(6).enumerated()), id: \.offset) { idx, cand in
                        HStack {
                            Text("#\(idx + 1) \(cand.displayName)")
                                .fontWeight(idx == 0 ? .bold : .regular)
                            Spacer()
                            let tag = cand.distance <= cand.matchThreshold
                                ? "IN BOUND"
                                : (cand.distance <= cand.ambiguousThreshold ? "BORDER" : "OUTSIDE")
                            Text(String(format: "d = %.2f (%@)", cand.distance, tag))
                                .foregroundStyle(
                                    cand.distance <= cand.matchThreshold
                                        ? LiquidAnalyzerPalette.resultGreenStart
                                        : .secondary
                                )
                        }
                    }
                } else {
                    Text("No liquid standards enrolled for this geometry yet. Tap the green Enroll button above to add Water, Oil, etc. to your Active Library.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Waiting for valid steady-state acoustic sweeps to compare against Active Library.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Button(action: onOpenLibrary) {
                Label("Inspect Active Library & 108-Liquid Catalog", systemImage: "books.vertical.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(LiquidAnalyzerPalette.scanBlue.opacity(0.10))
                    )
            }
            .buttonStyle(.borderless)
            .padding(.top, 2)
        }
        .font(.caption.monospaced())
        .padding(.vertical, 4)
    }
}

public struct ActiveLibraryBrowserView: View {
    private struct CoreBenchItem: Identifiable {
        let id: String
        let number: Int
        let displayName: String
        let subtitle: String
    }

    private static let coreBenchItems: [CoreBenchItem] = [
        CoreBenchItem(id: CalibratedAcousticPrototype.emptyContainerTargetID, number: 1, displayName: "Empty Cup / Glass", subtitle: "Dry vessel ΔH baseline"),
        CoreBenchItem(id: "H2O_DIST", number: 2, displayName: "Water", subtitle: "Plain / distilled / tap water"),
        CoreBenchItem(id: "MILK_WHOLE", number: 3, displayName: "Milk", subtitle: "Dairy milk (~3.25% fat)"),
        CoreBenchItem(id: "OIL_VEG_SOY", number: 4, displayName: "Cooking / Vegetable Oil", subtitle: "Vegetable / canola / olive oil"),
        CoreBenchItem(id: "VIN_WHITE_5PCT", number: 5, displayName: "Vinegar", subtitle: "Distilled white vinegar (5%)"),
        CoreBenchItem(id: "NACL_AQ_BRINE_MED", number: 6, displayName: "Salt Water", subtitle: "Dissolved NaCl brine"),
        CoreBenchItem(id: "ETOH_PURE", number: 7, displayName: "Ethanol / Rubbing Alcohol", subtitle: "Alcohol standard")
    ]

    @ObservedObject var consumer: ConsumerScanCoordinator
    public let itemsToPair: [ConsumerScanItem]?
    public let isPresentedAsSheet: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var searchText: String = ""
    @State private var pairConfirmationMessage: String?
    @State private var pairErrorMessage: String?
    @State private var placementTargetID: String = "H2O_DIST"
    @State private var stagedPlacements: [String: [ConsumerScanItem]] = [:]
    @State private var lastCommittedPlacementReport: LSLPlacementPairReport?

    public init(
        consumer: ConsumerScanCoordinator,
        itemsToPair: [ConsumerScanItem]? = nil,
        isPresentedAsSheet: Bool = true
    ) {
        self.consumer = consumer
        self.itemsToPair = itemsToPair
        self.isPresentedAsSheet = isPresentedAsSheet
    }

    private var resolvedPairItems: [ConsumerScanItem] {
        if let explicit = itemsToPair {
            let measured = explicit.filter { item in
                guard let f = item.measuredFeatures else { return false }
                return f.dominantPeakHz.isFinite && f.dominantPeakHz > 0.0
            }
            if !measured.isEmpty { return measured }
        }
        return consumer.latestPairableScanItems()
    }

    private func pairCurrentInput(to targetID: String, displayName: String) {
        let items = resolvedPairItems
        guard !items.isEmpty else {
            pairConfirmationMessage = nil
            pairErrorMessage = "No scan in memory yet. Go to Scan, run a 20× (or 1×) scan, then tap Pair."
            return
        }
        // Prevent accidentally pairing the exact same scan batch to two different materials!
        if let currentBatchID = items.first?.batchRunID, !currentBatchID.isEmpty,
           let duplicate = consumer.calibratedPrototypes.first(where: {
               $0.sourceBatchRunID == currentBatchID && $0.targetID != targetID
           }) {
            let otherName = displayTitle(for: duplicate.targetID)
            pairConfirmationMessage = nil
            pairErrorMessage = "DUPLICATE SCAN BLOCKED: This scan (\(currentBatchID)) is already paired to '\(otherName)'. Go to Scan tab, run a NEW scan of \(displayName), then tap Pair."
            return
        }
        do {
            let saved = try consumer.teachCalibratedBatchBaselineVerified(items: items, targetID: targetID)
            let sweeps = saved.steadyStateSweepCount ?? items.count
            let sub0 = saved.features.subBandShapeDB.first ?? 0.0
            let sub2 = saved.features.subBandShapeDB.count > 2 ? saved.features.subBandShapeDB[2] : 0.0
            let slope = saved.features.modalVector?.spectralAttenuationSlopeDBPerKHz ?? 0.0
            pairErrorMessage = nil
            pairConfirmationMessage = String(
                format: "PAIRED & STORED ✓ %@ (%d sweep%@ • Pk %.0f Hz • sub0 %+.2f • sub2 %+.2f • slope %+.2f)",
                displayName,
                sweeps,
                sweeps == 1 ? "" : "s",
                saved.features.dominantPeakHz,
                sub0,
                sub2,
                slope
            )
        } catch {
            pairConfirmationMessage = nil
            pairErrorMessage = "PAIRING FAILED: \(error.localizedDescription)"
        }
    }

    public var body: some View {
        let catalog = LSLCatalogBundleLoader.loadBundledCatalog()
        let activeProtos = consumer.calibratedPrototypes
        let protoByID: [String: CalibratedAcousticPrototype] = Dictionary(
            activeProtos.map { ($0.targetID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let pending = resolvedPairItems
        let pendingAgg = pending.isEmpty ? nil : BatchSteadyStateFeatureAggregator.aggregate(items: pending, targetID: "PREVIEW")
        let pendingGeom = pending.first?.geometryCondition ?? GeometryTestCondition.stationary15InBaseline.rawValue
        let searchEval = pending.isEmpty
            ? nil
            : LSLSignatureLibraryEvaluator.evaluateCohortBurst(
                items: pending,
                geometryCondition: pendingGeom,
                prototypes: activeProtos,
                minSamplesPerClass: 1
            )
        let nccEval: LSLBoundedNCCAuditResult? = {
            guard let agg = pendingAgg else { return nil }
            return LSLBoundedNCCMatcher.evaluate(
                scanID: agg.batchRunID ?? "COHORT_NCC",
                features: agg.features,
                geometryCondition: pendingGeom,
                prototypes: activeProtos
            )
        }()
        let tolEval: LSLToleranceMatchAuditResult? = {
            guard let agg = pendingAgg else { return nil }
            return LSLParameterToleranceMatcher.evaluate(
                scanID: agg.batchRunID ?? "COHORT_TOL",
                features: agg.features,
                geometryCondition: pendingGeom,
                prototypes: activeProtos,
                qcPassed: true
            )
        }()
        let matchersDisagree: Bool = {
            guard let ncc = nccEval, let tol = tolEval else { return false }
            return (ncc.status != tol.status) || (ncc.matchedEntryID != tol.matchedEntryID)
        }()
        let pendingBatchID = pending.first?.batchRunID
        let alreadyPairedToProto: CalibratedAcousticPrototype? = {
            guard let bID = pendingBatchID, !bID.isEmpty else { return nil }
            return activeProtos.first { $0.sourceBatchRunID == bID }
        }()
        // Detect any duplicate pairs sharing the exact same scan batch ID so the user can immediately spot and fix them
        let duplicateBatchGroups: [[CalibratedAcousticPrototype]] = {
            var byBatch: [String: [CalibratedAcousticPrototype]] = [:]
            for p in activeProtos {
                if let bID = p.sourceBatchRunID, !bID.isEmpty {
                    byBatch[bID, default: []].append(p)
                }
            }
            return byBatch.values.filter { $0.count > 1 }
        }()
        let corePairedCount = Self.coreBenchItems.filter { protoByID[$0.id] != nil }.count
        let allEntries = catalog?.entries ?? []
        let trimmedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filteredEntries = trimmedQuery.isEmpty
            ? allEntries
            : allEntries.filter { e in
                let q = trimmedQuery.lowercased()
                return e.displayName.lowercased().contains(q)
                    || e.entryID.lowercased().contains(q)
                    || e.familyID.lowercased().contains(q)
                    || (e.knownReferenceDescription?.typicalFormula.lowercased().contains(q) ?? false)
            }

        NavigationStack {
            List {
                if !activeProtos.isEmpty {
                    Section("Active Stored Library (\(activeProtos.count) Enrolled)") {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(activeProtos.count) stored standard(s) across your setup")
                                    .font(.caption.weight(.bold))
                                Text("If you changed cups or distance (e.g., glass to plastic), clear old entries before pairing new scans.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Clear Library", role: .destructive) {
                                consumer.clearCalibratedStandards()
                                pairConfirmationMessage = "Cleared all stored library standards ✓"
                                pairErrorMessage = nil
                            }
                            .font(.caption.weight(.bold))
                            .buttonStyle(.bordered)
                        }
                    }
                }

                Section("0. Dual Search Engine (Option 1 Shift NCC vs. Option 2 Tolerance)") {
                    if matchersDisagree {
                        HStack(alignment: .center, spacing: 8) {
                            Image(systemName: "exclamationmark.octagon.fill")
                                .foregroundStyle(.white)
                            Text("MATCHERS DISAGREE: REVIEW EVIDENCE")
                                .font(.caption.weight(.heavy))
                                .foregroundStyle(.white)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(LiquidAnalyzerPalette.compositionOrange)
                        )
                    }

                    if !duplicateBatchGroups.isEmpty {
                        ForEach(Array(duplicateBatchGroups.enumerated()), id: \.offset) { _, group in
                            let names = group.map { displayTitle(for: $0.targetID) }.joined(separator: " & ")
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(LiquidAnalyzerPalette.compositionOrange)
                                Text("DUPLICATE SCAN DETECTED: \(names) were paired from the EXACT SAME scan. Unpair duplicates and run a separate scan for each liquid!")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(LiquidAnalyzerPalette.compositionOrange)
                            }
                            .padding(.vertical, 3)
                        }
                    }

                    if let ncc = nccEval {
                        let nccHeadline: String = {
                            if let eval = searchEval, eval.isEmptyContainer {
                                return "IDENTIFIED: EMPTY CUP / GLASS"
                            }
                            switch ncc.status {
                            case .match:
                                return "IDENTIFIED: \(ncc.matchedDisplayName ?? "MATCH")"
                            case .ambiguous:
                                return "AMBIGUOUS — INSUFFICIENT SEPARATION"
                            case .unknown:
                                return "UNKNOWN — SUBSTANCE NOT IN LIBRARY"
                            case .invalid:
                                return "INVALID SCAN"
                            }
                        }()
                        let nccColor: Color = {
                            if let eval = searchEval, eval.isEmptyContainer { return LiquidAnalyzerPalette.scanBlue }
                            switch ncc.status {
                            case .match: return LiquidAnalyzerPalette.resultGreenStart
                            case .ambiguous: return LiquidAnalyzerPalette.compositionOrange
                            case .unknown, .invalid: return .secondary
                            }
                        }()
                        VStack(alignment: .leading, spacing: 5) {
                            Text("STAGE 1 • BOUNDED SHIFT NCC (δ ∈ [\(ncc.allowedShiftMin), +\(ncc.allowedShiftMax)])")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                            Text(nccHeadline)
                                .font(.headline.weight(.heavy))
                                .foregroundStyle(nccColor)
                            Text(
                                String(
                                    format: "Empty-Ref Normalized: %@ • Selected Offset: δ = %+d • Best r = %.3f • Sep = %.3f",
                                    ncc.emptyNormalized ? "YES" : "NO",
                                    ncc.selectedAlignmentOffset,
                                    ncc.bestScore ?? 0.0,
                                    ncc.separation ?? 0.0
                                )
                            )
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            ForEach(Array(ncc.rankedCandidates.enumerated()), id: \.offset) { idx, c in
                                let isWin = (idx == 0 && ncc.status == .match)
                                HStack {
                                    Text("#\(idx + 1) \(c.displayName)")
                                        .font(.caption.monospaced().weight(isWin ? .bold : .regular))
                                        .foregroundStyle(isWin ? LiquidAnalyzerPalette.resultGreenStart : .primary)
                                    Spacer()
                                    Text(String(format: "pre %.2f → post %.2f (δ=%+d)", c.preAlignmentScore, c.postAlignmentScore, c.selectedOffset))
                                        .font(.caption2.monospaced().weight(isWin ? .bold : .regular))
                                        .foregroundStyle(isWin ? LiquidAnalyzerPalette.resultGreenStart : .secondary)
                                }
                            }
                            if ncc.status == .unknown {
                                Text("Stage 2 Constituent Search: No experimentally validated mixture models loaded yet (experimental only — no chemical claim invented).")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 2)
                            }
                        }
                        .padding(.vertical, 3)
                    } else if !activeProtos.isEmpty && pendingAgg != nil {
                        Text("Option 1 (64-bin Bounded Shift NCC) requires standards paired on v0.7.0+. Tap Re-Pair on your 6 items after scanning to activate 64-bin Shift NCC.")
                            .font(.caption2)
                            .foregroundStyle(LiquidAnalyzerPalette.compositionOrange)
                    }

                    if let tol = tolEval, !tol.rankedCandidates.isEmpty {
                        let tolHeadline: String = {
                            if let eval = searchEval, eval.isEmptyContainer {
                                return "IDENTIFIED: EMPTY CUP / GLASS"
                            }
                            switch tol.status {
                            case .match:
                                return "IDENTIFIED: \(tol.matchedDisplayName ?? "MATCH")"
                            case .ambiguous:
                                return "AMBIGUOUS — NEAR-TIED CANDIDATES"
                            case .unknown:
                                return "UNKNOWN — SUBSTANCE NOT IN LIBRARY"
                            case .invalid:
                                return "INVALID SCAN"
                            }
                        }()
                        let tolColor: Color = {
                            if let eval = searchEval, eval.isEmptyContainer { return LiquidAnalyzerPalette.scanBlue }
                            switch tol.status {
                            case .match: return LiquidAnalyzerPalette.resultGreenStart
                            case .ambiguous: return LiquidAnalyzerPalette.compositionOrange
                            case .unknown, .invalid: return .secondary
                            }
                        }()
                        VStack(alignment: .leading, spacing: 6) {
                            Divider()
                            Text("OPTION 2 • 6-LEVEL PARAMETER TOLERANCE MATCHER")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(LiquidAnalyzerPalette.tunePurple)
                            Text(tolHeadline)
                                .font(.headline.weight(.heavy))
                                .foregroundStyle(tolColor)

                            if let top = tol.rankedCandidates.first {
                                Text(
                                    String(
                                        format: "Best: %@ • %d/%d In-Tol • Penalty %.2f • Sep %.2f",
                                        top.displayName,
                                        top.matchedCount,
                                        top.totalCount,
                                        top.totalWeightedPenalty,
                                        tol.penaltySeparation ?? 0.0
                                    )
                                )
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundStyle(.secondary)

                                Text(
                                    "Levels: L1(Exact)=\(top.exactCount) L2(Strong)=\(top.strongCount) L3(Accept)=\(top.acceptableCount) | L4(Border)=\(top.borderlineCount) L5(Out)=\(top.outsideCount) L6(Incomp)=\(top.incompatibleCount)"
                                )
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)

                                if !top.criticalLevel6Failures.isEmpty {
                                    Text("CRITICAL L6 FAIL: \(top.criticalLevel6Failures.joined(separator: ", "))")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.red)
                                }

                                if !top.failedParameters.isEmpty {
                                    Text("Failed Parameters (Best Candidate):")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                    ForEach(top.failedParameters.prefix(4)) { fp in
                                        Text(
                                            String(
                                                format: "  • %@%@: %+.2f vs %+.2f (±%.2f) → L%d %@ (nm=%.2f, out=%.2f)",
                                                fp.parameterName,
                                                fp.isCritical ? " [CRIT]" : "",
                                                fp.inputValue,
                                                fp.referenceCenter,
                                                fp.tolerance,
                                                fp.level.rawValue,
                                                fp.level.label,
                                                fp.normalizedMiss,
                                                fp.distanceOutsideTolerance
                                            )
                                        )
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(fp.level == .incompatible ? .red : LiquidAnalyzerPalette.compositionOrange)
                                    }
                                }
                            }

                            Text("All Ranked Classes (Option 2):")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.top, 2)
                            ForEach(Array(tol.rankedCandidates.enumerated()), id: \.offset) { idx, cand in
                                let isWin = (idx == 0 && tol.status == .match)
                                HStack {
                                    Text("#\(idx + 1) \(cand.displayName)")
                                        .font(.caption.monospaced().weight(isWin ? .bold : .regular))
                                        .foregroundStyle(isWin ? LiquidAnalyzerPalette.resultGreenStart : .primary)
                                    Spacer()
                                    Text(String(format: "%d/%d • pen %.2f", cand.matchedCount, cand.totalCount, cand.totalWeightedPenalty))
                                        .font(.caption2.monospaced().weight(isWin ? .bold : .regular))
                                        .foregroundStyle(isWin ? LiquidAnalyzerPalette.resultGreenStart : .secondary)
                                }
                            }
                        }
                        .padding(.vertical, 3)
                    }

                    if let eval = searchEval {
                        let headline: String = {
                            if eval.isEmptyContainer {
                                return "IDENTIFIED: EMPTY CUP / GLASS"
                            }
                            switch eval.result.identityResult.status {
                            case .match:
                                return "IDENTIFIED: \(eval.result.identityResult.matchedDisplayName ?? "MATCH")"
                            case .ambiguous:
                                if eval.result.identityResult.plausibleCandidates.count <= 1 {
                                    return "BORDERLINE: Single Class Outside Match Bound (1.35 < d ≤ 1.95)"
                                }
                                return "AMBIGUOUS: Multiple Overlapping Signatures"
                            case .unknown:
                                return "UNKNOWN — SUBSTANCE NOT IN LIBRARY"
                            case .invalid:
                                return "INVALID SCAN"
                            }
                        }()
                        let headlineColor: Color = {
                            if eval.isEmptyContainer { return LiquidAnalyzerPalette.scanBlue }
                            switch eval.result.identityResult.status {
                            case .match: return LiquidAnalyzerPalette.resultGreenStart
                            case .ambiguous: return LiquidAnalyzerPalette.compositionOrange
                            case .unknown, .invalid: return .secondary
                            }
                        }()

                        VStack(alignment: .leading, spacing: 6) {
                            Text(headline)
                                .font(.headline.weight(.heavy))
                                .foregroundStyle(headlineColor)

                            if let dEmpty = eval.emptyDistance {
                                HStack {
                                    Text("vs. Empty Cup / Glass")
                                        .font(.caption.monospaced())
                                    Spacer()
                                    Text(String(format: "d = %.2f %@", dEmpty, eval.isEmptyContainer ? "(MATCH)" : ""))
                                        .font(.caption.monospaced().weight(eval.isEmptyContainer ? .bold : .regular))
                                        .foregroundStyle(eval.isEmptyContainer ? LiquidAnalyzerPalette.scanBlue : .secondary)
                                }
                            }

                            if eval.result.diagnosticRankedCandidates.isEmpty {
                                Text("Pair at least 1 liquid below to enable live library search.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            } else {
                                Divider()
                                Text("Ranked Search Results (≤ 1.35 Match • ≤ 1.95 Borderline • > 1.95 Outside)")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                ForEach(Array(eval.result.diagnosticRankedCandidates.enumerated()), id: \.offset) { idx, cand in
                                    let fitPct = max(0, min(99, Int(round(exp(-0.42 * cand.distance) * 100.0))))
                                    let isWinner = (idx == 0 && eval.result.identityResult.status == .match && !eval.isEmptyContainer)
                                    HStack {
                                        Text("#\(idx + 1) \(cand.displayName)")
                                            .font(.caption.monospaced().weight(isWinner ? .bold : .regular))
                                            .foregroundStyle(isWinner ? LiquidAnalyzerPalette.resultGreenStart : .primary)
                                        Spacer()
                                        Text(String(format: "d = %.2f (%d%%)", cand.distance, fitPct))
                                            .font(.caption.monospaced().weight(isWinner ? .bold : .regular))
                                            .foregroundStyle(
                                                isWinner
                                                    ? LiquidAnalyzerPalette.resultGreenStart
                                                    : (cand.distance <= cand.matchThreshold ? LiquidAnalyzerPalette.compositionOrange : .secondary)
                                            )
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 3)
                    } else {
                        Text("Run a scan in the Scan tab to search it against your paired library.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("1. Latest Scan Input Ready to Pair") {
                    if let conf = pairConfirmationMessage {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(LiquidAnalyzerPalette.resultGreenStart)
                            Text(conf)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(LiquidAnalyzerPalette.resultGreenStart)
                        }
                        .padding(.vertical, 4)
                    }
                    if let err = pairErrorMessage {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                            Text(err)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.red)
                        }
                        .padding(.vertical, 4)
                    }

                    if let agg = pendingAgg {
                        let sub0 = agg.features.subBandShapeDB.first ?? 0.0
                        let sub2 = agg.features.subBandShapeDB.count > 2 ? agg.features.subBandShapeDB[2] : 0.0
                        let slope = agg.features.modalVector?.spectralAttenuationSlopeDBPerKHz ?? 0.0
                        VStack(alignment: .leading, spacing: 5) {
                            if let already = alreadyPairedToProto {
                                Text("CURRENT SCAN ALREADY PAIRED TO: \(displayTitle(for: already.targetID))")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(LiquidAnalyzerPalette.resultGreenStart)
                                Text("To pair another liquid, switch to the Scan tab and run a NEW 20× scan first.")
                                    .font(.caption2)
                                    .foregroundStyle(LiquidAnalyzerPalette.compositionOrange)
                            } else {
                                Text("NEW UNPAIRED SCAN READY: \(agg.steadyStateSweepCount) sweep(s) from \(pending.count)-scan capture")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                            }
                            Text(
                                String(
                                    format: "Peak %.0f Hz • Centroid %.0f Hz • sub0 %+.2f • sub2 %+.2f • slope %+.2f",
                                    agg.features.dominantPeakHz,
                                    agg.features.spectralCentroidHz,
                                    sub0,
                                    sub2,
                                    slope
                                )
                            )
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("No scan recorded yet.")
                                .font(.subheadline.weight(.semibold))
                            Text("Tap the Scan tab below, scan Empty Cup (or your liquid), then tap Library and tap Pair on the matching row.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }

                Section("1B. 5-Placement Trainer (5 × 4 = 20 Scans • Within + Between MAD)") {
                    let liquidChoices = Self.coreBenchItems.filter { $0.id != CalibratedAcousticPrototype.emptyContainerTargetID }
                    let targetLabel = liquidChoices.first(where: { $0.id == placementTargetID })?.displayName ?? placementTargetID
                    Picker("Liquid Being Trained", selection: $placementTargetID) {
                        ForEach(liquidChoices) { choice in
                            Text(choice.displayName).tag(choice.id)
                        }
                    }
                    .font(.subheadline)

                    Text("Capture 4 scans at each placement (P1 nominal, P2–P3 replace, P4–P5 small shift/rot). Tap Add P1..P5 after each scan; all 20 raw scans are preserved.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    ForEach(LSLPlacementPairingEngine.requiredPlacements, id: \.self) { pid in
                        let stored = stagedPlacements[pid] ?? []
                        let cond = LSLPlacementPairingEngine.placementConditions[pid] ?? pid
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(pid) • \(cond)")
                                    .font(.caption.weight(.semibold))
                                Text(stored.count >= 4 ? "CAPTURED ✓ (\(stored.count)/4 scans)" : "Pending (\(stored.count)/4 scans)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(stored.count >= 4 ? LiquidAnalyzerPalette.resultGreenStart : .secondary)
                            }
                            Spacer()
                            Button {
                                // Take 4 clean steady scans from latest capture (skipping sweeps 1-2 if a 20x batch)
                                let steady = pending.filter { !$0.isConditioningCycle }
                                let src = steady.count >= 4 ? steady : pending
                                let four = Array(src.prefix(4))
                                if four.count < 4 {
                                    pairErrorMessage = "\(pid) needs at least 4 scans (found \(four.count)). Run a 20× scan first!"
                                    pairConfirmationMessage = nil
                                } else if let newBatchID = four.first?.batchRunID,
                                          !newBatchID.isEmpty,
                                          let dupPid = stagedPlacements.first(where: { $0.key != pid && $0.value.first?.batchRunID == newBatchID })?.key {
                                    pairErrorMessage = "DUPLICATE SCAN BLOCKED: That batch is already assigned to \(dupPid). Lift/reposition the glass and run a NEW scan for \(pid)!"
                                    pairConfirmationMessage = nil
                                } else {
                                    stagedPlacements[pid] = four
                                    pairErrorMessage = nil
                                    pairConfirmationMessage = "Captured \(pid) (4 scans) for \(targetLabel). Now reposition glass for next placement!"
                                }
                            } label: {
                                Text(stored.count >= 4 ? "Replace \(pid)" : "Add \(pid)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        Capsule().fill(
                                            pending.isEmpty
                                                ? Color.secondary.opacity(0.35)
                                                : (stored.count >= 4 ? LiquidAnalyzerPalette.resultGreenStart : LiquidAnalyzerPalette.scanBlue)
                                        )
                                    )
                            }
                            .buttonStyle(.borderless)
                            .disabled(pending.isEmpty)
                        }
                    }

                    let previewReport: LSLPlacementPairReport = {
                        let geom = pendingGeom
                        let emptyProto = LSLSignatureLibraryEvaluator.matchingEmptyBaseline(geometryCondition: geom, prototypes: activeProtos)
                        let iso = ISO8601DateFormatter()
                        var snaps: [LSLPlacementScanSnapshot] = []
                        var idx = 0
                        for pid in LSLPlacementPairingEngine.requiredPlacements {
                            let cond = LSLPlacementPairingEngine.placementConditions[pid] ?? pid
                            for (rep, item) in (stagedPlacements[pid] ?? []).enumerated() {
                                idx += 1
                                guard let f = item.measuredFeatures else { continue }
                                snaps.append(
                                    LSLPlacementScanSnapshot(
                                        scanIndex: idx,
                                        placementID: pid,
                                        placementCondition: cond,
                                        replicateInPlacement: rep + 1,
                                        timestampISO: iso.string(from: item.scannedAt),
                                        geometryCondition: item.geometryCondition ?? geom,
                                        emptyReferenceID: emptyProto?.sourceBatchRunID ?? emptyProto?.id.uuidString,
                                        checksum: f.featureVectorChecksum,
                                        parameters: LSLSignatureLibraryEvaluator.canonicalFeatureMap(from: f, emptyBaseline: emptyProto?.features),
                                        envelope64DB: f.spectralEnvelopeDB ?? [],
                                        qualityStatus: (f.dominantPeakHz.isFinite && f.dominantPeakHz > 0.0) ? "VALID" : "INVALID"
                                    )
                                )
                            }
                        }
                        return LSLPlacementPairingEngine.evaluate(
                            sampleID: placementTargetID,
                            knownIdentity: targetLabel,
                            pairSessionID: "PREVIEW_\(placementTargetID)",
                            scans: snaps,
                            emptyEnvelope64DB: emptyProto?.features.spectralEnvelopeDB,
                            requireEmptyReference: true
                        )
                    }()

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Pair Status: \(previewReport.statusLabel)")
                                .font(.caption.weight(.heavy))
                                .foregroundStyle(previewReport.ready ? LiquidAnalyzerPalette.resultGreenStart : LiquidAnalyzerPalette.compositionOrange)
                            Spacer()
                            Text("\(previewReport.validScanCount)/20 scans • \(previewReport.validPlacementCount)/5 placements")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        if !previewReport.failureReasons.isEmpty {
                            Text(previewReport.failureReasons.joined(separator: " • "))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(LiquidAnalyzerPalette.compositionOrange)
                        }
                        ForEach(["subband_0_db", "subband_2_db", "attenuation_slope_db_khz", "hf_scatter_db"], id: \.self) { pname in
                            if let st = previewReport.parameterStats[pname] {
                                Text(
                                    String(
                                        format: "%@: C=%+.2f | In=%.2f | Betw=%.2f | Tol=±%.2f",
                                        pname, st.classCenter, st.withinPlacementScale, st.betweenPlacementScale, st.finalTolerance
                                    )
                                )
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 3)

                    HStack(spacing: 8) {
                        Button {
                            do {
                                let (_, rep) = try consumer.commitPlacementAwarePairVerified(
                                    targetID: placementTargetID,
                                    displayName: targetLabel,
                                    placementItems: stagedPlacements
                                )
                                lastCommittedPlacementReport = rep
                                stagedPlacements = [:]
                                pairErrorMessage = nil
                                pairConfirmationMessage = "5×4 PLACEMENT PAIR COMMITTED ✓ \(targetLabel) (20/20 scans, 5/5 placements stored!)"
                            } catch {
                                pairConfirmationMessage = nil
                                pairErrorMessage = "COMMIT FAILED: \(error.localizedDescription)"
                            }
                        } label: {
                            Label("Commit 5×4 Pair", systemImage: "checkmark.seal.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(previewReport.ready ? LiquidAnalyzerPalette.resultGreenStart : Color.secondary.opacity(0.35))
                                )
                        }
                        .buttonStyle(.borderless)
                        .disabled(!previewReport.ready)

                        Button("Clear P1–P5", role: .destructive) {
                            stagedPlacements = [:]
                        }
                        .font(.caption2.weight(.semibold))
                        .buttonStyle(.borderless)
                    }

                    if let committed = lastCommittedPlacementReport {
                        Button {
                            let csv = LSLPlacementPairingEngine.exportCSVText(report: committed)
                            #if os(iOS)
                            UIPasteboard.general.string = csv
                            #endif
                            pairConfirmationMessage = "Copied 20-scan Placement Pair CSV for \(committed.knownIdentity) to clipboard ✓"
                        } label: {
                            Label("Copy 20-Scan Pair Training CSV (\(committed.knownIdentity))", systemImage: "doc.on.doc.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                        }
                        .buttonStyle(.borderless)
                    }
                }

                Section("2. 2-Column Bench Training Table (\(corePairedCount) / \(Self.coreBenchItems.count) Paired)") {
                    HStack {
                        Text("MATERIAL")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("STORED PARAMETERS & ACTION")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                    }

                    ForEach(Self.coreBenchItems) { item in
                        let paired = protoByID[item.id]
                        HStack(alignment: .center, spacing: 8) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(item.number). \(item.displayName)")
                                    .font(.subheadline.weight(.semibold))
                                if let p = paired {
                                    let sub0 = p.features.subBandShapeDB.first ?? 0.0
                                    let sub2 = p.features.subBandShapeDB.count > 2 ? p.features.subBandShapeDB[2] : 0.0
                                    let slope = p.features.modalVector?.spectralAttenuationSlopeDBPerKHz ?? 0.0
                                    let tag = (p.placementTrainingReport?.ready == true) ? "5×4 MAD ✓" : "PAIRED ✓"
                                    Text(
                                        String(
                                            format: "%@ %d sw • s0 %+.1f • s2 %+.1f • slp %+.2f",
                                            tag,
                                            p.steadyStateSweepCount ?? 1,
                                            sub0,
                                            sub2,
                                            slope
                                        )
                                    )
                                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(LiquidAnalyzerPalette.resultGreenStart)
                                } else {
                                    Text("\(item.subtitle) • Not paired")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if let p = paired {
                                Button("Unpair", role: .destructive) {
                                    consumer.removeCalibratedStandard(id: p.id)
                                    pairConfirmationMessage = "Unpaired \(item.displayName)."
                                }
                                .font(.caption2.weight(.semibold))
                                .buttonStyle(.borderless)
                            }
                            Button {
                                pairCurrentInput(to: item.id, displayName: item.displayName)
                            } label: {
                                Text(paired != nil ? "Re-Pair" : "Pair")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        Capsule().fill(
                                            pending.isEmpty
                                                ? Color.secondary.opacity(0.35)
                                                : (paired != nil
                                                    ? LiquidAnalyzerPalette.resultGreenStart
                                                    : LiquidAnalyzerPalette.scanBlue)
                                        )
                                    )
                            }
                            .buttonStyle(.borderless)
                            .disabled(pending.isEmpty)
                        }
                        .padding(.vertical, 3)
                    }
                }

                Section("3. All Paired Items Stored in Memory (\(activeProtos.count))") {
                    if activeProtos.isEmpty {
                        Text("0 items stored in memory yet. Scan item #1 and tap 'Pair' above.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(activeProtos) { proto in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(displayTitle(for: proto.targetID))
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(proto.targetID == CalibratedAcousticPrototype.emptyContainerTargetID ? "ΔH PAIRED ✓" : "PAIRED ✓")
                                        .font(.system(size: 10, weight: .bold))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(
                                            Capsule().fill(
                                                (proto.targetID == CalibratedAcousticPrototype.emptyContainerTargetID
                                                    ? LiquidAnalyzerPalette.scanBlue
                                                    : LiquidAnalyzerPalette.resultGreenStart).opacity(0.16)
                                            )
                                        )
                                        .foregroundStyle(
                                            proto.targetID == CalibratedAcousticPrototype.emptyContainerTargetID
                                                ? LiquidAnalyzerPalette.scanBlue
                                                : LiquidAnalyzerPalette.resultGreenStart
                                        )
                                    Button("Unpair", role: .destructive) {
                                        consumer.removeCalibratedStandard(id: proto.id)
                                        pairConfirmationMessage = "Removed \(displayTitle(for: proto.targetID)) from library."
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .buttonStyle(.borderless)
                                }
                                let sub0 = proto.features.subBandShapeDB.first ?? 0.0
                                let sub2 = proto.features.subBandShapeDB.count > 2 ? proto.features.subBandShapeDB[2] : 0.0
                                let slope = proto.features.modalVector?.spectralAttenuationSlopeDBPerKHz ?? 0.0
                                Text(
                                    String(
                                        format: "ID: %@ • %d sw • Pk %.0f Hz • s0 %+.2f • s2 %+.2f • slp %+.2f",
                                        proto.targetID,
                                        proto.steadyStateSweepCount ?? 1,
                                        proto.features.dominantPeakHz,
                                        sub0,
                                        sub2,
                                        slope
                                    )
                                )
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Section("4. Full 108-Liquid Catalog (\(allEntries.count) Entries)") {
                    TextField("Search all 108 liquids...", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .font(.subheadline)

                    if filteredEntries.isEmpty {
                        Text(allEntries.isEmpty ? "Bundled catalog JSON not found in app bundle." : "No matching liquids for '\(searchText)'.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(filteredEntries) { entry in
                            let pairedProto = protoByID[entry.entryID]
                            HStack(alignment: .center, spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.displayName)
                                        .font(.subheadline.weight(.semibold))
                                    Text("\(entry.entryID) • \(entry.knownReferenceDescription?.typicalFormula ?? entry.familyID)")
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                    if let p = pairedProto {
                                        let sub0 = p.features.subBandShapeDB.first ?? 0.0
                                        Text(
                                            String(
                                                format: "PAIRED ✓ (%d sweeps • sub0 %+.2f dB)",
                                                p.steadyStateSweepCount ?? 1,
                                                sub0
                                            )
                                        )
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(LiquidAnalyzerPalette.resultGreenStart)
                                    }
                                }
                                Spacer()
                                Button {
                                    pairCurrentInput(to: entry.entryID, displayName: entry.displayName)
                                } label: {
                                    Text(pairedProto != nil ? "Re-Pair" : "Pair")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(
                                            Capsule().fill(
                                                pending.isEmpty
                                                    ? Color.secondary.opacity(0.35)
                                                    : (pairedProto != nil
                                                        ? LiquidAnalyzerPalette.resultGreenStart
                                                        : LiquidAnalyzerPalette.scanBlue)
                                            )
                                        )
                                }
                                .buttonStyle(.borderless)
                                .disabled(pending.isEmpty)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
            }
            .navigationTitle("Acoustic Library")
            .toolbar {
                if isPresentedAsSheet {
                    ToolbarItem(placement: .automatic) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
    }

    private func displayTitle(for targetID: String) -> String {
        if targetID == CalibratedAcousticPrototype.emptyContainerTargetID { return "Empty Cup / Glass" }
        if targetID == CalibratedAcousticPrototype.solidSurfaceTargetID { return "Solid Surface" }
        if let entry = LSLCatalogBundleLoader.entry(forID: targetID) {
            return entry.displayName
        }
        if targetID == "ETOH_PURE" { return "Ethanol (C₂H₅OH)" }
        return ReferenceLiquidProfile.fusionLibrary.first(where: { $0.id == targetID })?.displayName ?? targetID
    }
}
