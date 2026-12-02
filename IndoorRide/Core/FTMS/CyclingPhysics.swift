import Foundation

enum SpeedDistanceMode: String, CaseIterable, Identifiable, Sendable {
    case powerPhysics = "PowerPhysics"
    case trainerSpeed = "TrainerSpeed"
    case trainerCounter = "TrainerCounter"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .powerPhysics: "Power Physics"
        case .trainerSpeed: "Trainer Speed"
        case .trainerCounter: "Trainer Raw"
        }
    }

    var shortDescription: String {
        switch self {
        case .powerPhysics:
            "Derives realistic road speed, distance & calories from Power (W) using Martin 1998 physics, like Zwift."
        case .trainerSpeed:
            "Integrates the trainer's reported Speed (km/h) over active pedaling time."
        case .trainerCounter:
            "Uses the trainer's raw FTMS 2AD2 speed, distance, and calorie counters directly."
        }
    }
}

/// Flat-road cycling physics model based on Martin et al. (1998) ("Validation of a Mathematical Model
/// for Road Cycling Power"), matching Zwift / BikeCalculator / Gribble standards.
/// Solves P * eta = Crr * m * g * v + 0.5 * rho * CdA * v^3 for steady-state speed v (m/s).
enum CyclingPhysics {
    static let defaultRiderWeightKg: Double = 75
    static let minRiderWeightKg: Double = 40
    static let maxRiderWeightKg: Double = 150
    static let bikeWeightKg: Double = 9
    static let drivetrainEfficiency: Double = 0.97
    static let humanMetabolicEfficiency: Double = 0.24
    static let kilojoulesPerKcal: Double = 4.184
    static let gravity: Double = 9.80665
    static let airDensity: Double = 1.225
    static let dragAreaCdA: Double = 0.36
    static let rollingResistanceCrr: Double = 0.005

    static func speedKmh(fromPowerWatts watts: Int, riderWeightKg: Double = defaultRiderWeightKg) -> Double {
        guard watts > 0 else { return 0 }
        let wheelPower = Double(watts) * drivetrainEfficiency
        let clampedRiderWeight = min(max(riderWeightKg, minRiderWeightKg), maxRiderWeightKg)
        let totalMassKg = clampedRiderWeight + bikeWeightKg
        let aero = 0.5 * airDensity * dragAreaCdA
        let rolling = rollingResistanceCrr * totalMassKg * gravity

        // f(v) = aero * v^3 + rolling * v - wheelPower is strictly increasing for v >= 0.
        var velocityMps = cbrt(wheelPower / aero)
        for _ in 0..<8 {
            let f = aero * velocityMps * velocityMps * velocityMps + rolling * velocityMps - wheelPower
            let df = 3.0 * aero * velocityMps * velocityMps + rolling
            guard df > 0 else { break }
            velocityMps -= f / df
        }
        return max(0, velocityMps * 3.6)
    }

    /// Converts mechanical work in Joules to metabolic kilocalories (kcal) at ~24% gross cycling efficiency.
    static func kilocalories(fromJoules joules: Double) -> Double {
        guard joules > 0 else { return 0 }
        return (joules / 1000.0) / (kilojoulesPerKcal * humanMetabolicEfficiency)
    }

    /// Instantaneous metabolic burn rate in kcal/hour for a given power output (W).
    static func kilocaloriesPerHour(fromPowerWatts watts: Int) -> Int {
        guard watts > 0 else { return 0 }
        return Int(kilocalories(fromJoules: Double(watts) * 3600.0).rounded())
    }
}

/// Integrates power (W) over active packet intervals into mechanical work (J) and metabolic kcal.
struct EnergyIntegrator: Equatable, Sendable {
    private let maxIntervalSeconds: TimeInterval
    private(set) var exactJoules: Double = 0
    private var lastTimestamp: Date?
    private var lastPowerWatts: Double?

    var exactKcal: Double {
        CyclingPhysics.kilocalories(fromJoules: exactJoules)
    }

    var kcal: Int {
        Int(exactKcal.rounded())
    }

    init(maxIntervalSeconds: TimeInterval = 3.0) {
        self.maxIntervalSeconds = maxIntervalSeconds
    }

    mutating func update(powerWatts: Int, at timestamp: Date) {
        let clampedPower = Double(max(0, powerWatts))
        defer {
            lastTimestamp = timestamp
            lastPowerWatts = clampedPower
        }

        guard let lastTimestamp, let lastPowerWatts else { return }
        let dt = timestamp.timeIntervalSince(lastTimestamp)
        guard dt > 0, dt <= maxIntervalSeconds else { return }

        let averageWatts = (lastPowerWatts + clampedPower) / 2.0
        if averageWatts > 0 {
            exactJoules += averageWatts * dt
        }
    }

    mutating func reset() {
        exactJoules = 0
        lastTimestamp = nil
        lastPowerWatts = nil
    }
}
