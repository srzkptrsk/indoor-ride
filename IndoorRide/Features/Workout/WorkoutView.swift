import SwiftUI

private struct WorkoutContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct WorkoutView: View {
    @Bindable var viewModel: WorkoutViewModel
    let onOpenDevices: () -> Void
    var onContentHeightChange: ((CGFloat) -> Void)? = nil

    @State private var confirmReset = false

    private let metricColumns = [
        GridItem(.adaptive(minimum: 205, maximum: 320), spacing: AppTheme.Spacing.grid)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.section) {
                HeroTelemetryCard(
                    isConnected: viewModel.isConnected,
                    isRecording: viewModel.isRecording,
                    isPaused: viewModel.isPaused,
                    isPassiveSession: viewModel.isPassiveSession,
                    isPassiveModeIdle: viewModel.isPassiveModeIdle,
                    idleFinishRemainingSeconds: viewModel.idleFinishRemainingSeconds,
                    isStale: viewModel.isStale,
                    distanceMeters: viewModel.displayedDistanceMeters,
                    durationSeconds: viewModel.displayedDurationSeconds,
                    averageSpeedKmh: viewModel.sessionAverageSpeedKmh,
                    peakPower: viewModel.peakPower
                )

                telemetryGrid
                    .opacity(viewModel.isStale && viewModel.isConnected ? 0.62 : 1)
                    .animation(.easeInOut(duration: 0.25), value: viewModel.isStale)

                LiveTelemetryChart(
                    samples: viewModel.samples,
                    isStale: viewModel.isStale,
                    selectedSeries: Binding(
                        get: { LiveTelemetryChart.MetricSeries(rawValue: viewModel.selectedTelemetrySeriesRaw) ?? .power },
                        set: { viewModel.selectedTelemetrySeriesRaw = $0.rawValue }
                    )
                )

                WorkoutControlDock(
                    isConnected: viewModel.isConnected,
                    isRecording: viewModel.isRecording,
                    isBusy: viewModel.isBusy,
                    canStart: viewModel.canStart,
                    canStartFresh: viewModel.canStartFresh,
                    passiveMode: $viewModel.passiveMode,
                    autoPause: $viewModel.autoPauseEnabled,
                    statusMessage: viewModel.displayedStatusMessage,
                    storageError: viewModel.storageError,
                    onStart: { viewModel.startWorkout() },
                    onRequestFreshStart: { confirmReset = true },
                    onFinish: { viewModel.finishWorkout() },
                    onFinishLocally: { viewModel.finishLocallyOnly() },
                    onOpenDevices: onOpenDevices
                )
            }
            .padding(AppTheme.Spacing.pagePadding)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .preference(key: WorkoutContentHeightKey.self, value: proxy.size.height)
                }
            }
        }
        .onPreferenceChange(WorkoutContentHeightKey.self) { height in
            onContentHeightChange?(height)
        }
        .background(AppTheme.canvasBackground)
        .confirmationDialog("Reset the trainer workout counter?", isPresented: $confirmReset) {
            Button("Reset and Start", role: .destructive) {
                viewModel.startFreshWorkout()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This stops and resets the current workout on the trainer before starting a new one.")
        }
    }

    private var telemetryGrid: some View {
        LazyVGrid(columns: metricColumns, spacing: AppTheme.Spacing.grid) {
            MetricTile(
                title: "Speed",
                value: MetricFormatter.number(viewModel.currentSpeedKmh, places: 1),
                unit: "km/h",
                icon: "speedometer",
                accent: AppTheme.Accent.sky,
                subtitle: viewModel.sessionAverageSpeedKmh.map { "Avg \(MetricFormatter.number($0, places: 1))" }
            )

            MetricTile(
                title: "Cadence",
                value: MetricFormatter.number(viewModel.metrics.cadence),
                unit: "rpm",
                icon: "metronome.fill",
                accent: AppTheme.Accent.teal,
                subtitle: cadenceSubtitle
            )

            MetricTile(
                title: "Power",
                value: MetricFormatter.integer(viewModel.metrics.power),
                unit: "W",
                icon: "bolt.fill",
                accent: AppTheme.Accent.amber,
                subtitle: powerSubtitle
            )

            MetricTile(
                title: "Resistance",
                value: MetricFormatter.integer(viewModel.metrics.resistance),
                unit: "lvl",
                icon: "dial.medium.fill",
                accent: AppTheme.Accent.violet,
                progress: resistanceProgress
            )

            MetricTile(
                title: "Energy",
                value: MetricFormatter.integer(viewModel.displayedCalories),
                unit: "kcal",
                icon: "flame.fill",
                accent: AppTheme.Accent.coral,
                subtitle: viewModel.displayedCaloriesPerHour.map { "\($0)/hr" }
            )

            if let heartRate = viewModel.metrics.heartRate, heartRate > 0 {
                MetricTile(
                    title: "Heart Rate",
                    value: "\(heartRate)",
                    unit: "bpm",
                    icon: "heart.fill",
                    accent: AppTheme.Accent.crimson
                )
            } else {
                MetricTile(
                    title: "Avg Power",
                    value: MetricFormatter.integer(viewModel.liveAveragePower ?? viewModel.metrics.averagePower),
                    unit: "W",
                    icon: "chart.line.uptrend.xyaxis",
                    accent: AppTheme.Accent.indigo,
                    subtitle: viewModel.isRecording ? "Session" : "Trainer"
                )
            }
        }
    }

    private var cadenceSubtitle: String? {
        if let avg = viewModel.liveAverageCadence ?? viewModel.metrics.averageCadence {
            return "Avg \(MetricFormatter.number(avg))"
        }
        return nil
    }

    private var powerSubtitle: String? {
        if let peak = viewModel.peakPower {
            return "Peak \(peak) W"
        }
        if let avg = viewModel.metrics.averagePower {
            return "Avg \(avg) W"
        }
        return nil
    }

    private var resistanceProgress: Double? {
        guard let level = viewModel.metrics.resistance else { return nil }
        // Normalize typical 0...32 magnetic resistance levels cleanly for a visual bar.
        return min(max(Double(level) / 32.0, 0), 1)
    }
}
