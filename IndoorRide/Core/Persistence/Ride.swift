import Foundation

struct Ride: Codable, Identifiable, Equatable, Hashable, Sendable {
    var id = UUID()
    var date: Date
    var device: String
    var meters: Int
    var seconds: Int
    var peakPower: Int?
    var peakSpeed: Double?
    var averageSpeed: Double?
    var averagePower: Int?
    var averageCadence: Double?
    var calories: Int?
    var wasPassive: Bool?
    var hasTrack: Bool?
    var healthExported: Bool?

    var kilometers: Double {
        Double(meters) / 1000
    }

    var averageSpeedKmh: Double? {
        if let averageSpeed {
            return averageSpeed
        }
        guard seconds > 0, meters > 0 else { return nil }
        return kilometers / (Double(seconds) / 3600)
    }
}
