import SwiftUI

struct ComparableWorkoutsSection: View {
    let allPeriodRides: [Ride]
    @Binding var filter: ComparableWorkoutFilter
    let onSelectRide: (Ride) -> Void

    private var availableDevices: [String] {
        Array(Set(allPeriodRides.map(\.device))).sorted()
    }

    private var matchedRides: [Ride] {
        FitnessProgressAnalyzer.filterComparable(allPeriodRides, filter: filter)
    }

    private var deltas: [ComparableTrendDelta] {
        FitnessProgressAnalyzer.comparableDeltas(for: matchedRides)
    }

    var body: some View {
        SurfaceCard(cornerRadius: AppTheme.Radius.card, padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                headerRow
                filterControlsRow

                if !deltas.isEmpty {
                    deltasStrip
                }

                if matchedRides.isEmpty {
                    Text("No workouts match the selected comparability criteria.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    comparisonTable
                }
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 10) {
            Label("Comparable Workouts", systemImage: "arrow.left.arrow.right.circle.fill")
                .font(.subheadline.weight(.semibold))

            StatusPill(
                text: "\(matchedRides.count) matched",
                color: AppTheme.Accent.teal
            )

            Spacer()

            if filter.isActive {
                Button("Reset Filters") {
                    filter = ComparableWorkoutFilter()
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
        }
    }

    private var filterControlsRow: some View {
        HStack(spacing: 10) {
            // Trainer device
            Menu {
                Button("Any Trainer") { filter.device = nil }
                Divider()
                ForEach(availableDevices, id: \.self) { device in
                    Button(device) { filter.device = device }
                }
            } label: {
                filterChipLabel(title: "Trainer", value: filter.device ?? "Any")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Resistance band
            Menu {
                Button("Any Resistance") { filter.minResistance = nil; filter.maxResistance = nil }
                Divider()
                Button("Light (1–4)") { filter.minResistance = 1; filter.maxResistance = 4.9 }
                Button("Moderate (5–8)") { filter.minResistance = 5; filter.maxResistance = 8.9 }
                Button("Heavy (9+)") { filter.minResistance = 9; filter.maxResistance = nil }
            } label: {
                filterChipLabel(title: "Resistance", value: resistanceLabel)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Power range
            Menu {
                Button("Any Power") { filter.minPower = nil; filter.maxPower = nil }
                Divider()
                Button("< 80 W") { filter.minPower = nil; filter.maxPower = 80 }
                Button("80–120 W") { filter.minPower = 80; filter.maxPower = 120 }
                Button("120–160 W") { filter.minPower = 120; filter.maxPower = 160 }
                Button("160+ W") { filter.minPower = 160; filter.maxPower = nil }
            } label: {
                filterChipLabel(title: "Power", value: powerLabel)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Duration range
            Menu {
                Button("Any Duration") { filter.minDurationMinutes = nil; filter.maxDurationMinutes = nil }
                Divider()
                Button("15–30 min") { filter.minDurationMinutes = 15; filter.maxDurationMinutes = 30 }
                Button("30–60 min") { filter.minDurationMinutes = 30; filter.maxDurationMinutes = 60 }
                Button("60+ min") { filter.minDurationMinutes = 60; filter.maxDurationMinutes = nil }
            } label: {
                filterChipLabel(title: "Duration", value: durationLabel)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Minimum HR quality
            Menu {
                Button("Any HR Quality") { filter.minHRCoveragePercent = nil }
                Divider()
                Button("HR Coverage ≥ 60%") { filter.minHRCoveragePercent = 60 }
                Button("HR Coverage ≥ 80%") { filter.minHRCoveragePercent = 80 }
            } label: {
                filterChipLabel(
                    title: "HR Quality",
                    value: filter.minHRCoveragePercent.map { "≥ \(Int($0))%" } ?? "Any"
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Spacer(minLength: 0)
        }
    }

    private var deltasStrip: some View {
        HStack(spacing: 10) {
            ForEach(deltas) { item in
                let deltaColor = item.isImprovement ? AppTheme.Accent.emerald : AppTheme.Accent.amber
                let sign = item.delta >= 0 ? "+" : ""
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.label.uppercased())
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(sign)\(MetricFormatter.number(item.delta, places: item.fractionDigits))")
                            .font(.callout.weight(.bold))
                            .foregroundStyle(deltaColor)
                            .monospacedDigit()
                        Text(item.unit)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Text(
                        "\(MetricFormatter.number(item.earlierValue, places: item.fractionDigits)) → \(MetricFormatter.number(item.recentValue, places: item.fractionDigits))"
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(deltaColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private var comparisonTable: some View {
        VStack(spacing: 4) {
            HStack {
                Text("Date").frame(width: 112, alignment: .leading)
                Text("Duration").frame(width: 68, alignment: .trailing)
                Text("Power").frame(width: 64, alignment: .trailing)
                Text("Avg HR").frame(width: 66, alignment: .trailing)
                Text("P / HR").frame(width: 72, alignment: .trailing)
                Text("Drift").frame(width: 64, alignment: .trailing)
                Text("HRR60").frame(width: 62, alignment: .trailing)
                Text("HR Cov").frame(width: 58, alignment: .trailing)
                Spacer()
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.bottom, 2)

            Divider().opacity(0.5)

            ForEach(matchedRides.reversed().prefix(12)) { ride in
                Button {
                    onSelectRide(ride)
                } label: {
                    HStack {
                        Text(ride.date.formatted(date: .abbreviated, time: .shortened))
                            .frame(width: 112, alignment: .leading)
                            .lineLimit(1)
                        Text(MetricFormatter.duration(ride.seconds))
                            .frame(width: 68, alignment: .trailing)
                        Text(ride.averagePower.map { "\($0) W" } ?? "—")
                            .foregroundStyle(AppTheme.Accent.amber)
                            .frame(width: 64, alignment: .trailing)
                        Text(ride.averageHeartRate.map { "\($0) bpm" } ?? "—")
                            .foregroundStyle(AppTheme.Accent.crimson)
                            .frame(width: 66, alignment: .trailing)
                        Text(ride.powerToHRRatio.map { String(format: "%.2f", $0) } ?? "—")
                            .foregroundStyle(AppTheme.Accent.teal)
                            .frame(width: 72, alignment: .trailing)
                        Text(ride.aerobicDecouplingPercent.map { String(format: "%.1f%%", $0) } ?? "—")
                            .frame(width: 64, alignment: .trailing)
                        Text(ride.hrr60.map { "−\($0)" } ?? "—")
                            .frame(width: 62, alignment: .trailing)
                        Text(ride.hrCoveragePercent.map { "\(Int($0.rounded()))%" } ?? "—")
                            .foregroundStyle(.secondary)
                            .frame(width: 58, alignment: .trailing)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .font(.caption)
                    .monospacedDigit()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func filterChipLabel(title: String, value: String) -> some View {
        HStack(spacing: 4) {
            Text("\(title):")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold))
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.05), in: Capsule())
    }

    private var resistanceLabel: String {
        switch (filter.minResistance, filter.maxResistance) {
        case (nil, nil): "Any"
        case (let lo?, let hi?): "\(Int(lo))–\(Int(hi))"
        case (let lo?, nil): "\(Int(lo))+"
        case (nil, let hi?): "≤ \(Int(hi))"
        }
    }

    private var powerLabel: String {
        switch (filter.minPower, filter.maxPower) {
        case (nil, nil): "Any"
        case (let lo?, let hi?): "\(lo)–\(hi) W"
        case (let lo?, nil): "\(lo)+ W"
        case (nil, let hi?): "< \(hi) W"
        }
    }

    private var durationLabel: String {
        switch (filter.minDurationMinutes, filter.maxDurationMinutes) {
        case (nil, nil): "Any"
        case (let lo?, let hi?): "\(lo)–\(hi)m"
        case (let lo?, nil): "\(lo)+m"
        case (nil, let hi?): "≤ \(hi)m"
        }
    }
}
