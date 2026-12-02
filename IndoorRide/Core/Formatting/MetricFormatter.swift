import Foundation

struct FormattedDistance: Equatable, Sendable {
    let value: String
    let unit: String

    var combined: String {
        value == "—" ? "—" : "\(value) \(unit)"
    }
}

enum MetricFormatter {
    static func number(_ value: Double?, places: Int = 0) -> String {
        guard let value else { return "—" }
        return value.formatted(.number.precision(.fractionLength(places)))
    }

    static func integer(_ value: Int?) -> String {
        guard let value else { return "—" }
        return String(value)
    }

    static func distanceKilometers(meters: Int?, places: Int = 3) -> String {
        guard let meters else { return "—" }
        return number(Double(meters) / 1000, places: places)
    }

    /// Displays meters below 1000 m and switches to kilometers at 1000 m and above.
    static func adaptiveDistance(meters: Int?, kilometerPlaces: Int = 2) -> FormattedDistance {
        guard let meters else {
            return FormattedDistance(value: "—", unit: "m")
        }
        let clamped = max(0, meters)
        if clamped < 1000 {
            return FormattedDistance(value: "\(clamped)", unit: "m")
        }
        return FormattedDistance(
            value: number(Double(clamped) / 1000, places: kilometerPlaces),
            unit: "km"
        )
    }

    static func duration(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3600
        let minutes = (clamped / 60) % 60
        let remaining = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, remaining)
        }
        return String(format: "%02d:%02d", minutes, remaining)
    }

    static func humanDuration(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3600
        let minutes = (clamped / 60) % 60
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        if minutes > 0 {
            return "\(minutes)m"
        }
        return "\(clamped)s"
    }

    /// Returns signal strength level in 0...4 for Bluetooth RSSI dBm.
    static func signalBars(rssi: Int) -> Int {
        guard rssi < 0 else { return 0 } // 127 is CoreBluetooth's "unknown RSSI" sentinel
        switch rssi {
        case -55...0: return 4
        case -68..<(-55): return 3
        case -80..<(-68): return 2
        case -92..<(-80): return 1
        default: return 0
        }
    }
}
