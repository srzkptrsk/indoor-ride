import Foundation

extension WorkoutViewModel {
    // MARK: - Derived Presentation State

    var isConnected: Bool { trainer.connectionState.isConnected }
    var deviceName: String { trainer.connectionState.deviceName }
    var metrics: BikeData { trainer.metrics }
    var isStale: Bool { trainer.isTelemetryStale }
    var isBusy: Bool { trainer.isControlBusy }
    var isPaused: Bool { clock.isPaused }
    var sessionSeconds: Int { clock.sessionSeconds }
    var idleFinishRemainingSeconds: Int? { clock.idleFinishRemainingSeconds }
    var peakPower: Int? { accumulator.peakPower }
    var liveAveragePower: Int? { accumulator.liveAveragePower }
    var liveAverageCadence: Double? { accumulator.liveAverageCadence }
    var samples: [TelemetrySample] { trackRecorder.samples }
    var storageError: String? { history.storageError }

    var canStart: Bool {
        trainer.connectionState.isConnected
            && trainer.capabilities.isTelemetryReady
            && !trainer.isControlBusy
            && !isRecording
            && (passiveMode || trainer.capabilities.controlReady)
    }

    var canStartFresh: Bool { canStart && !passiveMode }
    var isPassiveModeIdle: Bool { passiveMode && isConnected && !isRecording }
    var sessionMeters: Int { accumulator.sessionMeters(for: preferences.speedDistanceMode) }
    var activePeakSpeed: Double? { accumulator.activePeakSpeed(for: preferences.speedDistanceMode) }

    var currentSpeedKmh: Double? {
        switch preferences.speedDistanceMode {
        case .powerPhysics:
            powerDerivedSpeed(from: trainer.metrics)
        case .trainerSpeed, .trainerCounter:
            trainer.metrics.speed
        }
    }

    var displayedDistanceMeters: Int? {
        if isRecording { return sessionMeters }
        if passiveMode { return isConnected ? 0 : nil }
        switch preferences.speedDistanceMode {
        case .powerPhysics: return isConnected ? accumulator.idlePowerMeters : nil
        case .trainerSpeed: return isConnected ? accumulator.idleTrainerSpeedMeters : nil
        case .trainerCounter: return trainer.metrics.distanceMeters
        }
    }

    var displayedDurationSeconds: Int {
        if isRecording { return clock.sessionSeconds }
        if passiveMode { return 0 }
        return trainer.metrics.elapsedSeconds ?? 0
    }

    var sessionAverageSpeedKmh: Double? {
        if isRecording {
            return accumulator.sessionAverageSpeed(for: preferences.speedDistanceMode, sessionSeconds: clock.sessionSeconds)
        }
        if passiveMode { return nil }
        return accumulator.idleAverageSpeed(for: preferences.speedDistanceMode, trainerAverageSpeed: trainer.metrics.averageSpeed)
    }

    var displayedCalories: Int? {
        if isRecording {
            return accumulator.sessionCalories(for: preferences.speedDistanceMode, trainerCalories: trainer.metrics.calories)
        }
        if passiveMode { return isConnected ? 0 : nil }
        switch preferences.speedDistanceMode {
        case .powerPhysics: return isConnected ? accumulator.idlePowerKcal : nil
        case .trainerSpeed, .trainerCounter: return trainer.metrics.calories
        }
    }

    var displayedCaloriesPerHour: Int? {
        switch preferences.speedDistanceMode {
        case .powerPhysics:
            guard let power = trainer.metrics.power, power > 0 else { return nil }
            return CyclingPhysics.kilocaloriesPerHour(fromPowerWatts: power)
        case .trainerSpeed, .trainerCounter:
            guard let rate = trainer.metrics.caloriesPerHour, rate > 0 else { return nil }
            return rate
        }
    }

    var displayedStatusMessage: String {
        if let sessionNotice, sessionNoticeUpdatedAt >= trainer.statusUpdatedAt {
            return sessionNotice
        }
        return trainer.statusMessage
    }

    func powerDerivedSpeed(from data: BikeData) -> Double? {
        if let power = data.power {
            return CyclingPhysics.speedKmh(fromPowerWatts: max(0, power), riderWeightKg: preferences.riderWeightKg)
        }
        return data.speed
    }
}
