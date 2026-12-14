import Foundation

struct HeartRateEnrichmentOutcome: Equatable, Sendable {
    let ride: Ride
    let track: RideTrack
    let summary: RidePerformanceSummary
    let sampleCount: Int
    let didUpdateHeartRate: Bool
}

struct BatchHeartRateSyncReport: Equatable, Sendable {
    let checkedCount: Int
    let enrichedCount: Int
    let failedCount: Int
}

/// Pure-Swift, idempotent historical workout enrichment engine.
/// Merges newly synchronized HealthBridge samples with locally cached raw samples,
/// preserves original workout telemetry, and recalculates cached cardiovascular summaries.
enum HeartRateEnrichmentEngine {
    static func enrich(
        ride: Ride,
        existingTrack: RideTrack,
        incomingSamples: [HeartRateSample],
        syncedAt: Date = Date(),
        profile: HeartRateProfileConfig = .default
    ) -> HeartRateEnrichmentOutcome {
        let combinedRaw = HeartRateTrackMerger.mergeRawSamples(
            existing: existingTrack.rawHeartRateSamples,
            incoming: incomingSamples
        )

        let mergeResult = HeartRateTrackMerger.merge(
            samples: combinedRaw,
            into: existingTrack.points,
            rideStartDate: ride.date,
            maxGapSeconds: profile.clampedMaxInterpolationGapSeconds
        )

        let updatedTrack = RideTrack(
            rideID: ride.id,
            points: mergeResult.points,
            rawHeartRateSamples: combinedRaw,
            heartRateSyncedAt: syncedAt
        )

        let summary = RidePerformanceAnalyzer.analyze(
            ride: ride,
            points: updatedTrack.points,
            rawHeartRateSamples: combinedRaw,
            lastSyncedAt: syncedAt,
            heartRateProfile: profile
        )

        let updatedRide = applying(summary: summary, syncedAt: syncedAt, to: ride)
        let didChange = combinedRaw != (existingTrack.rawHeartRateSamples ?? [])
            || mergeResult.points != existingTrack.points

        return HeartRateEnrichmentOutcome(
            ride: updatedRide,
            track: updatedTrack,
            summary: summary,
            sampleCount: combinedRaw.count,
            didUpdateHeartRate: didChange
        )
    }

    /// Recomputes track merge and derived cardiovascular metrics purely from locally cached
    /// raw heart rate samples (works completely offline and after HR settings changes).
    static func recomputeFromLocalCache(
        ride: Ride,
        track: RideTrack,
        profile: HeartRateProfileConfig
    ) -> HeartRateEnrichmentOutcome {
        let points: [RideTrackPoint]
        if let raw = track.rawHeartRateSamples, !raw.isEmpty {
            points = HeartRateTrackMerger.merge(
                samples: raw,
                into: track.points,
                rideStartDate: ride.date,
                maxGapSeconds: profile.clampedMaxInterpolationGapSeconds
            ).points
        } else {
            points = track.points
        }

        let updatedTrack = RideTrack(
            rideID: track.rideID,
            points: points,
            rawHeartRateSamples: track.rawHeartRateSamples,
            heartRateSyncedAt: track.heartRateSyncedAt
        )

        let summary = RidePerformanceAnalyzer.analyze(
            ride: ride,
            points: points,
            rawHeartRateSamples: track.rawHeartRateSamples,
            lastSyncedAt: track.heartRateSyncedAt ?? ride.hrSyncedAt,
            heartRateProfile: profile
        )

        let updatedRide = applying(
            summary: summary,
            syncedAt: track.heartRateSyncedAt ?? ride.hrSyncedAt,
            to: ride
        )

        return HeartRateEnrichmentOutcome(
            ride: updatedRide,
            track: updatedTrack,
            summary: summary,
            sampleCount: track.rawHeartRateSamples?.count ?? 0,
            didUpdateHeartRate: false
        )
    }

    static func applying(
        summary: RidePerformanceSummary,
        syncedAt: Date?,
        to ride: Ride
    ) -> Ride {
        var updated = ride
        updated.averageResistance = summary.averageResistance
        updated.mechanicalWorkKJ = summary.mechanicalWorkKJ
        updated.averageHeartRate = summary.averageHeartRate
        updated.maxHeartRate = summary.maxHeartRate

        if let cardio = summary.cardiovascular {
            if cardio.quality.originalSampleCount > 0 {
                updated.hrCoveragePercent = cardio.quality.coveragePercent
            } else {
                updated.hrCoveragePercent = nil
            }
            updated.powerToHRRatio = cardio.powerToHRRatio
            updated.aerobicDecouplingPercent = cardio.aerobicDecoupling.percentValue
            updated.hrr60 = cardio.heartRateRecovery.hrr60
            updated.hrr120 = cardio.heartRateRecovery.hrr120
            if let syncedAt, cardio.quality.originalSampleCount > 0 {
                updated.hrSyncedAt = syncedAt
            }
        }

        return updated
    }

    /// Returns true if a ride with a track is a candidate for automatic background HR enrichment.
    static func needsAutoEnrichment(ride: Ride, now: Date = Date()) -> Bool {
        guard ride.hasTrack == true else { return false }
        // Wait at least 3 minutes after workout end so HRR120 post-workout data can sync.
        guard now.timeIntervalSince(ride.resolvedEndDate) >= 180 else { return false }
        if ride.hrSyncedAt == nil {
            return true
        }
        // Re-check recent rides (< 48h old) if coverage is still low or HRR is missing.
        if now.timeIntervalSince(ride.date) <= 48 * 3600 {
            if (ride.hrCoveragePercent ?? 0) < 85 || ride.hrr60 == nil {
                return true
            }
        }
        return false
    }
}
