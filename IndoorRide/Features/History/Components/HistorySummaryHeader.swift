import SwiftUI

struct HistorySummaryHeader: View {
    let totalMeters: Int
    let streak: RideStreak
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
                title: "Day Streak",
                value: "\(streak.current)",
                unit: streak.current == 1 ? "day" : "days",
                icon: "flame.fill",
                accent: streak.current > 0 ? AppTheme.Accent.coral : AppTheme.Accent.sky,
                subtitle: streakSubtitle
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

    private var streakSubtitle: String? {
        guard streak.longest > 0 else { return nil }
        return "Best \(streak.longest) \(streak.longest == 1 ? "day" : "days")"
    }
}
