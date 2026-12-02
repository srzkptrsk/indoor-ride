import SwiftUI

struct DiagnosticsView: View {
    @Bindable var viewModel: DiagnosticsViewModel

    private let summaryColumns = [
        GridItem(.adaptive(minimum: 170, maximum: 260), spacing: AppTheme.Spacing.grid)
    ]

    private let fieldColumns = [
        GridItem(.adaptive(minimum: 155, maximum: 230), spacing: 10)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.section) {
                summaryGrid
                calibrationCard
                packetInspector
                eventConsole
            }
            .padding(AppTheme.Spacing.pagePadding)
        }
        .background(AppTheme.canvasBackground)
    }

    private var calibrationCard: some View {
        SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Label("Speed & Distance Model", systemImage: "ruler")
                            .font(.subheadline.weight(.semibold))
                        Text(viewModel.speedDistanceMode.shortDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Picker("Speed & Distance Model", selection: $viewModel.speedDistanceMode) {
                        ForEach(SpeedDistanceMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 310)
                }

                if viewModel.speedDistanceMode == .powerPhysics {
                    Divider()
                        .opacity(0.6)

                    HStack(spacing: 12) {
                        Label("Rider Weight", systemImage: "figure.indoor.cycle")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)

                        Text("\(Int(viewModel.riderWeightKg.rounded())) kg")
                            .font(.callout.weight(.semibold))
                            .monospacedDigit()

                        Stepper(
                            "Rider Weight",
                            value: $viewModel.riderWeightKg,
                            in: CyclingPhysics.minRiderWeightKg...CyclingPhysics.maxRiderWeightKg,
                            step: 1
                        )
                        .labelsHidden()

                        Spacer()

                        Text("Bike: \(Int(CyclingPhysics.bikeWeightKg)) kg · Martin 1998 (CdA 0.36, η 97%)")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private var summaryGrid: some View {
        LazyVGrid(columns: summaryColumns, spacing: AppTheme.Spacing.grid) {
            MetricTile(
                title: "Packets",
                value: "\(viewModel.packetCount)",
                icon: "waveform.path",
                accent: AppTheme.Accent.sky,
                subtitle: viewModel.isTelemetryStale ? "Stale" : "Live"
            )
            MetricTile(
                title: "Trainer Distance",
                value: MetricFormatter.integer(viewModel.metrics.distanceMeters),
                unit: "m",
                icon: "ruler",
                accent: AppTheme.Accent.emerald
            )
            MetricTile(
                title: "Trainer Elapsed",
                value: MetricFormatter.integer(viewModel.metrics.elapsedSeconds),
                unit: "s",
                icon: "stopwatch",
                accent: AppTheme.Accent.indigo
            )
            MetricTile(
                title: "Control Point",
                value: viewModel.capabilities.controlReady ? "Ready" : "Off",
                icon: "slider.horizontal.3",
                accent: viewModel.capabilities.controlReady ? AppTheme.Accent.emerald : .secondary,
                subtitle: viewModel.capabilities.dataReady ? "2AD2 On" : "2AD2 Off"
            )
        }
    }

    private var packetInspector: some View {
        SurfaceCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Latest FTMS Packet (2AD2)", systemImage: "cpu")
                        .font(.subheadline.weight(.semibold))

                    Spacer()

                    if let badge = viewModel.copiedBadgeText {
                        Text(badge)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppTheme.Accent.emerald)
                            .transition(.opacity)
                    }

                    Button {
                        viewModel.copyLastPacket()
                    } label: {
                        Label("Copy Hex", systemImage: "doc.on.doc")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(viewModel.lastPacketHex == "—")
                }

                Text(viewModel.lastPacketHex)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                LazyVGrid(columns: fieldColumns, spacing: 8) {
                    parsedField("Speed", MetricFormatter.number(viewModel.metrics.speed, places: 2), "km/h")
                    parsedField("Avg Speed", MetricFormatter.number(viewModel.metrics.averageSpeed, places: 2), "km/h")
                    parsedField("Cadence", MetricFormatter.number(viewModel.metrics.cadence, places: 1), "rpm")
                    parsedField("Avg Cadence", MetricFormatter.number(viewModel.metrics.averageCadence, places: 1), "rpm")
                    parsedField("Power", MetricFormatter.integer(viewModel.metrics.power), "W")
                    parsedField("Avg Power", MetricFormatter.integer(viewModel.metrics.averagePower), "W")
                    parsedField("Resistance", MetricFormatter.integer(viewModel.metrics.resistance), "lvl")
                    parsedField("Calories", MetricFormatter.integer(viewModel.metrics.calories), "kcal")
                    parsedField("Cal / Hour", MetricFormatter.integer(viewModel.metrics.caloriesPerHour), "kcal")
                    parsedField("Heart Rate", MetricFormatter.integer(viewModel.metrics.heartRate), "bpm")
                    parsedField("MET", MetricFormatter.number(viewModel.metrics.metabolicEquivalent, places: 1), "")
                    parsedField("Remaining", MetricFormatter.integer(viewModel.metrics.remainingSeconds), "s")
                }
            }
        }
    }

    private func parsedField(_ name: String, _ value: String, _ unit: String) -> some View {
        HStack {
            Text(name)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value == "—" || unit.isEmpty ? value : "\(value) \(unit)")
                .font(.system(.caption, design: .monospaced).weight(.medium))
                .foregroundStyle(value == "—" ? .tertiary : .primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var eventConsole: some View {
        SurfaceCard(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Label("Event Log", systemImage: "terminal")
                        .font(.subheadline.weight(.semibold))

                    Text("\(viewModel.filteredEntries.count)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())

                    Spacer()

                    filterPill(title: "All", category: nil)
                    ForEach(DiagnosticCategory.allCases) { category in
                        filterPill(title: category.rawValue, category: category)
                    }

                    Divider()
                        .frame(height: 16)

                    Button {
                        viewModel.copyAllLogs()
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Copy visible logs")
                    .disabled(viewModel.filteredEntries.isEmpty)

                    Button {
                        viewModel.clearLogs()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Clear logs")
                    .disabled(viewModel.totalLogCount == 0)
                }

                Text(viewModel.statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if viewModel.filteredEntries.isEmpty {
                    Text("No diagnostic events yet.")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, minHeight: 160)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(viewModel.filteredEntries) { entry in
                                logRow(entry)
                            }
                        }
                        .padding(10)
                    }
                    .frame(minHeight: 200, maxHeight: 320)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
    }

    private func filterPill(title: String, category: DiagnosticCategory?) -> some View {
        let isSelected = viewModel.selectedCategory == category
        return Button {
            viewModel.selectedCategory = category
        } label: {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(isSelected ? .white : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    isSelected ? categoryColor(category) : Color.primary.opacity(0.05),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private func logRow(_ entry: DiagnosticEntry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(entry.timestamp.formatted(date: .omitted, time: .standard))
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.tertiary)

            Text(entry.category.rawValue)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(categoryColor(entry.category))
                .frame(width: 36, alignment: .leading)

            Text(entry.message)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func categoryColor(_ category: DiagnosticCategory?) -> Color {
        switch category {
        case .none: AppTheme.Accent.sky
        case .ble: AppTheme.Accent.indigo
        case .tx: AppTheme.Accent.sky
        case .rx: AppTheme.Accent.emerald
        case .telemetry: AppTheme.Accent.teal
        case .error: AppTheme.Accent.coral
        }
    }
}
