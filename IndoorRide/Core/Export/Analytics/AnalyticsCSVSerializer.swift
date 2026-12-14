import Foundation

/// Pure-Swift RFC 4180 CSV serializer producing relational datasets joined by `workout_id`.
enum AnalyticsCSVSerializer {
    struct DatasetFile: Equatable, Sendable {
        let filename: String
        let content: String
    }

    static func generateDatasets(
        from document: AnalyticsExportDocument,
        sections: AnalyticsExportSections
    ) -> [DatasetFile] {
        var files: [DatasetFile] = []

        if sections.includeWorkoutSummaries {
            files.append(DatasetFile(filename: "workouts.csv", content: serializeWorkouts(document.workouts)))
        }
        if sections.includeOriginalTelemetry {
            files.append(DatasetFile(filename: "telemetry.csv", content: serializeTelemetry(document.workouts)))
        }
        if sections.includeOriginalHeartRate {
            files.append(DatasetFile(filename: "heart_rate.csv", content: serializeHeartRate(document.workouts)))
        }
        if sections.includeCardiovascularMetrics || sections.includeDataQuality {
            files.append(DatasetFile(
                filename: "cardiovascular_analytics.csv",
                content: serializeCardiovascular(document.workouts)
            ))
        }
        if sections.includeHeartRateZones {
            files.append(DatasetFile(filename: "heart_rate_zones.csv", content: serializeHeartRateZones(document.workouts)))
        }
        if sections.includeAggregatedStatistics, let aggregates = document.aggregates {
            files.append(DatasetFile(filename: "daily_summary.csv", content: serializePeriodAggregates(aggregates.daily)))
            files.append(DatasetFile(filename: "weekly_summary.csv", content: serializePeriodAggregates(aggregates.weekly)))
            if !aggregates.monthly.isEmpty {
                files.append(DatasetFile(filename: "monthly_summary.csv", content: serializePeriodAggregates(aggregates.monthly)))
            }
        }

        return files
    }

    // MARK: - Individual CSV Tables

    static func serializeWorkouts(_ workouts: [AnalyticsWorkoutRecord]) -> String {
        let header = [
            "workout_id", "started_at_utc", "ended_at_utc", "trainer", "recording_mode",
            "active_duration_s", "total_elapsed_duration_s", "paused_duration_s",
            "distance_km", "distance_m", "average_speed_kmh", "maximum_speed_kmh",
            "average_power_w", "maximum_power_w", "average_cadence_rpm",
            "average_resistance", "maximum_resistance",
            "average_heart_rate_bpm", "maximum_heart_rate_bpm", "minimum_heart_rate_bpm",
            "mechanical_work_kj", "estimated_energy_kcal"
        ]
        var lines: [String] = [header.joined(separator: ",")]
        lines.reserveCapacity(workouts.count + 1)

        for w in workouts {
            let s = w.summary
            let row: [String] = [
                csvEscape(w.id),
                csvEscape(w.startedAt),
                csvEscape(w.endedAt),
                csvEscape(w.trainer),
                csvEscape(w.recordingMode),
                String(w.activeDurationSeconds),
                String(w.totalElapsedDurationSeconds),
                String(w.pausedDurationSeconds),
                fmtDouble(s?.distanceKm, places: 3),
                fmtInt(s?.distanceM),
                fmtDouble(s?.averageSpeedKmh, places: 2),
                fmtDouble(s?.maximumSpeedKmh, places: 2),
                fmtInt(s?.averagePowerW),
                fmtInt(s?.maximumPowerW),
                fmtDouble(s?.averageCadenceRPM, places: 1),
                fmtDouble(s?.averageResistance, places: 2),
                fmtInt(s?.maximumResistance),
                fmtInt(s?.averageHeartRateBPM),
                fmtInt(s?.maximumHeartRateBPM),
                fmtInt(s?.minimumHeartRateBPM),
                fmtDouble(s?.mechanicalWorkKJ, places: 2),
                fmtInt(s?.estimatedEnergyKcal)
            ]
            lines.append(row.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func serializeTelemetry(_ workouts: [AnalyticsWorkoutRecord]) -> String {
        let header = [
            "workout_id", "timestamp_utc", "elapsed_s", "state",
            "speed_kmh", "power_w", "cadence_rpm", "resistance",
            "accumulated_distance_m", "accumulated_distance_km",
            "accumulated_energy_kcal", "heart_rate_bpm", "heart_rate_is_interpolated", "source"
        ]
        var lines: [String] = [header.joined(separator: ",")]
        let totalPoints = workouts.reduce(0) { $0 + ($1.telemetry?.count ?? 0) }
        lines.reserveCapacity(totalPoints + 1)

        for w in workouts {
            guard let telemetry = w.telemetry else { continue }
            let wid = csvEscape(w.id)
            for p in telemetry {
                let row: [String] = [
                    wid,
                    csvEscape(p.timestampUTC),
                    String(p.elapsedSeconds),
                    csvEscape(p.state),
                    fmtDouble(p.speedKmh, places: 2),
                    fmtInt(p.powerW),
                    fmtDouble(p.cadenceRPM, places: 1),
                    fmtInt(p.resistance),
                    String(p.accumulatedDistanceM),
                    fmtDouble(p.accumulatedDistanceKm, places: 4),
                    fmtDouble(p.accumulatedEnergyKcal, places: 2),
                    fmtInt(p.heartRateBPM),
                    fmtBool(p.heartRateIsInterpolated),
                    csvEscape(p.source)
                ]
                lines.append(row.joined(separator: ","))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func serializeHeartRate(_ workouts: [AnalyticsWorkoutRecord]) -> String {
        let header = [
            "workout_id", "timestamp_utc", "unix_timestamp", "elapsed_s",
            "bpm", "source", "window_phase", "is_interpolated"
        ]
        var lines: [String] = [header.joined(separator: ",")]
        let totalSamples = workouts.reduce(0) { $0 + ($1.heartRateSamples?.count ?? 0) }
        lines.reserveCapacity(totalSamples + 1)

        for w in workouts {
            guard let samples = w.heartRateSamples else { continue }
            let wid = csvEscape(w.id)
            for s in samples {
                let row: [String] = [
                    wid,
                    csvEscape(s.timestampUTC),
                    fmtDouble(s.unixTimestamp, places: 3),
                    fmtDouble(s.elapsedSeconds, places: 2),
                    String(s.bpm),
                    csvEscape(s.source ?? ""),
                    csvEscape(s.windowPhase),
                    s.isInterpolated ? "true" : "false"
                ]
                lines.append(row.joined(separator: ","))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func serializeCardiovascular(_ workouts: [AnalyticsWorkoutRecord]) -> String {
        let header = [
            "workout_id", "started_at_utc", "methodology_version",
            "power_to_hr_ratio", "power_hr_overlap_s",
            "aerobic_decoupling_percent", "aerobic_decoupling_status", "aerobic_decoupling_reason",
            "first_half_ef", "second_half_ef",
            "end_hr_bpm", "hr_at_60s_bpm", "hr_at_120s_bpm", "hrr_60s", "hrr_120s",
            "hr_sync_status", "hr_synced_at_utc", "hr_quality_tier",
            "hr_coverage_percent", "valid_hr_samples", "max_hr_gap_s",
            "monitored_hr_s", "missing_hr_s", "interpolated_telemetry_hr_points"
        ]
        var lines: [String] = [header.joined(separator: ",")]
        lines.reserveCapacity(workouts.count + 1)

        for w in workouts {
            let a = w.analytics
            let q = w.dataQuality
            let row: [String] = [
                csvEscape(w.id),
                csvEscape(w.startedAt),
                csvEscape(a?.methodologyVersion ?? ""),
                fmtDouble(a?.powerToHeartRateRatio, places: 3),
                fmtDouble(a?.powerHROverlapDurationSeconds, places: 1),
                fmtDouble(a?.aerobicDecouplingPercent, places: 2),
                csvEscape(a?.aerobicDecouplingStatus ?? ""),
                csvEscape(a?.aerobicDecouplingReason ?? ""),
                fmtDouble(a?.firstHalfEfficiencyRatio, places: 3),
                fmtDouble(a?.secondHalfEfficiencyRatio, places: 3),
                fmtInt(a?.endHeartRateBPM),
                fmtInt(a?.hrAt60SecondsBPM),
                fmtInt(a?.hrAt120SecondsBPM),
                fmtInt(a?.heartRateRecovery60s),
                fmtInt(a?.heartRateRecovery120s),
                csvEscape(q?.heartRateSyncStatus ?? ""),
                csvEscape(q?.heartRateSyncedAt ?? ""),
                csvEscape(q?.heartRateQualityTier ?? ""),
                fmtDouble(q?.heartRateCoveragePercent, places: 2),
                fmtInt(q?.validHeartRateSamples),
                fmtDouble(q?.maximumHeartRateGapSeconds, places: 1),
                fmtDouble(q?.monitoredHeartRateDurationSeconds, places: 1),
                fmtDouble(q?.missingHeartRateDurationSeconds, places: 1),
                fmtInt(q?.interpolatedTelemetryHRPoints)
            ]
            lines.append(row.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func serializeHeartRateZones(_ workouts: [AnalyticsWorkoutRecord]) -> String {
        let header = [
            "workout_id", "started_at_utc", "zone_method", "max_hr_bpm", "max_hr_source",
            "zone_id", "zone_name", "range_label", "seconds", "share_percent", "is_out_of_range"
        ]
        var lines: [String] = [header.joined(separator: ",")]

        for w in workouts {
            guard let zones = w.heartRateZones else { continue }
            for b in zones.buckets {
                let row: [String] = [
                    csvEscape(w.id),
                    csvEscape(w.startedAt),
                    csvEscape(zones.method),
                    String(zones.maxHeartRateBPM),
                    csvEscape(zones.maxHeartRateSource),
                    String(b.zoneID),
                    csvEscape(b.name),
                    csvEscape(b.rangeLabel),
                    String(b.seconds),
                    fmtDouble(b.sharePercent, places: 2),
                    b.isOutOfRange ? "true" : "false"
                ]
                lines.append(row.joined(separator: ","))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func serializePeriodAggregates(_ aggregates: [AnalyticsPeriodAggregate]) -> String {
        let header = [
            "period_key", "period_start_date", "period_end_date",
            "workout_count", "active_days", "total_distance_km", "total_active_duration_s",
            "total_estimated_energy_kcal", "total_mechanical_work_kj",
            "time_weighted_avg_power_w", "time_weighted_avg_hr_bpm",
            "maximum_power_w", "maximum_hr_bpm", "average_cadence_rpm",
            "power_to_hr_ratio", "avg_aerobic_decoupling_percent",
            "avg_hrr_60s", "avg_hrr_120s", "hr_coverage_percent",
            "z1_seconds", "z2_seconds", "z3_seconds", "z4_seconds", "z5_seconds"
        ]
        var lines: [String] = [header.joined(separator: ",")]
        lines.reserveCapacity(aggregates.count + 1)

        for agg in aggregates {
            let zoneMap = Dictionary(uniqueKeysWithValues: agg.heartRateZones.map { ($0.zoneID, $0.seconds) })
            let row: [String] = [
                csvEscape(agg.periodKey),
                csvEscape(agg.periodStartDate),
                csvEscape(agg.periodEndDate),
                String(agg.workoutCount),
                String(agg.activeDays),
                fmtDouble(agg.totalDistanceKm, places: 3),
                String(agg.totalActiveDurationSeconds),
                fmtInt(agg.totalEstimatedEnergyKcal),
                fmtDouble(agg.totalMechanicalWorkKJ, places: 2),
                fmtDouble(agg.timeWeightedAveragePowerW, places: 2),
                fmtDouble(agg.timeWeightedAverageHeartRateBPM, places: 2),
                fmtInt(agg.maximumPowerW),
                fmtInt(agg.maximumHeartRateBPM),
                fmtDouble(agg.averageCadenceRPM, places: 2),
                fmtDouble(agg.powerToHeartRateRatio, places: 3),
                fmtDouble(agg.averageAerobicDecouplingPercent, places: 2),
                fmtDouble(agg.averageHRR60, places: 1),
                fmtDouble(agg.averageHRR120, places: 1),
                fmtDouble(agg.heartRateCoveragePercent, places: 2),
                fmtInt(zoneMap[1]),
                fmtInt(zoneMap[2]),
                fmtInt(zoneMap[3]),
                fmtInt(zoneMap[4]),
                fmtInt(zoneMap[5])
            ]
            lines.append(row.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Formatting Helpers

    private static func csvEscape(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        }
        return value
    }

    private static func fmtInt(_ value: Int?) -> String {
        value.map(String.init) ?? ""
    }

    private static func fmtDouble(_ value: Double?, places: Int) -> String {
        guard let value, value.isFinite else { return "" }
        return String(format: "%.\(places)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private static func fmtBool(_ value: Bool?) -> String {
        guard let value else { return "" }
        return value ? "true" : "false"
    }
}
