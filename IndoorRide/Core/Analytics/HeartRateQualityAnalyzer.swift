import Foundation

enum HeartRateQualityTier: String, Codable, Equatable, Sendable {
    case high
    case moderate
    case low
    case none

    var displayName: String {
        switch self {
        case .high: "High"
        case .moderate: "Moderate"
        case .low: "Low"
        case .none: "No Data"
        }
    }
}

struct HeartRateDataQuality: Equatable, Sendable {
    /// Percentage (0...100) of workout duration covered by valid original HR intervals.
    let coveragePercent: Double
    /// Number of deduplicated valid original HR samples within the workout window.
    let originalSampleCount: Int
    /// Average interval in seconds between consecutive original samples inside the workout.
    let averageSamplingIntervalSeconds: Double?
    /// Largest gap in seconds between measurements (including uncovered start/end).
    let maxGapSeconds: Double
    /// Total workout duration in seconds without valid HR coverage.
    let missingDurationSeconds: Double
    /// Total valid monitored duration in seconds.
    let monitoredDurationSeconds: Double
    /// Last synchronization timestamp (UTC).
    let lastSyncedAt: Date?

    var qualityTier: HeartRateQualityTier {
        guard originalSampleCount > 0 else { return .none }
        if coveragePercent >= 85 {
            return .high
        }
        if coveragePercent >= 60 {
            return .moderate
        }
        return .low
    }

    static func empty(workoutDurationSeconds: Double, lastSyncedAt: Date? = nil) -> HeartRateDataQuality {
        let clamped = max(0, workoutDurationSeconds)
        return HeartRateDataQuality(
            coveragePercent: 0,
            originalSampleCount: 0,
            averageSamplingIntervalSeconds: nil,
            maxGapSeconds: clamped,
            missingDurationSeconds: clamped,
            monitoredDurationSeconds: 0,
            lastSyncedAt: lastSyncedAt
        )
    }
}

/// A valid contiguous time segment between two original HR measurements whose spacing
/// does not exceed `maxInterpolationGapSeconds`, clipped to the workout window.
struct ValidHeartRateSegment: Equatable, Sendable {
    let startTS: TimeInterval
    let endTS: TimeInterval
    let startBPM: Double
    let endBPM: Double

    var duration: TimeInterval {
        max(0, endTS - startTS)
    }

    var averageBPM: Double {
        (startBPM + endBPM) / 2.0
    }

    func bpm(at ts: TimeInterval) -> Double {
        let span = endTS - startTS
        guard span > 0 else { return startBPM }
        let ratio = min(max((ts - startTS) / span, 0), 1)
        return startBPM + ratio * (endBPM - startBPM)
    }
}

struct HeartRateSeriesAnalysis: Equatable, Sendable {
    let sanitizedSamples: [HeartRateSample]
    let validSegments: [ValidHeartRateSegment]
    let quality: HeartRateDataQuality
    let timeWeightedAverageBPM: Double?
    let maxBPM: Int?
    let minBPM: Int?
}

/// Pure-Swift analyzer for irregular heart rate telemetry.
/// Deduplicates timestamps, filters invalid (<= 0) BPM values, avoids extrapolation,
/// excludes gaps larger than the configured threshold, and computes time-weighted stats.
enum HeartRateQualityAnalyzer {
    static let maxPlausibleBPM = 250

    /// Filters invalid BPM values (`<= 0` or `> 250`), sorts ascending by UTC timestamp,
    /// and deduplicates samples sharing the same second.
    static func sanitize(samples: [HeartRateSample]) -> [HeartRateSample] {
        let valid = samples
            .filter { $0.bpm > 0 && $0.bpm <= maxPlausibleBPM && $0.ts.isFinite }
            .sorted { $0.ts < $1.ts }

        guard !valid.isEmpty else { return [] }

        var deduplicated: [HeartRateSample] = []
        deduplicated.reserveCapacity(valid.count)

        var groupSecond = Int(valid[0].ts.rounded())
        var groupBPMSum = valid[0].bpm
        var groupCount = 1
        var groupRepresentative = valid[0]

        for index in 1..<valid.count {
            let sample = valid[index]
            let second = Int(sample.ts.rounded())
            if second == groupSecond {
                groupBPMSum += sample.bpm
                groupCount += 1
            } else {
                deduplicated.append(
                    HeartRateSample(
                        ts: groupRepresentative.ts,
                        bpm: Int((Double(groupBPMSum) / Double(groupCount)).rounded()),
                        time: groupRepresentative.time,
                        source: groupRepresentative.source
                    )
                )
                groupSecond = second
                groupBPMSum = sample.bpm
                groupCount = 1
                groupRepresentative = sample
            }
        }

        deduplicated.append(
            HeartRateSample(
                ts: groupRepresentative.ts,
                bpm: Int((Double(groupBPMSum) / Double(groupCount)).rounded()),
                time: groupRepresentative.time,
                source: groupRepresentative.source
            )
        )

        return deduplicated
    }

    static func analyze(
        rawSamples: [HeartRateSample],
        workoutStartDate: Date,
        workoutEndDate: Date,
        maxInterpolationGapSeconds: TimeInterval = HeartRateProfileConfig.defaultMaxInterpolationGapSeconds,
        lastSyncedAt: Date? = nil
    ) -> HeartRateSeriesAnalysis {
        let startTS = workoutStartDate.timeIntervalSince1970
        let endTS = max(startTS, workoutEndDate.timeIntervalSince1970)
        let workoutDuration = endTS - startTS
        let maxGap = max(1, maxInterpolationGapSeconds)

        let sanitized = sanitize(samples: rawSamples)
        let inWorkoutSamples = sanitized.filter { $0.ts >= startTS && $0.ts <= endTS }

        guard !sanitized.isEmpty, workoutDuration > 0 else {
            return HeartRateSeriesAnalysis(
                sanitizedSamples: sanitized,
                validSegments: [],
                quality: .empty(workoutDurationSeconds: workoutDuration, lastSyncedAt: lastSyncedAt),
                timeWeightedAverageBPM: inWorkoutSamples.first.map { Double($0.bpm) },
                maxBPM: inWorkoutSamples.map(\.bpm).max(),
                minBPM: inWorkoutSamples.map(\.bpm).min()
            )
        }

        var segments: [ValidHeartRateSegment] = []
        segments.reserveCapacity(max(0, sanitized.count - 1))

        for index in 0..<(sanitized.count - 1) {
            let left = sanitized[index]
            let right = sanitized[index + 1]
            let span = right.ts - left.ts
            guard span > 0, span <= maxGap else { continue }
            guard right.ts > startTS, left.ts < endTS else { continue }

            let clippedStart = max(left.ts, startTS)
            let clippedEnd = min(right.ts, endTS)
            guard clippedEnd > clippedStart else { continue }

            let startRatio = (clippedStart - left.ts) / span
            let endRatio = (clippedEnd - left.ts) / span
            let startBPM = Double(left.bpm) + startRatio * Double(right.bpm - left.bpm)
            let endBPM = Double(left.bpm) + endRatio * Double(right.bpm - left.bpm)

            segments.append(
                ValidHeartRateSegment(
                    startTS: clippedStart,
                    endTS: clippedEnd,
                    startBPM: startBPM,
                    endBPM: endBPM
                )
            )
        }

        let monitoredDuration = segments.reduce(0.0) { $0 + $1.duration }
        let clampedMonitored = min(monitoredDuration, workoutDuration)
        let missingDuration = max(0, workoutDuration - clampedMonitored)
        let coveragePercent = min(100, (clampedMonitored / workoutDuration) * 100.0)

        let avgInterval: Double?
        if inWorkoutSamples.count >= 2 {
            var sumIntervals = 0.0
            for index in 1..<inWorkoutSamples.count {
                sumIntervals += inWorkoutSamples[index].ts - inWorkoutSamples[index - 1].ts
            }
            avgInterval = sumIntervals / Double(inWorkoutSamples.count - 1)
        } else {
            avgInterval = nil
        }

        let maxGapObserved = computeMaxGap(
            inWorkoutSamples: inWorkoutSamples,
            segments: segments,
            startTS: startTS,
            endTS: endTS
        )

        let timeWeightedAvg: Double?
        if clampedMonitored > 0 {
            let weightedSum = segments.reduce(0.0) { $0 + ($1.averageBPM * $1.duration) }
            timeWeightedAvg = weightedSum / monitoredDuration
        } else if !inWorkoutSamples.isEmpty {
            let mean = Double(inWorkoutSamples.reduce(0) { $0 + $1.bpm }) / Double(inWorkoutSamples.count)
            timeWeightedAvg = mean
        } else {
            timeWeightedAvg = nil
        }

        var maxBPM = inWorkoutSamples.map(\.bpm).max()
        var minBPM = inWorkoutSamples.map(\.bpm).min()
        if maxBPM == nil, !segments.isEmpty {
            maxBPM = Int(segments.map { max($0.startBPM, $0.endBPM) }.max()!.rounded())
            minBPM = Int(segments.map { min($0.startBPM, $0.endBPM) }.min()!.rounded())
        }

        let quality = HeartRateDataQuality(
            coveragePercent: coveragePercent,
            originalSampleCount: inWorkoutSamples.count,
            averageSamplingIntervalSeconds: avgInterval,
            maxGapSeconds: maxGapObserved,
            missingDurationSeconds: missingDuration,
            monitoredDurationSeconds: clampedMonitored,
            lastSyncedAt: lastSyncedAt
        )

        return HeartRateSeriesAnalysis(
            sanitizedSamples: sanitized,
            validSegments: segments,
            quality: quality,
            timeWeightedAverageBPM: timeWeightedAvg,
            maxBPM: maxBPM,
            minBPM: minBPM
        )
    }

    /// Reconstructs approximate HR samples from legacy `RideTrackPoint`s when raw HealthBridge
    /// samples were not stored yet.
    static func fallbackSamples(from points: [RideTrackPoint], rideStartDate: Date) -> [HeartRateSample] {
        let startTS = rideStartDate.timeIntervalSince1970
        return points.compactMap { point in
            guard let hr = point.heartRate, hr > 0 else { return nil }
            return HeartRateSample(ts: startTS + Double(point.t), bpm: hr, source: "track")
        }
    }

    private static func computeMaxGap(
        inWorkoutSamples: [HeartRateSample],
        segments: [ValidHeartRateSegment],
        startTS: TimeInterval,
        endTS: TimeInterval
    ) -> Double {
        let total = max(0, endTS - startTS)
        guard !segments.isEmpty || !inWorkoutSamples.isEmpty else {
            return total
        }

        var largestGap = 0.0

        if let firstSegment = segments.first {
            largestGap = max(largestGap, firstSegment.startTS - startTS)
        } else if let firstSample = inWorkoutSamples.first {
            largestGap = max(largestGap, firstSample.ts - startTS)
        }

        if segments.count >= 2 {
            for index in 1..<segments.count {
                let gap = segments[index].startTS - segments[index - 1].endTS
                if gap > largestGap {
                    largestGap = gap
                }
            }
        }

        if inWorkoutSamples.count >= 2 {
            for index in 1..<inWorkoutSamples.count {
                let interval = inWorkoutSamples[index].ts - inWorkoutSamples[index - 1].ts
                if interval > largestGap {
                    largestGap = interval
                }
            }
        }

        if let lastSegment = segments.last {
            largestGap = max(largestGap, endTS - lastSegment.endTS)
        } else if let lastSample = inWorkoutSamples.last {
            largestGap = max(largestGap, endTS - lastSample.ts)
        }

        return min(largestGap, total)
    }
}
