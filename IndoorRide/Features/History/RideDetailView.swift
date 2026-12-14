import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct RideDetailView: View {
    let ride: Ride
    @Bindable var preferences: AppPreferences
    let loadTrack: () -> RideTrack?
    let onLoadHeartRate: () async throws -> HeartRateEnrichmentOutcome
    let onRecomputeFromLocalCache: () async -> HeartRateEnrichmentOutcome?
    let healthSync: HealthSyncService
    let onExportToHealth: () throws -> Void
    let onExportAnalytics: () -> Void
    let onOpenHealthSync: () -> Void
    let onDelete: () -> Void

    @State private var track: RideTrack?
    @State private var summary: RidePerformanceSummary?
    @State private var isLoadingHeartRate = false
    @State private var confirmDelete = false
    @State private var statusBanner: String?
    @State private var errorBanner: String?

    private var points: [RideTrackPoint] {
        track?.points ?? []
    }

    private var resolvedSummary: RidePerformanceSummary {
        summary ?? RidePerformanceAnalyzer.analyze(
            ride: ride,
            points: points,
            rawHeartRateSamples: track?.rawHeartRateSamples,
            lastSyncedAt: track?.heartRateSyncedAt ?? ride.hrSyncedAt,
            heartRateProfile: preferences.heartRateProfile
        )
    }

    private let metricColumns = [
        GridItem(.adaptive(minimum: 185, maximum: 280), spacing: AppTheme.Spacing.grid)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.section) {
                heroCard

                if let errorBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(AppTheme.Accent.coral)
                        Text(errorBanner)
                            .font(.callout)
                            .foregroundStyle(AppTheme.Accent.coral)
                        Spacer()
                        Button("Dismiss") { self.errorBanner = nil }
                            .buttonStyle(.borderless)
                            .font(.caption)
                    }
                    .padding(12)
                    .background(AppTheme.Accent.coral.opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                if points.count >= 2 {
                    RidePerformanceChart(
                        points: points,
                        hasHeartRate: resolvedSummary.hasHeartRate,
                        maxHRGapSeconds: preferences.heartRateProfile.clampedMaxInterpolationGapSeconds,
                        hrZones: preferences.heartRateProfile.resolvedZones(asOf: ride.date),
                        smoothingEnabled: $preferences.chartSmoothingEnabled,
                        showHRZones: $preferences.chartShowHRZones
                    )
                } else {
                    noTrackNotice
                }

                breakdownGrid

                if let cardio = resolvedSummary.cardiovascular, resolvedSummary.hasHeartRate {
                    CardiovascularPerformanceCard(summary: cardio)
                }

                if let cardio = resolvedSummary.cardiovascular, !cardio.heartRateZones.isEmpty {
                    HeartRateZonesCard(
                        zones: cardio.heartRateZones,
                        resolvedMaxHR: cardio.resolvedMaxHR,
                        zoneMethod: cardio.zoneMethod
                    )
                }

                if !resolvedSummary.powerZones.isEmpty || !resolvedSummary.bestEfforts.isEmpty {
                    HStack(alignment: .top, spacing: AppTheme.Spacing.section) {
                        if !resolvedSummary.powerZones.isEmpty {
                            powerZonesCard
                        }
                        if !resolvedSummary.bestEfforts.isEmpty {
                            bestEffortsCard
                                .frame(maxWidth: 260)
                        }
                    }
                }
            }
            .padding(AppTheme.Spacing.pagePadding)
        }
        .background(AppTheme.canvasBackground)
        .navigationTitle(ride.date.formatted(date: .abbreviated, time: .shortened))
        .task(id: ride.id) {
            await loadAndAnalyzeTrack()
        }
        .onChange(of: preferences.heartRateProfile) { _, _ in
            Task { @MainActor in
                if let outcome = await onRecomputeFromLocalCache() {
                    track = outcome.track
                    summary = outcome.summary
                } else {
                    await loadAndAnalyzeTrack()
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                loadHeartRateToolbarButton
                healthSyncToolbarButton

                Menu {
                    Button {
                        onExportAnalytics()
                    } label: {
                        Label("Export Analytics Data…", systemImage: "chart.bar.doc.horizontal")
                    }

                    Divider()

                    Button {
                        exportFIT()
                    } label: {
                        Label("Export FIT…", systemImage: "figure.indoor.cycle")
                    }

                    Button {
                        exportTCX()
                    } label: {
                        Label("Export TCX…", systemImage: "doc.badge.arrow.up")
                    }

                    if !points.isEmpty {
                        Button {
                            exportCSV()
                        } label: {
                            Label("Export CSV…", systemImage: "tablecells")
                        }
                    }
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }

                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
        .confirmationDialog("Delete this workout?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive, action: onDelete)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This workout and its saved telemetry chart will be permanently removed.")
        }
    }

    private var loadHeartRateToolbarButton: some View {
        Button {
            triggerHeartRateImport()
        } label: {
            if isLoadingHeartRate {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading HR…")
                }
            } else {
                Label(
                    resolvedSummary.hasHeartRate ? "Refresh HR" : "Load HR",
                    systemImage: "heart.fill"
                )
            }
        }
        .disabled(isLoadingHeartRate || points.isEmpty)
        .help("Fetch heart rate samples from your Heart Rate API and overlay on the chart")
    }

    private var healthSyncToolbarButton: some View {
        Button {
            if healthSync.isConfigured {
                triggerHealthExport()
            } else {
                onOpenHealthSync()
            }
        } label: {
            Label(
                ride.needsFITReexportAfterHR ? "Re-export .FIT" : "Export .FIT",
                systemImage: ride.needsFITReexportAfterHR ? "arrow.triangle.2.circlepath" : "square.and.arrow.up"
            )
        }
        .help(
            ride.needsFITReexportAfterHR
                ? "New heart rate data was synced since last export — click to update the .FIT file"
                : "Export workout as .FIT"
        )
    }

    private var heroCard: some View {
        let distance = MetricFormatter.adaptiveDistance(meters: ride.meters)
        return SurfaceCard(cornerRadius: AppTheme.Radius.hero, padding: 22, tint: AppTheme.Accent.emerald) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Text(ride.date.formatted(date: .complete, time: .shortened))
                        .font(.headline)

                    HStack(spacing: 4) {
                        IndoorTrainerIcon(lineWidth: 1.4)
                            .frame(width: 13, height: 13)
                        Text(ride.device)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: Capsule())

                    if ride.wasPassive == true {
                        Text("Passive")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.Accent.sky)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(AppTheme.Accent.sky.opacity(0.13), in: Capsule())
                    }

                    if ride.healthExported == true {
                        Label(".FIT", systemImage: "checkmark.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.Accent.emerald)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(AppTheme.Accent.emerald.opacity(0.12), in: Capsule())
                    }

                    Spacer()

                    if let statusBanner {
                        Text(statusBanner)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppTheme.Accent.emerald)
                    }
                }

                HStack(spacing: 28) {
                    heroStat(
                        label: "DISTANCE",
                        value: distance.value,
                        unit: distance.unit,
                        accent: AppTheme.Accent.emerald
                    )
                    heroDivider
                    heroStat(
                        label: "ACTIVE TIME",
                        value: MetricFormatter.duration(ride.seconds),
                        unit: "",
                        accent: AppTheme.Accent.indigo
                    )
                    heroDivider
                    heroStat(
                        label: "AVG SPEED",
                        value: MetricFormatter.number(ride.averageSpeedKmh, places: 1),
                        unit: "km/h",
                        accent: AppTheme.Accent.sky
                    )
                    heroDivider
                    heroStat(
                        label: "ENERGY",
                        value: MetricFormatter.integer(ride.calories),
                        unit: ride.calories == nil ? "" : "kcal",
                        accent: AppTheme.Accent.coral
                    )
                    Spacer()
                }
            }
        }
    }

    private var heroDivider: some View {
        Divider()
            .frame(height: 44)
            .opacity(0.55)
    }

    private func heroStat(label: String, value: String, unit: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 10, weight: .bold))
                .tracking(1.1)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value)
                    .font(.system(size: 32, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                if !unit.isEmpty {
                    Text(unit)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(accent)
                }
            }
        }
    }

    private var breakdownGrid: some View {
        LazyVGrid(columns: metricColumns, spacing: AppTheme.Spacing.grid) {
            MetricTile(
                title: "Avg Power",
                value: MetricFormatter.integer(ride.averagePower),
                unit: ride.averagePower == nil ? "" : "W",
                icon: "bolt.fill",
                accent: AppTheme.Accent.amber,
                subtitle: ride.peakPower.map { "Peak \($0) W" }
            )

            MetricTile(
                title: "Peak Speed",
                value: MetricFormatter.number(ride.peakSpeed, places: 1),
                unit: ride.peakSpeed == nil ? "" : "km/h",
                icon: "speedometer",
                accent: AppTheme.Accent.sky,
                subtitle: ride.averageSpeedKmh.map { "Avg \(MetricFormatter.number($0, places: 1))" }
            )

            MetricTile(
                title: "Avg Cadence",
                value: MetricFormatter.number(ride.averageCadence),
                unit: ride.averageCadence == nil ? "" : "rpm",
                icon: "metronome.fill",
                accent: AppTheme.Accent.teal
            )

            MetricTile(
                title: "Resistance",
                value: MetricFormatter.number(resolvedSummary.averageResistance, places: 1),
                unit: resolvedSummary.averageResistance == nil ? "" : "lvl",
                icon: "dial.medium.fill",
                accent: AppTheme.Accent.violet,
                subtitle: resolvedSummary.maxResistance.map { "Max \($0)" }
            )

            MetricTile(
                title: "Total Work",
                value: MetricFormatter.number(resolvedSummary.mechanicalWorkKJ, places: 1),
                unit: resolvedSummary.mechanicalWorkKJ == nil ? "" : "kJ",
                icon: "flame.fill",
                accent: AppTheme.Accent.coral
            )

            if resolvedSummary.hasHeartRate {
                MetricTile(
                    title: "Avg Heart Rate",
                    value: MetricFormatter.integer(resolvedSummary.averageHeartRate),
                    unit: "bpm",
                    icon: "heart.fill",
                    accent: AppTheme.Accent.crimson,
                    subtitle: resolvedSummary.maxHeartRate.map { "Max \($0)" }
                )
            }
        }
    }

    private var powerZonesCard: some View {
        SurfaceCard(cornerRadius: AppTheme.Radius.card, padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                Label("Power Intensity Zones", systemImage: "chart.bar.xaxis")
                    .font(.subheadline.weight(.semibold))

                VStack(spacing: 10) {
                    ForEach(resolvedSummary.powerZones) { zone in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(zone.name)
                                    .font(.caption.weight(.semibold))
                                Text(zone.rangeLabel)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 82, alignment: .leading)

                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(zoneColor(zone.id).opacity(0.14))
                                    Capsule()
                                        .fill(zoneColor(zone.id))
                                        .frame(width: zone.share > 0 ? max(8, proxy.size.width * zone.share) : 0)
                                }
                            }
                            .frame(height: 10)

                            Text("\(MetricFormatter.duration(zone.seconds)) · \(Int((zone.share * 100).rounded()))%")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .frame(width: 86, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    private var bestEffortsCard: some View {
        SurfaceCard(cornerRadius: AppTheme.Radius.card, padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                Label("Peak Efforts", systemImage: "trophy.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                VStack(spacing: 10) {
                    ForEach(resolvedSummary.bestEfforts) { effort in
                        HStack {
                            Text(effort.label)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                Text("\(effort.averagePower)")
                                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                Text("W")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.Accent.amber)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
        }
    }

    private var noTrackNotice: some View {
        SurfaceCard(padding: 28) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(AppTheme.Accent.sky.opacity(0.12))
                        .frame(width: 40, height: 40)
                    Image(systemName: "chart.xyaxis.line")
                        .font(.title3)
                        .foregroundStyle(AppTheme.Accent.sky)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("No timeline samples saved for this ride")
                        .font(.headline)
                    Text("This workout was recorded before detailed timeline tracking was enabled. New workouts automatically record power, speed, cadence, and resistance graphs.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }
        }
    }

    private func zoneColor(_ zoneID: Int) -> Color {
        switch zoneID {
        case 1: AppTheme.Accent.sky
        case 2: AppTheme.Accent.emerald
        case 3: AppTheme.Accent.amber
        case 4: AppTheme.Accent.coral
        default: AppTheme.Accent.violet
        }
    }

    private func loadAndAnalyzeTrack() async {
        let loadedTrack = loadTrack()
        track = loadedTrack
        let profile = preferences.heartRateProfile
        let currentRide = ride
        let analyzed = await Task.detached(priority: .userInitiated) {
            RidePerformanceAnalyzer.analyze(
                ride: currentRide,
                points: loadedTrack?.points ?? [],
                rawHeartRateSamples: loadedTrack?.rawHeartRateSamples,
                lastSyncedAt: loadedTrack?.heartRateSyncedAt ?? currentRide.hrSyncedAt,
                heartRateProfile: profile
            )
        }.value
        summary = analyzed
    }

    private func triggerHeartRateImport() {
        guard !isLoadingHeartRate else { return }
        errorBanner = nil
        isLoadingHeartRate = true
        Task { @MainActor in
            defer { isLoadingHeartRate = false }
            do {
                let outcome = try await onLoadHeartRate()
                track = outcome.track
                summary = outcome.summary
                if let avgHR = outcome.summary.averageHeartRate {
                    showTransientStatus("Loaded HR (\(outcome.sampleCount) pts · avg \(avgHR) bpm)")
                } else {
                    showTransientStatus("Loaded HR (\(outcome.sampleCount) pts)")
                }
            } catch {
                errorBanner = error.localizedDescription
            }
        }
    }

    private func triggerHealthExport() {
        errorBanner = nil
        do {
            try onExportToHealth()
            showTransientStatus(".FIT exported")
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    private func exportFIT() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "fit") ?? .data]
        panel.nameFieldStringValue = FITExporter.filename(for: ride)

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let fitData = FITExporter.export(
            ride: ride,
            points: points,
            rawHeartRateSamples: track?.rawHeartRateSamples,
            maxInterpolationGapSeconds: preferences.heartRateProfile.clampedMaxInterpolationGapSeconds
        )
        do {
            try fitData.write(to: url, options: .atomic)
            showTransientStatus("FIT exported")
        } catch {
            errorBanner = "FIT export failed: \(error.localizedDescription)"
        }
    }

    private func exportTCX() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "tcx") ?? .xml]
        let stamp = ride.date.formatted(.iso8601.year().month().day().dateSeparator(.dash))
        panel.nameFieldStringValue = "IndoorRide-\(stamp).tcx"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let tcx = TCXExporter.export(ride: ride, points: points)
        do {
            try tcx.write(to: url, atomically: true, encoding: .utf8)
            showTransientStatus("TCX exported")
        } catch {
            errorBanner = "TCX export failed: \(error.localizedDescription)"
        }
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        let stamp = ride.date.formatted(.iso8601.year().month().day().dateSeparator(.dash))
        panel.nameFieldStringValue = "IndoorRide-\(stamp).csv"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let csv = RidePerformanceAnalyzer.exportCSV(ride: ride, points: points)
        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
            showTransientStatus("CSV exported")
        } catch {
            errorBanner = "CSV export failed: \(error.localizedDescription)"
        }
    }

    private func showTransientStatus(_ message: String) {
        statusBanner = message
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.4))
            if statusBanner == message {
                statusBanner = nil
            }
        }
    }
}
