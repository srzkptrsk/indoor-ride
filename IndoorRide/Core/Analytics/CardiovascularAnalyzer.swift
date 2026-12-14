import Foundation

enum DecouplingInsufficientReason: String, Equatable, Sendable {
    case tooShort = "Workout too short (min 20 min)"
    case lowHeartRateCoverage = "Insufficient HR coverage"
    case highVariability = "Power too variable for steady-state drift"
    case insufficientOverlap = "Insufficient overlapping power & HR data"
}

enum AerobicDecouplingResult: Equatable, Sendable {
    case measured(percent: Double, firstHalfRatio: Double, secondHalfRatio: Double)
    case insufficientData(reason: DecouplingInsufficientReason)

    var percentValue: Double? {
        if case .measured(let percent, _, _) = self {
            return percent
        }
        return nil
    }
}

struct HeartRateRecoveryMetrics: Equatable, Sendable {
    let endHeartRate: Int?
    let hrAt60Seconds: Int?
    let hrAt120Seconds: Int?
    /// HR at completion minus HR 60 seconds later.
    let hrr60: Int?
    /// HR at completion minus HR 120 seconds later.
    let hrr120: Int?

    var hasAnyRecovery: Bool {
        hrr60 != nil || hrr120 != nil
    }
}

struct HeartRateZoneBucket: Identifiable, Equatable, Sendable {
    /// 0 = Below Z1, 1...5 = Z1...Z5, 6 = Above Max
    let id: Int
    let name: String
    let rangeLabel: String
    let seconds: Int
    let share: Double
    let isOutOfRange: Bool
}

struct CardiovascularSummary: Equatable, Sendable {
    let quality: HeartRateDataQuality
    let timeWeightedAverageHR: Int?
    let maxHR: Int?
    let minHR: Int?
    let powerToHRRatio: Double?
    let overlapDurationSeconds: Double
    let aerobicDecoupling: AerobicDecouplingResult
    let heartRateRecovery: HeartRateRecoveryMetrics
    let heartRateZones: [HeartRateZoneBucket]
    let resolvedMaxHR: ResolvedMaxHR
    let zoneMethod: HRZoneMethod
}

/// Pure-Swift cardiovascular analytics engine computing Power-to-HR Ratio,
/// Aerobic Decoupling, Heart Rate Recovery (HRR60/HRR120), and HR Zone distribution.
enum CardiovascularAnalyzer {
    static let defaultMinDecouplingDurationSeconds: Double = 20 * 60
    static let defaultMinDecouplingCoveragePercent: Double = 70
    static let defaultMaxDecouplingPowerCV: Double = 0.25
    static let defaultHRRToleranceSeconds: TimeInterval = 15

    static func analyze(
        ride: Ride,
        points: [RideTrackPoint],
        rawHeartRateSamples: [HeartRateSample]?,
        lastSyncedAt: Date? = nil,
        profile: HeartRateProfileConfig = .default,
        minDecouplingDurationSeconds: Double = defaultMinDecouplingDurationSeconds
    ) -> CardiovascularSummary {
        let startDate = ride.date
        let fallbackDuration = TimeInterval(max(ride.seconds, points.last?.t ?? 0))
        let endDate = ride.endDate ?? startDate.addingTimeInterval(fallbackDuration)
        let maxGap = profile.clampedMaxInterpolationGapSeconds

        let effectiveSamples: [HeartRateSample]
        if let rawHeartRateSamples, !rawHeartRateSamples.isEmpty {
            effectiveSamples = rawHeartRateSamples
        } else {
            effectiveSamples = HeartRateQualityAnalyzer.fallbackSamples(from: points, rideStartDate: startDate)
        }

        let series = HeartRateQualityAnalyzer.analyze(
            rawSamples: effectiveSamples,
            workoutStartDate: startDate,
            workoutEndDate: endDate,
            maxInterpolationGapSeconds: maxGap,
            lastSyncedAt: lastSyncedAt ?? ride.hrSyncedAt
        )

        let overlapIntervals = extractOverlappingIntervals(
            points: points,
            rideStartDate: startDate,
            validSegments: series.validSegments
        )

        let overlapDuration = overlapIntervals.reduce(0.0) { $0 + $1.duration }
        let powerToHRRatio = computePowerToHRRatio(intervals: overlapIntervals)

        let decoupling = computeAerobicDecoupling(
            intervals: overlapIntervals,
            coveragePercent: series.quality.coveragePercent,
            minDurationSeconds: minDecouplingDurationSeconds
        )

        let recovery = computeHeartRateRecovery(
            sanitizedSamples: series.sanitizedSamples,
            workoutEndDate: endDate,
            toleranceSeconds: defaultHRRToleranceSeconds
        )

        let resolvedMax = profile.resolvedMaxHR(asOf: ride.date)
        let resolvedZones = profile.resolvedZones(asOf: ride.date)
        let zoneBuckets = computeHeartRateZones(
            validSegments: series.validSegments,
            zones: resolvedZones
        )

        return CardiovascularSummary(
            quality: series.quality,
            timeWeightedAverageHR: series.timeWeightedAverageBPM.map { Int($0.rounded()) },
            maxHR: series.maxBPM,
            minHR: series.minBPM,
            powerToHRRatio: powerToHRRatio,
            overlapDurationSeconds: overlapDuration,
            aerobicDecoupling: decoupling,
            heartRateRecovery: recovery,
            heartRateZones: zoneBuckets,
            resolvedMaxHR: resolvedMax,
            zoneMethod: profile.zoneMethod
        )
    }

    // MARK: - Overlapping Power & HR Intervals

    private struct OverlapInterval {
        let duration: Double
        let power: Double
        let heartRate: Double
    }

    private static func extractOverlappingIntervals(
        points: [RideTrackPoint],
        rideStartDate: Date,
        validSegments: [ValidHeartRateSegment]
    ) -> [OverlapInterval] {
        guard points.count >= 2, !validSegments.isEmpty else { return [] }
        let sortedPoints = points.sorted { $0.t < $1.t }
        let startTS = rideStartDate.timeIntervalSince1970

        var results: [OverlapInterval] = []
        results.reserveCapacity(sortedPoints.count)

        var segIndex = 0

        for index in 1..<sortedPoints.count {
            let prev = sortedPoints[index - 1]
            let curr = sortedPoints[index]
            let dt = Double(curr.t - prev.t)
            // Exclude pauses or invalid timestamps.
            guard dt > 0, dt <= 10 else { continue }
            guard let p1 = prev.power, let p2 = curr.power, p1 > 0, p2 > 0 else { continue }

            let midTS = startTS + (Double(prev.t) + Double(curr.t)) / 2.0
            while segIndex < validSegments.count && validSegments[segIndex].endTS < midTS {
                segIndex += 1
            }
            guard segIndex < validSegments.count else { break }

            let seg = validSegments[segIndex]
            guard midTS >= seg.startTS && midTS <= seg.endTS else { continue }

            let avgPower = Double(p1 + p2) / 2.0
            let hr = seg.bpm(at: midTS)
            guard hr > 0 else { continue }

            results.append(OverlapInterval(duration: dt, power: avgPower, heartRate: hr))
        }

        return results
    }

    // MARK: - Power-to-HR Ratio

    private static func computePowerToHRRatio(intervals: [OverlapInterval]) -> Double? {
        var totalDuration = 0.0
        var weightedPower = 0.0
        var weightedHR = 0.0

        for interval in intervals {
            totalDuration += interval.duration
            weightedPower += interval.power * interval.duration
            weightedHR += interval.heartRate * interval.duration
        }

        guard totalDuration >= 10, weightedHR > 0 else { return nil }
        let avgPower = weightedPower / totalDuration
        let avgHR = weightedHR / totalDuration
        guard avgHR > 0 else { return nil }
        return avgPower / avgHR
    }

    // MARK: - Aerobic Decoupling (Cardiac Drift)

    private static func computeAerobicDecoupling(
        intervals: [OverlapInterval],
        coveragePercent: Double,
        minDurationSeconds: Double
    ) -> AerobicDecouplingResult {
        let totalDuration = intervals.reduce(0.0) { $0 + $1.duration }
        guard totalDuration >= minDurationSeconds else {
            return .insufficientData(reason: totalDuration > 0 ? .tooShort : .insufficientOverlap)
        }
        guard coveragePercent >= defaultMinDecouplingCoveragePercent else {
            return .insufficientData(reason: .lowHeartRateCoverage)
        }

        // Evaluate power stability using 30-second buckets to exclude interval workouts.
        let powerCV = computeBinnedPowerCV(intervals: intervals, binDuration: 30)
        guard let powerCV, powerCV <= defaultMaxDecouplingPowerCV else {
            return .insufficientData(reason: .highVariability)
        }

        let halfTarget = totalDuration / 2.0
        var elapsed = 0.0
        var p1Sum = 0.0, hr1Sum = 0.0, d1 = 0.0
        var p2Sum = 0.0, hr2Sum = 0.0, d2 = 0.0

        for interval in intervals {
            let nextElapsed = elapsed + interval.duration
            if nextElapsed <= halfTarget {
                p1Sum += interval.power * interval.duration
                hr1Sum += interval.heartRate * interval.duration
                d1 += interval.duration
            } else if elapsed >= halfTarget {
                p2Sum += interval.power * interval.duration
                hr2Sum += interval.heartRate * interval.duration
                d2 += interval.duration
            } else {
                let firstPart = halfTarget - elapsed
                let secondPart = interval.duration - firstPart
                p1Sum += interval.power * firstPart
                hr1Sum += interval.heartRate * firstPart
                d1 += firstPart
                p2Sum += interval.power * secondPart
                hr2Sum += interval.heartRate * secondPart
                d2 += secondPart
            }
            elapsed = nextElapsed
        }

        guard d1 > 0, d2 > 0, hr1Sum > 0, hr2Sum > 0 else {
            return .insufficientData(reason: .insufficientOverlap)
        }

        let ef1 = (p1Sum / d1) / (hr1Sum / d1)
        let ef2 = (p2Sum / d2) / (hr2Sum / d2)
        guard ef1 > 0 else {
            return .insufficientData(reason: .insufficientOverlap)
        }

        let decoupling = ((ef1 - ef2) / ef1) * 100.0
        return .measured(percent: decoupling, firstHalfRatio: ef1, secondHalfRatio: ef2)
    }

    private static func computeBinnedPowerCV(intervals: [OverlapInterval], binDuration: Double) -> Double? {
        var binAverages: [Double] = []
        var accDuration = 0.0
        var accPower = 0.0

        for interval in intervals {
            accDuration += interval.duration
            accPower += interval.power * interval.duration
            if accDuration >= binDuration {
                binAverages.append(accPower / accDuration)
                accDuration = 0
                accPower = 0
            }
        }
        if accDuration >= binDuration * 0.5 {
            binAverages.append(accPower / accDuration)
        }

        guard binAverages.count >= 4 else { return nil }
        let mean = binAverages.reduce(0, +) / Double(binAverages.count)
        guard mean > 0 else { return nil }
        let variance = binAverages.reduce(0.0) { $0 + pow($1 - mean, 2) } / Double(binAverages.count)
        return sqrt(variance) / mean
    }

    // MARK: - Heart Rate Recovery (HRR60 & HRR120)

    static func computeHeartRateRecovery(
        sanitizedSamples: [HeartRateSample],
        workoutEndDate: Date,
        toleranceSeconds: TimeInterval = defaultHRRToleranceSeconds
    ) -> HeartRateRecoveryMetrics {
        guard !sanitizedSamples.isEmpty else {
            return HeartRateRecoveryMetrics(endHeartRate: nil, hrAt60Seconds: nil, hrAt120Seconds: nil, hrr60: nil, hrr120: nil)
        }

        let endTS = workoutEndDate.timeIntervalSince1970
        let endHR = nearestSampleBPM(in: sanitizedSamples, around: endTS, tolerance: toleranceSeconds)
        let hr60 = nearestSampleBPM(in: sanitizedSamples, around: endTS + 60, tolerance: toleranceSeconds)
        let hr120 = nearestSampleBPM(in: sanitizedSamples, around: endTS + 120, tolerance: toleranceSeconds)

        let hrr60: Int? = if let endHR, let hr60 { endHR - hr60 } else { nil }
        let hrr120: Int? = if let endHR, let hr120 { endHR - hr120 } else { nil }

        return HeartRateRecoveryMetrics(
            endHeartRate: endHR,
            hrAt60Seconds: hr60,
            hrAt120Seconds: hr120,
            hrr60: hrr60,
            hrr120: hrr120
        )
    }

    private static func nearestSampleBPM(
        in samples: [HeartRateSample],
        around targetTS: TimeInterval,
        tolerance: TimeInterval
    ) -> Int? {
        var bestSample: HeartRateSample?
        var bestDistance = tolerance + 0.0001

        for sample in samples {
            let distance = abs(sample.ts - targetTS)
            if distance <= tolerance && distance < bestDistance {
                bestDistance = distance
                bestSample = sample
            }
        }
        return bestSample?.bpm
    }

    // MARK: - Heart Rate Zones

    private static func computeHeartRateZones(
        validSegments: [ValidHeartRateSegment],
        zones: [ResolvedHRZone]
    ) -> [HeartRateZoneBucket] {
        guard !validSegments.isEmpty, zones.count == 5 else { return [] }

        // Bucket indices: 0 = Below Z1, 1...5 = Z1...Z5, 6 = Above Max
        var secondsByBucket = Array(repeating: 0.0, count: 7)
        var totalSeconds = 0.0

        for segment in validSegments {
            let duration = segment.duration
            guard duration > 0 else { continue }

            // Subdivide segment into 1-second steps for accurate boundary crossing attribution.
            let steps = max(1, Int(ceil(duration)))
            let stepDuration = duration / Double(steps)
            for step in 0..<steps {
                let midTS = segment.startTS + (Double(step) + 0.5) * stepDuration
                let bpm = segment.bpm(at: midTS)
                let bucketIndex = classifyZone(bpm: bpm, zones: zones)
                secondsByBucket[bucketIndex] += stepDuration
                totalSeconds += stepDuration
            }
        }

        guard totalSeconds > 0 else { return [] }

        var buckets: [HeartRateZoneBucket] = []

        let belowSecs = Int(secondsByBucket[0].rounded())
        if belowSecs > 0 {
            buckets.append(
                HeartRateZoneBucket(
                    id: 0,
                    name: "Below Z1",
                    rangeLabel: "< \(zones[0].lowerBPM) bpm",
                    seconds: belowSecs,
                    share: secondsByBucket[0] / totalSeconds,
                    isOutOfRange: true
                )
            )
        }

        for (index, zone) in zones.enumerated() {
            let secs = Int(secondsByBucket[index + 1].rounded())
            buckets.append(
                HeartRateZoneBucket(
                    id: zone.id,
                    name: "Z\(zone.id) \(zone.name)",
                    rangeLabel: zone.rangeLabel,
                    seconds: secs,
                    share: secondsByBucket[index + 1] / totalSeconds,
                    isOutOfRange: false
                )
            )
        }

        let aboveSecs = Int(secondsByBucket[6].rounded())
        if aboveSecs > 0 {
            buckets.append(
                HeartRateZoneBucket(
                    id: 6,
                    name: "Above Max",
                    rangeLabel: "> \(zones[4].upperBPM) bpm",
                    seconds: aboveSecs,
                    share: secondsByBucket[6] / totalSeconds,
                    isOutOfRange: true
                )
            )
        }

        return buckets
    }

    private static func classifyZone(bpm: Double, zones: [ResolvedHRZone]) -> Int {
        let rounded = Int(bpm.rounded())
        if rounded < zones[0].lowerBPM {
            return 0
        }
        if rounded > zones[4].upperBPM {
            return 6
        }
        for (index, zone) in zones.enumerated() {
            let upper = index < 4 ? zones[index + 1].lowerBPM : zone.upperBPM + 1
            if rounded < upper {
                return index + 1
            }
        }
        return 5
    }
}
