import Foundation

struct TelemetrySample: Identifiable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let power: Double
    let speed: Double
    let cadence: Double

    init(id: UUID = UUID(), timestamp: Date = Date(), power: Double, speed: Double, cadence: Double) {
        self.id = id
        self.timestamp = timestamp
        self.power = power
        self.speed = speed
        self.cadence = cadence
    }
}

/// Manages throttled recording of persistent ride track points (every 2 s) and
/// the rolling live-chart telemetry buffer (up to 90 samples).
struct WorkoutTrackRecorder: Equatable, Sendable {
    static let maxChartSamples = 90
    static let minChartSampleInterval: TimeInterval = 0.8
    static let trackRecordIntervalSeconds = 2

    private var lastChartSampleDate: Date?
    private var lastRecordedTrackSecond = -trackRecordIntervalSeconds

    private(set) var recordedTrackPoints: [RideTrackPoint] = []
    private(set) var samples: [TelemetrySample] = []

    mutating func resetTrack() {
        recordedTrackPoints.removeAll()
        lastRecordedTrackSecond = -Self.trackRecordIntervalSeconds
    }

    mutating func clearChartSamples() {
        samples.removeAll()
        lastChartSampleDate = nil
    }

    mutating func recordTrackPointIfNeeded(
        elapsedSeconds: Int,
        isPaused: Bool,
        force: Bool,
        metrics: BikeData,
        currentSpeedKmh: Double?,
        sessionMeters: Int
    ) {
        if !force && isPaused { return }
        if !force && (elapsedSeconds - lastRecordedTrackSecond) < Self.trackRecordIntervalSeconds {
            return
        }
        if force, let last = recordedTrackPoints.last, last.t == elapsedSeconds {
            return
        }

        let point = RideTrackPoint(
            t: elapsedSeconds,
            power: metrics.power,
            speed: currentSpeedKmh,
            cadence: metrics.cadence,
            resistance: metrics.resistance,
            heartRate: metrics.heartRate,
            meters: sessionMeters
        )
        recordedTrackPoints.append(point)
        lastRecordedTrackSecond = elapsedSeconds
    }

    mutating func appendChartSampleIfNeeded(
        at timestamp: Date,
        metrics: BikeData,
        currentSpeedKmh: Double?
    ) {
        if let last = lastChartSampleDate, timestamp.timeIntervalSince(last) < Self.minChartSampleInterval {
            return
        }
        lastChartSampleDate = timestamp

        let sample = TelemetrySample(
            timestamp: timestamp,
            power: Double(max(0, metrics.power ?? 0)),
            speed: max(0, currentSpeedKmh ?? 0),
            cadence: max(0, metrics.cadence ?? 0)
        )
        samples.append(sample)
        if samples.count > Self.maxChartSamples {
            samples.removeFirst(samples.count - Self.maxChartSamples)
        }
    }
}
