import SwiftUI

struct TrayPopoverView: View {
    @Bindable var workout: WorkoutViewModel
    let windowManager: AppWindowManager
    let onOpenDevices: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            telemetryCard
            actionControls
            Divider()
                .opacity(0.6)
            windowFooter
        }
        .padding(16)
        .frame(width: 320)
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(AppTheme.brandGradient)
                    .frame(width: 32, height: 32)
                IndoorTrainerIcon(lineWidth: 1.7)
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("Indoor Ride")
                    .font(.headline.weight(.bold))
                Text(workout.isConnected ? workout.deviceName : "No trainer connected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            StatusPill(
                text: badgeInfo.text,
                color: badgeInfo.color,
                isPulsing: badgeInfo.pulsing
            )
        }
    }

    private var badgeInfo: (text: String, color: Color, pulsing: Bool) {
        if workout.isRecording {
            if workout.isPaused {
                if let remaining = workout.idleFinishRemainingSeconds {
                    return ("Paused · \(MetricFormatter.duration(remaining))", AppTheme.Accent.amber, false)
                }
                return ("Paused", AppTheme.Accent.amber, false)
            }
            return ("Recording", AppTheme.Accent.emerald, true)
        }
        if workout.isConnected {
            if workout.isPassiveModeIdle {
                return ("Auto-Ready", AppTheme.Accent.sky, false)
            }
            return workout.isStale
                ? ("Idle", AppTheme.Accent.amber, false)
                : ("Live", AppTheme.Accent.sky, true)
        }
        return ("Offline", .secondary, false)
    }

    private var telemetryCard: some View {
        SurfaceCard(
            cornerRadius: 14,
            padding: 14,
            tint: workout.isRecording ? AppTheme.Accent.emerald : (workout.isConnected ? AppTheme.Accent.sky : nil)
        ) {
            VStack(spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(workout.isRecording ? "SESSION" : "DISTANCE")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.1)
                            .foregroundStyle(.secondary)

                        let distance = MetricFormatter.adaptiveDistance(meters: workout.displayedDistanceMeters)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(distance.value)
                                .font(.system(size: 28, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                            if distance.value != "—" {
                                Text(distance.unit)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text("TIME")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.1)
                            .foregroundStyle(.secondary)
                        Text(MetricFormatter.duration(workout.displayedDurationSeconds))
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                    }
                }

                Divider()
                    .opacity(0.5)

                HStack(spacing: 0) {
                    miniMetric(
                        label: "Speed",
                        value: MetricFormatter.number(workout.currentSpeedKmh, places: 1),
                        unit: "km/h",
                        color: AppTheme.Accent.sky
                    )
                    Spacer(minLength: 8)
                    miniMetric(
                        label: "Power",
                        value: MetricFormatter.integer(workout.metrics.power),
                        unit: "W",
                        color: AppTheme.Accent.amber
                    )
                    Spacer(minLength: 8)
                    miniMetric(
                        label: "Cadence",
                        value: MetricFormatter.number(workout.metrics.cadence),
                        unit: "rpm",
                        color: AppTheme.Accent.teal
                    )
                }
            }
        }
    }

    private func miniMetric(label: String, value: String, unit: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(value == "—" ? Color.secondary : Color.primary)
                Text(unit)
                    .font(.caption2)
                    .foregroundStyle(color)
            }
        }
    }

    private var actionControls: some View {
        VStack(spacing: 8) {
            if workout.isRecording {
                HStack(spacing: 8) {
                    Button {
                        workout.finishWorkout()
                    } label: {
                        Label("Finish Workout", systemImage: "stop.fill")
                            .font(.callout.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.Accent.coral)
                    .controlSize(.regular)
                    .disabled(workout.isBusy)

                    Button {
                        workout.finishLocallyOnly()
                    } label: {
                        Image(systemName: "tray.and.arrow.down")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .help("Save locally only")
                    .disabled(workout.isBusy)
                }
            } else if workout.isConnected {
                HStack(spacing: 8) {
                    Button {
                        workout.startWorkout()
                    } label: {
                        Label("Start Workout", systemImage: "play.fill")
                            .font(.callout.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.Accent.emerald)
                    .controlSize(.regular)
                    .disabled(!workout.canStart)
                }

                Toggle("Passive Mode", isOn: $workout.passiveMode)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.caption)
                    .disabled(workout.isBusy)
            } else {
                Button {
                    windowManager.showMainWindow()
                    onOpenDevices()
                } label: {
                    Label("Connect Trainer…", systemImage: "antenna.radiowaves.left.and.right")
                        .font(.callout.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
        }
    }

    private var windowFooter: some View {
        HStack(spacing: 8) {
            Button {
                windowManager.toggleMainWindow()
            } label: {
                Label(
                    windowManager.isWindowVisible ? "Hide Window" : "Open Indoor Ride",
                    systemImage: windowManager.isWindowVisible ? "eye.slash" : "macwindow"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)

            Button(role: .destructive) {
                windowManager.quitApp()
            } label: {
                Label("Quit", systemImage: "power")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .help("Quit Indoor Ride (saves active workout)")
        }
    }
}
