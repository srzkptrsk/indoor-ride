import Foundation

struct SanitizedTelemetry: Equatable, Sendable {
    let data: BikeData
    let confirmedPeakPower: Int?
    let resistanceGlitchDetected: Bool
    let powerSpikeDetected: Bool
}

/// Filters transient FTMS sensor glitches (such as magnetic resistance oscillation
/// on resume: e.g. 6 -> 10 -> 20 -> 5 -> 1 -> 20) and isolated power spikes so live
/// metrics, distance/energy integration, and Peak Power stay accurate.
struct TelemetrySanitizer: Sendable {
    private static let minValidResistance = 0
    private static let maxValidResistance = 100
    private static let maxImmediateResistanceStep = 2
    private static let confirmationSamplesRequired = 3

    private static let maxPlausiblePowerWatts = 2_000
    private static let spikeThresholdMinWatts = 250
    private static let spikeAbsoluteJumpWatts = 200
    private static let spikeRelativeFactor = 2.5
    private static let peakWindowMaxSpanSeconds: TimeInterval = 6.0

    private var stableResistance: Int?
    private var pendingResistance: [Int] = []
    private var glitchCooldownRemaining = 0

    private var lastValidPower: Int?
    private var pendingHighPower: [Int] = []
    private var recentValidPowerWindow: [(timestamp: Date, watts: Int)] = []

    mutating func reset() {
        stableResistance = nil
        pendingResistance.removeAll()
        glitchCooldownRemaining = 0
        lastValidPower = nil
        pendingHighPower.removeAll()
        recentValidPowerWindow.removeAll()
    }

    mutating func sanitize(_ incoming: BikeData, at timestamp: Date) -> SanitizedTelemetry {
        var sanitized = incoming
        var resistanceGlitch = false
        var powerSpike = false

        if let rawResistance = incoming.resistance {
            let (filtered, wasGlitch) = filterResistance(rawResistance)
            sanitized.resistance = filtered
            resistanceGlitch = wasGlitch
        }

        var confirmedPeak: Int?
        if let rawPower = incoming.power {
            let (filteredPower, wasSpike) = filterPower(
                rawPower,
                cadence: incoming.cadence,
                resistanceGlitched: resistanceGlitch
            )
            sanitized.power = filteredPower
            powerSpike = wasSpike

            if !wasSpike && !resistanceGlitch {
                confirmedPeak = updatePeakWindow(watts: filteredPower, at: timestamp)
            }
        }

        return SanitizedTelemetry(
            data: sanitized,
            confirmedPeakPower: confirmedPeak,
            resistanceGlitchDetected: resistanceGlitch,
            powerSpikeDetected: powerSpike
        )
    }

    // MARK: - Resistance Filter

    private mutating func filterResistance(_ raw: Int) -> (value: Int?, isGlitch: Bool) {
        guard raw >= Self.minValidResistance && raw <= Self.maxValidResistance else {
            pendingResistance.removeAll()
            glitchCooldownRemaining = Self.confirmationSamplesRequired
            return (stableResistance, true)
        }

        guard let stable = stableResistance else {
            stableResistance = raw
            return (raw, false)
        }

        // If raw matches our current stable resistance, it is consistent; cool down any glitch guard.
        if raw == stable {
            pendingResistance.removeAll()
            if glitchCooldownRemaining > 0 {
                glitchCooldownRemaining -= 1
            }
            return (stable, false)
        }

        // Normal 1–2 click knob adjustments when not in glitch cooldown take effect immediately.
        if glitchCooldownRemaining == 0 && abs(raw - stable) <= Self.maxImmediateResistanceStep {
            stableResistance = raw
            pendingResistance.removeAll()
            return (raw, false)
        }

        // Large jump or active glitch cooldown: require 3 consecutive consistent samples (within ±1).
        if let anchor = pendingResistance.first, abs(raw - anchor) <= 1 {
            pendingResistance.append(raw)
            if pendingResistance.count >= Self.confirmationSamplesRequired {
                let confirmed = median(of: pendingResistance)
                stableResistance = confirmed
                pendingResistance.removeAll()
                glitchCooldownRemaining = 0
                return (confirmed, false)
            }
            glitchCooldownRemaining = Self.confirmationSamplesRequired
            return (stable, true)
        } else {
            pendingResistance = [raw]
            glitchCooldownRemaining = Self.confirmationSamplesRequired
            return (stable, true)
        }
    }

    // MARK: - Power Filter

    private mutating func filterPower(
        _ raw: Int,
        cadence: Double?,
        resistanceGlitched: Bool
    ) -> (value: Int, isSpike: Bool) {
        let clamped = max(0, raw)

        // When stopped (0 W or 0 rpm), power is legitimately 0 even if resistance glitched.
        if clamped == 0 || (cadence != nil && cadence == 0 && clamped < 5) {
            pendingHighPower.removeAll()
            lastValidPower = 0
            return (0, false)
        }

        // Reject physically impossible power or power derived from a glitching resistance sensor.
        if clamped > Self.maxPlausiblePowerWatts || resistanceGlitched {
            pendingHighPower.removeAll()
            return (lastValidPower ?? 0, true)
        }

        // Guard against isolated sudden power spikes (> 250 W and jumping far above recent baseline).
        let baseline = lastValidPower ?? 0
        let jumpLimit = max(Int((Double(baseline) * Self.spikeRelativeFactor).rounded()), baseline + Self.spikeAbsoluteJumpWatts)
        if clamped >= Self.spikeThresholdMinWatts && clamped > jumpLimit {
            if let anchor = pendingHighPower.first, abs(clamped - anchor) <= max(60, Int(Double(anchor) * 0.35)) {
                pendingHighPower.append(clamped)
                if pendingHighPower.count >= Self.confirmationSamplesRequired {
                    let confirmed = median(of: pendingHighPower)
                    pendingHighPower.removeAll()
                    lastValidPower = confirmed
                    return (confirmed, false)
                }
                return (baseline, true)
            } else {
                pendingHighPower = [clamped]
                return (baseline, true)
            }
        }

        pendingHighPower.removeAll()
        lastValidPower = clamped
        return (clamped, false)
    }

    private mutating func updatePeakWindow(watts: Int, at timestamp: Date) -> Int? {
        if watts <= 0 {
            recentValidPowerWindow.removeAll()
            return nil
        }

        recentValidPowerWindow.append((timestamp: timestamp, watts: watts))
        recentValidPowerWindow.removeAll { timestamp.timeIntervalSince($0.timestamp) > Self.peakWindowMaxSpanSeconds }
        if recentValidPowerWindow.count > Self.confirmationSamplesRequired {
            recentValidPowerWindow.removeFirst(recentValidPowerWindow.count - Self.confirmationSamplesRequired)
        }

        guard recentValidPowerWindow.count == Self.confirmationSamplesRequired else {
            return nil
        }

        return median(of: recentValidPowerWindow.map(\.watts))
    }

    private func median(of values: [Int]) -> Int {
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }
}
