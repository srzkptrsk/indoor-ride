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
            padding: compactDate ? 12 : 14,
            tint: isLive ? AppTheme.Accent.emerald : (isHovering ? AppTheme.Accent.sky : nil)
        ) {
            HStack(spacing: 12) {
                if compactDate {
                    timeBadge
                } else {
                    dateBadge
                }

                // Single crisp horizontal row: time/date + calories + .FIT export + HR loaded
                HStack(spacing: 8) {
                    Text(
                        compactDate
                            ? ride.date.formatted(date: .omitted, time: .shortened)
                            : ride.date.formatted(date: .abbreviated, time: .shortened)
                    )
                    .font(.headline)
                    .monospacedDigit()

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
                        .padding(.vertical, 3)
                        .background(AppTheme.Accent.emerald.opacity(0.14), in: Capsule())
                    }

                    if let calories = ride.calories, calories > 0 {
                        compactChip(
                            icon: "flame.fill",
                            text: "\(calories) kcal",
                            color: AppTheme.Accent.coral
                        )
                    }

                    if ride.healthExported == true {
                        compactChip(
                            icon: ride.needsFITReexportAfterHR ? "arrow.triangle.2.circlepath" : "checkmark.circle.fill",
                            text: ".FIT",
                            color: ride.needsFITReexportAfterHR ? AppTheme.Accent.amber : AppTheme.Accent.emerald
                        )
                        .help(
                            ride.needsFITReexportAfterHR
                                ? "New heart rate data synced after last .FIT export"
                                : "Exported as .FIT"
                        )
                    }

                    if ride.hasHeartRateData {
                        compactChip(
                            icon: "heart.fill",
                            text: ride.averageHeartRate.map { "\($0) bpm" } ?? "HR",
                            color: AppTheme.Accent.crimson
                        )
                        .help("Heart rate data loaded")
                    }
                }
                .lineLimit(1)

                Spacer(minLength: 8)

                let distance = MetricFormatter.adaptiveDistance(meters: ride.meters)
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(distance.value)
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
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
                            .frame(width: 28, height: 28)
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
                .frame(width: 32, height: 32)
            Image(systemName: "clock")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.Accent.sky)
        }
    }

    private var dateBadge: some View {
        VStack(spacing: 1) {
            Text(ride.date.formatted(.dateTime.month(.abbreviated)).uppercased())
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(AppTheme.Accent.emerald)
            Text(ride.date.formatted(.dateTime.day()))
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .monospacedDigit()
        }
        .frame(width: 42, height: 42)
        .background(AppTheme.Accent.emerald.opacity(0.11), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func compactChip(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(color)
            Text(text)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(color)
                .monospacedDigit()
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(color.opacity(0.11), in: Capsule())
    }
}
