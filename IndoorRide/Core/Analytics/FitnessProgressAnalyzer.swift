import Foundation

enum ProgressPeriodPreset: String, CaseIterable, Identifiable, Sendable {
    case last7Days = "7D"
    case last30Days = "30D"
    case last90Days = "90D"
    case allTime = "All"
    case custom = "Custom"

    var id: String { rawValue }

    func dateInterval(
        customStart: Date,
        customEnd: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> (start: Date?, end: Date?) {
        switch self {
        case .last7Days:
            return (calendar.date(byAdding: .day, value: -7, to: now), now)
        case .last30Days:
            return (calendar.date(byAdding: .day, value: -30, to: now), now)
        case .last90Days:
            return (calendar.date(byAdding: .day, value: -90, to: now), now)
        case .allTime:
            return (nil, nil)
        case .custom:
            let lo = min(customStart, customEnd)
            let hi = max(customStart, customEnd)
            let startOfDay = calendar.startOfDay(for: lo)
            let endOfDay = calendar.date(byAdding: DateComponents(day: 1, second: -1), to: calendar.startOfDay(for: hi)) ?? hi
            return (startOfDay, endOfDay)
        }
    }
}

enum ProgressTrendMetric: String, CaseIterable, Identifiable, Sendable {
    case powerToHR = "Power / HR"
    case averagePower = "Avg Power"
    case averageHeartRate = "Avg HR"
    case maxHeartRate = "Max HR"
    case aerobicDecoupling = "Drift"
    case hrr60 = "HRR 60s"
    case hrr120 = "HRR 120s"
    case averageCadence = "Cadence"
    case duration = "Duration"
    case distance = "Distance"
    case mechanicalWork = "Work"
    case calories = "Calories"

    var id: String { rawValue }

    var unit: String {
        switch self {
        case .powerToHR: "W/bpm"
        case .averagePower: "W"
        case .averageHeartRate, .maxHeartRate, .hrr60, .hrr120: "bpm"
        case .aerobicDecoupling: "%"
        case .averageCadence: "rpm"
        case .duration: "min"
        case .distance: "km"
        case .mechanicalWork: "kJ"
        case .calories: "kcal"
        }
    }

    var fractionDigits: Int {
        switch self {
        case .powerToHR: 2
        case .aerobicDecoupling, .distance, .mechanicalWork: 1
        default: 0
        }
    }

    func value(for ride: Ride) -> Double? {
        switch self {
        case .powerToHR: ride.powerToHRRatio
        case .averagePower: ride.averagePower.map(Double.init)
        case .averageHeartRate: ride.averageHeartRate.map(Double.init)
        case .maxHeartRate: ride.maxHeartRate.map(Double.init)
        case .aerobicDecoupling: ride.aerobicDecouplingPercent
        case .hrr60: ride.hrr60.map(Double.init)
        case .hrr120: ride.hrr120.map(Double.init)
        case .averageCadence: ride.averageCadence
        case .duration: ride.seconds > 0 ? Double(ride.seconds) / 60.0 : nil
        case .distance: ride.meters > 0 ? ride.kilometers : nil
        case .mechanicalWork: ride.resolvedMechanicalWorkKJ
        case .calories: ride.calories.flatMap { $0 > 0 ? Double($0) : nil }
        }
    }
}

struct ComparableWorkoutFilter: Equatable, Sendable {
    var device: String?
    var minResistance: Double?
    var maxResistance: Double?
    var minPower: Int?
    var maxPower: Int?
    var minDurationMinutes: Int?
    var maxDurationMinutes: Int?
    var minHRCoveragePercent: Double?

    var isActive: Bool {
        device != nil || minResistance != nil || maxResistance != nil
            || minPower != nil || maxPower != nil
            || minDurationMinutes != nil || maxDurationMinutes != nil
            || minHRCoveragePercent != nil
    }

    func matches(_ ride: Ride) -> Bool {
        if let device, !device.isEmpty, ride.device != device {
            return false
        }
        if let minResistance {
            guard let avgRes = ride.averageResistance, avgRes >= minResistance else { return false }
        }
        if let maxResistance {
            guard let avgRes = ride.averageResistance, avgRes <= maxResistance else { return false }
        }
        if let minPower {
            guard let power = ride.averagePower, power >= minPower else { return false }
        }
        if let maxPower {
            guard let power = ride.averagePower, power <= maxPower else { return false }
        }
        let durationMinutes = Double(ride.seconds) / 60.0
        if let minDurationMinutes, durationMinutes < Double(minDurationMinutes) {
            return false
        }
        if let maxDurationMinutes, durationMinutes > Double(maxDurationMinutes) {
            return false
        }
        if let minHRCoveragePercent {
            guard let cov = ride.hrCoveragePercent, cov >= minHRCoveragePercent else { return false }
        }
        return true
    }
}

struct ProgressTrendPoint: Identifiable, Equatable, Sendable {
    let id: UUID
    let date: Date
    let value: Double
    let ride: Ride
}

struct ComparableTrendDelta: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let earlierValue: Double
    let recentValue: Double
    let unit: String
    let fractionDigits: Int
    /// True when a higher value indicates improved cardiovascular performance (false for HR & Drift).
    let higherIsBetter: Bool

    var delta: Double {
        recentValue - earlierValue
    }

    var isImprovement: Bool {
        higherIsBetter ? delta > 0 : delta < 0
    }
}

struct ProgressPeriodSummary: Equatable, Sendable {
    let rides: [Ride]
    let totalSeconds: Int
    let totalMeters: Int
    let totalMechanicalWorkKJ: Double
    let totalCalories: Int
    let averagePower: Double?
    let averageHeartRate: Double?
    let maxHeartRate: Int?
    let averageCadence: Double?
    let averagePowerToHR: Double?
    let averageDecoupling: Double?
    let averageHRR60: Double?
    let averageHRR120: Double?
}

/// Pure-Swift analyzer for long-term fitness progress and comparable workout comparisons.
enum FitnessProgressAnalyzer {
    static func filterRides(
        _ rides: [Ride],
        preset: ProgressPeriodPreset,
        customStart: Date = Date(),
        customEnd: Date = Date(),
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [Ride] {
        let range = preset.dateInterval(customStart: customStart, customEnd: customEnd, now: now, calendar: calendar)
        return rides
            .filter { ride in
                if let start = range.start, ride.date < start { return false }
                if let end = range.end, ride.date > end { return false }
                return true
            }
            .sorted { $0.date < $1.date }
    }

    static func summarize(rides: [Ride]) -> ProgressPeriodSummary {
        let sorted = rides.sorted { $0.date < $1.date }
        let totalSeconds = sorted.reduce(0) { $0 + $1.seconds }
        let totalMeters = sorted.reduce(0) { $0 + $1.meters }
        let totalWork = sorted.compactMap(\.resolvedMechanicalWorkKJ).reduce(0, +)
        let totalCalories = sorted.compactMap(\.calories).filter { $0 > 0 }.reduce(0, +)

        let powers = sorted.compactMap(\.averagePower).map(Double.init)
        let hrs = sorted.compactMap(\.averageHeartRate).map(Double.init)
        let maxHR = sorted.compactMap(\.maxHeartRate).max()
        let cadences = sorted.compactMap(\.averageCadence).filter { $0 > 0 }
        let ratios = sorted.compactMap(\.powerToHRRatio)
        let decouplings = sorted.compactMap(\.aerobicDecouplingPercent)
        let hrr60s = sorted.compactMap(\.hrr60).map(Double.init)
        let hrr120s = sorted.compactMap(\.hrr120).map(Double.init)

        return ProgressPeriodSummary(
            rides: sorted,
            totalSeconds: totalSeconds,
            totalMeters: totalMeters,
            totalMechanicalWorkKJ: totalWork,
            totalCalories: totalCalories,
            averagePower: mean(powers),
            averageHeartRate: mean(hrs),
            maxHeartRate: maxHR,
            averageCadence: mean(cadences),
            averagePowerToHR: mean(ratios),
            averageDecoupling: mean(decouplings),
            averageHRR60: mean(hrr60s),
            averageHRR120: mean(hrr120s)
        )
    }

    static func trendPoints(for rides: [Ride], metric: ProgressTrendMetric) -> [ProgressTrendPoint] {
        rides
            .sorted { $0.date < $1.date }
            .compactMap { ride in
                guard let value = metric.value(for: ride) else { return nil }
                return ProgressTrendPoint(id: ride.id, date: ride.date, value: value, ride: ride)
            }
    }

    static func filterComparable(_ rides: [Ride], filter: ComparableWorkoutFilter) -> [Ride] {
        rides
            .filter { filter.matches($0) }
            .sorted { $0.date < $1.date }
    }

    /// Compares the earlier half of comparable workouts against the more recent half
    /// to surface shifts in Power-to-HR efficiency, heart rate, cardiac drift, and HRR60.
    static func comparableDeltas(for comparableRides: [Ride]) -> [ComparableTrendDelta] {
        let sorted = comparableRides.sorted { $0.date < $1.date }
        guard sorted.count >= 2 else { return [] }

        let mid = sorted.count / 2
        let earlier = Array(sorted.prefix(mid))
        let recent = Array(sorted.suffix(sorted.count - mid))

        var deltas: [ComparableTrendDelta] = []

        if let e = mean(earlier.compactMap(\.powerToHRRatio)),
           let r = mean(recent.compactMap(\.powerToHRRatio))
        {
            deltas.append(
                ComparableTrendDelta(
                    id: "powerToHR",
                    label: "Power-to-HR",
                    earlierValue: e,
                    recentValue: r,
                    unit: "W/bpm",
                    fractionDigits: 2,
                    higherIsBetter: true
                )
            )
        }

        if let e = mean(earlier.compactMap(\.averageHeartRate).map(Double.init)),
           let r = mean(recent.compactMap(\.averageHeartRate).map(Double.init))
        {
            deltas.append(
                ComparableTrendDelta(
                    id: "avgHR",
                    label: "Avg Heart Rate",
                    earlierValue: e,
                    recentValue: r,
                    unit: "bpm",
                    fractionDigits: 0,
                    higherIsBetter: false
                )
            )
        }

        if let e = mean(earlier.compactMap(\.aerobicDecouplingPercent)),
           let r = mean(recent.compactMap(\.aerobicDecouplingPercent))
        {
            deltas.append(
                ComparableTrendDelta(
                    id: "decoupling",
                    label: "Cardiac Drift",
                    earlierValue: e,
                    recentValue: r,
                    unit: "%",
                    fractionDigits: 1,
                    higherIsBetter: false
                )
            )
        }

        if let e = mean(earlier.compactMap(\.hrr60).map(Double.init)),
           let r = mean(recent.compactMap(\.hrr60).map(Double.init))
        {
            deltas.append(
                ComparableTrendDelta(
                    id: "hrr60",
                    label: "HRR 60s",
                    earlierValue: e,
                    recentValue: r,
                    unit: "bpm",
                    fractionDigits: 0,
                    higherIsBetter: true
                )
            )
        }

        return deltas
    }

    /// Aggregates time-in-HR-zone across multiple rides for the Progress dashboard.
    static func aggregateHeartRateZones(
        rides: [Ride],
        tracksByRideID: [UUID: RideTrack],
        profile: HeartRateProfileConfig
    ) -> [HeartRateZoneBucket] {
        var secondsByID: [Int: Int] = [:]
        var namesByID: [Int: String] = [:]
        var rangesByID: [Int: String] = [:]
        var outOfRangeByID: [Int: Bool] = [:]

        for ride in rides {
            guard let track = tracksByRideID[ride.id], !track.points.isEmpty else { continue }
            let cardio = CardiovascularAnalyzer.analyze(
                ride: ride,
                points: track.points,
                rawHeartRateSamples: track.rawHeartRateSamples,
                lastSyncedAt: track.heartRateSyncedAt ?? ride.hrSyncedAt,
                profile: profile
            )
            for bucket in cardio.heartRateZones {
                secondsByID[bucket.id, default: 0] += bucket.seconds
                namesByID[bucket.id] = bucket.name
                rangesByID[bucket.id] = bucket.rangeLabel
                outOfRangeByID[bucket.id] = bucket.isOutOfRange
            }
        }

        let totalSeconds = secondsByID.values.reduce(0, +)
        guard totalSeconds > 0 else { return [] }

        let orderedIDs = secondsByID.keys.sorted()
        return orderedIDs.compactMap { id in
            guard let secs = secondsByID[id], let name = namesByID[id], let range = rangesByID[id] else {
                return nil
            }
            let isOut = outOfRangeByID[id] ?? false
            if isOut && secs == 0 { return nil }
            return HeartRateZoneBucket(
                id: id,
                name: name,
                rangeLabel: range,
                seconds: secs,
                share: Double(secs) / Double(totalSeconds),
                isOutOfRange: isOut
            )
        }
    }

    private static func mean(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }
}
