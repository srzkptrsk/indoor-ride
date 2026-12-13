import Foundation

/// Pure value-type accumulator for both active-session and idle-mode telemetry
/// (distance across all 3 speed/distance models, energy, averages, and confirmed peaks).
struct WorkoutMetricsAccumulator: Equatable, Sendable {
    static let movingSpeedThresholdKmh = 0.5

    // MARK: - Active Session Integrators & Counters

    private var trainerDistanceTracker = DistanceTracker(baseline: nil)
    private var powerDistanceIntegrator = SpeedDistanceIntegrator()
    private var trainerSpeedIntegrator = SpeedDistanceIntegrator()
    private var powerEnergyIntegrator = EnergyIntegrator()

    private var powerSpeedSum = 0.0
    private var powerSpeedCount = 0
    private var trainerSpeedSum = 0.0
    private var trainerSpeedCount = 0
    private var powerSum = 0
    private var powerCount = 0
    private var cadenceSum = 0.0
    private var cadenceCount = 0
    private var baselineCalories: Int?

    private(set) var powerIntegratedMeters = 0
    private(set) var trainerSpeedIntegratedMeters = 0
    private(set) var trainerCounterMeters = 0
    private(set) var powerIntegratedKcal = 0

    private(set) var peakPower: Int?
    private(set) var peakPowerDerivedSpeed: Double?
    private(set) var peakTrainerSpeed: Double?
    private(set) var livePowerAverageSpeed: Double?
    private(set) var liveTrainerAverageSpeed: Double?
    private(set) var liveAveragePower: Int?
    private(set) var liveAverageCadence: Double?
    private(set) var sessionCalories: Int?

    // MARK: - Idle (Non-Recording, Non-Passive) Integrators

    private var idlePowerIntegrator = SpeedDistanceIntegrator()
    private var idleTrainerSpeedIntegrator = SpeedDistanceIntegrator()
    private var idleEnergyIntegrator = EnergyIntegrator()
    private var idlePowerSpeedSum = 0.0
    private var idlePowerSpeedCount = 0
    private var idleTrainerSpeedSum = 0.0
    private var idleTrainerSpeedCount = 0

    private(set) var idlePowerMeters = 0
    private(set) var idleTrainerSpeedMeters = 0
    private(set) var idlePowerKcal = 0
    private(set) var idlePowerAverageSpeed: Double?
    private(set) var idleTrainerAverageSpeed: Double?

    // MARK: - Lifecycle

    mutating func beginSession(
        baselineDistance: Int?,
        initialMetrics: BikeData,
        initialDerivedSpeed: Double?,
        at now: Date
    ) {
        trainerDistanceTracker = DistanceTracker(baseline: baselineDistance)
        powerDistanceIntegrator = SpeedDistanceIntegrator()
        trainerSpeedIntegrator = SpeedDistanceIntegrator()
        powerEnergyIntegrator = EnergyIntegrator()

        if let initialDerivedSpeed {
            powerDistanceIntegrator.update(speedKmh: initialDerivedSpeed, at: now)
        }
        if let rawSpeed = initialMetrics.speed {
            trainerSpeedIntegrator.update(speedKmh: rawSpeed, at: now)
        }
        if let currentPower = initialMetrics.power {
            powerEnergyIntegrator.update(powerWatts: max(0, currentPower), at: now)
        }

        resetIdle()
        clearSessionValues(baselineCalories: initialMetrics.calories)
    }

    mutating func resetSession() {
        clearSessionValues(baselineCalories: nil)
        resetIdle()
    }

    mutating func resetIdle() {
        idlePowerIntegrator.reset()
        idleTrainerSpeedIntegrator.reset()
        idleEnergyIntegrator.reset()
        idlePowerMeters = 0
        idleTrainerSpeedMeters = 0
        idlePowerKcal = 0
        idlePowerSpeedSum = 0
        idlePowerSpeedCount = 0
        idleTrainerSpeedSum = 0
        idleTrainerSpeedCount = 0
        idlePowerAverageSpeed = nil
        idleTrainerAverageSpeed = nil
    }

    private mutating func clearSessionValues(baselineCalories: Int?) {
        powerIntegratedMeters = 0
        trainerSpeedIntegratedMeters = 0
        trainerCounterMeters = 0
        powerIntegratedKcal = 0
        peakPower = nil
        peakPowerDerivedSpeed = nil
        peakTrainerSpeed = nil
        livePowerAverageSpeed = nil
        liveTrainerAverageSpeed = nil
        liveAveragePower = nil
        liveAverageCadence = nil
        sessionCalories = nil
        powerSpeedSum = 0
        powerSpeedCount = 0
        trainerSpeedSum = 0
        trainerSpeedCount = 0
        powerSum = 0
        powerCount = 0
        cadenceSum = 0
        cadenceCount = 0
        self.baselineCalories = baselineCalories
    }

    // MARK: - Telemetry Ingestion

    mutating func ingestIdle(data: BikeData, derivedSpeed: Double?, at now: Date) {
        if let derivedSpeed {
            idlePowerIntegrator.update(speedKmh: derivedSpeed, at: now)
            idlePowerMeters = idlePowerIntegrator.meters
            if derivedSpeed > Self.movingSpeedThresholdKmh {
                idlePowerSpeedSum += derivedSpeed
                idlePowerSpeedCount += 1
                idlePowerAverageSpeed = idlePowerSpeedSum / Double(idlePowerSpeedCount)
            }
        }
        if let rawSpeed = data.speed {
            idleTrainerSpeedIntegrator.update(speedKmh: rawSpeed, at: now)
            idleTrainerSpeedMeters = idleTrainerSpeedIntegrator.meters
            if rawSpeed > Self.movingSpeedThresholdKmh {
                idleTrainerSpeedSum += rawSpeed
                idleTrainerSpeedCount += 1
                idleTrainerAverageSpeed = idleTrainerSpeedSum / Double(idleTrainerSpeedCount)
            }
        }
        if let power = data.power {
            idleEnergyIntegrator.update(powerWatts: max(0, power), at: now)
            idlePowerKcal = idleEnergyIntegrator.kcal
        }
    }

    mutating func ingestSession(
        data: BikeData,
        derivedSpeed: Double?,
        confirmedPeakPower: Int?,
        wasGlitchFiltered: Bool,
        at now: Date
    ) {
        if let distance = data.distanceMeters {
            trainerDistanceTracker.update(distance)
            trainerCounterMeters = trainerDistanceTracker.meters
        }

        if let derivedSpeed {
            powerDistanceIntegrator.update(speedKmh: derivedSpeed, at: now)
            powerIntegratedMeters = powerDistanceIntegrator.meters
            if !wasGlitchFiltered && derivedSpeed > 0 {
                peakPowerDerivedSpeed = max(peakPowerDerivedSpeed ?? derivedSpeed, derivedSpeed)
            }
            if derivedSpeed > Self.movingSpeedThresholdKmh {
                powerSpeedSum += derivedSpeed
                powerSpeedCount += 1
                livePowerAverageSpeed = powerSpeedSum / Double(powerSpeedCount)
            }
        }

        if let rawSpeed = data.speed {
            trainerSpeedIntegrator.update(speedKmh: rawSpeed, at: now)
            trainerSpeedIntegratedMeters = trainerSpeedIntegrator.meters
            if !wasGlitchFiltered && rawSpeed > 0 {
                peakTrainerSpeed = max(peakTrainerSpeed ?? rawSpeed, rawSpeed)
            }
            if rawSpeed > Self.movingSpeedThresholdKmh {
                trainerSpeedSum += rawSpeed
                trainerSpeedCount += 1
                liveTrainerAverageSpeed = trainerSpeedSum / Double(trainerSpeedCount)
            }
        }

        if let power = data.power {
            let nonNegativePower = max(0, power)
            powerEnergyIntegrator.update(powerWatts: nonNegativePower, at: now)
            powerIntegratedKcal = powerEnergyIntegrator.kcal
            if let confirmedPeakPower, confirmedPeakPower > 0 {
                peakPower = max(peakPower ?? confirmedPeakPower, confirmedPeakPower)
            }
            if nonNegativePower > 0 {
                powerSum += nonNegativePower
                powerCount += 1
                liveAveragePower = Int((Double(powerSum) / Double(powerCount)).rounded())
            }
        }

        if let cadence = data.cadence, cadence > 0 {
            cadenceSum += cadence
            cadenceCount += 1
            liveAverageCadence = cadenceSum / Double(cadenceCount)
        }

        if let calories = data.calories {
            if let baseline = baselineCalories {
                if calories >= baseline {
                    sessionCalories = calories - baseline
                } else {
                    baselineCalories = 0
                    sessionCalories = calories
                }
            } else {
                baselineCalories = calories
                sessionCalories = 0
            }
        }
    }

    // MARK: - Mode-Resolved Queries

    func sessionMeters(for mode: SpeedDistanceMode) -> Int {
        switch mode {
        case .powerPhysics: powerIntegratedMeters
        case .trainerSpeed: trainerSpeedIntegratedMeters
        case .trainerCounter: trainerCounterMeters
        }
    }

    func activePeakSpeed(for mode: SpeedDistanceMode) -> Double? {
        switch mode {
        case .powerPhysics: peakPowerDerivedSpeed ?? peakTrainerSpeed
        case .trainerSpeed, .trainerCounter: peakTrainerSpeed
        }
    }

    func sessionAverageSpeed(for mode: SpeedDistanceMode, sessionSeconds: Int) -> Double? {
        switch mode {
        case .powerPhysics:
            if let livePowerAverageSpeed { return livePowerAverageSpeed }
        case .trainerSpeed, .trainerCounter:
            if let liveTrainerAverageSpeed { return liveTrainerAverageSpeed }
        }
        let meters = sessionMeters(for: mode)
        guard sessionSeconds > 0, meters > 0 else { return nil }
        return (Double(meters) / 1000) / (Double(sessionSeconds) / 3600)
    }

    func idleAverageSpeed(for mode: SpeedDistanceMode, trainerAverageSpeed: Double?) -> Double? {
        switch mode {
        case .powerPhysics: idlePowerAverageSpeed
        case .trainerSpeed: idleTrainerAverageSpeed
        case .trainerCounter: trainerAverageSpeed
        }
    }

    func sessionCalories(for mode: SpeedDistanceMode, trainerCalories: Int?) -> Int? {
        switch mode {
        case .powerPhysics: powerIntegratedKcal
        case .trainerSpeed, .trainerCounter: sessionCalories ?? trainerCalories
        }
    }
}
