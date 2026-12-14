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
                workout: container.workoutViewModel,
                history: container.historyViewModel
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
