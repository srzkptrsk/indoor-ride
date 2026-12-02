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
        SurfaceCard(cornerRadius: AppTheme.Radius.tile, padding: 15) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(accent.opacity(0.14))
                            .frame(width: 28, height: 28)
                        Image(systemName: icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(accent)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(title.uppercased())
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                            .allowsTightening(true)

                        if let subtitle {
                            Text(subtitle)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary.opacity(0.85))
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 0)
                }

                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(value)
                        .font(.system(size: 32, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    if !unit.isEmpty {
                        Text(unit)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }

                if let progress {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(accent.opacity(0.14))
                            Capsule()
                                .fill(accent)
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
