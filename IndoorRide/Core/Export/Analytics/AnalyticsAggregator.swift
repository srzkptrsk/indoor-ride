import Foundation

/// Underlying valid measurement contributions from a single workout used to compute
/// accurate time-weighted daily, weekly, monthly, and overall aggregates.
struct AnalyticsWorkoutContribution: Sendable {
    let rideDate: Date
    let activeDurationSeconds: Int
    let distanceMeters: Int
    let estimatedEnergyKcal: Int?
    let mechanicalWorkKJ: Double?
    let powerWeightedSum: Double
    let powerWeightSeconds: Double
    let maxPowerW: Int?
    let cadenceWeightedSum: Double
    let cadenceWeightSeconds: Double
    let hrWeightedSum: Double
    let hrWeightSeconds: Double
    let hrMonitoredSeconds: Double
    let hrWindowSeconds: Double
    let maxHeartRateBPM: Int?
    let powerToHRWeightedSum: Double
    let powerToHRWeightSeconds: Double
    let decouplingWeightedSum: Double
    let decouplingWeightSeconds: Double
    let hrr60: Int?
    let hrr120: Int?
    let heartRateZones: [HeartRateZoneBucket]
}

/// Pure-Swift time-weighted aggregation engine for daily, weekly, monthly, and overall analytics summaries.
enum AnalyticsAggregator {
    static let methodologyVersion = "agg.v1"

    static func buildAggregates(
        from contributions: [AnalyticsWorkoutContribution],
        timeZone: TimeZone
    ) -> AnalyticsAggregatesContainer {
        guard !contributions.isEmpty else {
            return AnalyticsAggregatesContainer(
                methodologyVersion: methodologyVersion,
                overall: nil,
                daily: [],
                weekly: [],
                monthly: []
            )
        }

        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = timeZone

        let sorted = contributions.sorted { $0.rideDate < $1.rideDate }
        let overallStart = AnalyticsTimestampFormatter.localDateString(sorted.first!.rideDate, timeZone: timeZone)
        let overallEnd = AnalyticsTimestampFormatter.localDateString(sorted.last!.rideDate, timeZone: timeZone)
        let overall = aggregateBucket(
            periodKey: "overall",
            periodStartDate: overallStart,
            periodEndDate: overallEnd,
            items: sorted,
            calendar: calendar,
            timeZone: timeZone
        )

        let daily = buildGrouped(
            items: sorted,
            calendar: calendar,
            timeZone: timeZone
        ) { date in
            let dayKey = AnalyticsTimestampFormatter.localDateString(date, timeZone: timeZone)
            return (key: dayKey, start: dayKey, end: dayKey)
        }

        let weekly = buildGrouped(
            items: sorted,
            calendar: calendar,
            timeZone: timeZone
        ) { date in
            let comps = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
            let year = comps.yearForWeekOfYear ?? calendar.component(.year, from: date)
            let week = comps.weekOfYear ?? 1
            let key = String(format: "%04d-W%02d", year, week)
            let weekStart = calendar.date(from: comps) ?? calendar.startOfDay(for: date)
            let weekEnd = calendar.date(byAdding: .day, value: 6, to: weekStart) ?? weekStart
            return (
                key: key,
                start: AnalyticsTimestampFormatter.localDateString(weekStart, timeZone: timeZone),
                end: AnalyticsTimestampFormatter.localDateString(weekEnd, timeZone: timeZone)
            )
        }

        let monthly = buildGrouped(
            items: sorted,
            calendar: calendar,
            timeZone: timeZone
        ) { date in
            let comps = calendar.dateComponents([.year, .month], from: date)
            let year = comps.year ?? 2000
            let month = comps.month ?? 1
            let key = String(format: "%04d-%02d", year, month)
            let monthStart = calendar.date(from: comps) ?? calendar.startOfDay(for: date)
            let dayRange = calendar.range(of: .day, in: .month, for: monthStart)
            let monthEnd = calendar.date(
                byAdding: .day,
                value: max(0, (dayRange?.count ?? 1) - 1),
                to: monthStart
            ) ?? monthStart
            return (
                key: key,
                start: AnalyticsTimestampFormatter.localDateString(monthStart, timeZone: timeZone),
                end: AnalyticsTimestampFormatter.localDateString(monthEnd, timeZone: timeZone)
            )
        }

        return AnalyticsAggregatesContainer(
            methodologyVersion: methodologyVersion,
            overall: overall,
            daily: daily,
            weekly: weekly,
            monthly: monthly
        )
    }

    private static func buildGrouped(
        items: [AnalyticsWorkoutContribution],
        calendar: Calendar,
        timeZone: TimeZone,
        bucketDescriptor: (Date) -> (key: String, start: String, end: String)
    ) -> [AnalyticsPeriodAggregate] {
        var grouped: [String: (start: String, end: String, items: [AnalyticsWorkoutContribution])] = [:]
        for item in items {
            let desc = bucketDescriptor(item.rideDate)
            if var existing = grouped[desc.key] {
                existing.items.append(item)
                grouped[desc.key] = existing
            } else {
                grouped[desc.key] = (desc.start, desc.end, [item])
            }
        }

        return grouped.keys.sorted().compactMap { key in
            guard let entry = grouped[key] else { return nil }
            return aggregateBucket(
                periodKey: key,
                periodStartDate: entry.start,
                periodEndDate: entry.end,
                items: entry.items,
                calendar: calendar,
                timeZone: timeZone
            )
        }
    }

    private static func aggregateBucket(
        periodKey: String,
        periodStartDate: String,
        periodEndDate: String,
        items: [AnalyticsWorkoutContribution],
        calendar: Calendar,
        timeZone: TimeZone
    ) -> AnalyticsPeriodAggregate {
        var activeDayKeys: Set<String> = []
        var totalMeters = 0
        var totalActiveSeconds = 0
        var totalEnergy = 0
        var hasEnergy = false
        var totalWorkKJ = 0.0
        var hasWork = false

        var powerWeightedSum = 0.0
        var powerWeightSeconds = 0.0
        var maxPower: Int?

        var cadenceWeightedSum = 0.0
        var cadenceWeightSeconds = 0.0

        var hrWeightedSum = 0.0
        var hrWeightSeconds = 0.0
        var hrMonitoredSeconds = 0.0
        var hrWindowSeconds = 0.0
        var maxHR: Int?

        var powerToHRWeightedSum = 0.0
        var powerToHRWeightSeconds = 0.0
        var decouplingWeightedSum = 0.0
        var decouplingWeightSeconds = 0.0

        var hrr60Values: [Double] = []
        var hrr120Values: [Double] = []

        var zoneSecondsByID: [Int: Int] = [:]
        var zoneMetaByID: [Int: (name: String, rangeLabel: String, isOutOfRange: Bool)] = [:]

        for item in items {
            activeDayKeys.insert(AnalyticsTimestampFormatter.localDateString(item.rideDate, timeZone: timeZone))
            totalMeters += max(0, item.distanceMeters)
            totalActiveSeconds += max(0, item.activeDurationSeconds)

            if let energy = item.estimatedEnergyKcal, energy > 0 {
                totalEnergy += energy
                hasEnergy = true
            }
            if let work = item.mechanicalWorkKJ, work > 0 {
                totalWorkKJ += work
                hasWork = true
            }

            powerWeightedSum += item.powerWeightedSum
            powerWeightSeconds += item.powerWeightSeconds
            if let p = item.maxPowerW {
                maxPower = max(maxPower ?? p, p)
            }

            cadenceWeightedSum += item.cadenceWeightedSum
            cadenceWeightSeconds += item.cadenceWeightSeconds

            hrWeightedSum += item.hrWeightedSum
            hrWeightSeconds += item.hrWeightSeconds
            hrMonitoredSeconds += item.hrMonitoredSeconds
            hrWindowSeconds += item.hrWindowSeconds
            if let hr = item.maxHeartRateBPM {
                maxHR = max(maxHR ?? hr, hr)
            }

            powerToHRWeightedSum += item.powerToHRWeightedSum
            powerToHRWeightSeconds += item.powerToHRWeightSeconds
            decouplingWeightedSum += item.decouplingWeightedSum
            decouplingWeightSeconds += item.decouplingWeightSeconds

            if let hrr60 = item.hrr60 {
                hrr60Values.append(Double(hrr60))
            }
            if let hrr120 = item.hrr120 {
                hrr120Values.append(Double(hrr120))
            }

            for bucket in item.heartRateZones {
                zoneSecondsByID[bucket.id, default: 0] += bucket.seconds
                zoneMetaByID[bucket.id] = (bucket.name, bucket.rangeLabel, bucket.isOutOfRange)
            }
        }

        let totalZoneSeconds = zoneSecondsByID.values.reduce(0, +)
        let aggregatedZones: [AnalyticsHeartRateZoneBucket]
        if totalZoneSeconds > 0 {
            aggregatedZones = zoneSecondsByID.keys.sorted().compactMap { id in
                guard let secs = zoneSecondsByID[id], let meta = zoneMetaByID[id] else { return nil }
                if meta.isOutOfRange && secs == 0 { return nil }
                let share = (Double(secs) / Double(totalZoneSeconds)) * 100.0
                return AnalyticsHeartRateZoneBucket(
                    zoneID: id,
                    name: meta.name,
                    rangeLabel: meta.rangeLabel,
                    seconds: secs,
                    sharePercent: AnalyticsTimestampFormatter.round(share, places: 2) ?? 0,
                    isOutOfRange: meta.isOutOfRange
                )
            }
        } else {
            aggregatedZones = []
        }

        let hrCoverage: Double? = if hrWindowSeconds > 0 {
            AnalyticsTimestampFormatter.round(min(100, (hrMonitoredSeconds / hrWindowSeconds) * 100.0), places: 2)
        } else {
            nil
        }

        return AnalyticsPeriodAggregate(
            periodKey: periodKey,
            periodStartDate: periodStartDate,
            periodEndDate: periodEndDate,
            workoutCount: items.count,
            activeDays: activeDayKeys.count,
            totalDistanceKm: AnalyticsTimestampFormatter.round(Double(totalMeters) / 1000.0, places: 3) ?? 0,
            totalActiveDurationSeconds: totalActiveSeconds,
            totalEstimatedEnergyKcal: hasEnergy ? totalEnergy : nil,
            totalMechanicalWorkKJ: hasWork ? AnalyticsTimestampFormatter.round(totalWorkKJ, places: 2) : nil,
            timeWeightedAveragePowerW: powerWeightSeconds > 0
                ? AnalyticsTimestampFormatter.round(powerWeightedSum / powerWeightSeconds, places: 2)
                : nil,
            timeWeightedAverageHeartRateBPM: hrWeightSeconds > 0
                ? AnalyticsTimestampFormatter.round(hrWeightedSum / hrWeightSeconds, places: 2)
                : nil,
            maximumPowerW: maxPower,
            maximumHeartRateBPM: maxHR,
            averageCadenceRPM: cadenceWeightSeconds > 0
                ? AnalyticsTimestampFormatter.round(cadenceWeightedSum / cadenceWeightSeconds, places: 2)
                : nil,
            powerToHeartRateRatio: powerToHRWeightSeconds > 0
                ? AnalyticsTimestampFormatter.round(powerToHRWeightedSum / powerToHRWeightSeconds, places: 3)
                : nil,
            averageAerobicDecouplingPercent: decouplingWeightSeconds > 0
                ? AnalyticsTimestampFormatter.round(decouplingWeightedSum / decouplingWeightSeconds, places: 2)
                : nil,
            averageHRR60: hrr60Values.isEmpty
                ? nil
                : AnalyticsTimestampFormatter.round(hrr60Values.reduce(0, +) / Double(hrr60Values.count), places: 1),
            averageHRR120: hrr120Values.isEmpty
                ? nil
                : AnalyticsTimestampFormatter.round(hrr120Values.reduce(0, +) / Double(hrr120Values.count), places: 1),
            heartRateCoveragePercent: hrCoverage,
            heartRateZones: aggregatedZones
        )
    }
}
