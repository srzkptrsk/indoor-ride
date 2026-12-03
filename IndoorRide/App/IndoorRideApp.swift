import SwiftUI

@main
struct IndoorRideApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var container = AppContainer()

    var body: some Scene {
        WindowGroup("Indoor Ride") {
            AppShellView(container: container)
                .frame(minWidth: 820, minHeight: 620)
                .onAppear {
                    appDelegate.windowManager = container.windowManager
                }
        }
        .defaultSize(width: 980, height: 820)

        MenuBarExtra {
            TrayPopoverView(
                workout: container.workoutViewModel,
                windowManager: container.windowManager,
                onOpenDevices: {
                    container.showDevicePicker = true
                }
            )
        } label: {
            menuBarLabel
        }
        .menuBarExtraStyle(.window)

        Settings {
            AppSettingsView(
                preferences: container.preferences,
                workout: container.workoutViewModel
            )
        }
    }

    @ViewBuilder
    private var menuBarLabel: some View {
        HStack(spacing: 4) {
            Image(nsImage: IndoorTrainerIcon.menuBarImage())
            if let readout = menuBarDistanceReadout {
                Text(readout)
                    .monospacedDigit()
            }
        }
    }

    private var menuBarDistanceReadout: String? {
        let workout = container.workoutViewModel
        if workout.isRecording {
            return MetricFormatter.adaptiveDistance(meters: workout.displayedDistanceMeters).combined
        }
        if !workout.passiveMode, workout.isConnected, !workout.isStale, let meters = workout.displayedDistanceMeters {
            return MetricFormatter.adaptiveDistance(meters: meters).combined
        }
        return nil
    }
}

private struct AppSettingsView: View {
    @Bindable var preferences: AppPreferences
    @Bindable var workout: WorkoutViewModel

    var body: some View {
        Form {
            Section("Workout") {
                Toggle("Split rides at midnight", isOn: $preferences.splitWorkoutsAtMidnight)
                Text(
                    preferences.splitWorkoutsAtMidnight
                        ? "At 00:00, saves the current ride to the previous day (if > 1 km) and seamlessly continues into the new day."
                        : "Keeps an overnight workout as a single ride under the day it started."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                Toggle("Auto-Pause when stopped", isOn: $workout.autoPauseEnabled)

                Toggle("Passive Mode (no FTMS control)", isOn: $workout.passiveMode)
                    .disabled(workout.isRecording || workout.isBusy)
            }

            Section("Speed & Distance") {
                Picker("Model", selection: $workout.speedDistanceMode) {
                    ForEach(SpeedDistanceMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                if workout.speedDistanceMode == .powerPhysics {
                    Stepper(
                        value: $preferences.riderWeightKg,
                        in: CyclingPhysics.minRiderWeightKg...CyclingPhysics.maxRiderWeightKg,
                        step: 1
                    ) {
                        HStack {
                            Text("Rider Weight")
                            Spacer()
                            Text("\(Int(preferences.riderWeightKg.rounded())) kg")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }
}
