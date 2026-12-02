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

    var id: Int { t }
}

struct RideTrack: Codable, Equatable, Sendable {
    let rideID: UUID
    let points: [RideTrackPoint]
}
