import Foundation

enum MaxHRSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case estimated
    case manual
    case measured

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .estimated: "Estimated (Age)"
        case .manual: "Manual"
        case .measured: "Measured"
        }
    }

    var badgeLabel: String {
        switch self {
        case .estimated: "Estimated"
        case .manual: "Manual"
        case .measured: "Measured"
        }
    }

    var isEstimated: Bool {
        self == .estimated
    }
}

enum HRZoneMethod: String, Codable, CaseIterable, Identifiable, Sendable {
    case percentMaxHR
    case karvonen

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .percentMaxHR: "% of Max HR"
        case .karvonen: "Heart Rate Reserve (Karvonen)"
        }
    }

    var shortName: String {
        switch self {
        case .percentMaxHR: "% HRmax"
        case .karvonen: "Karvonen HRR"
        }
    }
}

struct HRZoneBoundary: Codable, Equatable, Identifiable, Sendable {
    let id: Int
    var name: String
    /// Lower percentage bound (0...100).
    var lowerPercent: Double
    /// Upper percentage bound (0...100).
    var upperPercent: Double

    static let defaultZones: [HRZoneBoundary] = [
        HRZoneBoundary(id: 1, name: "Recovery", lowerPercent: 50, upperPercent: 60),
        HRZoneBoundary(id: 2, name: "Endurance", lowerPercent: 60, upperPercent: 70),
        HRZoneBoundary(id: 3, name: "Tempo", lowerPercent: 70, upperPercent: 80),
        HRZoneBoundary(id: 4, name: "Threshold", lowerPercent: 80, upperPercent: 90),
        HRZoneBoundary(id: 5, name: "Maximum", lowerPercent: 90, upperPercent: 100)
    ]
}

struct ResolvedHRZone: Identifiable, Equatable, Sendable {
    let id: Int
    let name: String
    let lowerPercent: Double
    let upperPercent: Double
    let lowerBPM: Int
    let upperBPM: Int

    var rangeLabel: String {
        "\(lowerBPM)–\(upperBPM) bpm"
    }

    var percentLabel: String {
        "\(Int(lowerPercent.rounded()))–\(Int(upperPercent.rounded()))%"
    }
}

struct ResolvedMaxHR: Equatable, Sendable {
    let bpm: Int
    let source: MaxHRSource
    let isEstimated: Bool
}

struct HeartRateProfileConfig: Codable, Equatable, Sendable {
    static let defaultAge = 35
    static let defaultRestingHR = 60
    static let defaultMaxInterpolationGapSeconds: TimeInterval = 90
    static let minInterpolationGapSeconds: TimeInterval = 10
    static let maxInterpolationGapSecondsLimit: TimeInterval = 300

    var birthDate: Date?
    var age: Int?
    var restingHeartRate: Int?
    var maxHRSource: MaxHRSource
    var configuredMaxHR: Int?
    var zoneMethod: HRZoneMethod
    var zoneBoundaries: [HRZoneBoundary]
    var maxInterpolationGapSeconds: TimeInterval

    init(
        birthDate: Date? = nil,
        age: Int? = nil,
        restingHeartRate: Int? = nil,
        maxHRSource: MaxHRSource = .estimated,
        configuredMaxHR: Int? = nil,
        zoneMethod: HRZoneMethod = .percentMaxHR,
        zoneBoundaries: [HRZoneBoundary] = HRZoneBoundary.defaultZones,
        maxInterpolationGapSeconds: TimeInterval = HeartRateProfileConfig.defaultMaxInterpolationGapSeconds
    ) {
        self.birthDate = birthDate
        self.age = age
        self.restingHeartRate = restingHeartRate
        self.maxHRSource = maxHRSource
        self.configuredMaxHR = configuredMaxHR
        self.zoneMethod = zoneMethod
        self.zoneBoundaries = zoneBoundaries.count == 5 ? zoneBoundaries : HRZoneBoundary.defaultZones
        self.maxInterpolationGapSeconds = min(
            max(maxInterpolationGapSeconds, Self.minInterpolationGapSeconds),
            Self.maxInterpolationGapSecondsLimit
        )
    }

    static let `default` = HeartRateProfileConfig()

    func effectiveAge(asOf referenceDate: Date = Date(), calendar: Calendar = .current) -> Int {
        if let birthDate {
            let years = calendar.dateComponents([.year], from: birthDate, to: referenceDate).year ?? Self.defaultAge
            return min(max(years, 10), 100)
        }
        if let age {
            return min(max(age, 10), 100)
        }
        return Self.defaultAge
    }

    /// Tanaka age-predicted maximum heart rate formula: 208 - 0.7 * age.
    func estimatedMaxHR(asOf referenceDate: Date = Date(), calendar: Calendar = .current) -> Int {
        let years = effectiveAge(asOf: referenceDate, calendar: calendar)
        let raw = Int((208.0 - 0.7 * Double(years)).rounded())
        return min(max(raw, 120), 220)
    }

    func resolvedMaxHR(asOf referenceDate: Date = Date(), calendar: Calendar = .current) -> ResolvedMaxHR {
        if maxHRSource != .estimated, let configured = configuredMaxHR, configured >= 100, configured <= 240 {
            return ResolvedMaxHR(bpm: configured, source: maxHRSource, isEstimated: false)
        }
        return ResolvedMaxHR(
            bpm: estimatedMaxHR(asOf: referenceDate, calendar: calendar),
            source: .estimated,
            isEstimated: true
        )
    }

    var effectiveRestingHR: Int {
        if let restingHeartRate {
            return min(max(restingHeartRate, 30), 120)
        }
        return Self.defaultRestingHR
    }

    var clampedMaxInterpolationGapSeconds: TimeInterval {
        min(max(maxInterpolationGapSeconds, Self.minInterpolationGapSeconds), Self.maxInterpolationGapSecondsLimit)
    }

    func resolvedZones(asOf referenceDate: Date = Date(), calendar: Calendar = .current) -> [ResolvedHRZone] {
        let maxHR = resolvedMaxHR(asOf: referenceDate, calendar: calendar).bpm
        let boundaries = zoneBoundaries.count == 5 ? zoneBoundaries : HRZoneBoundary.defaultZones
        let rhr = effectiveRestingHR
        let reserve = max(20, maxHR - rhr)

        return boundaries.map { boundary in
            let loPct = min(max(boundary.lowerPercent, 0), 100) / 100.0
            let hiPct = min(max(boundary.upperPercent, loPct * 100), 100) / 100.0

            let lowerBPM: Int
            let upperBPM: Int
            switch zoneMethod {
            case .percentMaxHR:
                lowerBPM = Int((Double(maxHR) * loPct).rounded())
                upperBPM = Int((Double(maxHR) * hiPct).rounded())
            case .karvonen:
                lowerBPM = rhr + Int((Double(reserve) * loPct).rounded())
                upperBPM = rhr + Int((Double(reserve) * hiPct).rounded())
            }

            return ResolvedHRZone(
                id: boundary.id,
                name: boundary.name,
                lowerPercent: boundary.lowerPercent,
                upperPercent: boundary.upperPercent,
                lowerBPM: lowerBPM,
                upperBPM: max(lowerBPM, upperBPM)
            )
        }
    }
}
