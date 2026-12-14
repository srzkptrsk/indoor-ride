import Foundation

struct RideTrackPoint: Codable, Identifiable, Equatable, Sendable {
    /// Active elapsed seconds from the start of the workout.
    let t: Int
    let power: Int?
    let speed: Double?
    let cadence: Double?
    let resistance: Int?
    let heartRate: Int?
    let meters: Int
    /// Distinguishes interpolated HR values from original measurements (nil for legacy points or missing HR).
    let heartRateIsInterpolated: Bool?

    var id: Int { t }

    init(
        t: Int,
        power: Int?,
        speed: Double?,
        cadence: Double?,
        resistance: Int?,
        heartRate: Int?,
        meters: Int,
        heartRateIsInterpolated: Bool? = nil
    ) {
        self.t = t
        self.power = power
        self.speed = speed
        self.cadence = cadence
        self.resistance = resistance
        self.heartRate = heartRate
        self.meters = meters
        self.heartRateIsInterpolated = heartRateIsInterpolated
    }
}

struct RideTrack: Codable, Equatable, Sendable {
    let rideID: UUID
    let points: [RideTrackPoint]
    /// Original deduplicated UTC heart rate samples cached locally (including post-workout recovery window).
    let rawHeartRateSamples: [HeartRateSample]?
    /// Timestamp of the last successful HealthBridge heart rate synchronization (UTC).
    let heartRateSyncedAt: Date?

    init(
        rideID: UUID,
        points: [RideTrackPoint],
        rawHeartRateSamples: [HeartRateSample]? = nil,
        heartRateSyncedAt: Date? = nil
    ) {
        self.rideID = rideID
        self.points = points
        self.rawHeartRateSamples = rawHeartRateSamples
        self.heartRateSyncedAt = heartRateSyncedAt
    }
}
