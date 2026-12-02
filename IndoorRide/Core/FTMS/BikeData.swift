import Foundation

struct BikeData: Equatable, Sendable {
    var speed: Double?
    var averageSpeed: Double?
    var cadence: Double?
    var averageCadence: Double?
    var distanceMeters: Int?
    var resistance: Int?
    var power: Int?
    var averagePower: Int?
    var calories: Int?
    var caloriesPerHour: Int?
    var caloriesPerMinute: Int?
    var heartRate: Int?
    var metabolicEquivalent: Double?
    var elapsedSeconds: Int?
    var remainingSeconds: Int?

    /// Preserves fields omitted in split FTMS Indoor Bike Data notifications.
    func merging(_ incoming: BikeData) -> BikeData {
        BikeData(
            speed: incoming.speed ?? speed,
            averageSpeed: incoming.averageSpeed ?? averageSpeed,
            cadence: incoming.cadence ?? cadence,
            averageCadence: incoming.averageCadence ?? averageCadence,
            distanceMeters: incoming.distanceMeters ?? distanceMeters,
            resistance: incoming.resistance ?? resistance,
            power: incoming.power ?? power,
            averagePower: incoming.averagePower ?? averagePower,
            calories: incoming.calories ?? calories,
            caloriesPerHour: incoming.caloriesPerHour ?? caloriesPerHour,
            caloriesPerMinute: incoming.caloriesPerMinute ?? caloriesPerMinute,
            heartRate: incoming.heartRate ?? heartRate,
            metabolicEquivalent: incoming.metabolicEquivalent ?? metabolicEquivalent,
            elapsedSeconds: incoming.elapsedSeconds ?? elapsedSeconds,
            remainingSeconds: incoming.remainingSeconds ?? remainingSeconds
        )
    }
}
