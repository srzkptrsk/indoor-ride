import SwiftUI

struct MetricTile: View {
    let title: String
    let value: String
    var unit: String = ""
    let icon: String
    let accent: Color
    var subtitle: String? = nil
    var progress: Double? = nil

    var body: some View {
        SurfaceCard(cornerRadius: AppTheme.Radius.tile, padding: 15, tint: accent, tintOpacity: 0.055) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [accent.opacity(0.20), accent.opacity(0.10)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(accent.opacity(0.22), lineWidth: 0.75)
                            }
                            .frame(width: 28, height: 28)
                        Image(systemName: icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(accent)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(title.uppercased())
                            .font(.system(size: 10.5, weight: .bold))
                            .tracking(0.65)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                            .allowsTightening(true)

                        if let subtitle {
                            Text(subtitle)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary.opacity(0.9))
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 0)
                }

                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(value)
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    if !unit.isEmpty {
                        Text(unit)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(accent.opacity(0.85))
                    }
                }

                if let progress {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(accent.opacity(0.14))
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [accent, accent.opacity(0.75)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(6, proxy.size.width * min(max(progress, 0), 1)))
                        }
                    }
                    .frame(height: 5)
                    .animation(.easeOut(duration: 0.25), value: progress)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
