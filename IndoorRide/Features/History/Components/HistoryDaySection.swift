import SwiftUI

struct HistoryDaySection: View {
    let group: HistoryDayGroup
    let emojiConfig: CalendarEmojiConfig
    var liveRideID: UUID? = nil
    let isExpanded: Bool
    let onToggleExpanded: () -> Void
    let onSelectRide: (Ride) -> Void
    let onDeleteRide: (Ride) -> Void

    @State private var isHoveringHeader = false

    private var dayEmoji: String? {
        emojiConfig.resolve(meters: group.totalMeters).emoji
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            dayHeader

            if isExpanded {
                VStack(spacing: 8) {
                    ForEach(group.rides) { ride in
                        RideRowCard(
                            ride: ride,
                            compactDate: true,
                            isLive: ride.id == liveRideID,
                            onSelect: { onSelectRide(ride) },
                            onDelete: { onDeleteRide(ride) }
                        )
                    }
                }
                .padding(.leading, 12)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var dayHeader: some View {
        let totalDistance = MetricFormatter.adaptiveDistance(meters: group.totalMeters)
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                onToggleExpanded()
            }
        } label: {
            SurfaceCard(
                cornerRadius: 14,
                padding: 14,
                tint: AppTheme.Accent.emerald,
                tintOpacity: isHoveringHeader ? 0.16 : 0.10
            ) {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(AppTheme.Accent.emerald.opacity(0.16))
                            .frame(width: 40, height: 40)
                        VStack(spacing: 0) {
                            Text(group.day.formatted(.dateTime.month(.abbreviated)).uppercased())
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(AppTheme.Accent.emerald)
                            Text(group.day.formatted(.dateTime.day()))
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.primary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            Text(group.title())
                                .font(.headline.weight(.bold))
                                .foregroundStyle(.primary)

                            if let dayEmoji {
                                Text(dayEmoji)
                                    .font(.system(size: 14))
                            }

                            Text(group.workoutCount == 1 ? "1 ride" : "\(group.workoutCount) rides")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.07), in: Capsule())
                        }

                        HStack(spacing: 12) {
                            Label(MetricFormatter.humanDuration(group.totalSeconds), systemImage: "timer")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()

                            if let peakPower = group.peakPower {
                                Label("Peak \(peakPower) W", systemImage: "bolt.fill")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }

                            if group.totalCalories > 0 {
                                Label("\(group.totalCalories) kcal", systemImage: "flame.fill")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    }

                    Spacer()

                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(totalDistance.value)
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.Accent.emerald)
                        Text(totalDistance.unit)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(AppTheme.Accent.emerald.opacity(0.85))
                    }

                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                        .frame(width: 20)
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHoveringHeader = hovering
            }
        }
    }
}
