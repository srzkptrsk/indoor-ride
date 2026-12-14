import SwiftUI
import Charts

struct ProgressDashboardView: View {
    @Bindable var viewModel: HistoryViewModel
    let onSelectRide: (Ride) -> Void

    @State private var periodPreset: ProgressPeriodPreset = .last30Days
    @State private var customStartDate: Date = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
    @State private var customEndDate: Date = Date()
    @State private var selectedMetric: ProgressTrendMetric = .powerToHR
    @State private var comparableFilter = ComparableWorkoutFilter()
    @State private var aggregatedHRZones: [HeartRateZoneBucket] = []

    private var periodRides: [Ride] {
        FitnessProgressAnalyzer.filterRides(
            viewModel.rides,
            preset: periodPreset,
            customStart: customStartDate,
            customEnd: customEndDate
        )
    }

    private var periodSummary: ProgressPeriodSummary {
        FitnessProgressAnalyzer.summarize(rides: periodRides)
    }

    private var trendPoints: [ProgressTrendPoint] {
        FitnessProgressAnalyzer.trendPoints(for: periodRides, metric: selectedMetric)
    }

    private let kpiColumns = [
        GridItem(.adaptive(minimum: 165, maximum: 240), spacing: AppTheme.Spacing.grid)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.section) {
                periodControlsBar

                if periodRides.isEmpty {
                    emptyPeriodNotice
                } else {
                    kpiGrid
                    trendChartCard

                    if !aggregatedHRZones.isEmpty {
                        HeartRateZonesCard(
                            zones: aggregatedHRZones,
                            resolvedMaxHR: viewModel.preferences.heartRateProfile.resolvedMaxHR(),
                            zoneMethod: viewModel.preferences.heartRateProfile.zoneMethod
                        )
                    }

                    ComparableWorkoutsSection(
                        allPeriodRides: periodRides,
                        filter: $comparableFilter,
                        onSelectRide: onSelectRide
                    )
                }
            }
            .padding(AppTheme.Spacing.pagePadding)
        }
        .background(AppTheme.canvasBackground)
        .task(id: zoneAggregationTaskKey) {
            await recomputeAggregatedHRZones()
        }
    }

    private var zoneAggregationTaskKey: String {
        let ids = periodRides.map(\.id.uuidString).joined(separator: ",")
        return "\(ids)|\(viewModel.preferences.heartRateProfile.resolvedMaxHR().bpm)|\(viewModel.preferences.heartRateProfile.zoneMethod.rawValue)"
    }

    private var periodControlsBar: some View {
        HStack(spacing: 12) {
            Picker("Period", selection: $periodPreset) {
                ForEach(ProgressPeriodPreset.allCases) { preset in
                    Text(preset.rawValue).tag(preset)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 320)

            if periodPreset == .custom {
                DatePicker("From", selection: $customStartDate, displayedComponents: .date)
                    .labelsHidden()
                Text("to")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                DatePicker("To", selection: $customEndDate, displayedComponents: .date)
                    .labelsHidden()
            }

            Spacer()

            Text("\(periodRides.count) \(periodRides.count == 1 ? "workout" : "workouts")")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private var kpiGrid: some View {
        let distance = MetricFormatter.adaptiveDistance(meters: periodSummary.totalMeters)
        return LazyVGrid(columns: kpiColumns, spacing: AppTheme.Spacing.grid) {
            MetricTile(
                title: "Duration",
                value: MetricFormatter.humanDuration(periodSummary.totalSeconds),
                icon: "clock.fill",
                accent: AppTheme.Accent.indigo,
                subtitle: "\(periodRides.count) rides"
            )

            MetricTile(
                title: "Distance",
                value: distance.value,
                unit: distance.unit,
                icon: "road.lanes",
                accent: AppTheme.Accent.emerald
            )

            MetricTile(
                title: "Power-to-HR",
                value: periodSummary.averagePowerToHR.map { String(format: "%.2f", $0) } ?? "—",
                unit: periodSummary.averagePowerToHR == nil ? "" : "W/bpm",
                icon: "waveform.path.ecg",
                accent: AppTheme.Accent.teal,
                subtitle: periodSummary.averagePower.map { "Avg \(Int($0.rounded())) W" }
            )

            MetricTile(
                title: "Avg Heart Rate",
                value: periodSummary.averageHeartRate.map { "\(Int($0.rounded()))" } ?? "—",
                unit: periodSummary.averageHeartRate == nil ? "" : "bpm",
                icon: "heart.fill",
                accent: AppTheme.Accent.crimson,
                subtitle: periodSummary.maxHeartRate.map { "Max \($0) bpm" }
            )

            MetricTile(
                title: "Work & Energy",
                value: periodSummary.totalMechanicalWorkKJ > 0
                    ? MetricFormatter.number(periodSummary.totalMechanicalWorkKJ, places: 0)
                    : "—",
                unit: periodSummary.totalMechanicalWorkKJ > 0 ? "kJ" : "",
                icon: "flame.fill",
                accent: AppTheme.Accent.coral,
                subtitle: periodSummary.totalCalories > 0 ? "\(periodSummary.totalCalories) kcal" : nil
            )

            MetricTile(
                title: "Avg HRR 60s",
                value: periodSummary.averageHRR60.map { "−\(Int($0.rounded()))" } ?? "—",
                unit: periodSummary.averageHRR60 == nil ? "" : "bpm",
                icon: "heart.circle.fill",
                accent: AppTheme.Accent.crimson,
                subtitle: periodSummary.averageDecoupling.map { "Drift \(String(format: "%.1f", $0))%" }
            )
        }
    }

    private var trendChartCard: some View {
        let color = metricColor(selectedMetric)
        return SurfaceCard(cornerRadius: AppTheme.Radius.card, padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Label("Historical Trend", systemImage: "chart.xyaxis.line")
                        .font(.subheadline.weight(.semibold))

                    Spacer()

                    Picker("Metric", selection: $selectedMetric) {
                        ForEach(ProgressTrendMetric.allCases) { metric in
                            Text(metric.rawValue).tag(metric)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: 180)
                }

                if trendPoints.count >= 2 {
                    Chart(trendPoints) { point in
                        AreaMark(
                            x: .value("Date", point.date),
                            y: .value(selectedMetric.rawValue, point.value)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [color.opacity(0.22), color.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        LineMark(
                            x: .value("Date", point.date),
                            y: .value(selectedMetric.rawValue, point.value)
                        )
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(color)

                        PointMark(
                            x: .value("Date", point.date),
                            y: .value(selectedMetric.rawValue, point.value)
                        )
                        .symbolSize(34)
                        .foregroundStyle(color)
                    }
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 6)) { value in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                                .foregroundStyle(Color.primary.opacity(0.08))
                            AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                                .font(.caption2)
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                                .foregroundStyle(Color.primary.opacity(0.1))
                            AxisValueLabel {
                                if let num = value.as(Double.self) {
                                    Text("\(MetricFormatter.number(num, places: selectedMetric.fractionDigits)) \(selectedMetric.unit)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            }
                        }
                    }
                    .frame(height: 210)
                } else {
                    Text("Not enough workouts with \(selectedMetric.rawValue) data in this period to plot a trend.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 110, alignment: .center)
                }
            }
        }
    }

    private var emptyPeriodNotice: some View {
        SurfaceCard(padding: 36) {
            VStack(spacing: 8) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Text("No workouts in this period")
                    .font(.headline)
                Text("Try expanding the date range or record a new workout.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func metricColor(_ metric: ProgressTrendMetric) -> Color {
        switch metric {
        case .powerToHR: AppTheme.Accent.teal
        case .averagePower: AppTheme.Accent.amber
        case .averageHeartRate, .maxHeartRate, .hrr60, .hrr120: AppTheme.Accent.crimson
        case .aerobicDecoupling, .mechanicalWork, .calories: AppTheme.Accent.coral
        case .averageCadence: AppTheme.Accent.teal
        case .duration: AppTheme.Accent.indigo
        case .distance: AppTheme.Accent.emerald
        }
    }

    private func recomputeAggregatedHRZones() async {
        let ridesSnapshot = periodRides
        let profile = viewModel.preferences.heartRateProfile
        var tracksMap: [UUID: RideTrack] = [:]
        for ride in ridesSnapshot where ride.hasTrack == true && ride.hasHeartRateData {
            if let track = viewModel.loadTrack(for: ride) {
                tracksMap[ride.id] = track
            }
        }
        let tracksSnapshot = tracksMap
        let buckets = await Task.detached(priority: .utility) {
            FitnessProgressAnalyzer.aggregateHeartRateZones(
                rides: ridesSnapshot,
                tracksByRideID: tracksSnapshot,
                profile: profile
            )
        }.value
        aggregatedHRZones = buckets
    }
}
