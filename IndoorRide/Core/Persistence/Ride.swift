import Foundation

struct Ride: Codable, Identifiable, Equatable, Hashable, Sendable {
    var id = UUID()
    var date: Date
    var endDate: Date?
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
    var healthExportedAt: Date?

    // Cached cardiovascular & performance summary fields (optional for backward compatibility).
    var averageHeartRate: Int?
    var maxHeartRate: Int?
    var hrCoveragePercent: Double?
    var hrSyncedAt: Date?
    var powerToHRRatio: Double?
    var aerobicDecouplingPercent: Double?
    var hrr60: Int?
    var hrr120: Int?
    var averageResistance: Double?
    var mechanicalWorkKJ: Double?

    var kilometers: Double {
        Double(meters) / 1000
    }

    var resolvedEndDate: Date {
        endDate ?? date.addingTimeInterval(TimeInterval(max(0, seconds)))
    }

    var averageSpeedKmh: Double? {
        if let averageSpeed {
            return averageSpeed
        }
        guard seconds > 0, meters > 0 else { return nil }
        return kilometers / (Double(seconds) / 3600)
    }

    var hasHeartRateData: Bool {
        (averageHeartRate ?? 0) > 0 || hrSyncedAt != nil
    }

    /// True when heart rate data was synchronized after the ride was last exported as .FIT.
    var needsFITReexportAfterHR: Bool {
        guard healthExported == true, let hrSyncedAt else { return false }
        guard let exportedAt = healthExportedAt else { return true }
        return hrSyncedAt > exportedAt
    }

    var resolvedMechanicalWorkKJ: Double? {
        if let mechanicalWorkKJ, mechanicalWorkKJ > 0 {
            return mechanicalWorkKJ
        }
        guard let averagePower, averagePower > 0, seconds > 0 else { return nil }
        return (Double(averagePower) * Double(seconds)) / 1000.0
    }
}
