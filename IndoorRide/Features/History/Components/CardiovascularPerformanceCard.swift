import SwiftUI

struct CardiovascularPerformanceCard: View {
    let summary: CardiovascularSummary

    @State private var showQualityDetails = false

    var body: some View {
        SurfaceCard(cornerRadius: AppTheme.Radius.card, padding: 18, tint: AppTheme.Accent.teal, tintOpacity: 0.05) {
            VStack(alignment: .leading, spacing: 14) {
                headerRow

                HStack(spacing: 12) {
                    efficiencyMetricTile
                    decouplingMetricTile
                    hrrMetricTile(title: "HRR 60s", value: summary.heartRateRecovery.hrr60, targetHR: summary.heartRateRecovery.hrAt60Seconds)
                    hrrMetricTile(title: "HRR 120s", value: summary.heartRateRecovery.hrr120, targetHR: summary.heartRateRecovery.hrAt120Seconds)
                }

                if showQualityDetails {
                    qualityDetailsGrid
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 10) {
            Label("Cardiovascular Performance", systemImage: "waveform.path.ecg")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            Spacer()

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showQualityDetails.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(qualityColor)
                        .frame(width: 7, height: 7)
                    Text("HR Quality: \(summary.quality.qualityTier.displayName) · \(Int(summary.quality.coveragePercent.rounded()))%")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                    Image(systemName: showQualityDetails ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(qualityColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(qualityColor.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
            .help("Toggle Heart Rate Data Quality details")
        }
    }

    private var efficiencyMetricTile: some View {
        let formatted = summary.powerToHRRatio.map { String(format: "%.2f", $0) } ?? "—"
        let overlapMins = Int((summary.overlapDurationSeconds / 60.0).rounded())
        return cardioSubTile(
            title: "Power-to-HR",
            value: formatted,
            unit: summary.powerToHRRatio == nil ? "" : "W/bpm",
            accent: AppTheme.Accent.teal,
            footnote: summary.powerToHRRatio != nil ? "\(overlapMins)m overlap" : "No overlap"
        )
    }

    private var decouplingMetricTile: some View {
        switch summary.aerobicDecoupling {
        case .measured(let percent, _, _):
            let sign = percent >= 0 ? "+" : ""
            return cardioSubTile(
                title: "Aerobic Decoupling",
                value: "\(sign)\(String(format: "%.1f", percent))",
                unit: "%",
                accent: abs(percent) <= 5 ? AppTheme.Accent.emerald : AppTheme.Accent.amber,
                footnote: "1st vs 2nd half drift"
            )
        case .insufficientData(let reason):
            return cardioSubTile(
                title: "Aerobic Decoupling",
                value: "Insufficient Data",
                unit: "",
                accent: .secondary,
                footnote: reason.rawValue,
                isTextValue: true
            )
        }
    }

    private func hrrMetricTile(title: String, value: Int?, targetHR: Int?) -> some View {
        let formatted: String
        let footnote: String
        if let value {
            formatted = value >= 0 ? "−\(value)" : "+\(abs(value))"
            if let endHR = summary.heartRateRecovery.endHeartRate, let targetHR {
                footnote = "\(endHR) → \(targetHR) bpm"
            } else {
                footnote = "Post-workout drop"
            }
        } else {
            formatted = "—"
            footnote = "No post-ride sample"
        }

        return cardioSubTile(
            title: title,
            value: formatted,
            unit: value == nil ? "" : "bpm",
            accent: AppTheme.Accent.crimson,
            footnote: footnote
        )
    }

    private func cardioSubTile(
        title: String,
        value: String,
        unit: String,
        accent: Color,
        footnote: String,
        isTextValue: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(isTextValue ? .callout.weight(.semibold) : .system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(isTextValue ? .secondary : .primary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                if !unit.isEmpty {
                    Text(unit)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                }
            }
            .frame(minHeight: 27, alignment: .leading)

            Text(footnote)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var qualityDetailsGrid: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().opacity(0.55)

            HStack(spacing: 16) {
                qualityItem("Coverage", "\(String(format: "%.1f", summary.quality.coveragePercent))%")
                qualityItem("Original Samples", "\(summary.quality.originalSampleCount)")
                qualityItem(
                    "Avg Interval",
                    summary.quality.averageSamplingIntervalSeconds.map { String(format: "%.1f s", $0) } ?? "—"
                )
                qualityItem("Max Gap", MetricFormatter.duration(Int(summary.quality.maxGapSeconds.rounded())))
                qualityItem("Missing HR", MetricFormatter.duration(Int(summary.quality.missingDurationSeconds.rounded())))
                qualityItem(
                    "Last Synced",
                    summary.quality.lastSyncedAt.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Not synced"
                )
                Spacer(minLength: 0)
            }
        }
        .padding(.top, 2)
    }

    private func qualityItem(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
        }
    }

    private var qualityColor: Color {
        switch summary.quality.qualityTier {
        case .high: AppTheme.Accent.emerald
        case .moderate: AppTheme.Accent.amber
        case .low: AppTheme.Accent.coral
        case .none: .secondary
        }
    }
}
