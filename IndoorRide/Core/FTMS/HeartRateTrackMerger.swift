import Foundation

struct HeartRateSample: Codable, Equatable, Sendable {
    let ts: TimeInterval
    let bpm: Int
    let time: String?
    let source: String?

    init(ts: TimeInterval, bpm: Int, time: String? = nil, source: String? = nil) {
        self.ts = ts
        self.bpm = bpm
        self.time = time
        self.source = source
    }
}

struct HeartRateStats: Codable, Equatable, Sendable {
    let min: Int?
    let max: Int?
    let avg: Double?
}

struct HeartRateAPIResponse: Codable, Equatable, Sendable {
    let from: String?
    let to: String?
    let tz: String?
    let count: Int
    let stats: HeartRateStats?
    let samples: [HeartRateSample]
}

struct HeartRateMergeResult: Equatable, Sendable {
    let points: [RideTrackPoint]
    let matchedPointsCount: Int
    let originalPointsCount: Int
    let interpolatedPointsCount: Int
    let sanitizedSamples: [HeartRateSample]
}

/// Pure-Swift utility that computes the UTC fetch window for a workout and merges
/// timestamped heart rate samples onto `RideTrackPoint` timelines without extrapolating
/// before the first or after the last valid measurement or across large gaps.
enum HeartRateTrackMerger {
    static let defaultMaxGapSeconds: TimeInterval = HeartRateProfileConfig.defaultMaxInterpolationGapSeconds
    static let defaultPreWindowPaddingSeconds: TimeInterval = 60
    /// At least 2 minutes (180 s with safety margin) after workout completion for HRR60 and HRR120.
    static let defaultPostWindowPaddingSeconds: TimeInterval = 180

    static func requestWindow(
        ride: Ride,
        points: [RideTrackPoint],
        prePaddingSeconds: TimeInterval = defaultPreWindowPaddingSeconds,
        postPaddingSeconds: TimeInterval = defaultPostWindowPaddingSeconds
    ) -> (from: Date, to: Date) {
        let spanSeconds = max(ride.seconds, points.last?.t ?? 0)
        let workoutEnd = ride.endDate ?? ride.date.addingTimeInterval(TimeInterval(spanSeconds))
        let from = ride.date.addingTimeInterval(-prePaddingSeconds)
        let to = workoutEnd.addingTimeInterval(postPaddingSeconds)
        return (from, to)
    }

    static func utcQueryTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.string(from: date)
    }

    /// Idempotently combines existing locally cached samples with newly fetched samples,
    /// filtering invalid values (`bpm <= 0`) and deduplicating identical UTC timestamps.
    static func mergeRawSamples(
        existing: [HeartRateSample]?,
        incoming: [HeartRateSample]
    ) -> [HeartRateSample] {
        var combined = existing ?? []
        combined.append(contentsOf: incoming)
        return HeartRateQualityAnalyzer.sanitize(samples: combined)
    }

    static func merge(
        samples: [HeartRateSample],
        into points: [RideTrackPoint],
        rideStartDate: Date,
        maxGapSeconds: TimeInterval = defaultMaxGapSeconds
    ) -> HeartRateMergeResult {
        let validSamples = HeartRateQualityAnalyzer.sanitize(samples: samples)

        guard !validSamples.isEmpty, !points.isEmpty else {
            return HeartRateMergeResult(
                points: points,
                matchedPointsCount: 0,
                originalPointsCount: 0,
                interpolatedPointsCount: 0,
                sanitizedSamples: validSamples
            )
        }

        let startTS = rideStartDate.timeIntervalSince1970
        let maxGap = max(1, maxGapSeconds)
        var merged: [RideTrackPoint] = []
        merged.reserveCapacity(points.count)
        var matched = 0
        var originalCount = 0
        var interpolatedCount = 0
        var cursor = 0

        for point in points {
            let targetTS = startTS + Double(point.t)
            while cursor + 1 < validSamples.count && validSamples[cursor + 1].ts <= targetTS {
                cursor += 1
            }

            let resolved = resolveBPM(
                at: targetTS,
                samples: validSamples,
                cursor: cursor,
                maxGapSeconds: maxGap
            )

            if let resolved {
                merged.append(
                    RideTrackPoint(
                        t: point.t,
                        power: point.power,
                        speed: point.speed,
                        cadence: point.cadence,
                        resistance: point.resistance,
                        heartRate: resolved.bpm,
                        meters: point.meters,
                        heartRateIsInterpolated: resolved.isInterpolated
                    )
                )
                matched += 1
                if resolved.isInterpolated {
                    interpolatedCount += 1
                } else {
                    originalCount += 1
                }
            } else {
                // Clear any previously merged HR outside valid coverage or inside a gap.
                merged.append(
                    RideTrackPoint(
                        t: point.t,
                        power: point.power,
                        speed: point.speed,
                        cadence: point.cadence,
                        resistance: point.resistance,
                        heartRate: nil,
                        meters: point.meters,
                        heartRateIsInterpolated: nil
                    )
                )
            }
        }

        return HeartRateMergeResult(
            points: merged,
            matchedPointsCount: matched,
            originalPointsCount: originalCount,
            interpolatedPointsCount: interpolatedCount,
            sanitizedSamples: validSamples
        )
    }

    private static func resolveBPM(
        at targetTS: TimeInterval,
        samples: [HeartRateSample],
        cursor: Int,
        maxGapSeconds: TimeInterval
    ) -> (bpm: Int, isInterpolated: Bool)? {
        let left = samples[cursor]

        // Exact match with the left sample (within 1s tolerance).
        if abs(targetTS - left.ts) <= 1.0 {
            return (left.bpm, false)
        }

        // Never extrapolate before the first valid measurement.
        if targetTS < left.ts {
            return nil
        }

        // Never extrapolate after the last valid measurement.
        guard cursor + 1 < samples.count else {
            return nil
        }

        let right = samples[cursor + 1]

        // Exact match with the right sample (within 1s tolerance).
        if abs(right.ts - targetTS) <= 1.0 {
            return (right.bpm, false)
        }

        // Never interpolate across gaps exceeding the configured threshold.
        let span = right.ts - left.ts
        guard span > 0, span <= maxGapSeconds else {
            return nil
        }

        let ratio = (targetTS - left.ts) / span
        let interpolated = Double(left.bpm) + ratio * Double(right.bpm - left.bpm)
        return (Int(interpolated.rounded()), true)
    }
}
