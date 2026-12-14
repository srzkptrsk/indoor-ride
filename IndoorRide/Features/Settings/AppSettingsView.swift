import SwiftUI

struct AppSettingsView: View {
    @Bindable var preferences: AppPreferences
    @Bindable var workout: WorkoutViewModel
    @Bindable var history: HistoryViewModel

    @State private var confirmResetPeakPower = false

    var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }

            HeartRateSettingsTab(preferences: preferences)
                .tabItem {
                    Label("Heart Rate", systemImage: "heart.fill")
                }

            integrationsTab
                .tabItem {
                    Label("Integrations", systemImage: "arrow.triangle.2.circlepath")
                }
        }
        .frame(width: 520)
        .confirmationDialog("Clear Best Peak Power?", isPresented: $confirmResetPeakPower) {
            Button("Clear Peak Power", role: .destructive) {
                history.resetBestPeakPower()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears saved peak power values from past rides while keeping all workouts, distances, and times intact.")
        }
    }

    private var generalTab: some View {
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

            Section("History & Stats") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Best Peak Power")
                        Text(
                            history.bestPeakPower.map { "Current record: \($0) W" }
                                ?? "No peak power recorded"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    }
                    Spacer()
                    Button("Clear", role: .destructive) {
                        confirmResetPeakPower = true
                    }
                    .disabled(history.bestPeakPower == nil)
                }

                Text("Clears saved peak power values from past workouts so a fresh record starts from new rides.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var integrationsTab: some View {
        Form {
            Section("Heart Rate API (HealthBridge)") {
                TextField("Host URL", text: $preferences.heartRateAPIHost)
                    .textFieldStyle(.roundedBorder)

                SecureField("Bearer API Key", text: $preferences.heartRateAPIKey)
                    .textFieldStyle(.roundedBorder)

                Toggle("Automatically check for new HR data", isOn: $preferences.autoSyncHeartRate)

                Text("Used to synchronize timestamped heart rate samples (including 2+ minutes post-workout for recovery) and cache them locally for offline analytics.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}
