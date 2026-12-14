import Foundation

/// Pure-Swift builder that assembles a versioned `AnalyticsExportDocument` (`indoorride.analytics.v1`)
/// from locally persisted rides, tracks, and optional fitness profile configuration.
enum AnalyticsDocumentBuilder {
    static func build(
        rides: [Ride],
        request: AnalyticsExportRequest,
        profileInput: AnalyticsExportProfileInput = AnalyticsExportProfileInput(),
        loadTrack: (UUID) -> RideTrack?,
        onProgress: ((AnalyticsExportProgress) -> Void)? = nil
    ) throws -> AnalyticsExportDocument {
        let filteredRides = AnalyticsDateRangeResolver.filterRides(rides, request: request)
        let resolvedRange = AnalyticsDateRangeResolver.resolve(request: request, rides: filteredRides)

        var workouts: [AnalyticsWorkoutRecord] = []
        workouts.reserveCapacity(filteredRides.count)
        var contributions: [AnalyticsWorkoutContribution] = []
        contributions.reserveCapacity(filteredRides.count)
        var trainerCounts: [String: Int] = [:]

        let total = filteredRides.count
        for (index, ride) in filteredRides.enumerated() {
            try Task.checkCancellation()

            if total > 0 {
                let fraction = (Double(index) / Double(total)) * 0.7
                onProgress?(AnalyticsExportProgress(
                    fractionCompleted: fraction,
                    message: "Analyzing workouts (\(index + 1)/\(total))…"
                ))
            }

            let track = loadTrack(ride.id)
            let built = buildWorkout(
                ride: ride,
                track: track,
                sections: request.sections,
                hrProfile: profileInput.heartRateProfile
            )
            workouts.append(built.record)
            contributions.append(built.contribution)
            trainerCounts[ride.device, default: 0] += 1
        }

        try Task.checkCancellation()

        let trainers = trainerCounts
            .map { AnalyticsTrainerInfo(name: $0.key, workoutCount: $0.value) }
            .sorted { lhs, rhs in
                if lhs.workoutCount != rhs.workoutCount {
                    return lhs.workoutCount > rhs.workoutCount
                }
                return lhs.name < rhs.name
            }

        let profile: AnalyticsFitnessProfile? = request.sections.includePersonalProfile
            ? buildFitnessProfile(input: profileInput, referenceDate: request.referenceDate)
            : nil

        let aggregates: AnalyticsAggregatesContainer? = request.sections.includeAggregatedStatistics
            ? AnalyticsAggregator.buildAggregates(from: contributions, timeZone: request.timeZone)
            : nil

        let dateRangeMeta = AnalyticsDateRangeMetadata(
            scope: request.scope.rawValue,
            startUTC: resolvedRange.start.map(AnalyticsTimestampFormatter.utcISO8601),
            endUTC: resolvedRange.end.map(AnalyticsTimestampFormatter.utcISO8601),
            workoutCount: workouts.count
        )

        return AnalyticsExportDocument(
            schema: AnalyticsExportDocument.schemaIdentifier,
            appVersion: request.appVersion,
            exportedAt: AnalyticsTimestampFormatter.utcISO8601(request.referenceDate),
            dateRange: dateRangeMeta,
            timezone: request.timeZone.identifier,
            units: .standard,
            methodology: .standard(
                maxInterpolationGapSeconds: profileInput.heartRateProfile.clampedMaxInterpolationGapSeconds
            ),
            trainers: trainers,
            profile: profile,
            aggregates: aggregates,
            workouts: workouts
        )
    }

    // MARK: - Single Workout Assembly

    private static func buildWorkout(
        ride: Ride,
        track: RideTrack?,
        sections: AnalyticsExportSections,
        hrProfile: HeartRateProfileConfig
    ) -> (record: AnalyticsWorkoutRecord, contribution: AnalyticsWorkoutContribution) {
        let dedupedPoints = deduplicateTrackPoints(track?.points ?? [])
        let startDate = ride.date
        let startTS = startDate.timeIntervalSince1970
        let activeSeconds = max(0, ride.seconds)
        let wallEndDate = ride.resolvedEndDate
        let wallElapsed = max(0, Int(wallEndDate.timeIntervalSince(startDate).rounded()))
        let maxTrackT = dedupedPoints.last?.t ?? 0
        let totalElapsedSeconds = max(activeSeconds, wallElapsed, maxTrackT)
        let pausedDurationSeconds = max(0, totalElapsedSeconds - activeSeconds)
        let pauseIntervals = detectPauseIntervals(points: dedupedPoints)

        let rawSamples = track?.rawHeartRateSamples
        let sanitizedRawSamples = HeartRateQualityAnalyzer.sanitize(samples: rawSamples ?? [])
        let effectiveHRSamples: [HeartRateSample] = sanitizedRawSamples.isEmpty
            ? HeartRateQualityAnalyzer.fallbackSamples(from: dedupedPoints, rideStartDate: startDate)
            : sanitizedRawSamples

        let syncedAt = track?.heartRateSyncedAt ?? ride.hrSyncedAt
        let perfSummary = RidePerformanceAnalyzer.analyze(
            ride: ride,
            points: dedupedPoints,
            rawHeartRateSamples: rawSamples,
            lastSyncedAt: syncedAt,
            heartRateProfile: hrProfile
        )
        let hrSeries = HeartRateQualityAnalyzer.analyze(
            rawSamples: effectiveHRSamples,
            workoutStartDate: startDate,
            workoutEndDate: wallEndDate,
            maxInterpolationGapSeconds: hrProfile.clampedMaxInterpolationGapSeconds,
            lastSyncedAt: syncedAt
        )
        let cardio = perfSummary.cardiovascular

        let summaryModel: AnalyticsWorkoutSummary? = sections.includeWorkoutSummaries
            ? buildSummary(ride: ride, points: dedupedPoints, perfSummary: perfSummary, cardio: cardio)
            : nil

        let analyticsModel: AnalyticsCardiovascularMetrics? = sections.includeCardiovascularMetrics
            ? buildCardiovascular(cardio: cardio)
            : nil

        let hrZonesModel: AnalyticsHeartRateZonesSummary? = sections.includeHeartRateZones
            ? buildHeartRateZones(cardio: cardio)
            : nil

        let qualityModel: AnalyticsDataQuality? = sections.includeDataQuality
            ? buildDataQuality(
                ride: ride,
                points: dedupedPoints,
                sanitizedRawSamples: sanitizedRawSamples,
                hrSeries: hrSeries,
                syncedAt: syncedAt
            )
            : nil

        let telemetryModels: [AnalyticsTelemetryPoint]? = sections.includeOriginalTelemetry
            ? buildTelemetry(points: dedupedPoints, startTS: startTS)
            : nil

        let hrSampleModels: [AnalyticsHeartRateSampleRecord]? = sections.includeOriginalHeartRate
            ? buildHeartRateSamples(
                samples: sanitizedRawSamples,
                startTS: startTS,
                endTS: wallEndDate.timeIntervalSince1970
            )
            : nil

        let record = AnalyticsWorkoutRecord(
            id: ride.id.uuidString,
            startedAt: AnalyticsTimestampFormatter.utcISO8601(startDate),
            endedAt: AnalyticsTimestampFormatter.utcISO8601(wallEndDate),
            trainer: ride.device,
            recordingMode: ride.wasPassive == true ? "passive" : "active",
            activeDurationSeconds: activeSeconds,
            totalElapsedDurationSeconds: totalElapsedSeconds,
            pausedDurationSeconds: pausedDurationSeconds,
            pauseIntervals: pauseIntervals,
            summary: summaryModel,
            analytics: analyticsModel,
            heartRateZones: hrZonesModel,
            dataQuality: qualityModel,
            telemetry: telemetryModels,
            heartRateSamples: hrSampleModels
        )

        let contribution = buildContribution(
            ride: ride,
            points: dedupedPoints,
            perfSummary: perfSummary,
            hrSeries: hrSeries,
            cardio: cardio,
            windowSeconds: max(0, wallEndDate.timeIntervalSince(startDate))
        )

        return (record, contribution)
    }

    private static func buildSummary(
        ride: Ride,
        points: [RideTrackPoint],
        perfSummary: RidePerformanceSummary,
        cardio: CardiovascularSummary?
    ) -> AnalyticsWorkoutSummary {
        let maxSpeed = ride.peakSpeed ?? points.compactMap(\.speed).filter { $0 > 0 }.max()
        let maxPower = ride.peakPower ?? points.compactMap(\.power).filter { $0 > 0 }.max()
        let avgHR = cardio?.timeWeightedAverageHR ?? ride.averageHeartRate
        let maxHR = cardio?.maxHR ?? ride.maxHeartRate
        let minHR = cardio?.minHR
        let avgRes = perfSummary.averageResistance ?? ride.averageResistance
        let workKJ = perfSummary.mechanicalWorkKJ ?? ride.resolvedMechanicalWorkKJ
        let estimatedEnergy = ride.calories.flatMap { $0 > 0 ? $0 : nil }

        return AnalyticsWorkoutSummary(
            distanceKm: AnalyticsTimestampFormatter.round(ride.kilometers, places: 3) ?? 0,
            distanceM: max(0, ride.meters),
            averageSpeedKmh: AnalyticsTimestampFormatter.round(ride.averageSpeedKmh, places: 2),
            maximumSpeedKmh: AnalyticsTimestampFormatter.round(maxSpeed, places: 2),
            averagePowerW: ride.averagePower,
            maximumPowerW: maxPower,
            averageCadenceRPM: AnalyticsTimestampFormatter.round(ride.averageCadence, places: 1),
            averageResistance: AnalyticsTimestampFormatter.round(avgRes, places: 2),
            maximumResistance: perfSummary.maxResistance,
            averageHeartRateBPM: avgHR,
            maximumHeartRateBPM: maxHR,
            minimumHeartRateBPM: minHR,
            mechanicalWorkKJ: AnalyticsTimestampFormatter.round(workKJ, places: 2),
            estimatedEnergyKcal: estimatedEnergy
        )
    }

    private static func buildCardiovascular(cardio: CardiovascularSummary?) -> AnalyticsCardiovascularMetrics? {
        guard let cardio else { return nil }
        let status: String
        let reason: String?
        let decouplingPct: Double?
        let firstHalf: Double?
        let secondHalf: Double?

        switch cardio.aerobicDecoupling {
        case .measured(let percent, let ef1, let ef2):
            status = "measured"
            reason = nil
            decouplingPct = AnalyticsTimestampFormatter.round(percent, places: 2)
            firstHalf = AnalyticsTimestampFormatter.round(ef1, places: 3)
            secondHalf = AnalyticsTimestampFormatter.round(ef2, places: 3)
        case .insufficientData(let why):
            status = "insufficient_data"
            reason = why.rawValue
            decouplingPct = nil
            firstHalf = nil
            secondHalf = nil
        }

        return AnalyticsCardiovascularMetrics(
            methodologyVersion: "cardio.v1",
            powerToHeartRateRatio: AnalyticsTimestampFormatter.round(cardio.powerToHRRatio, places: 3),
            powerHROverlapDurationSeconds: cardio.overlapDurationSeconds > 0
                ? AnalyticsTimestampFormatter.round(cardio.overlapDurationSeconds, places: 1)
                : nil,
            aerobicDecouplingPercent: decouplingPct,
            aerobicDecouplingStatus: status,
            aerobicDecouplingReason: reason,
            firstHalfEfficiencyRatio: firstHalf,
            secondHalfEfficiencyRatio: secondHalf,
            endHeartRateBPM: cardio.heartRateRecovery.endHeartRate,
            hrAt60SecondsBPM: cardio.heartRateRecovery.hrAt60Seconds,
            hrAt120SecondsBPM: cardio.heartRateRecovery.hrAt120Seconds,
            heartRateRecovery60s: cardio.heartRateRecovery.hrr60,
            heartRateRecovery120s: cardio.heartRateRecovery.hrr120
        )
    }

    private static func buildHeartRateZones(cardio: CardiovascularSummary?) -> AnalyticsHeartRateZonesSummary? {
        guard let cardio, !cardio.heartRateZones.isEmpty else { return nil }
        let buckets = cardio.heartRateZones.map { bucket in
            AnalyticsHeartRateZoneBucket(
                zoneID: bucket.id,
                name: bucket.name,
                rangeLabel: bucket.rangeLabel,
                seconds: bucket.seconds,
                sharePercent: AnalyticsTimestampFormatter.round(bucket.share * 100.0, places: 2) ?? 0,
                isOutOfRange: bucket.isOutOfRange
            )
        }
        return AnalyticsHeartRateZonesSummary(
            method: cardio.zoneMethod == .karvonen ? "karvonen" : "percent_max_hr",
            maxHeartRateBPM: cardio.resolvedMaxHR.bpm,
            maxHeartRateSource: cardio.resolvedMaxHR.source.rawValue,
            buckets: buckets
        )
    }

    private static func buildDataQuality(
        ride: Ride,
        points: [RideTrackPoint],
        sanitizedRawSamples: [HeartRateSample],
        hrSeries: HeartRateSeriesAnalysis,
        syncedAt: Date?
    ) -> AnalyticsDataQuality {
        let telemetryAvgInterval: Double?
        if points.count >= 2 {
            var sum = 0.0
            for index in 1..<points.count {
                sum += Double(points[index].t - points[index - 1].t)
            }
            telemetryAvgInterval = sum / Double(points.count - 1)
        } else {
            telemetryAvgInterval = nil
        }

        let interpolatedCount = points.filter { ($0.heartRate ?? 0) > 0 && $0.heartRateIsInterpolated == true }.count
        let originalTelemetryHRCount = points.filter { ($0.heartRate ?? 0) > 0 && $0.heartRateIsInterpolated != true }.count
        let sources = Array(Set(sanitizedRawSamples.compactMap { $0.source?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()

        let syncStatus: String
        if syncedAt != nil {
            syncStatus = "synced"
        } else if hrSeries.quality.originalSampleCount > 0 {
            syncStatus = "track_only"
        } else {
            syncStatus = "not_synced"
        }

        let hasHR = hrSeries.quality.originalSampleCount > 0
        let coverage: Double? = hasHR ? AnalyticsTimestampFormatter.round(hrSeries.quality.coveragePercent, places: 2) : nil
        let partialNote: String? = if !hasHR {
            "No valid heart rate measurements recorded for this workout."
        } else if hrSeries.quality.coveragePercent < 85.0 {
            String(
                format: "Partial heart rate coverage (%.1f%% of workout duration; max gap %.0fs).",
                hrSeries.quality.coveragePercent,
                hrSeries.quality.maxGapSeconds
            )
        } else {
            nil
        }

        return AnalyticsDataQuality(
            hasTelemetryTrack: !points.isEmpty,
            telemetryPointCount: points.count,
            telemetryAverageIntervalSeconds: AnalyticsTimestampFormatter.round(telemetryAvgInterval, places: 2),
            heartRateSyncStatus: syncStatus,
            heartRateSyncedAt: syncedAt.map(AnalyticsTimestampFormatter.utcISO8601),
            heartRateSources: sources,
            heartRateQualityTier: hrSeries.quality.qualityTier.rawValue,
            heartRateCoveragePercent: coverage,
            validHeartRateSamples: hrSeries.quality.originalSampleCount,
            originalHeartRateSamplesTotal: sanitizedRawSamples.count,
            averageHeartRateIntervalSeconds: AnalyticsTimestampFormatter.round(hrSeries.quality.averageSamplingIntervalSeconds, places: 2),
            maximumHeartRateGapSeconds: hasHR ? AnalyticsTimestampFormatter.round(hrSeries.quality.maxGapSeconds, places: 1) : nil,
            monitoredHeartRateDurationSeconds: hasHR ? AnalyticsTimestampFormatter.round(hrSeries.quality.monitoredDurationSeconds, places: 1) : nil,
            missingHeartRateDurationSeconds: hasHR ? AnalyticsTimestampFormatter.round(hrSeries.quality.missingDurationSeconds, places: 1) : nil,
            interpolatedTelemetryHRPoints: interpolatedCount,
            originalTelemetryHRPoints: originalTelemetryHRCount,
            partialCoverageNote: partialNote
        )
    }

    private static func buildTelemetry(points: [RideTrackPoint], startTS: TimeInterval) -> [AnalyticsTelemetryPoint] {
        points.map { point in
            let validHR = point.heartRate.flatMap { $0 > 0 ? $0 : nil }
            let hrInterpolated: Bool? = validHR != nil ? (point.heartRateIsInterpolated ?? false) : nil
            return AnalyticsTelemetryPoint(
                timestampUTC: AnalyticsTimestampFormatter.utcISO8601(unixSeconds: startTS + Double(point.t)),
                elapsedSeconds: point.t,
                state: "active",
                speedKmh: AnalyticsTimestampFormatter.round(point.speed, places: 2),
                powerW: point.power,
                cadenceRPM: AnalyticsTimestampFormatter.round(point.cadence, places: 1),
                resistance: point.resistance,
                accumulatedDistanceM: max(0, point.meters),
                accumulatedDistanceKm: AnalyticsTimestampFormatter.round(Double(max(0, point.meters)) / 1000.0, places: 4) ?? 0,
                accumulatedEnergyKcal: nil,
                heartRateBPM: validHR,
                heartRateIsInterpolated: hrInterpolated,
                source: "ftms_trainer"
            )
        }
    }

    private static func buildHeartRateSamples(
        samples: [HeartRateSample],
        startTS: TimeInterval,
        endTS: TimeInterval
    ) -> [AnalyticsHeartRateSampleRecord] {
        samples.map { sample in
            let phase: String
            if sample.ts < startTS {
                phase = "pre_workout"
            } else if sample.ts > endTS {
                phase = "post_workout_recovery"
            } else {
                phase = "in_workout"
            }
            return AnalyticsHeartRateSampleRecord(
                timestampUTC: AnalyticsTimestampFormatter.utcISO8601(unixSeconds: sample.ts),
                unixTimestamp: sample.ts,
                elapsedSeconds: AnalyticsTimestampFormatter.round(sample.ts - startTS, places: 2) ?? 0,
                bpm: sample.bpm,
                source: sample.source,
                windowPhase: phase,
                isInterpolated: false
            )
        }
    }

    // MARK: - Contribution & Helpers

    private static func buildContribution(
        ride: Ride,
        points: [RideTrackPoint],
        perfSummary: RidePerformanceSummary,
        hrSeries: HeartRateSeriesAnalysis,
        cardio: CardiovascularSummary?,
        windowSeconds: Double
    ) -> AnalyticsWorkoutContribution {
        var powerSum = 0.0
        var powerSecs = 0.0
        var cadenceSum = 0.0
        var cadenceSecs = 0.0

        if points.count >= 2 {
            for index in 1..<points.count {
                let prev = points[index - 1]
                let curr = points[index]
                let dt = Double(curr.t - prev.t)
                guard dt > 0, dt <= 10 else { continue }
                if let p1 = prev.power, let p2 = curr.power, p1 >= 0, p2 >= 0 {
                    powerSum += (Double(p1 + p2) / 2.0) * dt
                    powerSecs += dt
                }
                if let c1 = prev.cadence, let c2 = curr.cadence, c1 > 0, c2 > 0 {
                    cadenceSum += ((c1 + c2) / 2.0) * dt
                    cadenceSecs += dt
                }
            }
        }

        if powerSecs == 0, let avgP = ride.averagePower, avgP > 0, ride.seconds > 0 {
            powerSum = Double(avgP) * Double(ride.seconds)
            powerSecs = Double(ride.seconds)
        }
        if cadenceSecs == 0, let avgC = ride.averageCadence, avgC > 0, ride.seconds > 0 {
            cadenceSum = avgC * Double(ride.seconds)
            cadenceSecs = Double(ride.seconds)
        }

        var hrSum = 0.0
        var hrSecs = 0.0
        for segment in hrSeries.validSegments {
            hrSum += segment.averageBPM * segment.duration
            hrSecs += segment.duration
        }
        var hrMonitored = hrSeries.quality.monitoredDurationSeconds
        if hrSecs == 0, let avgHR = ride.averageHeartRate, avgHR > 0, ride.seconds > 0 {
            let coverageRatio = min(max((ride.hrCoveragePercent ?? 100.0) / 100.0, 0), 1)
            let weight = Double(ride.seconds) * coverageRatio
            hrSum = Double(avgHR) * weight
            hrSecs = weight
            hrMonitored = weight
        }

        let overlap = cardio?.overlapDurationSeconds ?? 0
        let pToHRSum = (cardio?.powerToHRRatio ?? 0) * (cardio?.powerToHRRatio != nil ? overlap : 0)
        let pToHRSecs = cardio?.powerToHRRatio != nil ? overlap : 0

        let decouplingPct = cardio?.aerobicDecoupling.percentValue
        let decouplingSum = (decouplingPct ?? 0) * (decouplingPct != nil ? overlap : 0)
        let decouplingSecs = decouplingPct != nil ? overlap : 0

        return AnalyticsWorkoutContribution(
            rideDate: ride.date,
            activeDurationSeconds: max(0, ride.seconds),
            distanceMeters: max(0, ride.meters),
            estimatedEnergyKcal: ride.calories.flatMap { $0 > 0 ? $0 : nil },
            mechanicalWorkKJ: perfSummary.mechanicalWorkKJ ?? ride.resolvedMechanicalWorkKJ,
            powerWeightedSum: powerSum,
            powerWeightSeconds: powerSecs,
            maxPowerW: ride.peakPower ?? points.compactMap(\.power).filter { $0 > 0 }.max(),
            cadenceWeightedSum: cadenceSum,
            cadenceWeightSeconds: cadenceSecs,
            hrWeightedSum: hrSum,
            hrWeightSeconds: hrSecs,
            hrMonitoredSeconds: hrMonitored,
            hrWindowSeconds: max(Double(ride.seconds), windowSeconds),
            maxHeartRateBPM: cardio?.maxHR ?? ride.maxHeartRate,
            powerToHRWeightedSum: pToHRSum,
            powerToHRWeightSeconds: pToHRSecs,
            decouplingWeightedSum: decouplingSum,
            decouplingWeightSeconds: decouplingSecs,
            hrr60: cardio?.heartRateRecovery.hrr60,
            hrr120: cardio?.heartRateRecovery.hrr120,
            heartRateZones: cardio?.heartRateZones ?? []
        )
    }

    private static func buildFitnessProfile(
        input: AnalyticsExportProfileInput,
        referenceDate: Date
    ) -> AnalyticsFitnessProfile {
        let hr = input.heartRateProfile
        let ageSource: String
        if hr.birthDate != nil {
            ageSource = "manual"
        } else if hr.age != nil {
            ageSource = "manual"
        } else {
            ageSource = "estimated"
        }

        let rhrSource = hr.restingHeartRate != nil ? "manual" : "estimated"
        let resolvedMax = hr.resolvedMaxHR(asOf: referenceDate)
        let resolvedZones = hr.resolvedZones(asOf: referenceDate)
        let zoneDefs = resolvedZones.map { zone in
            AnalyticsHRZoneDefinition(
                zoneID: zone.id,
                name: zone.name,
                lowerPercent: zone.lowerPercent,
                upperPercent: zone.upperPercent,
                lowerBPM: zone.lowerBPM,
                upperBPM: zone.upperBPM
            )
        }

        let goals: AnalyticsFitnessGoals? = input.dailyDistanceMilestonesKm.isEmpty
            ? nil
            : AnalyticsFitnessGoals(dailyDistanceMilestonesKm: input.dailyDistanceMilestonesKm.sorted())

        return AnalyticsFitnessProfile(
            age: AnalyticsProfileValue(
                value: hr.effectiveAge(asOf: referenceDate),
                source: ageSource,
                measuredAt: nil
            ),
            heightCm: AnalyticsProfileValue(value: nil, source: "unavailable", measuredAt: nil),
            weightKg: AnalyticsProfileValue(
                value: AnalyticsTimestampFormatter.round(input.riderWeightKg, places: 1),
                source: "manual",
                measuredAt: nil
            ),
            restingHeartRateBPM: AnalyticsProfileValue(
                value: hr.effectiveRestingHR,
                source: rhrSource,
                measuredAt: nil
            ),
            maximumHeartRateBPM: AnalyticsProfileValue(
                value: resolvedMax.bpm,
                source: resolvedMax.source.rawValue,
                measuredAt: nil
            ),
            heartRateZoneConfig: AnalyticsHeartRateZoneConfig(
                method: hr.zoneMethod == .karvonen ? "karvonen" : "percent_max_hr",
                maxInterpolationGapSeconds: hr.clampedMaxInterpolationGapSeconds,
                zones: zoneDefs
            ),
            bodyWeightHistory: [],
            fitnessGoals: goals
        )
    }

    /// Sorts points ascending by `t` and deduplicates identical `t` values by keeping the last entry.
    static func deduplicateTrackPoints(_ points: [RideTrackPoint]) -> [RideTrackPoint] {
        guard !points.isEmpty else { return [] }
        let sorted = points.sorted { $0.t < $1.t }
        var result: [RideTrackPoint] = []
        result.reserveCapacity(sorted.count)
        for point in sorted {
            if let last = result.last, last.t == point.t {
                result[result.count - 1] = point
            } else {
                result.append(point)
            }
        }
        return result
    }

    private static func detectPauseIntervals(points: [RideTrackPoint]) -> [AnalyticsPauseInterval] {
        guard points.count >= 2 else { return [] }
        var pauses: [AnalyticsPauseInterval] = []
        for index in 1..<points.count {
            let prev = points[index - 1]
            let curr = points[index]
            let gap = curr.t - prev.t
            if gap > 10 {
                pauses.append(
                    AnalyticsPauseInterval(
                        startElapsedSeconds: prev.t,
                        endElapsedSeconds: curr.t,
                        durationSeconds: gap,
                        source: "detected_from_telemetry_gap"
                    )
                )
            }
        }
        return pauses
    }
}
