import Foundation

/// Encodes `nil` explicitly as JSON `null` instead of omitting the key.
@propertyWrapper
struct ExplicitNull<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    var wrappedValue: Value?

    init(wrappedValue: Value? = nil) {
        self.wrappedValue = wrappedValue
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self.wrappedValue = nil
        } else {
            self.wrappedValue = try container.decode(Value.self)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let wrappedValue {
            try container.encode(wrappedValue)
        } else {
            try container.encodeNil()
        }
    }
}

extension KeyedDecodingContainer {
    func decode<T: Codable & Equatable & Sendable>(
        _ type: ExplicitNull<T>.Type,
        forKey key: Key
    ) throws -> ExplicitNull<T> {
        try decodeIfPresent(type, forKey: key) ?? ExplicitNull(wrappedValue: nil)
    }
}

/// Deterministic UTC ISO 8601 timestamp formatting for analytics exports.
enum AnalyticsTimestampFormatter {
    static func utcISO8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    static func utcISO8601(unixSeconds: TimeInterval) -> String {
        utcISO8601(Date(timeIntervalSince1970: unixSeconds))
    }

    static func localDateString(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func round(_ value: Double?, places: Int) -> Double? {
        guard let value, value.isFinite else { return nil }
        let factor = pow(10.0, Double(places))
        return (value * factor).rounded() / factor
    }
}

// MARK: - Top-Level Schema (`indoorride.analytics.v1`)

struct AnalyticsExportDocument: Codable, Equatable, Sendable {
    static let schemaIdentifier = "indoorride.analytics.v1"

    let schema: String
    let appVersion: String
    let exportedAt: String
    let dateRange: AnalyticsDateRangeMetadata
    let timezone: String
    let units: AnalyticsUnitsMetadata
    let methodology: AnalyticsMethodologyMetadata
    let trainers: [AnalyticsTrainerInfo]
    @ExplicitNull var profile: AnalyticsFitnessProfile? = nil
    @ExplicitNull var aggregates: AnalyticsAggregatesContainer? = nil
    let workouts: [AnalyticsWorkoutRecord]

    enum CodingKeys: String, CodingKey {
        case schema
        case appVersion = "app_version"
        case exportedAt = "exported_at"
        case dateRange = "date_range"
        case timezone
        case units
        case methodology
        case trainers
        case profile
        case aggregates
        case workouts
    }
}

struct AnalyticsDateRangeMetadata: Codable, Equatable, Sendable {
    let scope: String
    @ExplicitNull var startUTC: String? = nil
    @ExplicitNull var endUTC: String? = nil
    let workoutCount: Int

    enum CodingKeys: String, CodingKey {
        case scope
        case startUTC = "start_utc"
        case endUTC = "end_utc"
        case workoutCount = "workout_count"
    }
}

struct AnalyticsUnitsMetadata: Codable, Equatable, Sendable {
    let distance: String
    let speed: String
    let power: String
    let heartRate: String
    let cadence: String
    let resistance: String
    let duration: String
    let energy: String
    let mechanicalWork: String

    static let standard = AnalyticsUnitsMetadata(
        distance: "km",
        speed: "km/h",
        power: "W",
        heartRate: "bpm",
        cadence: "rpm",
        resistance: "level",
        duration: "s",
        energy: "kcal",
        mechanicalWork: "kJ"
    )

    enum CodingKeys: String, CodingKey {
        case distance
        case speed
        case power
        case heartRate = "heart_rate"
        case cadence
        case resistance
        case duration
        case energy
        case mechanicalWork = "mechanical_work"
    }
}

struct AnalyticsMethodologyMetadata: Codable, Equatable, Sendable {
    let cardiovascularVersion: String
    let aggregationVersion: String
    let powerToHRMethod: String
    let aerobicDecouplingMethod: String
    let heartRateRecoveryMethod: String
    let heartRateInterpolationPolicy: String
    let mechanicalWorkMethod: String
    let energyEstimationNote: String

    static func standard(maxInterpolationGapSeconds: TimeInterval) -> AnalyticsMethodologyMetadata {
        AnalyticsMethodologyMetadata(
            cardiovascularVersion: "cardio.v1",
            aggregationVersion: "agg.v1",
            powerToHRMethod: "Time-weighted average power divided by time-weighted average HR over valid overlapping intervals (dt <= 10s, power > 0, valid HR segment).",
            aerobicDecouplingMethod: "First-half vs second-half Power/HR ratio drift ((EF1 - EF2) / EF1 * 100); requires >= 20 min overlap, >= 70% HR coverage, and 30s-binned power CV <= 0.25.",
            heartRateRecoveryMethod: "Nearest sanitized original HR sample within +/-15s of workout end, end+60s (HRR60), and end+120s (HRR120).",
            heartRateInterpolationPolicy: "Linear interpolation only between valid original HR samples spaced <= \(Int(maxInterpolationGapSeconds.rounded()))s; never extrapolates before first or after last sample.",
            mechanicalWorkMethod: "Trapezoidal integration of measured power over active telemetry intervals (or average_power * active_duration_seconds / 1000 fallback).",
            energyEstimationNote: "Estimated energy (kcal) is an estimate from trainer/cycling physics and is distinct from measured mechanical work (kJ)."
        )
    }

    enum CodingKeys: String, CodingKey {
        case cardiovascularVersion = "cardiovascular_version"
        case aggregationVersion = "aggregation_version"
        case powerToHRMethod = "power_to_hr_method"
        case aerobicDecouplingMethod = "aerobic_decoupling_method"
        case heartRateRecoveryMethod = "heart_rate_recovery_method"
        case heartRateInterpolationPolicy = "heart_rate_interpolation_policy"
        case mechanicalWorkMethod = "mechanical_work_method"
        case energyEstimationNote = "energy_estimation_note"
    }
}

struct AnalyticsTrainerInfo: Codable, Equatable, Sendable {
    let name: String
    let workoutCount: Int

    enum CodingKeys: String, CodingKey {
        case name
        case workoutCount = "workout_count"
    }
}

// MARK: - Optional Personal Fitness Profile

struct AnalyticsProfileValue<T: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    @ExplicitNull var value: T? = nil
    let source: String
    @ExplicitNull var measuredAt: String? = nil

    enum CodingKeys: String, CodingKey {
        case value
        case source
        case measuredAt = "measured_at"
    }
}

struct AnalyticsBodyWeightEntry: Codable, Equatable, Sendable {
    let weightKg: Double
    let measuredAt: String
    let source: String

    enum CodingKeys: String, CodingKey {
        case weightKg = "weight_kg"
        case measuredAt = "measured_at"
        case source
    }
}

struct AnalyticsHRZoneDefinition: Codable, Equatable, Sendable {
    let zoneID: Int
    let name: String
    let lowerPercent: Double
    let upperPercent: Double
    let lowerBPM: Int
    let upperBPM: Int

    enum CodingKeys: String, CodingKey {
        case zoneID = "zone_id"
        case name
        case lowerPercent = "lower_percent"
        case upperPercent = "upper_percent"
        case lowerBPM = "lower_bpm"
        case upperBPM = "upper_bpm"
    }
}

struct AnalyticsHeartRateZoneConfig: Codable, Equatable, Sendable {
    let method: String
    let maxInterpolationGapSeconds: Double
    let zones: [AnalyticsHRZoneDefinition]

    enum CodingKeys: String, CodingKey {
        case method
        case maxInterpolationGapSeconds = "max_interpolation_gap_seconds"
        case zones
    }
}

struct AnalyticsFitnessGoals: Codable, Equatable, Sendable {
    let dailyDistanceMilestonesKm: [Double]

    enum CodingKeys: String, CodingKey {
        case dailyDistanceMilestonesKm = "daily_distance_milestones_km"
    }
}

struct AnalyticsFitnessProfile: Codable, Equatable, Sendable {
    let age: AnalyticsProfileValue<Int>
    let heightCm: AnalyticsProfileValue<Double>
    let weightKg: AnalyticsProfileValue<Double>
    let restingHeartRateBPM: AnalyticsProfileValue<Int>
    let maximumHeartRateBPM: AnalyticsProfileValue<Int>
    let heartRateZoneConfig: AnalyticsHeartRateZoneConfig
    let bodyWeightHistory: [AnalyticsBodyWeightEntry]
    @ExplicitNull var fitnessGoals: AnalyticsFitnessGoals? = nil

    enum CodingKeys: String, CodingKey {
        case age
        case heightCm = "height_cm"
        case weightKg = "weight_kg"
        case restingHeartRateBPM = "resting_heart_rate_bpm"
        case maximumHeartRateBPM = "maximum_heart_rate_bpm"
        case heartRateZoneConfig = "heart_rate_zone_config"
        case bodyWeightHistory = "body_weight_history"
        case fitnessGoals = "fitness_goals"
    }
}

// MARK: - Workout Records

struct AnalyticsPauseInterval: Codable, Equatable, Sendable {
    let startElapsedSeconds: Int
    let endElapsedSeconds: Int
    let durationSeconds: Int
    let source: String

    enum CodingKeys: String, CodingKey {
        case startElapsedSeconds = "start_elapsed_seconds"
        case endElapsedSeconds = "end_elapsed_seconds"
        case durationSeconds = "duration_seconds"
        case source
    }
}

struct AnalyticsWorkoutRecord: Codable, Equatable, Sendable {
    let id: String
    let startedAt: String
    let endedAt: String
    let trainer: String
    let recordingMode: String
    let activeDurationSeconds: Int
    let totalElapsedDurationSeconds: Int
    let pausedDurationSeconds: Int
    let pauseIntervals: [AnalyticsPauseInterval]
    @ExplicitNull var summary: AnalyticsWorkoutSummary? = nil
    @ExplicitNull var analytics: AnalyticsCardiovascularMetrics? = nil
    @ExplicitNull var heartRateZones: AnalyticsHeartRateZonesSummary? = nil
    @ExplicitNull var dataQuality: AnalyticsDataQuality? = nil
    @ExplicitNull var telemetry: [AnalyticsTelemetryPoint]? = nil
    @ExplicitNull var heartRateSamples: [AnalyticsHeartRateSampleRecord]? = nil

    enum CodingKeys: String, CodingKey {
        case id
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case trainer
        case recordingMode = "recording_mode"
        case activeDurationSeconds = "active_duration_seconds"
        case totalElapsedDurationSeconds = "total_elapsed_duration_seconds"
        case pausedDurationSeconds = "paused_duration_seconds"
        case pauseIntervals = "pause_intervals"
        case summary
        case analytics
        case heartRateZones = "heart_rate_zones"
        case dataQuality = "data_quality"
        case telemetry
        case heartRateSamples = "heart_rate_samples"
    }
}

struct AnalyticsWorkoutSummary: Codable, Equatable, Sendable {
    let distanceKm: Double
    let distanceM: Int
    @ExplicitNull var averageSpeedKmh: Double? = nil
    @ExplicitNull var maximumSpeedKmh: Double? = nil
    @ExplicitNull var averagePowerW: Int? = nil
    @ExplicitNull var maximumPowerW: Int? = nil
    @ExplicitNull var averageCadenceRPM: Double? = nil
    @ExplicitNull var averageResistance: Double? = nil
    @ExplicitNull var maximumResistance: Int? = nil
    @ExplicitNull var averageHeartRateBPM: Int? = nil
    @ExplicitNull var maximumHeartRateBPM: Int? = nil
    @ExplicitNull var minimumHeartRateBPM: Int? = nil
    @ExplicitNull var mechanicalWorkKJ: Double? = nil
    @ExplicitNull var estimatedEnergyKcal: Int? = nil

    enum CodingKeys: String, CodingKey {
        case distanceKm = "distance_km"
        case distanceM = "distance_m"
        case averageSpeedKmh = "average_speed_kmh"
        case maximumSpeedKmh = "maximum_speed_kmh"
        case averagePowerW = "average_power_w"
        case maximumPowerW = "maximum_power_w"
        case averageCadenceRPM = "average_cadence_rpm"
        case averageResistance = "average_resistance"
        case maximumResistance = "maximum_resistance"
        case averageHeartRateBPM = "average_heart_rate_bpm"
        case maximumHeartRateBPM = "maximum_heart_rate_bpm"
        case minimumHeartRateBPM = "minimum_heart_rate_bpm"
        case mechanicalWorkKJ = "mechanical_work_kj"
        case estimatedEnergyKcal = "estimated_energy_kcal"
    }
}

struct AnalyticsCardiovascularMetrics: Codable, Equatable, Sendable {
    let methodologyVersion: String
    @ExplicitNull var powerToHeartRateRatio: Double? = nil
    @ExplicitNull var powerHROverlapDurationSeconds: Double? = nil
    @ExplicitNull var aerobicDecouplingPercent: Double? = nil
    let aerobicDecouplingStatus: String
    @ExplicitNull var aerobicDecouplingReason: String? = nil
    @ExplicitNull var firstHalfEfficiencyRatio: Double? = nil
    @ExplicitNull var secondHalfEfficiencyRatio: Double? = nil
    @ExplicitNull var endHeartRateBPM: Int? = nil
    @ExplicitNull var hrAt60SecondsBPM: Int? = nil
    @ExplicitNull var hrAt120SecondsBPM: Int? = nil
    @ExplicitNull var heartRateRecovery60s: Int? = nil
    @ExplicitNull var heartRateRecovery120s: Int? = nil

    enum CodingKeys: String, CodingKey {
        case methodologyVersion = "methodology_version"
        case powerToHeartRateRatio = "power_to_heart_rate_ratio"
        case powerHROverlapDurationSeconds = "power_hr_overlap_duration_seconds"
        case aerobicDecouplingPercent = "aerobic_decoupling_percent"
        case aerobicDecouplingStatus = "aerobic_decoupling_status"
        case aerobicDecouplingReason = "aerobic_decoupling_reason"
        case firstHalfEfficiencyRatio = "first_half_efficiency_ratio"
        case secondHalfEfficiencyRatio = "second_half_efficiency_ratio"
        case endHeartRateBPM = "end_heart_rate_bpm"
        case hrAt60SecondsBPM = "hr_at_60s_bpm"
        case hrAt120SecondsBPM = "hr_at_120s_bpm"
        case heartRateRecovery60s = "heart_rate_recovery_60s"
        case heartRateRecovery120s = "heart_rate_recovery_120s"
    }
}

struct AnalyticsHeartRateZoneBucket: Codable, Equatable, Sendable {
    let zoneID: Int
    let name: String
    let rangeLabel: String
    let seconds: Int
    let sharePercent: Double
    let isOutOfRange: Bool

    enum CodingKeys: String, CodingKey {
        case zoneID = "zone_id"
        case name
        case rangeLabel = "range_label"
        case seconds
        case sharePercent = "share_percent"
        case isOutOfRange = "is_out_of_range"
    }
}

struct AnalyticsHeartRateZonesSummary: Codable, Equatable, Sendable {
    let method: String
    let maxHeartRateBPM: Int
    let maxHeartRateSource: String
    let buckets: [AnalyticsHeartRateZoneBucket]

    enum CodingKeys: String, CodingKey {
        case method
        case maxHeartRateBPM = "max_heart_rate_bpm"
        case maxHeartRateSource = "max_heart_rate_source"
        case buckets
    }
}

struct AnalyticsDataQuality: Codable, Equatable, Sendable {
    let hasTelemetryTrack: Bool
    let telemetryPointCount: Int
    @ExplicitNull var telemetryAverageIntervalSeconds: Double? = nil
    let heartRateSyncStatus: String
    @ExplicitNull var heartRateSyncedAt: String? = nil
    let heartRateSources: [String]
    let heartRateQualityTier: String
    @ExplicitNull var heartRateCoveragePercent: Double? = nil
    let validHeartRateSamples: Int
    let originalHeartRateSamplesTotal: Int
    @ExplicitNull var averageHeartRateIntervalSeconds: Double? = nil
    @ExplicitNull var maximumHeartRateGapSeconds: Double? = nil
    @ExplicitNull var monitoredHeartRateDurationSeconds: Double? = nil
    @ExplicitNull var missingHeartRateDurationSeconds: Double? = nil
    let interpolatedTelemetryHRPoints: Int
    let originalTelemetryHRPoints: Int
    @ExplicitNull var partialCoverageNote: String? = nil

    enum CodingKeys: String, CodingKey {
        case hasTelemetryTrack = "has_telemetry_track"
        case telemetryPointCount = "telemetry_point_count"
        case telemetryAverageIntervalSeconds = "telemetry_average_interval_seconds"
        case heartRateSyncStatus = "heart_rate_sync_status"
        case heartRateSyncedAt = "heart_rate_synced_at"
        case heartRateSources = "heart_rate_sources"
        case heartRateQualityTier = "heart_rate_quality_tier"
        case heartRateCoveragePercent = "heart_rate_coverage_percent"
        case validHeartRateSamples = "valid_heart_rate_samples"
        case originalHeartRateSamplesTotal = "original_heart_rate_samples_total"
        case averageHeartRateIntervalSeconds = "average_heart_rate_interval_seconds"
        case maximumHeartRateGapSeconds = "maximum_heart_rate_gap_seconds"
        case monitoredHeartRateDurationSeconds = "monitored_heart_rate_duration_seconds"
        case missingHeartRateDurationSeconds = "missing_heart_rate_duration_seconds"
        case interpolatedTelemetryHRPoints = "interpolated_telemetry_hr_points"
        case originalTelemetryHRPoints = "original_telemetry_hr_points"
        case partialCoverageNote = "partial_coverage_note"
    }
}

struct AnalyticsTelemetryPoint: Codable, Equatable, Sendable {
    let timestampUTC: String
    let elapsedSeconds: Int
    let state: String
    @ExplicitNull var speedKmh: Double? = nil
    @ExplicitNull var powerW: Int? = nil
    @ExplicitNull var cadenceRPM: Double? = nil
    @ExplicitNull var resistance: Int? = nil
    let accumulatedDistanceM: Int
    let accumulatedDistanceKm: Double
    @ExplicitNull var accumulatedEnergyKcal: Double? = nil
    @ExplicitNull var heartRateBPM: Int? = nil
    @ExplicitNull var heartRateIsInterpolated: Bool? = nil
    let source: String

    enum CodingKeys: String, CodingKey {
        case timestampUTC = "timestamp_utc"
        case elapsedSeconds = "elapsed_seconds"
        case state
        case speedKmh = "speed_kmh"
        case powerW = "power_w"
        case cadenceRPM = "cadence_rpm"
        case resistance
        case accumulatedDistanceM = "accumulated_distance_m"
        case accumulatedDistanceKm = "accumulated_distance_km"
        case accumulatedEnergyKcal = "accumulated_energy_kcal"
        case heartRateBPM = "heart_rate_bpm"
        case heartRateIsInterpolated = "heart_rate_is_interpolated"
        case source
    }
}

struct AnalyticsHeartRateSampleRecord: Codable, Equatable, Sendable {
    let timestampUTC: String
    let unixTimestamp: Double
    let elapsedSeconds: Double
    let bpm: Int
    @ExplicitNull var source: String? = nil
    let windowPhase: String
    let isInterpolated: Bool

    enum CodingKeys: String, CodingKey {
        case timestampUTC = "timestamp_utc"
        case unixTimestamp = "unix_timestamp"
        case elapsedSeconds = "elapsed_seconds"
        case bpm
        case source
        case windowPhase = "window_phase"
        case isInterpolated = "is_interpolated"
    }
}

// MARK: - Aggregated Statistics & Manifest

struct AnalyticsPeriodAggregate: Codable, Equatable, Sendable {
    let periodKey: String
    let periodStartDate: String
    let periodEndDate: String
    let workoutCount: Int
    let activeDays: Int
    let totalDistanceKm: Double
    let totalActiveDurationSeconds: Int
    @ExplicitNull var totalEstimatedEnergyKcal: Int? = nil
    @ExplicitNull var totalMechanicalWorkKJ: Double? = nil
    @ExplicitNull var timeWeightedAveragePowerW: Double? = nil
    @ExplicitNull var timeWeightedAverageHeartRateBPM: Double? = nil
    @ExplicitNull var maximumPowerW: Int? = nil
    @ExplicitNull var maximumHeartRateBPM: Int? = nil
    @ExplicitNull var averageCadenceRPM: Double? = nil
    @ExplicitNull var powerToHeartRateRatio: Double? = nil
    @ExplicitNull var averageAerobicDecouplingPercent: Double? = nil
    @ExplicitNull var averageHRR60: Double? = nil
    @ExplicitNull var averageHRR120: Double? = nil
    @ExplicitNull var heartRateCoveragePercent: Double? = nil
    let heartRateZones: [AnalyticsHeartRateZoneBucket]

    enum CodingKeys: String, CodingKey {
        case periodKey = "period_key"
        case periodStartDate = "period_start_date"
        case periodEndDate = "period_end_date"
        case workoutCount = "workout_count"
        case activeDays = "active_days"
        case totalDistanceKm = "total_distance_km"
        case totalActiveDurationSeconds = "total_active_duration_seconds"
        case totalEstimatedEnergyKcal = "total_estimated_energy_kcal"
        case totalMechanicalWorkKJ = "total_mechanical_work_kj"
        case timeWeightedAveragePowerW = "time_weighted_average_power_w"
        case timeWeightedAverageHeartRateBPM = "time_weighted_average_heart_rate_bpm"
        case maximumPowerW = "maximum_power_w"
        case maximumHeartRateBPM = "maximum_heart_rate_bpm"
        case averageCadenceRPM = "average_cadence_rpm"
        case powerToHeartRateRatio = "power_to_heart_rate_ratio"
        case averageAerobicDecouplingPercent = "average_aerobic_decoupling_percent"
        case averageHRR60 = "average_hrr60"
        case averageHRR120 = "average_hrr120"
        case heartRateCoveragePercent = "heart_rate_coverage_percent"
        case heartRateZones = "heart_rate_zones"
    }
}

struct AnalyticsAggregatesContainer: Codable, Equatable, Sendable {
    let methodologyVersion: String
    @ExplicitNull var overall: AnalyticsPeriodAggregate? = nil
    let daily: [AnalyticsPeriodAggregate]
    let weekly: [AnalyticsPeriodAggregate]
    let monthly: [AnalyticsPeriodAggregate]

    enum CodingKeys: String, CodingKey {
        case methodologyVersion = "methodology_version"
        case overall
        case daily
        case weekly
        case monthly
    }
}

struct AnalyticsExportManifest: Codable, Equatable, Sendable {
    let schema: String
    let appVersion: String
    let exportedAt: String
    let dateRange: AnalyticsDateRangeMetadata
    let timezone: String
    let includesPersonalProfile: Bool
    let files: [String]

    enum CodingKeys: String, CodingKey {
        case schema
        case appVersion = "app_version"
        case exportedAt = "exported_at"
        case dateRange = "date_range"
        case timezone
        case includesPersonalProfile = "includes_personal_profile"
        case files
    }
}
