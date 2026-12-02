import Foundation
import AppKit
import Observation

@MainActor
@Observable
final class AppContainer {
    let diagnosticLog: DiagnosticLog
    let preferences: AppPreferences
    let rideRepository: any RideRepository
    let trackRepository: any RideTrackRepository
    let healthSyncService: HealthSyncService
    let trainerService: any TrainerServiceProtocol
    let windowManager: AppWindowManager

    let historyViewModel: HistoryViewModel
    let workoutViewModel: WorkoutViewModel
    let devicesViewModel: DevicesViewModel
    let diagnosticsViewModel: DiagnosticsViewModel

    var showDevicePicker = false
    var showHealthSync = false

    @ObservationIgnored private var terminationObserver: NSObjectProtocol?

    init() {
        let log = DiagnosticLog()
        let preferences = AppPreferences()
        let repository = JSONFileRideRepository()
        let tracks = JSONFileRideTrackRepository()
        let healthSync = HealthSyncService(preferences: preferences, log: log)
        let trainer = BluetoothTrainerService(log: log)
        let windowManager = AppWindowManager()

        let history = HistoryViewModel(
            repository: repository,
            trackRepository: tracks,
            healthSync: healthSync,
            preferences: preferences
        )
        let workout = WorkoutViewModel(
            trainer: trainer,
            history: history,
            preferences: preferences,
            log: log
        )
        let devices = DevicesViewModel(trainer: trainer)
        let diagnostics = DiagnosticsViewModel(trainer: trainer, preferences: preferences, log: log)

        self.diagnosticLog = log
        self.preferences = preferences
        self.rideRepository = repository
        self.trackRepository = tracks
        self.healthSyncService = healthSync
        self.trainerService = trainer
        self.windowManager = windowManager
        self.historyViewModel = history
        self.workoutViewModel = workout
        self.devicesViewModel = devices
        self.diagnosticsViewModel = diagnostics

        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak workout] _ in
            MainActor.assumeIsolated {
                workout?.saveActiveSessionIfNeeded()
            }
        }
    }

    deinit {
        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
        }
    }
}
