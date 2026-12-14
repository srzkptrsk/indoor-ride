#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
TEMP_DIR=$(mktemp -d)
trap 'rm -rf "$TEMP_DIR"' EXIT
swiftc \
  -module-cache-path "$TEMP_DIR/cache" \
  IndoorRide/Core/FTMS/BikeData.swift \
  IndoorRide/Core/FTMS/FTMSParser.swift \
  IndoorRide/Core/FTMS/DistanceTracker.swift \
  IndoorRide/Core/FTMS/CyclingPhysics.swift \
  IndoorRide/Core/FTMS/RidePerformanceAnalyzer.swift \
  IndoorRide/Core/FTMS/TelemetrySanitizer.swift \
  IndoorRide/Core/FTMS/HeartRateTrackMerger.swift \
  IndoorRide/Core/Analytics/HeartRateProfileConfig.swift \
  IndoorRide/Core/Analytics/HeartRateQualityAnalyzer.swift \
  IndoorRide/Core/Analytics/CardiovascularAnalyzer.swift \
  IndoorRide/Core/Analytics/FitnessProgressAnalyzer.swift \
  IndoorRide/Core/HealthSync/HeartRateAPIClient.swift \
  IndoorRide/Core/HealthSync/HeartRateEnrichmentService.swift \
  IndoorRide/Core/Bluetooth/FTMSControlPoint.swift \
  IndoorRide/Core/Persistence/Ride.swift \
  IndoorRide/Core/Persistence/RideRepository.swift \
  IndoorRide/Core/Persistence/RideTrack.swift \
  IndoorRide/Core/Persistence/RideTrackRepository.swift \
  IndoorRide/Core/Persistence/AppPreferences.swift \
  IndoorRide/Core/Formatting/MetricFormatter.swift \
  IndoorRide/Core/Export/TCXExporter.swift \
  IndoorRide/Core/Export/FITExporter.swift \
  IndoorRide/Core/Export/Analytics/AnalyticsExportOptions.swift \
  IndoorRide/Core/Export/Analytics/AnalyticsExportSchema.swift \
  IndoorRide/Core/Export/Analytics/AnalyticsAggregator.swift \
  IndoorRide/Core/Export/Analytics/AnalyticsDocumentBuilder.swift \
  IndoorRide/Core/Export/Analytics/AnalyticsCSVSerializer.swift \
  IndoorRide/Core/Export/Analytics/AnalyticsZIPWriter.swift \
  IndoorRide/Core/Export/Analytics/AnalyticsExportService.swift \
  IndoorRide/Features/History/HistoryDayGroup.swift \
  IndoorRide/Features/History/HistoryActivityCalendar.swift \
  IndoorRide/Features/Workout/WorkoutSessionClock.swift \
  IndoorRide/Features/Workout/WorkoutMetricsAccumulator.swift \
  IndoorRide/Features/Workout/WorkoutTrackRecorder.swift \
  Tests/main.swift \
  -o "$TEMP_DIR/ftms-tests"
"$TEMP_DIR/ftms-tests"
