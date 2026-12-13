import SwiftUI

struct RideRowCard: View {
    let ride: Ride
    var compactDate: Bool = false
    var isLive: Bool = false
    let onSelect: () -> Void
    let onDelete: () -> Void

    @State private var isHovering = false

    var body: some View {
        SurfaceCard(
            cornerRadius: AppTheme.Radius.tile,
            padding: compactDate ? 13 : 16,
            tint: isLive ? AppTheme.Accent.emerald : (isHovering ? AppTheme.Accent.sky : nil)
        ) {
            HStack(spacing: 14) {
                if compactDate {
                    timeBadge
                } else {
                    dateBadge
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(
                            compactDate
                                ? ride.date.formatted(date: .omitted, time: .shortened)
                                : ride.date.formatted(date: .abbreviated, time: .shortened)
                        )
                            .font(.headline)

                        if isLive {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(AppTheme.Accent.emerald)
                                    .frame(width: 6, height: 6)
                                Text("Live")
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.Accent.emerald)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(AppTheme.Accent.emerald.opacity(0.14), in: Capsule())
                        }

                        if ride.wasPassive == true {
                            Text("Passive")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(AppTheme.Accent.sky)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(AppTheme.Accent.sky.opacity(0.12), in: Capsule())
                        }

                        if ride.hasTrack == true {
                            Image(systemName: "chart.xyaxis.line")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(AppTheme.Accent.emerald)
                                .help("Detailed telemetry chart available")
                        }

                        if ride.healthExported == true {
                            Label(".FIT", systemImage: "checkmark.circle.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(AppTheme.Accent.emerald)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(AppTheme.Accent.emerald.opacity(0.11), in: Capsule())
                        }
                    }

                    HStack(spacing: 10) {
                        HStack(spacing: 4) {
                            IndoorTrainerIcon(lineWidth: 1.35)
                                .frame(width: 13, height: 13)
                            Text(ride.device)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)

                        if let avgSpeed = ride.averageSpeedKmh {
                            metricChip(
                                icon: "speedometer",
                                text: "Avg \(MetricFormatter.number(avgSpeed, places: 1)) km/h",
                                color: AppTheme.Accent.sky
                            )
                        }

                        if let peakPower = ride.peakPower {
                            metricChip(
                                icon: "bolt.fill",
                                text: "Peak \(peakPower) W",
                                color: AppTheme.Accent.amber
                            )
                        }

                        if let avgPower = ride.averagePower {
                            metricChip(
                                icon: "bolt",
                                text: "Avg \(avgPower) W",
                                color: AppTheme.Accent.indigo
                            )
                        }

                        if let peakSpeed = ride.peakSpeed {
                            metricChip(
                                icon: "gauge.with.needle.fill",
                                text: "Max \(MetricFormatter.number(peakSpeed, places: 1)) km/h",
                                color: AppTheme.Accent.teal
                            )
                        }

                        if let calories = ride.calories, calories > 0 {
                            metricChip(
                                icon: "flame.fill",
                                text: "\(calories) kcal",
                                color: AppTheme.Accent.coral
                            )
                        }
                    }
                    .lineLimit(1)
                }

                Spacer(minLength: 8)

                let distance = MetricFormatter.adaptiveDistance(meters: ride.meters)
                VStack(alignment: .trailing, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(distance.value)
                            .font(.system(size: 22, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text(distance.unit)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    Label(MetricFormatter.duration(ride.seconds), systemImage: "timer")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                if !isLive {
                    Button(role: .destructive, action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(isHovering ? AppTheme.Accent.coral : .secondary)
                            .frame(width: 30, height: 30)
                            .background(
                                isHovering ? AppTheme.Accent.coral.opacity(0.12) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("Delete workout")
                }

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isHovering ? .primary : .tertiary)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .onTapGesture(perform: onSelect)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
    }

    private var timeBadge: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(AppTheme.Accent.sky.opacity(0.11))
                .frame(width: 34, height: 34)
            Image(systemName: "clock")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.Accent.sky)
        }
    }

    private var dateBadge: some View {
        VStack(spacing: 1) {
            Text(ride.date.formatted(.dateTime.month(.abbreviated)).uppercased())
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(AppTheme.Accent.emerald)
            Text(ride.date.formatted(.dateTime.day()))
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .monospacedDigit()
        }
        .frame(width: 44, height: 44)
        .background(AppTheme.Accent.emerald.opacity(0.11), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func metricChip(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(color)
            Text(text)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.primary.opacity(0.045), in: Capsule())
    }
}
