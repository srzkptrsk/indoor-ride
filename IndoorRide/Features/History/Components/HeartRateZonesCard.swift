import SwiftUI

struct HeartRateZonesCard: View {
    let zones: [HeartRateZoneBucket]
    let resolvedMaxHR: ResolvedMaxHR
    let zoneMethod: HRZoneMethod

    var body: some View {
        SurfaceCard(cornerRadius: AppTheme.Radius.card, padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Label("Heart Rate Zones", systemImage: "heart.text.square.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    Spacer()

                    HStack(spacing: 6) {
                        Text(zoneMethod.shortName)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)

                        Text("HRmax \(resolvedMaxHR.bpm) bpm")
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)

                        StatusPill(
                            text: resolvedMaxHR.source.badgeLabel,
                            color: resolvedMaxHR.isEstimated ? AppTheme.Accent.amber : AppTheme.Accent.emerald
                        )
                    }
                }

                VStack(spacing: 10) {
                    ForEach(zones) { zone in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(zone.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(zone.isOutOfRange ? .secondary : .primary)
                                Text(zone.rangeLabel)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            .frame(width: 98, alignment: .leading)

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
                                .frame(width: 90, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    private func zoneColor(_ zoneID: Int) -> Color {
        switch zoneID {
        case 0: .secondary.opacity(0.7)
        case 1: AppTheme.Accent.sky
        case 2: AppTheme.Accent.emerald
        case 3: AppTheme.Accent.amber
        case 4: AppTheme.Accent.coral
        case 5: AppTheme.Accent.crimson
        default: AppTheme.Accent.violet
        }
    }
}
