import SwiftUI

/// Measured-response dashboard displaying real coupled-system acoustic telemetry,
/// per-metric validity masks, and acquisition provenance without assigning causal liquid or material labels.
public struct AcousticResponseDashboardView: View {
    public let result: AcousticResponseResult
    public let comparison: BaselineComparisonSummary?

    public init(
        result: AcousticResponseResult,
        comparison: BaselineComparisonSummary? = nil
    ) {
        self.result = result
        self.comparison = comparison
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let comparison {
                BaselineComparisonCardView(comparison: comparison)
            }
            primaryMeasurementCard
            detectedPeaksCard
            measuredDecayAndSpectralCard
            signalQualityAndProvenanceCard
            coupledSystemNoticeCard
        }
        .padding(.horizontal, 16)
    }

    // MARK: - 1. Primary Dominant Peak & Acquisition Status

    private var primaryMeasurementCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Label("Coupled Acoustic Response", systemImage: "waveform")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
                Spacer()
                validityPill(result.overallValidity)
            }

            Divider()

            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Dominant Detected Peak")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if let domHz = result.dominantPeakFrequencyHz {
                        Text(String(format: "%.1f Hz", domHz))
                            .font(.system(size: 26, weight: .heavy, design: .rounded))
                            .foregroundStyle(Color(red: 0.06, green: 0.12, blue: 0.24))
                    } else {
                        Text("Unavailable")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text("Peak Status")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    validityPill(result.dominantPeakValidity)
                }
            }

            HStack(spacing: 12) {
                compactMetricChip(
                    label: "Active SNR",
                    value: result.activeSNRDB.map { String(format: "%.1f dB", $0) } ?? "Unavailable"
                )
                compactMetricChip(
                    label: "Bursts",
                    value: "\(result.acceptedBurstCount)/\(result.attemptedBurstCount) accepted"
                )
                compactMetricChip(
                    label: "Clipped",
                    value: "\(result.clippedSampleCount)"
                )
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    // MARK: - 2. Detected Acoustic Peaks (Candidate Modes with Validity Masks)

    private var detectedPeaksCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Detected Acoustic Peaks", systemImage: "chart.bar.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
                Spacer()
                Text("\(result.candidateModes.count) detected")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            if result.candidateModes.isEmpty {
                Text("No candidate spectral peaks passed detection criteria in this recording.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                let maxHz = max(1.0, result.candidateModes.map(\.frequencyHz).max() ?? 1.0)
                ForEach(result.candidateModes) { mode in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .center, spacing: 8) {
                            Text("Peak \(mode.slotIndex)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                            Text(String(format: "%.1f Hz", mode.frequencyHz))
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
                            Spacer()
                            validityPill(mode.validity)
                        }

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule(style: .continuous)
                                    .fill(Color(red: 0.91, green: 0.94, blue: 0.98))
                                    .frame(height: 6)
                                Capsule(style: .continuous)
                                    .fill(validityColor(mode.validity).opacity(0.85))
                                    .frame(
                                        width: max(10, geo.size.width * CGFloat(min(1.0, mode.frequencyHz / maxHz))),
                                        height: 6
                                    )
                            }
                        }
                        .frame(height: 6)

                        HStack(spacing: 10) {
                            Text(mode.qFactor.map { String(format: "Q: %.1f", $0) } ?? "Q: unavailable")
                            Text("•")
                            Text(
                                mode.decayDbPerSec.map { String(format: "Decay: %.0f dB/s", $0) }
                                    ?? "Decay: unavailable"
                            )
                            if let r2 = mode.decayFitRSquared {
                                Text(String(format: "(R² %.2f)", r2))
                            }
                            if let shiftPct = mode.relativeShiftFromReferencePct {
                                Text(String(format: "• Δf %+.1f%%", shiftPct))
                                    .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                            }
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    if mode.id != result.candidateModes.last?.id {
                        Divider()
                    }
                }
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    // MARK: - 3. Measured Decay Slope & Spectral Profile

    private var measuredDecayAndSpectralCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Measured Decay & Spectral Profile", systemImage: "timer")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
                Spacer()
                validityPill(result.measuredDecayValidity)
            }

            Divider()

            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Measured decay slope")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if let slope = result.measuredDecaySlopeDBPerSec {
                        Text(String(format: "%.0f dB/s", slope))
                            .font(.title3.weight(.heavy).monospacedDigit())
                            .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
                    } else {
                        Text("Unavailable")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text(result.decayDisplayBand.displayLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(red: 0.14, green: 0.24, blue: 0.42))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color(red: 0.92, green: 0.95, blue: 0.99))
                    )
            }

            Text("Display band is an app-defined scale for measured decay slope (dB/s), not a material, fill-state, or viscosity classification.")
                .font(.caption2)
                .foregroundStyle(.secondary)

            Divider()

            metricRow(
                "Spectral centroid",
                result.spectralCentroidHz.map { String(format: "%.0f Hz", $0) } ?? "Unavailable"
            )
            metricRow(
                "Mid-to-high band balance",
                result.midToHighBandDB.map { String(format: "%+.1f dB", $0) } ?? "Unavailable"
            )
            metricRow(
                "High-frequency scatter (5.5–8.5 kHz)",
                result.highFreqScatterDB.map { String(format: "%.1f dB", $0) } ?? "Unavailable"
            )
        }
        .padding(14)
        .background(cardBackground)
    }

    // MARK: - 4. Repeatability, Alignment, Phase & Acquisition Provenance

    private var signalQualityAndProvenanceCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Signal Quality & Provenance", systemImage: "slider.horizontal.3")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))

            Divider()

            metricRow(
                "Alignment correlation",
                result.alignmentCorrelation.map { String(format: "%.3f", $0) } ?? "Unavailable"
            )
            metricRow(
                "Phase concentration",
                result.phaseConcentration.map { String(format: "R = %.3f", $0) } ?? "Phase unavailable"
            )
            metricRow(
                "Intra-scan persistence",
                result.intraScanPersistenceRatio.map { String(format: "%.0f%%", $0 * 100.0) } ?? "Unavailable"
            )
            metricRow(
                "Tail SNR",
                result.tailSNRDB.map { String(format: "%.1f dB", $0) } ?? "Unavailable"
            )
            metricRow(
                "Sample rate",
                String(format: "%.0f Hz", result.sampleRateHz)
            )
            metricRow(
                "Bursts (accepted / attempted)",
                "\(result.acceptedBurstCount) / \(result.attemptedBurstCount)"
            )
            metricRow(
                "Clipped samples",
                "\(result.clippedSampleCount)"
            )
            metricRow(
                "Measurement geometry",
                result.measurementGeometry
            )
            metricRow(
                "Session ID",
                result.sourceSessionID
            )
            metricRow(
                "Processing version",
                result.processingVersion
            )

            if !result.qualityNotes.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("Quality Boundaries")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(LiquidAnalyzerPalette.compositionOrange)
                    ForEach(result.qualityNotes, id: \.self) { note in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(LiquidAnalyzerPalette.compositionOrange)
                                .padding(.top, 2)
                            Text(note)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    // MARK: - 5. Coupled-System Boundary Notice

    private var coupledSystemNoticeCard: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .font(.subheadline)
                .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text("Coupled-System Measurement Scope")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color(red: 0.10, green: 0.16, blue: 0.28))
                Text(AcousticResponseResult.coupledSystemDisclaimer)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(red: 0.94, green: 0.97, blue: 1.0))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(LiquidAnalyzerPalette.scanBlue.opacity(0.20), lineWidth: 1)
                )
        )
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

    private func compactMetricChip(label: String, value: String) -> some View {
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

    private func metricRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(Color(red: 0.10, green: 0.16, blue: 0.26))
                .multilineTextAlignment(.trailing)
        }
    }

    private func validityPill(_ validity: MetricValidity) -> some View {
        let color = validityColor(validity)
        return HStack(spacing: 4) {
            Image(systemName: validitySymbol(validity))
                .font(.system(size: 10, weight: .bold))
            Text(validity.displayLabel)
                .font(.caption2.weight(.bold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(color.opacity(0.13))
        )
    }

    private func validityColor(_ validity: MetricValidity) -> Color {
        switch validity {
        case .valid:
            return LiquidAnalyzerPalette.resultGreenStart
        case .lowSignal, .ambiguousPeak, .poorDecayFit, .insufficientCoherence:
            return LiquidAnalyzerPalette.compositionOrange
        case .unavailable:
            return Color.secondary
        }
    }

    private func validitySymbol(_ validity: MetricValidity) -> String {
        switch validity {
        case .valid:
            return "checkmark.circle.fill"
        case .lowSignal, .ambiguousPeak, .poorDecayFit, .insufficientCoherence:
            return "exclamationmark.triangle.fill"
        case .unavailable:
            return "xmark.circle.fill"
        }
    }
}

/// Reusable card displaying measured acoustic differences (`current - reference`) between two recordings.
public struct BaselineComparisonCardView: View {
    public let comparison: BaselineComparisonSummary

    public init(comparison: BaselineComparisonSummary) {
        self.comparison = comparison
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Label("Comparison vs. \(comparison.referenceLabel)", systemImage: "arrow.left.arrow.right")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
                Spacer()
                statusBadge
            }

            if comparison.status == .sameAsReference {
                Text("This recording is currently saved as your active Reference Baseline. Change your setup (for example, add liquid or adjust fill height) and tap SCAN again to measure the difference.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Divider()

                deltaRow(
                    "Δ Dominant peak",
                    formatPeakDelta(hz: comparison.deltaDominantPeakHz, pct: comparison.deltaDominantPeakPct)
                )
                deltaRow(
                    "Δ Measured decay slope",
                    comparison.deltaMeasuredDecayDBPerSec.map { String(format: "%+.0f dB/s", $0) } ?? "Unavailable"
                )
                deltaRow(
                    "Δ Spectral centroid",
                    comparison.deltaSpectralCentroidHz.map { String(format: "%+.0f Hz", $0) } ?? "Unavailable"
                )
                deltaRow(
                    "Δ Mid-to-high balance",
                    comparison.deltaMidToHighBandDB.map { String(format: "%+.1f dB", $0) } ?? "Unavailable"
                )
                deltaRow(
                    "Δ High-frequency scatter",
                    comparison.deltaHighFreqScatterDB.map { String(format: "%+.1f dB", $0) } ?? "Unavailable"
                )

                if !comparison.modeDeltas.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Per-Peak Shifts (\(comparison.currentLabel) − \(comparison.referenceLabel))")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                        ForEach(comparison.modeDeltas) { md in
                            HStack {
                                Text("Peak \(md.slotIndex)")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                                Text(String(format: "%.0f → %.0f Hz", md.referenceHz, md.currentHz))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(String(format: "%+.0f Hz (%+.1f%%)", md.deltaHz, md.deltaPct))
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
                            }
                        }
                    }
                }

                Text(BaselineComparisonSummary.comparisonDisclaimer)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(red: 0.95, green: 0.98, blue: 1.0))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(statusAccentColor.opacity(0.28), lineWidth: 1.2)
                )
        )
    }

    private var statusBadge: some View {
        Text(comparison.status.displayLabel)
            .font(.caption2.weight(.bold))
            .foregroundStyle(statusAccentColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(statusAccentColor.opacity(0.14))
            )
    }

    private var statusAccentColor: Color {
        switch comparison.status {
        case .sameAsReference, .closeToBaseline:
            return LiquidAnalyzerPalette.resultGreenStart
        case .shiftedFromBaseline:
            return LiquidAnalyzerPalette.scanBlue
        case .lowQualityComparison:
            return LiquidAnalyzerPalette.compositionOrange
        }
    }

    private func deltaRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
        }
    }

    private func formatPeakDelta(hz: Double?, pct: Double?) -> String {
        guard let hz, let pct else { return "Unavailable" }
        return String(format: "%+.1f Hz (%+.1f%%)", hz, pct)
    }
}
