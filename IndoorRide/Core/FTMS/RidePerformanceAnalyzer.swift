import Foundation

struct PowerZoneBucket: Identifiable, Equatable, Sendable {
    let id: Int
    let name: String
    let rangeLabel: String
    let seconds: Int
    let share: Double
}

struct BestEffort: Identifiable, Equatable, Sendable {
    let id: Int
    let label: String
    let averagePower: Int
}

struct RidePerformanceSummary: Equatable, Sendable {
    let averageResistance: Double?
    let maxResistance: Int?
    let averageHeartRate: Int?
    let maxHeartRate: Int?
    let mechanicalWorkKJ: Double?
    let powerZones: [PowerZoneBucket]
    let bestEfforts: [BestEffort]
    let hasHeartRate: Bool
    let cardiovascular: CardiovascularSummary?
}

enum RidePerformanceAnalyzer {
    private struct ZoneDefinition {
        let id: Int
        let name: String
        let rangeLabel: String
        let lowerInclusive: Int
        let upperExclusive: Int?
    }

    private static let zones: [ZoneDefinition] = [
        ZoneDefinition(id: 1, name: "Recovery", rangeLabel: "< 60 W", lowerInclusive: 0, upperExclusive: 60),
        ZoneDefinition(id: 2, name: "Endurance", rangeLabel: "60–110 W", lowerInclusive: 60, upperExclusive: 110),
        ZoneDefinition(id: 3, name: "Tempo", rangeLabel: "110–160 W", lowerInclusive: 110, upperExclusive: 160),
        ZoneDefinition(id: 4, name: "Threshold", rangeLabel: "160–220 W", lowerInclusive: 160, upperExclusive: 220),
        ZoneDefinition(id: 5, name: "Peak", rangeLabel: "220+ W", lowerInclusive: 220, upperExclusive: nil)
    ]

    static func analyze(
        ride: Ride,
        points: [RideTrackPoint],
        rawHeartRateSamples: [HeartRateSample]? = nil,
        lastSyncedAt: Date? = nil,
        heartRateProfile: HeartRateProfileConfig = .default
    ) -> RidePerformanceSummary {
        let resistances = points.compactMap(\.resistance)
        let averageResistance = resistances.isEmpty
            ? nil
            : Double(resistances.reduce(0, +)) / Double(resistances.count)
        let maxResistance = resistances.max()

        let cardio = CardiovascularAnalyzer.analyze(
            ride: ride,
            points: points,
            rawHeartRateSamples: rawHeartRateSamples,
            lastSyncedAt: lastSyncedAt,
            profile: heartRateProfile
        )

        let averageHeartRate = cardio.timeWeightedAverageHR
        let maxHeartRate = cardio.maxHR

        let workKJ = computeWorkKJ(ride: ride, points: points)
        let powerZones = computePowerZones(points: points)
        let bestEfforts = computeBestEfforts(points: points)

        return RidePerformanceSummary(
            averageResistance: averageResistance,
            maxResistance: maxResistance,
            averageHeartRate: averageHeartRate,
            maxHeartRate: maxHeartRate,
            mechanicalWorkKJ: workKJ,
            powerZones: powerZones,
            bestEfforts: bestEfforts,
            hasHeartRate: cardio.quality.originalSampleCount > 0 || averageHeartRate != nil,
            cardiovascular: cardio
        )
    }

    static func exportCSV(ride: Ride, points: [RideTrackPoint]) -> String {
        var lines = ["elapsed_s,distance_m,power_w,speed_kmh,cadence_rpm,resistance_lvl,heart_rate_bpm"]
        for point in points {
            let power = point.power.map(String.init) ?? ""
            let speed = point.speed.map { String(format: "%.2f", $0) } ?? ""
            let cadence = point.cadence.map { String(format: "%.1f", $0) } ?? ""
            let resistance = point.resistance.map(String.init) ?? ""
            let hr = point.heartRate.map(String.init) ?? ""
            lines.append("\(point.t),\(point.meters),\(power),\(speed),\(cadence),\(resistance),\(hr)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func computeWorkKJ(ride: Ride, points: [RideTrackPoint]) -> Double? {
        if points.count >= 2 {
            var joules = 0.0
            for index in 1..<points.count {
                let prev = points[index - 1]
                let curr = points[index]
                let dt = curr.t - prev.t
                guard dt > 0, dt <= 10, let p1 = prev.power, let p2 = curr.power else { continue }
                let avg = Double(max(0, p1) + max(0, p2)) / 2.0
                joules += avg * Double(dt)
            }
            if joules > 0 {
                return joules / 1000.0
            }
        }
        if let avgPower = ride.averagePower, avgPower > 0, ride.seconds > 0 {
            return (Double(avgPower) * Double(ride.seconds)) / 1000.0
        }
        return nil
    }

    private static func computePowerZones(points: [RideTrackPoint]) -> [PowerZoneBucket] {
        guard points.count >= 2 else { return [] }
        var secondsByZone = Array(repeating: 0, count: zones.count)
        var totalSeconds = 0

        for index in 0..<points.count {
            guard let power = points[index].power, power > 0 else { continue }
            let dt: Int
            if index + 1 < points.count {
                dt = min(max(points[index + 1].t - points[index].t, 1), 10)
            } else if index > 0 {
                dt = min(max(points[index].t - points[index - 1].t, 1), 10)
            } else {
                dt = 1
            }

            if let zoneIndex = zones.firstIndex(where: { zone in
                power >= zone.lowerInclusive && (zone.upperExclusive == nil || power < zone.upperExclusive!)
            }) {
                secondsByZone[zoneIndex] += dt
                totalSeconds += dt
            }
        }

        guard totalSeconds > 0 else { return [] }

        return zones.enumerated().map { idx, zone in
            let secs = secondsByZone[idx]
            return PowerZoneBucket(
                id: zone.id,
                name: zone.name,
                rangeLabel: zone.rangeLabel,
                seconds: secs,
                share: Double(secs) / Double(totalSeconds)
            )
        }
    }

    private static func computeBestEfforts(points: [RideTrackPoint]) -> [BestEffort] {
        guard points.count >= 2, let lastTime = points.last?.t, let firstTime = points.first?.t else {
            return []
        }
        let span = lastTime - firstTime
        let windows: [(seconds: Int, label: String)] = [
            (30, "Best 30s"),
            (60, "Best 1m"),
            (300, "Best 5m")
        ]

        var results: [BestEffort] = []
        for window in windows where span >= window.seconds {
            if let peak = bestRollingPower(points: points, windowSeconds: window.seconds) {
                results.append(BestEffort(id: window.seconds, label: window.label, averagePower: peak))
            }
        }
        return results
    }

    private static func bestRollingPower(points: [RideTrackPoint], windowSeconds: Int) -> Int? {
        // Resample onto a 1-second grid across the ride span for exact time-weighted rolling averages.
        guard let first = points.first, let last = points.last else { return nil }
        let total = last.t - first.t
        guard total >= windowSeconds else { return nil }

        var perSecond = Array(repeating: 0, count: total + 1)
        var cursor = 0
        for secondOffset in 0...total {
            let targetT = first.t + secondOffset
            while cursor + 1 < points.count && points[cursor + 1].t <= targetT {
                cursor += 1
            }
            perSecond[secondOffset] = max(0, points[cursor].power ?? 0)
        }

        var sum = 0
        for i in 0..<windowSeconds {
            sum += perSecond[i]
        }
        var best = sum
        for i in windowSeconds..<perSecond.count {
            sum += perSecond[i] - perSecond[i - windowSeconds]
            if sum > best {
                best = sum
            }
        }

        let avg = Int((Double(best) / Double(windowSeconds)).rounded())
        return avg > 0 ? avg : nil
    }
}
