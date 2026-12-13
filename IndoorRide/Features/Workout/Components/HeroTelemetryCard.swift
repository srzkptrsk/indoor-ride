import SwiftUI

struct HeroTelemetryCard: View {
    let isConnected: Bool
    let isRecording: Bool
    let isPaused: Bool
    let isPassiveSession: Bool
    let isPassiveModeIdle: Bool
    let idleFinishRemainingSeconds: Int?
    let isStale: Bool
    let distanceMeters: Int?
    let durationSeconds: Int
    let averageSpeedKmh: Double?
    let peakPower: Int?

    private var statusBadge: (text: String, color: Color, pulsing: Bool) {
        if isRecording {
            if isPaused {
                return ("AUTO-PAUSED", AppTheme.Accent.amber, false)
            }
            return (
                isPassiveSession ? "PASSIVE RECORDING" : "RECORDING",
                AppTheme.Accent.emerald,
                true
            )
        }
        if isConnected {
            if isPassiveModeIdle {
                return ("READY · AUTO-START", AppTheme.Accent.sky, false)
            }
            return isStale
                ? ("WAITING FOR PEDALING", AppTheme.Accent.amber, false)
                : ("LIVE TELEMETRY", AppTheme.Accent.sky, true)
        }
        return ("DISCONNECTED", .secondary, false)
    }

    private var footerCaption: String {
        if isRecording {
            if isPaused {
                if let remaining = idleFinishRemainingSeconds {
                    return "Paused · auto-saves in \(MetricFormatter.duration(remaining)) — pedal to resume"
                }
                return "Timer paused — start pedaling to resume automatically"
            }
            return "Accumulated distance recorded during active pedaling"
        }
        if isPassiveModeIdle {
            return "Start pedaling to begin automatically (auto-saves after 5 min idle)"
        }
        return "Live cycling distance calculated from power physics"
    }

    var body: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text(isRecording ? "SESSION DISTANCE" : "LIVE DISTANCE")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(1.6)
                        .foregroundStyle(.secondary)

                    StatusPill(
                        text: statusBadge.text,
                        color: statusBadge.color,
                        isPulsing: statusBadge.pulsing
                    )
                }

                let distance = MetricFormatter.adaptiveDistance(meters: distanceMeters)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(distance.value)
                        .font(.system(size: 68, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)

                    if distance.value != "—" {
                        Text(distance.unit)
                            .font(.title2.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }

                Text(footerCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Divider()
                .frame(height: 104)
                .opacity(0.6)

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Label(
                        isRecording ? (isPaused ? "PAUSED TIME" : "ACTIVE TIME") : "TRAINER TIME",
                        systemImage: isPaused ? "pause.circle.fill" : "timer"
                    )
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(1.0)
                        .foregroundStyle(isPaused ? AppTheme.Accent.amber : .secondary)

                    Text(MetricFormatter.duration(durationSeconds))
                        .font(.system(size: 38, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isPaused ? .secondary : .primary)
                        .contentTransition(.numericText())
                }

                HStack(spacing: 10) {
                    miniStat(
                        label: "Avg Speed",
                        value: MetricFormatter.number(averageSpeedKmh, places: 1),
                        unit: "km/h",
                        accent: AppTheme.Accent.sky
                    )
                    miniStat(
                        label: "Peak Power",
                        value: MetricFormatter.integer(peakPower),
                        unit: "W",
                        accent: AppTheme.Accent.amber
                    )
                }
            }
            .frame(minWidth: 195, alignment: .leading)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: AppTheme.Radius.hero, style: .continuous)
                    .fill(AppTheme.heroGradient(isRecording: isRecording, isPaused: isPaused, isConnected: isConnected))

                if isRecording || isConnected {
                    let glowColor = isRecording
                        ? (isPaused ? AppTheme.Accent.amber : AppTheme.Accent.emerald)
                        : AppTheme.Accent.sky
                    RadialGradient(
                        colors: [glowColor.opacity(isRecording ? 0.20 : 0.12), Color.clear],
                        center: .topLeading,
                        startRadius: 10,
                        endRadius: 280
                    )
                    .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.hero, style: .continuous))
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: AppTheme.Radius.hero, style: .continuous)
                    .strokeBorder(
                        isRecording
                            ? (isPaused ? AppTheme.Accent.amber.opacity(0.45) : AppTheme.Accent.emerald.opacity(0.42))
                            : (isConnected ? AppTheme.Accent.sky.opacity(0.28) : AppTheme.cardBorder),
                        lineWidth: isRecording ? 1.5 : 1
                    )
            }
            .shadow(color: Color.black.opacity(0.04), radius: 3, x: 0, y: 1)
            .shadow(
                color: (isRecording ? (isPaused ? AppTheme.Accent.amber : AppTheme.Accent.emerald) : Color.black)
                    .opacity(isRecording ? 0.16 : 0.07),
                radius: 18,
                x: 0,
                y: 7
            )
        }
        .animation(.easeInOut(duration: 0.35), value: isRecording)
        .animation(.easeInOut(duration: 0.25), value: isPaused)
        .animation(.easeInOut(duration: 0.35), value: isConnected)
    }

    private func miniStat(label: String, value: String, unit: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(unit)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(accent.opacity(0.85))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.75)
        }
    }
}
