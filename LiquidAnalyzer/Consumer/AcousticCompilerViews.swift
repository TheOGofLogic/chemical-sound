import SwiftUI

// MARK: - 1. Result Screen Compiler Translation Card (Phase H: Analyze)

/// Displays the 4-layer compiler's translation verdict on any captured scan.
/// Retrieves Chemical Library metadata ONLY after a validated acoustic signature accepts the scan.
public struct CompilerTranslationCardView: View {
    public let compilerResult: CompilerResult
    public let chemicalRecord: ChemicalRecord?
    public let onOpenTrainLab: () -> Void

    public init(
        compilerResult: CompilerResult,
        chemicalRecord: ChemicalRecord?,
        onOpenTrainLab: @escaping () -> Void
    ) {
        self.compilerResult = compilerResult
        self.chemicalRecord = chemicalRecord
        self.onOpenTrainLab = onOpenTrainLab
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Label("Compiler Translation", systemImage: statusIcon)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
                Spacer()
                if let insignia = compilerResult.temperatureInsignia {
                    TemperatureInsigniaBadgeView(assessment: insignia)
                }
                Text(compilerResult.status.displayLabel)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(statusColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(statusColor.opacity(0.14))
                    )
            }

            Divider()

            switch compilerResult.status {
            case .recognized:
                if let rec = chemicalRecord {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(rec.commonName)
                                .font(.title3.weight(.heavy))
                                .foregroundStyle(Color(red: 0.06, green: 0.12, blue: 0.24))
                            if let formula = rec.formula, !formula.isEmpty {
                                Text("• \(formula)")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                            }
                        }
                        if let best = compilerResult.candidates.first {
                            Text(String(format: "Validated signature distance d = %.2f (threshold ≤ %.2f • %d features)", best.distance, CompilerValidationPolicy.frozen.acceptanceDistanceThreshold, best.comparedDimensionCount))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if let desc = rec.description, !desc.isEmpty {
                            Text(desc)
                                .font(.caption)
                                .foregroundStyle(Color(red: 0.20, green: 0.26, blue: 0.36))
                        }
                        if let phys = rec.referencePhysics {
                            referencePhysicsMiniStrip(phys)
                        }
                        if let best = compilerResult.candidates.first, !best.domainBreakdown.isEmpty {
                            domainBreakdownView(best.domainBreakdown)
                        }
                        Text(CompilerResult.nonProofDisclaimer)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            case .noValidatedModels:
                Text("Compiler reservoir has 0 active validated signatures. Acoustic measurements and the Chemical Library are unconnected until a signature is trained, compiled, and passes held-out validation.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                trainActionButton(title: "Open Train & Library Compiler")
            case .unknown:
                Text("Unknown. No validated acoustic signature accepted this measurement under the active test conditions.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                candidateDistanceList
                trainActionButton(title: "Teach This Input in Compiler")
            case .ambiguous:
                Text("Ambiguous. Multiple validated signatures fell within the acceptance or ambiguity margin, so no Chemical Library record was retrieved.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                candidateDistanceList
            case .outOfOperatingDomain:
                Text("Outside trained operating conditions. Recorded vessel or device context does not match any active validated signature.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let insignia = compilerResult.temperatureInsignia, insignia.failsClosed {
                    Text(insignia.statusSummary)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(TemperatureInsigniaBadgeView.color(for: insignia.state))
                        .fixedSize(horizontal: false, vertical: true)
                }
                trainActionButton(title: "Train for This Setup")
            case .poorQuality:
                Text("Signal quality did not pass compiler intake gate (\(compilerResult.reasonCodes.joined(separator: ", "))).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(statusColor.opacity(0.28), lineWidth: 1.2)
                )
                .shadow(color: Color.black.opacity(0.03), radius: 6, y: 2)
        )
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var candidateDistanceList: some View {
        if !compilerResult.candidates.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(compilerResult.candidates.prefix(3)) { cand in
                    HStack {
                        Text(cand.displayLabel)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "d = %.2f", cand.distance))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                if let top = compilerResult.candidates.first, !top.domainBreakdown.isEmpty {
                    domainBreakdownView(top.domainBreakdown)
                        .padding(.top, 4)
                }
            }
        }
    }

    private func referencePhysicsMiniStrip(_ phys: ReferencePhysicalProperties) -> some View {
        var parts: [String] = []
        if let c = phys.soundSpeedMPerS { parts.append(String(format: "c = %.0f m/s", c)) }
        if let z = phys.acousticImpedanceMRayl { parts.append(String(format: "Z = %.2f MRayl", z)) }
        if let ba = phys.nonlinearParameterBOverA { parts.append(String(format: "B/A = %.1f", ba)) }
        if let st = phys.surfaceTensionMNPerM { parts.append(String(format: "γ = %.1f mN/m", st)) }
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                provenanceBadge(.reference)
                Text(String(format: "Literature @ %.0f °C (Not phone-measured)", phys.referenceTemperatureC))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            if !parts.isEmpty {
                Text(parts.joined(separator: " • "))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color(red: 0.16, green: 0.24, blue: 0.38))
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(red: 0.95, green: 0.97, blue: 1.0))
        )
    }

    private func domainBreakdownView(_ domains: [DomainAgreementScore]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Per-Domain Match Breakdown")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
            ForEach(domains) { d in
                HStack(spacing: 6) {
                    Text(d.domain.shortTitle)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color(red: 0.10, green: 0.16, blue: 0.28))
                    provenanceBadge(d.provenance)
                    Spacer()
                    if let agree = d.agreementScore {
                        Text(String(format: "%.0f%%", agree * 100.0))
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
                    } else {
                        Text("N/A")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(red: 0.96, green: 0.97, blue: 0.99))
        )
    }

    private func provenanceBadge(_ provenance: AttributeProvenance) -> some View {
        let color: Color = {
            switch provenance {
            case .measured: return LiquidAnalyzerPalette.resultGreenStart
            case .reference: return LiquidAnalyzerPalette.scanBlue
            case .derivedExperimental: return LiquidAnalyzerPalette.compositionOrange
            case .unvalidated: return .secondary
            }
        }()
        return Text(provenance.badgeLabel)
            .font(.system(size: 8.5, weight: .heavy))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .continuous)
                    .fill(color.opacity(0.14))
            )
    }

    private func trainActionButton(title: String) -> some View {
        Button(action: onOpenTrainLab) {
            Label(title, systemImage: "plus.circle.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LiquidAnalyzerPalette.scanBlue.opacity(0.11))
                )
        }
        .buttonStyle(.plain)
    }

    private var statusColor: Color {
        switch compilerResult.status {
        case .recognized:
            return LiquidAnalyzerPalette.resultGreenStart
        case .ambiguous, .poorQuality, .outOfOperatingDomain:
            return LiquidAnalyzerPalette.compositionOrange
        case .unknown, .noValidatedModels:
            return LiquidAnalyzerPalette.scanBlue
        }
    }

    private var statusIcon: String {
        switch compilerResult.status {
        case .recognized:
            return "checkmark.circle.fill"
        case .ambiguous, .poorQuality, .outOfOperatingDomain:
            return "exclamationmark.triangle.fill"
        case .unknown, .noValidatedModels:
            return "questionmark.circle.fill"
        }
    }
}

// MARK: - 2. Dual-Status Chemical Library & Compiler Workflow View

private struct RecordedBatchOption: Identifiable {
    let id: String
    let label: String
    let items: [ConsumerScanItem]
}

public struct AcousticCompilerLabView: View {
    @ObservedObject var coordinator: ConsumerScanCoordinator
    @State private var searchText: String = ""
    @State private var trainRecord: ChemicalRecord?
    @State private var validateSignature: AcousticSignature?
    @State private var showQuickTrainSheet: Bool = false

    public init(coordinator: ConsumerScanCoordinator) {
        self.coordinator = coordinator
    }

    private var activeValidatedCount: Int {
        coordinator.compilerSignatures.filter { $0.status == .validated && $0.isActive }.count
    }

    private var pendingCount: Int {
        coordinator.compilerSignatures.filter { $0.status == .validationPending }.count
    }

    private var rejectedCount: Int {
        coordinator.compilerSignatures.filter { $0.status == .rejected }.count
    }

    private var filteredRecords: [ChemicalRecord] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return coordinator.compilerChemicalRecords }
        return coordinator.compilerChemicalRecords.filter { rec in
            rec.commonName.lowercased().contains(q)
                || rec.id.lowercased().contains(q)
                || (rec.formula?.lowercased().contains(q) ?? false)
                || (rec.category?.lowercased().contains(q) ?? false)
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let banner = coordinator.lastCompilerStatusBanner {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(LiquidAnalyzerPalette.resultGreenStart)
                        .padding(.top, 2)
                    Text(banner)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(red: 0.08, green: 0.16, blue: 0.28))
                    Spacer()
                    Button {
                        coordinator.lastCompilerStatusBanner = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(LiquidAnalyzerPalette.resultGreenStart.opacity(0.12))
                )
            }
            compilerStatusSummaryCard
            signaturesReservoirCard
            dualStatusChemicalLibraryCard
        }
        .sheet(isPresented: $showQuickTrainSheet) {
            TestModeSetupSheet(
                coordinator: coordinator,
                mode: .trainSubstance20x,
                onDismiss: { showQuickTrainSheet = false }
            )
        }
        .sheet(item: $trainRecord) { rec in
            CompilerTrainSubstanceSheet(
                coordinator: coordinator,
                record: rec,
                onDismiss: { trainRecord = nil }
            )
        }
        .sheet(item: $coordinator.pendingMultimodalCompilation) { pending in
            MultimodalCoherenceReviewSheet(
                pending: pending,
                onAcknowledgeAndCompile: {
                    coordinator.confirmAndCompilePendingMultimodal()
                },
                onCancel: {
                    coordinator.cancelPendingMultimodalCompilation()
                }
            )
        }
        .sheet(item: $validateSignature) { sig in
            CompilerValidateSignatureSheet(
                coordinator: coordinator,
                signature: sig,
                onDismiss: { validateSignature = nil }
            )
        }
    }

    // MARK: Reservoir Summary & Quick Capture

    private var compilerStatusSummaryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Acoustic Compiler Reservoir", systemImage: "lock.shield.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
                Spacer()
                if !coordinator.compilerSignatures.isEmpty || !coordinator.compilerAcquisitions.isEmpty {
                    Button(role: .destructive) {
                        coordinator.clearAllCompilerModels()
                    } label: {
                        Text("Reset All")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 8) {
                statChip(label: "Validated", value: "\(activeValidatedCount)", accent: LiquidAnalyzerPalette.resultGreenStart)
                statChip(label: "Pending", value: "\(pendingCount)", accent: LiquidAnalyzerPalette.compositionOrange)
                statChip(label: "Rejected", value: "\(rejectedCount)", accent: .red)
                statChip(label: "Scans", value: "\(coordinator.compilerAcquisitions.count)", accent: LiquidAnalyzerPalette.scanBlue)
            }

            Text("Workflow: 1) Capture a 20× training batch → 2) Tap a substance below to Compile (stays Pending) → 3) Capture held-out positive + negative-control batches and Run Validation.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button(action: {
                    showQuickTrainSheet = true
                }) {
                    Label("Train Substance (20×)", systemImage: "slider.horizontal.3")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(LiquidAnalyzerPalette.tunePurple)
                        )
                }
                .buttonStyle(.plain)

                Button(action: {
                    coordinator.selectedTab = .scan
                    coordinator.startRepeatabilityGateR1Batch(count: 8)
                }) {
                    Label("Capture 8× Control", systemImage: "waveform")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(LiquidAnalyzerPalette.resultGreenStart)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    // MARK: Compiled / Pending / Validated / Rejected Signatures

    private var signaturesReservoirCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Compiled Signatures", systemImage: "slider.horizontal.3")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
                Spacer()
                Text("\(coordinator.compilerSignatures.count) total")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            if coordinator.compilerSignatures.isEmpty {
                Text("No acoustic signatures compiled yet. Select any substance in the Chemical Library below to enroll training scans and compile a candidate signature.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(coordinator.compilerSignatures.sorted { $0.updatedAt > $1.updatedAt }) { sig in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(sig.displayLabel)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
                            Spacer()
                            signatureStatusPill(sig.status)
                        }

                        Text(
                            "Train: \(sig.trainingSampleCount) scans • Vessel: \(sig.supportedVesselTypes.first ?? "Any") • Active: \(sig.isActive ? "YES" : "NO")"
                        )
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)

                        coherenceProvenanceRow(for: sig)

                        if let rep = sig.lastValidationReport {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(
                                    String(
                                        format: "Validation: Pos %d/%d accepted (%.0f%%) • Neg false accepts: %d/%d",
                                        rep.trueAcceptCount,
                                        rep.positiveCount,
                                        rep.positiveRecall * 100.0,
                                        rep.falseAcceptCount,
                                        rep.negativeCount
                                    )
                                )
                                Text(
                                    String(
                                        format: "Median d_pos = %.2f • d_neg = %.2f • Sep = %.2f× • %@",
                                        rep.medianPositiveDistance,
                                        rep.medianNegativeDistance,
                                        rep.separationRatio,
                                        rep.reasonCodes.joined(separator: ", ")
                                    )
                                )
                            }
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(sig.status == .validated ? LiquidAnalyzerPalette.resultGreenStart : LiquidAnalyzerPalette.compositionOrange)
                        }

                        HStack(spacing: 8) {
                            if sig.status == .validationPending {
                                Button(action: {
                                    validateSignature = sig
                                }) {
                                    Label("Validate & Activate...", systemImage: "checkmark.circle.fill")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(LiquidAnalyzerPalette.scanBlue)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                            if sig.status == .validated && sig.isActive {
                                Button("Retire") {
                                    coordinator.retireCompilerSignature(id: sig.id)
                                }
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(LiquidAnalyzerPalette.compositionOrange)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(LiquidAnalyzerPalette.compositionOrange.opacity(0.14))
                                )
                                .buttonStyle(.plain)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                coordinator.deleteCompilerSignature(id: sig.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(.red.opacity(0.8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                    if sig.id != coordinator.compilerSignatures.sorted(by: { $0.updatedAt > $1.updatedAt }).last?.id {
                        Divider()
                    }
                }
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    // MARK: Dual-Status 108-Entry Chemical Library

    private var dualStatusChemicalLibraryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Physical-Acoustic Library (\(coordinator.compilerChemicalRecords.count))", systemImage: "books.vertical.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
                Spacer()
                Text("6-Domain Schema")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Search Water, Oil, Saline, Vinegar...", text: $searchText)
                    .font(.caption)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(red: 0.96, green: 0.97, blue: 0.99))
            )

            ForEach(filteredRecords.prefix(40)) { rec in
                let acqs = coordinator.compilerAcquisitions.filter { $0.chemicalRecordID == rec.id }
                let acceptedCount = acqs.filter { $0.qualityDecision == .accepted }.count
                let sigs = coordinator.compilerSignatures.filter { $0.chemicalRecordID == rec.id }
                let latestSig = sigs.sorted { $0.updatedAt > $1.updatedAt }.first

                Button(action: {
                    trainRecord = rec
                }) {
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(rec.commonName)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
                                if let f = rec.formula, !f.isEmpty {
                                    Text("| \(f)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                                }
                            }
                            HStack(spacing: 6) {
                                Text("Chemical information: Present")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                if rec.referencePhysics != nil {
                                    Text("REFERENCE SI")
                                        .font(.system(size: 8.5, weight: .heavy))
                                        .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(LiquidAnalyzerPalette.scanBlue.opacity(0.14))
                                        )
                                }
                            }
                            Text(
                                acceptedCount > 0
                                    ? "Acoustic training: \(acceptedCount) accepted (\(acqs.count) total)"
                                    : "Acoustic training: Not trained"
                            )
                            .font(.caption2)
                            .foregroundStyle(acceptedCount > 0 ? Color(red: 0.12, green: 0.22, blue: 0.36) : .secondary)
                            HStack(spacing: 6) {
                                Text("Translation:")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                if let sig = latestSig {
                                    signatureStatusPill(sig.status)
                                } else {
                                    Text("None")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)

                if rec.id != filteredRecords.prefix(40).last?.id {
                    Divider()
                }
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    // MARK: Helpers

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color.white)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.black.opacity(0.06), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.03), radius: 6, y: 2)
    }

    private func statChip(label: String, value: String, accent: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.subheadline.weight(.heavy).monospacedDigit())
                .foregroundStyle(accent)
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(accent.opacity(0.09))
        )
    }

    private func coherenceProvenanceRow(for sig: AcousticSignature) -> some View {
        let tint: Color = {
            switch sig.trainingCoherenceReport?.outcome {
            case .coherent: return LiquidAnalyzerPalette.resultGreenStart
            case .multimodalWarning: return LiquidAnalyzerPalette.compositionOrange
            case .insufficientData: return .red
            case nil: return .secondary
            }
        }()
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text("Coherence:")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(sig.coherenceProvenanceLabel)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(tint.opacity(0.14)))
            }
            if let rep = sig.trainingCoherenceReport, rep.outcome == .multimodalWarning {
                let sdTxt = rep.dominantPeakSDHz.map { String(format: "%.1f Hz", $0) } ?? "N/A"
                let gapTxt = rep.largestSortedPeakGapHz.map { String(format: "%.1f Hz", $0) } ?? "N/A"
                let decTxt = rep.decaySlopeSDDBPerS.map { String(format: "%.1f dB/s", $0) } ?? "N/A"
                Text("Peak SD: \(sdTxt) • Max gap: \(gapTxt) • Decay SD: \(decTxt)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(LiquidAnalyzerPalette.compositionOrange)
            }
        }
    }

    private func signatureStatusPill(_ status: SignatureStatus) -> some View {
        let color: Color = {
            switch status {
            case .validated: return LiquidAnalyzerPalette.resultGreenStart
            case .validationPending, .compiled, .training, .draft: return LiquidAnalyzerPalette.compositionOrange
            case .rejected: return .red
            case .retired: return .secondary
            }
        }()
        return Text(status.displayLabel)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                Capsule(style: .continuous)
                    .fill(color.opacity(0.14))
            )
    }
}

// MARK: - 3. Train & Compile Substance Sheet (Phases A–E)

private struct CompilerTrainSubstanceSheet: View {
    @ObservedObject var coordinator: ConsumerScanCoordinator
    let record: ChemicalRecord
    let onDismiss: () -> Void

    @State private var vesselType: String = ""
    @State private var fillVolumeText: String = "100"
    @State private var tempText: String = "20"
    @State private var placementID: String = "P1"
    @State private var selectedBatchID: String = ""
    @State private var statusMessage: String?
    @State private var didCompileSuccess: Bool = false
    @State private var acknowledgeMultimodalWarning: Bool = false

    private var availableBatches: [RecordedBatchOption] {
        var options: [RecordedBatchOption] = []
        var seen: Set<String> = []
        for item in coordinator.history {
            if let bID = item.batchRunID, !bID.isEmpty, !seen.contains(bID) {
                seen.insert(bID)
                let members = coordinator.history.filter { $0.batchRunID == bID }
                options.append(
                    RecordedBatchOption(
                        id: bID,
                        label: "\(bID) (\(members.count) scans)",
                        items: members
                    )
                )
            }
        }
        if coordinator.history.count >= 10 {
            let latest20 = Array(coordinator.history.prefix(20))
            options.append(
                RecordedBatchOption(
                    id: "LATEST_20",
                    label: "Latest \(latest20.count) Recorded Scans",
                    items: latest20
                )
            )
        }
        return options
    }

    private var activeBatch: RecordedBatchOption? {
        availableBatches.first(where: { $0.id == selectedBatchID }) ?? availableBatches.first
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Known Identity (Operator-Labeled)") {
                    HStack {
                        Text(record.commonName)
                            .font(.headline)
                        Spacer()
                        if let f = record.formula {
                            Text(f)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                        }
                    }
                    Text("Selecting \(record.commonName) tells the compiler these recordings came from a sample independently known to you as \(record.commonName). Compiled signatures stay Validation Pending (inactive) until held-out validation passes.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // 6-Domain Physical-Acoustic Profile (Strict REFERENCE / MEASURED / UNVALIDATED Separation)
                Section("6-Domain Physical-Acoustic Profile") {
                    domainOverviewRow(
                        title: "Domain A: Propagation",
                        badge: AttributeProvenance.unvalidated.badgeLabel,
                        badgeColor: .secondary,
                        detail: "Bulk velocity / dispersion unvalidated on phone audio (requires calibrated MHz or Photoacoustic apparatus)."
                    )
                    domainOverviewRow(
                        title: "Domain B: Attenuation",
                        badge: AttributeProvenance.measured.badgeLabel,
                        badgeColor: LiquidAnalyzerPalette.resultGreenStart,
                        detail: "Measured broadband decay slope (dB/s), mid-to-high balance, and 6 sub-band energy profiles."
                    )
                    domainOverviewRow(
                        title: "Domain C: Resonance",
                        badge: AttributeProvenance.measured.badgeLabel,
                        badgeColor: LiquidAnalyzerPalette.resultGreenStart,
                        detail: "Measured dominant peak, spectral centroid, and up to 4 mask-aware candidate peak frequencies."
                    )
                    domainOverviewRow(
                        title: "Domain D: Nonlinear Response",
                        badge: AttributeProvenance.unvalidated.badgeLabel,
                        badgeColor: .secondary,
                        detail: "Acoustic nonlinearity (B/A, harmonics) is unvalidated on the current smartphone speaker/mic."
                    )
                    domainOverviewRow(
                        title: "Domain E: Interface & Coupling",
                        badge: AttributeProvenance.derivedExperimental.badgeLabel,
                        badgeColor: LiquidAnalyzerPalette.compositionOrange,
                        detail: "High-frequency scatter (5.5–8.5 kHz) and coupled vessel-interface response (experimental)."
                    )
                    if let phys = record.referencePhysics {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Domain F: Reference Physics (\(String(format: "%.0f °C", phys.referenceTemperatureC)))")
                                    .font(.caption.weight(.bold))
                                Spacer()
                                Text(AttributeProvenance.reference.badgeLabel)
                                    .font(.system(size: 9, weight: .heavy))
                                    .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(LiquidAnalyzerPalette.scanBlue.opacity(0.14)))
                            }
                            if let c = phys.soundSpeedMPerS {
                                let slopeTxt = phys.thermalVelocitySlopeMPerSK.map { String(format: " (%+.1f m/s·K)", $0) } ?? ""
                                Text(String(format: "• Propagation velocity c: %.1f m/s%@", c, slopeTxt))
                            }
                            if let z = phys.acousticImpedanceMRayl {
                                Text(String(format: "• Acoustic impedance Z: %.3f MRayl", z))
                            }
                            if let att = phys.attenuationDBPerMAt1MHz {
                                Text(String(format: "• Attenuation @ 1 MHz: %.3f dB/m", att))
                            }
                            if let ba = phys.nonlinearParameterBOverA {
                                Text(String(format: "• Nonlinear parameter B/A: %.2f", ba))
                            }
                            if let st = phys.surfaceTensionMNPerM {
                                Text(String(format: "• Surface tension γ: %.1f mN/m", st))
                            }
                            if let rho = phys.densityKgPerM3 {
                                Text(String(format: "• Density ρ: %.1f kg/m³", rho))
                            }
                            if let vis = phys.dynamicViscosityPaS {
                                Text(String(format: "• Dynamic viscosity η: %.4f Pa·s", vis))
                            }
                            if let disp = phys.dispersionNote {
                                Text("• Dispersion: \(disp)")
                            }
                            if let cite = phys.sourceCitation {
                                Text("Source: \(cite) — Reference science only; not measured by iPhone.")
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 2)
                            }
                        }
                        .font(.caption2)
                        .padding(.vertical, 2)
                    } else {
                        domainOverviewRow(
                            title: "Domain F: Reference Physics",
                            badge: AttributeProvenance.reference.badgeLabel,
                            badgeColor: LiquidAnalyzerPalette.scanBlue,
                            detail: "No curated SI reference table linked for this entry yet (missing values are never fabricated)."
                        )
                    }
                }

                Section("Physical Operating Context") {
                    TextField("Vessel type (e.g., Plastic Beaker)", text: $vesselType)
                    HStack {
                        Text("Fill Volume (mL)")
                        Spacer()
                        TextField("100", text: $fillVolumeText)
                            .multilineTextAlignment(.trailing)
                    }
                    HStack {
                        Text("Temperature (°C)")
                        Spacer()
                        TextField("20", text: $tempText)
                            .multilineTextAlignment(.trailing)
                    }
                    TextField("Placement ID (e.g., P1)", text: $placementID)
                }

                Section("Training Acquisitions (Min \(CompilerValidationPolicy.frozen.minimumAcceptedTrainingScans) Accepted)") {
                    if availableBatches.isEmpty {
                        Text("No multi-scan batches recorded yet. Capture a 20× training batch in the Scan tab first.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("Source Batch", selection: Binding<String>(
                            get: { activeBatch?.id ?? "" },
                            set: { newVal in
                                if newVal != selectedBatchID {
                                    acknowledgeMultimodalWarning = false
                                }
                                selectedBatchID = newVal
                            }
                        )) {
                            ForEach(availableBatches) { b in
                                Text(b.label).tag(b.id)
                            }
                        }

                        if let batch = activeBatch {
                            let preview = coordinator.evaluateTrainingBatchCoherence(items: batch.items)
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("Batch Coherence:")
                                        .font(.caption.weight(.bold))
                                    Spacer()
                                    Text(preview.outcome.displayLabel)
                                        .font(.caption2.weight(.heavy))
                                        .foregroundStyle(
                                            preview.outcome == .coherent
                                                ? LiquidAnalyzerPalette.resultGreenStart
                                                : (preview.outcome == .multimodalWarning
                                                    ? LiquidAnalyzerPalette.compositionOrange
                                                    : .red)
                                        )
                                }
                                if preview.outcome == .multimodalWarning {
                                    let sdTxt = preview.dominantPeakSDHz.map { String(format: "%.1f Hz", $0) } ?? "N/A"
                                    let gapTxt = preview.largestSortedPeakGapHz.map { String(format: "%.1f Hz", $0) } ?? "N/A"
                                    Text("Multiple competing resonance groups were detected (Peak SD \(sdTxt), max peak gap \(gapTxt)), and the current single-dominant-peak representation may be inadequate. Your apparatus can remain completely stationary while peak selection alternates between legitimate resonances.")
                                        .font(.caption2)
                                        .foregroundStyle(LiquidAnalyzerPalette.compositionOrange)
                                    Toggle(isOn: $acknowledgeMultimodalWarning) {
                                        Text("I acknowledge competing resonances / dominant-peak switching in this batch")
                                            .font(.caption2.weight(.semibold))
                                    }
                                } else if preview.outcome == .insufficientData {
                                    Text("Insufficient usable scans (\(preview.usableScanCount) of \(TrainingCoherencePolicy.frozen.minimumUsableScans) required). Compilation is blocked.")
                                        .font(.caption2)
                                        .foregroundStyle(.red)
                                }
                            }
                            .padding(.vertical, 4)

                            Button(action: runCompile) {
                                Label(
                                    preview.outcome == .multimodalWarning
                                        ? "Acknowledge & Compile Signature"
                                        : "Enroll & Compile Signature",
                                    systemImage: "slider.horizontal.3"
                                )
                                .font(.subheadline.weight(.bold))
                            }
                            .disabled(
                                preview.outcome == .insufficientData ||
                                    (preview.outcome == .multimodalWarning && !acknowledgeMultimodalWarning)
                            )
                        }
                    }
                }

                if let msg = statusMessage {
                    Section("Compiler Output") {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(didCompileSuccess ? LiquidAnalyzerPalette.resultGreenStart : .red)
                    }
                }
            }
            .navigationTitle("Train Signature")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", action: onDismiss)
                }
            }
            .onAppear {
                vesselType = coordinator.compilerVesselType
                fillVolumeText = String(format: "%.0f", coordinator.compilerFillVolumeML)
                tempText = String(format: "%.1f", coordinator.compilerTemperatureC)
                placementID = coordinator.compilerPlacementID
                if let first = availableBatches.first {
                    selectedBatchID = first.id
                }
            }
        }
    }

    private func runCompile() {
        guard let batch = activeBatch else { return }
        let vol = Double(fillVolumeText) ?? 100.0
        let temp = Double(tempText) ?? 20.0
        let res = coordinator.enrollAndCompileScans(
            items: batch.items,
            chemicalRecordID: record.id,
            vesselType: vesselType,
            fillVolumeML: vol,
            temperatureC: temp,
            placementID: placementID,
            acknowledgeMultimodalWarning: acknowledgeMultimodalWarning
        )
        if let sig = res.signature {
            didCompileSuccess = true
            statusMessage = "Compiled '\(sig.displayLabel)' from \(res.acceptedCount) accepted scans (\(res.rejectedCount) rejected & preserved). Status: Validation Pending (isActive = false). Proceed to Validate with held-out positive + negative controls."
        } else if res.coherenceWarning != nil {
            didCompileSuccess = false
            statusMessage = "Competing acoustic resonances detected (multimodal training distribution). Review and acknowledge above before compiling."
        } else {
            didCompileSuccess = false
            statusMessage = res.errorMessage ?? "Compilation failed."
        }
    }

    private func domainOverviewRow(title: String, badge: String, badgeColor: Color, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                    .font(.caption.weight(.bold))
                Spacer()
                Text(badge)
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(badgeColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(badgeColor.opacity(0.14)))
            }
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 4. Validate & Activate Signature Sheet (Phase F–G)

private struct CompilerValidateSignatureSheet: View {
    @ObservedObject var coordinator: ConsumerScanCoordinator
    let signature: AcousticSignature
    let onDismiss: () -> Void

    @State private var positiveBatchID: String = ""
    @State private var negativeBatchID: String = ""
    @State private var negativeChemicalID: String = "EMPTY_VESSEL_CTRL"
    @State private var report: ValidationReport?
    @State private var errorMessage: String?

    private var availableBatches: [RecordedBatchOption] {
        let trainRecordingIDs = Set(
            coordinator.compilerStore
                .fetchAcquisitions(ids: signature.trainingAcquisitionIDs)
                .map(\.rawRecordingID)
        )
        var options: [RecordedBatchOption] = []
        var seen: Set<String> = []
        for item in coordinator.history {
            if let bID = item.batchRunID, !bID.isEmpty, !seen.contains(bID) {
                seen.insert(bID)
                let members = coordinator.history.filter { $0.batchRunID == bID }
                let overlapsTraining = members.contains { trainRecordingIDs.contains($0.id) }
                if overlapsTraining { continue }
                let passedCount = members.filter { m in
                    guard let feat = m.measuredFeatures else { return false }
                    let vec = AcousticFeatureVector.from(features: feat)
                    let qual = AcquisitionQualitySnapshot.from(scanItem: m)
                    return AcquisitionQualityGate.evaluate(features: vec, quality: qual).decision == .accepted
                }.count
                let fillStr = members.first?.testModeParameters.map {
                    $0.fillVolumeML > 0 ? String(format: "%.0f mL", $0.fillVolumeML) : "Empty"
                } ?? ""
                let shortTime = String(bID.suffix(6))
                let summaryParts = [
                    shortTime.count == 6 ? "\(shortTime.prefix(2)):\(shortTime.dropFirst(2).prefix(2))" : bID,
                    fillStr,
                    "\(passedCount)/\(members.count) passed"
                ].filter { !$0.isEmpty }
                options.append(
                    RecordedBatchOption(
                        id: bID,
                        label: "\(summaryParts.joined(separator: " • ")) (\(bID))",
                        items: members
                    )
                )
            }
        }
        return options
    }

    private var negativeRecordChoices: [ChemicalRecord] {
        coordinator.compilerChemicalRecords.filter { $0.id != signature.chemicalRecordID }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Candidate Signature") {
                    Text("\(signature.displayLabel) • \(signature.trainingSampleCount) training scans")
                        .font(.headline)
                    HStack(spacing: 6) {
                        Text("Training coherence:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(signature.coherenceProvenanceLabel)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(
                                signature.trainingCoherenceReport?.outcome == .coherent
                                    ? LiquidAnalyzerPalette.resultGreenStart
                                    : (signature.trainingCoherenceReport?.outcome == .multimodalWarning
                                        ? LiquidAnalyzerPalette.compositionOrange
                                        : .secondary)
                            )
                    }
                    if let rep = signature.trainingCoherenceReport, rep.outcome == .multimodalWarning {
                        let sdTxt = rep.dominantPeakSDHz.map { String(format: "%.1f Hz", $0) } ?? "N/A"
                        let gapTxt = rep.largestSortedPeakGapHz.map { String(format: "%.1f Hz", $0) } ?? "N/A"
                        Text("Note: This signature was compiled after acknowledging competing acoustic resonances (Peak SD \(sdTxt), max peak gap \(gapTxt)).")
                            .font(.caption2)
                            .foregroundStyle(LiquidAnalyzerPalette.compositionOrange)
                    }
                    Text("Preregistered gate: ≥ \(CompilerValidationPolicy.frozen.minimumPositiveValidationScans) held-out positives (≥ 80% recall at d ≤ 2.50), ≥ \(CompilerValidationPolicy.frozen.minimumNegativeValidationScans) negative controls (0 false accepts, median d_neg ≥ 1.5× d_pos). Reusing training scans is blocked.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Held-Out Validation Batches") {
                    if availableBatches.count < 2 {
                        Text("Capture at least two held-out batches (one held-out positive batch of \(signature.displayLabel) after reseating, and one negative-control batch of Empty Container or another liquid).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("Positive Control Batch (\(signature.displayLabel))", selection: $positiveBatchID) {
                            ForEach(availableBatches) { b in
                                Text(b.label).tag(b.id)
                            }
                        }

                        Picker("Negative Control Substance", selection: $negativeChemicalID) {
                            ForEach(negativeRecordChoices.prefix(20)) { rec in
                                Text(rec.commonName).tag(rec.id)
                            }
                        }

                        Picker("Negative Control Batch", selection: $negativeBatchID) {
                            ForEach(availableBatches) { b in
                                Text(b.label).tag(b.id)
                            }
                        }

                        Button(action: runValidation) {
                            Label("Run Preregistered Validation", systemImage: "checkmark.circle.fill")
                                .font(.subheadline.weight(.bold))
                        }
                    }
                }

                if let err = errorMessage {
                    Section("Validation Blocked") {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                if let rep = report {
                    let passed = rep.targetAccepted && rep.requiredControlsPassed
                    Section("Validation Result") {
                        Text(passed ? "VALIDATED & ACTIVATED (isActive = true)" : "REJECTED — NOT ACTIVATED (isActive = false)")
                            .font(.subheadline.weight(.heavy))
                            .foregroundStyle(passed ? LiquidAnalyzerPalette.resultGreenStart : .red)
                        Text(String(format: "Held-out positives accepted: %d / %d (%.0f%%)", rep.trueAcceptCount, rep.positiveCount, rep.positiveRecall * 100.0))
                            .font(.caption.monospacedDigit())
                        Text(String(format: "Negative controls falsely accepted: %d / %d (%.0f%%)", rep.falseAcceptCount, rep.negativeCount, rep.negativeFalseAcceptRate * 100.0))
                            .font(.caption.monospacedDigit())
                        Text(String(format: "Median distance: d_pos = %.2f • d_neg = %.2f (%.2f×)", rep.medianPositiveDistance, rep.medianNegativeDistance, rep.separationRatio))
                            .font(.caption.monospacedDigit())
                        Text("Reason codes: \(rep.reasonCodes.joined(separator: ", "))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Validate Signature")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", action: onDismiss)
                }
            }
            .onAppear {
                if let first = availableBatches.first {
                    positiveBatchID = first.id
                }
                if availableBatches.count >= 2 {
                    negativeBatchID = availableBatches[1].id
                }
                if let emptyCtrl = negativeRecordChoices.first(where: { $0.id == "EMPTY_VESSEL_CTRL" }) {
                    negativeChemicalID = emptyCtrl.id
                } else if let firstNeg = negativeRecordChoices.first {
                    negativeChemicalID = firstNeg.id
                }
            }
        }
    }

    private func runValidation() {
        guard let posBatch = availableBatches.first(where: { $0.id == positiveBatchID }),
              let negBatch = availableBatches.first(where: { $0.id == negativeBatchID }) else {
            errorMessage = "Select both a positive and negative validation batch."
            return
        }
        let outcome = coordinator.validateCompilerSignature(
            signatureID: signature.id,
            positiveItems: posBatch.items,
            negativeItems: negBatch.items,
            negativeChemicalRecordID: negativeChemicalID
        )
        self.report = outcome.report
        self.errorMessage = outcome.errorMessage
    }
}

// MARK: - 5. Quick 1-Tap Front-Page Training Sheet (Auto-Captures 20x & Compiles)

public struct QuickCompilerTrainSheet: View {
    @ObservedObject var coordinator: ConsumerScanCoordinator
    let onDismiss: () -> Void

    @State private var selectedChemicalID: String = "EMPTY_VESSEL_CTRL"
    @State private var vesselType: String = ""
    @State private var fillVolumeText: String = "100"
    @State private var tempText: String = "20"
    @State private var placementID: String = "P1"

    public init(
        coordinator: ConsumerScanCoordinator,
        onDismiss: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.onDismiss = onDismiss
    }

    private var quickPickIDs: [(id: String, label: String)] {
        [
            ("EMPTY_VESSEL_CTRL", "Empty Cup"),
            ("H2O_DIST", "Water"),
            ("OIL_VEG_SOY", "Cooking Oil")
        ]
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("1. Select Known Sample on Scanner") {
                    HStack(spacing: 8) {
                        ForEach(quickPickIDs, id: \.id) { pick in
                            let isSelected = (selectedChemicalID == pick.id)
                            Button(pick.label) {
                                selectedChemicalID = pick.id
                            }
                            .font(.caption.weight(.bold))
                            .foregroundStyle(isSelected ? .white : LiquidAnalyzerPalette.scanBlue)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(isSelected ? LiquidAnalyzerPalette.tunePurple : LiquidAnalyzerPalette.scanBlue.opacity(0.12))
                            )
                            .buttonStyle(.plain)
                        }
                    }

                    Picker("All Library Substances (\(coordinator.compilerChemicalRecords.count))", selection: $selectedChemicalID) {
                        ForEach(coordinator.compilerChemicalRecords) { rec in
                            Text(rec.commonName).tag(rec.id)
                        }
                    }
                }

                Section("2. Setup Conditions") {
                    TextField("Vessel (e.g., Drinking Glass)", text: $vesselType)
                    HStack {
                        Text("Fill Volume (mL)")
                        Spacer()
                        TextField("100", text: $fillVolumeText)
                            .multilineTextAlignment(.trailing)
                    }
                    HStack {
                        Text("Temperature (°C)")
                        Spacer()
                        TextField("20", text: $tempText)
                            .multilineTextAlignment(.trailing)
                    }
                    TextField("Placement (e.g., P1)", text: $placementID)
                }

                Section {
                    Button(action: launchTraining) {
                        HStack {
                            Spacer()
                            Label("START 20× TRAINING & COMPILE", systemImage: "waveform.circle.fill")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(.white)
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                    .listRowBackground(LiquidAnalyzerPalette.tunePurple)
                } footer: {
                    Text("Records 20 sweeps (~30 seconds), excludes 2 warm-up sweeps, automatically compiles a Validation Pending signature, and opens Train & Library.")
                }
            }
            .navigationTitle("Train Substance")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onDismiss)
                }
            }
            .onAppear {
                vesselType = coordinator.compilerVesselType
                fillVolumeText = String(format: "%.0f", coordinator.compilerFillVolumeML)
                tempText = String(format: "%.1f", coordinator.compilerTemperatureC)
                placementID = coordinator.compilerPlacementID
            }
        }
    }

    private func launchTraining() {
        let vol = Double(fillVolumeText) ?? 100.0
        let temp = Double(tempText) ?? 20.0
        onDismiss()
        coordinator.startCompilerTrainingBatch(
            chemicalRecordID: selectedChemicalID,
            vesselType: vesselType,
            fillVolumeML: vol,
            temperatureC: temp,
            placementID: placementID,
            count: 20
        )
    }
}

// MARK: - 6. Explicit Post-Acquisition Multimodal Coherence Review Sheet (LA-BIMODAL-001)

private struct MultimodalCoherenceReviewSheet: View {
    let pending: ConsumerScanCoordinator.PendingMultimodalCompilation
    let onAcknowledgeAndCompile: () -> Void
    let onCancel: () -> Void

    @State private var hasAcknowledged: Bool = false

    var body: some View {
        let rep = pending.coherenceReport
        let sdTxt = rep.dominantPeakSDHz.map { String(format: "%.1f Hz", $0) } ?? "N/A"
        let gapTxt = rep.largestSortedPeakGapHz.map { String(format: "%.1f Hz", $0) } ?? "N/A"
        let rangeTxt: String = {
            if let lo = rep.dominantPeakMinHz, let hi = rep.dominantPeakMaxHz {
                return String(format: "%.1f – %.1f Hz", lo, hi)
            }
            return "N/A"
        }()
        let decayTxt = rep.decaySlopeSDDBPerS.map { String(format: "%.1f dB/s", $0) } ?? "N/A"

        NavigationStack {
            Form {
                Section("Competing Acoustic Resonances Detected") {
                    Text("\(pending.substanceName) • \(pending.acceptedCount) accepted scans")
                        .font(.headline)
                    Text("Multiple competing resonance groups were detected (multimodal training distribution), and the current single-dominant-peak representation may be inadequate. Your fixture can remain completely stationary while dominant-peak selection alternates between legitimate resonances.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("No signature has been compiled or saved yet. All \(pending.items.count) raw scans are preserved in History.")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LiquidAnalyzerPalette.compositionOrange)
                }

                Section("Coherence Diagnostics (Candidate Criteria)") {
                    LabeledContent("Outcome", value: rep.outcome.rawValue)
                    LabeledContent("Dominant-Peak SD (N − 1)", value: "\(sdTxt) (limit ≤ 67.5 Hz)")
                    LabeledContent("Largest Sorted Peak Gap", value: "\(gapTxt) (limit ≤ 100.0 Hz)")
                    LabeledContent("Dominant-Peak Range", value: rangeTxt)
                    LabeledContent("Decay-Slope SD (Telemetry)", value: decayTxt)
                    Text("Reasons: \(rep.reasonCodes.joined(separator: ", "))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Section("Explicit Review & Acknowledgment") {
                    Toggle(isOn: $hasAcknowledged) {
                        Text("I acknowledge competing resonances / dominant-peak switching in this training batch and want to compile it as Validation Pending (inactive).")
                            .font(.caption.weight(.semibold))
                    }

                    Button(action: onAcknowledgeAndCompile) {
                        Label("Acknowledge & Compile (Validation Pending)", systemImage: "checkmark.shield.fill")
                            .font(.subheadline.weight(.bold))
                    }
                    .disabled(!hasAcknowledged)

                    Button(role: .cancel, action: onCancel) {
                        Label("Cancel — Preserve Raw Scans Only", systemImage: "xmark.circle")
                            .font(.subheadline)
                    }
                }
            }
            .navigationTitle("Training Coherence Review")
            .interactiveDismissDisabled(true)
        }
    }
}

// MARK: - 5-State Temperature Insignia Status Badge

/// Communicates thermal measurement state cleanly with fail-closed semantics (no decorative icon).
public struct TemperatureInsigniaBadgeView: View {
    public let assessment: TemperatureInsigniaAssessment

    public init(assessment: TemperatureInsigniaAssessment) {
        self.assessment = assessment
    }

    public static func color(for state: TemperatureInsigniaState) -> Color {
        switch state {
        case .valid:
            return LiquidAnalyzerPalette.resultGreenStart
        case .compensated:
            return LiquidAnalyzerPalette.scanBlue
        case .outOfRange:
            return LiquidAnalyzerPalette.compositionOrange
        case .unresolved:
            return .red
        case .notCalibrated:
            return .secondary
        }
    }

    public var body: some View {
        let tint = Self.color(for: assessment.state)
        Text(assessment.badgeText)
            .font(.system(size: 9.5, weight: .heavy))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                Capsule(style: .continuous)
                    .fill(tint.opacity(0.14))
            )
            .accessibilityLabel("Temperature Insignia: \(assessment.badgeText)")
            .accessibilityValue(assessment.statusSummary)
    }
}
