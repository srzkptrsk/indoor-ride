import Foundation

struct DistanceTracker: Equatable, Sendable {
    private(set) var meters = 0
    private var previous: Int?

    init(baseline: Int?) {
        previous = baseline
    }

    mutating func update(_ value: Int) {
        if let previous, value >= previous {
            meters += value - previous
        }
        // On a counter reset, establish a fresh baseline instead of inventing distance.
        previous = value
    }
}

/// Integrates speed (km/h) over elapsed packet intervals to produce accurate meters,
/// clamping gaps so pauses or dropouts never invent phantom distance.
struct SpeedDistanceIntegrator: Equatable, Sendable {
    private let maxIntervalSeconds: TimeInterval
    private(set) var exactMeters: Double = 0
    private var lastTimestamp: Date?
    private var lastSpeedKmh: Double?

    var meters: Int {
        Int(exactMeters.rounded(.down))
    }

    init(maxIntervalSeconds: TimeInterval = 3.0) {
        self.maxIntervalSeconds = maxIntervalSeconds
    }

    mutating func update(speedKmh: Double, at timestamp: Date) {
        let clampedSpeed = max(0, speedKmh)
        defer {
            lastTimestamp = timestamp
            lastSpeedKmh = clampedSpeed
        }

        guard let lastTimestamp, let lastSpeedKmh else { return }
        let dt = timestamp.timeIntervalSince(lastTimestamp)
        guard dt > 0, dt <= maxIntervalSeconds else { return }

        let averageKmh = (lastSpeedKmh + clampedSpeed) / 2.0
        if averageKmh > 0 {
            exactMeters += (averageKmh / 3.6) * dt
        }
    }

    mutating func reset() {
        exactMeters = 0
        lastTimestamp = nil
        lastSpeedKmh = nil
    }
}
