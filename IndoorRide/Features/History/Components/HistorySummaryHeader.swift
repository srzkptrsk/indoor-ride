import SwiftUI

struct HistorySummaryHeader: View {
    let totalMeters: Int
    let workoutCount: Int
    let activeDaysCount: Int
    let totalSeconds: Int
    let bestPeakPower: Int?

    private let columns = [
        GridItem(.adaptive(minimum: 165, maximum: 260), spacing: AppTheme.Spacing.grid)
    ]

    var body: some View {
        let totalDistance = MetricFormatter.adaptiveDistance(meters: totalMeters)
        LazyVGrid(columns: columns, spacing: AppTheme.Spacing.grid) {
            MetricTile(
                title: "Total Distance",
                value: totalDistance.value,
                unit: totalDistance.unit,
                icon: "road.lanes",
                accent: AppTheme.Accent.emerald
            )
            MetricTile(
                title: "Workouts",
                value: "\(workoutCount)",
                icon: "calendar",
                accent: AppTheme.Accent.sky,
                subtitle: activeDaysCount > 0 ? "\(activeDaysCount) \(activeDaysCount == 1 ? "day" : "days")" : nil
            )
            MetricTile(
                title: "Total Time",
                value: MetricFormatter.humanDuration(totalSeconds),
                icon: "clock.fill",
                accent: AppTheme.Accent.indigo
            )
            MetricTile(
                title: "Best Peak Power",
                value: MetricFormatter.integer(bestPeakPower),
                unit: bestPeakPower == nil ? "" : "W",
                icon: "bolt.fill",
                accent: AppTheme.Accent.amber
            )
        }
    }
}
