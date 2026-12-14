import Foundation

enum AnalyticsExportScope: String, CaseIterable, Identifiable, Codable, Sendable {
    case selectedWorkout = "selected_workout"
    case last7Days = "last_7_days"
    case last30Days = "last_30_days"
    case last90Days = "last_90_days"
    case allWorkouts = "all_workouts"
    case customRange = "custom_range"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .selectedWorkout: "Selected Workout"
        case .last7Days: "Last 7 Days"
        case .last30Days: "Last 30 Days"
        case .last90Days: "Last 90 Days"
        case .allWorkouts: "All Workouts"
        case .customRange: "Custom Date Range"
        }
    }

    static func availableScopes(hasSelectedWorkout: Bool) -> [AnalyticsExportScope] {
        if hasSelectedWorkout {
            return allCases
        }
        return allCases.filter { $0 != .selectedWorkout }
    }
}

enum AnalyticsExportFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case json
    case csv
    case zip

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .json: "JSON"
        case .csv: "CSV"
        case .zip: "ZIP"
        }
    }

    var subtitle: String {
        switch self {
        case .json: "Single structured file (indoorride.analytics.v1) ideal for ChatGPT, Gemini, and Python."
        case .csv: "Folder of separate CSV tables for spreadsheets, R, and pandas."
        case .zip: "Archive with analytics.json, manifest, CSV tables, README, and optional .FIT files."
        }
    }

    var fileExtension: String {
        switch self {
        case .json: "json"
        case .csv: ""
        case .zip: "zip"
        }
    }
}

struct AnalyticsExportSections: Equatable, Codable, Sendable {
    var includeWorkoutSummaries: Bool = true
    var includeOriginalTelemetry: Bool = true
    var includeOriginalHeartRate: Bool = true
    var includeCardiovascularMetrics: Bool = true
    var includeHeartRateZones: Bool = true
    var includeDataQuality: Bool = true
    var includeAggregatedStatistics: Bool = true
    /// Personal fitness profile is strictly optional and disabled by default.
    var includePersonalProfile: Bool = false
    /// Optional original FIT files inside ZIP archives.
    var includeOriginalFITFiles: Bool = false
}

struct AnalyticsExportProfileInput: Equatable, Sendable {
    let heartRateProfile: HeartRateProfileConfig
    let riderWeightKg: Double
    let dailyDistanceMilestonesKm: [Double]

    init(
        heartRateProfile: HeartRateProfileConfig = .default,
        riderWeightKg: Double = CyclingPhysics.defaultRiderWeightKg,
        dailyDistanceMilestonesKm: [Double] = []
    ) {
        self.heartRateProfile = heartRateProfile
        self.riderWeightKg = riderWeightKg
        self.dailyDistanceMilestonesKm = dailyDistanceMilestonesKm
    }
}

struct AnalyticsExportRequest: Equatable, Sendable {
    var scope: AnalyticsExportScope
    var selectedRideID: UUID?
    var customStartDate: Date
    var customEndDate: Date
    var format: AnalyticsExportFormat
    var sections: AnalyticsExportSections
    var appVersion: String
    var timeZone: TimeZone
    var referenceDate: Date

    init(
        scope: AnalyticsExportScope = .last30Days,
        selectedRideID: UUID? = nil,
        customStartDate: Date = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date(),
        customEndDate: Date = Date(),
        format: AnalyticsExportFormat = .json,
        sections: AnalyticsExportSections = AnalyticsExportSections(),
        appVersion: String = AnalyticsExportRequest.currentAppVersion,
        timeZone: TimeZone = .current,
        referenceDate: Date = Date()
    ) {
        self.scope = scope
        self.selectedRideID = selectedRideID
        self.customStartDate = customStartDate
        self.customEndDate = customEndDate
        self.format = format
        self.sections = sections
        self.appVersion = appVersion
        self.timeZone = timeZone
        self.referenceDate = referenceDate
    }

    static var currentAppVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.2.0"
    }
}

struct AnalyticsExportProgress: Equatable, Sendable {
    let fractionCompleted: Double
    let message: String
}

enum AnalyticsExportError: LocalizedError, Equatable {
    case cancelled
    case invalidDateRange
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .cancelled:
            "Analytics export was cancelled."
        case .invalidDateRange:
            "The selected date range is invalid."
        case .writeFailed(let detail):
            "Could not write analytics export: \(detail)"
        }
    }
}

enum AnalyticsDateRangeResolver {
    struct ResolvedRange: Equatable, Sendable {
        let start: Date?
        let end: Date?
    }

    static func resolve(
        request: AnalyticsExportRequest,
        rides: [Ride],
        calendar: Calendar = .current
    ) -> ResolvedRange {
        var cal = calendar
        cal.timeZone = request.timeZone

        switch request.scope {
        case .selectedWorkout:
            if let id = request.selectedRideID, let ride = rides.first(where: { $0.id == id }) {
                return ResolvedRange(start: ride.date, end: ride.resolvedEndDate)
            }
            return ResolvedRange(start: nil, end: nil)

        case .last7Days:
            let start = cal.date(byAdding: .day, value: -7, to: request.referenceDate)
            return ResolvedRange(start: start, end: request.referenceDate)

        case .last30Days:
            let start = cal.date(byAdding: .day, value: -30, to: request.referenceDate)
            return ResolvedRange(start: start, end: request.referenceDate)

        case .last90Days:
            let start = cal.date(byAdding: .day, value: -90, to: request.referenceDate)
            return ResolvedRange(start: start, end: request.referenceDate)

        case .allWorkouts:
            let sorted = rides.sorted { $0.date < $1.date }
            return ResolvedRange(start: sorted.first?.date, end: sorted.last?.resolvedEndDate)

        case .customRange:
            let lo = min(request.customStartDate, request.customEndDate)
            let hi = max(request.customStartDate, request.customEndDate)
            let startOfDay = cal.startOfDay(for: lo)
            let endOfDay = cal.date(byAdding: DateComponents(day: 1, second: -1), to: cal.startOfDay(for: hi)) ?? hi
            return ResolvedRange(start: startOfDay, end: endOfDay)
        }
    }

    static func filterRides(
        _ rides: [Ride],
        request: AnalyticsExportRequest,
        calendar: Calendar = .current
    ) -> [Ride] {
        switch request.scope {
        case .selectedWorkout:
            guard let id = request.selectedRideID else { return [] }
            return rides.filter { $0.id == id }

        case .allWorkouts:
            return rides.sorted { $0.date < $1.date }

        case .last7Days, .last30Days, .last90Days, .customRange:
            let range = resolve(request: request, rides: rides, calendar: calendar)
            return rides
                .filter { ride in
                    if let start = range.start, ride.date < start { return false }
                    if let end = range.end, ride.date > end { return false }
                    return true
                }
                .sorted { $0.date < $1.date }
        }
    }

    static func suggestedFilename(
        request: AnalyticsExportRequest,
        filteredRides: [Ride]
    ) -> String {
        let range = resolve(request: request, rides: filteredRides)
        let startDate = range.start ?? filteredRides.first?.date ?? request.referenceDate
        let endDate = range.end ?? filteredRides.last?.date ?? startDate

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = request.timeZone
        formatter.dateFormat = "yyyy-MM-dd"

        let startStamp = formatter.string(from: startDate)
        let endStamp = formatter.string(from: endDate)

        let baseName: String
        if startStamp == endStamp {
            baseName = "indoorride-analytics-\(startStamp)"
        } else {
            baseName = "indoorride-analytics-\(startStamp)_to_\(endStamp)"
        }

        let ext = request.format.fileExtension
        return ext.isEmpty ? baseName : "\(baseName).\(ext)"
    }
}
