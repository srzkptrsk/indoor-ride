import Foundation

/// Pure value-type timer & pause state machine for an active workout session.
/// Tracks active pedaling seconds (excluding auto-paused intervals), passive-mode
/// 5-minute idle auto-finish countdown, and midnight rollover detection.
struct WorkoutSessionClock: Equatable, Sendable {
    static let passiveIdleFinishSeconds: TimeInterval = 5 * 60

    private var accumulatedActiveSeconds: TimeInterval = 0
    private var activeSegmentStart: Date?
    private var idleSinceDate: Date?

    private(set) var isPaused = false
    private(set) var sessionSeconds = 0
    private(set) var idleFinishRemainingSeconds: Int?

    mutating func begin(at now: Date, startPaused: Bool) {
        accumulatedActiveSeconds = 0
        idleSinceDate = nil
        idleFinishRemainingSeconds = nil
        sessionSeconds = 0
        if startPaused {
            activeSegmentStart = nil
            isPaused = true
        } else {
            activeSegmentStart = now
            isPaused = false
        }
    }

    mutating func reset() {
        accumulatedActiveSeconds = 0
        activeSegmentStart = nil
        idleSinceDate = nil
        idleFinishRemainingSeconds = nil
        isPaused = false
        sessionSeconds = 0
    }

    func currentElapsedSeconds(at now: Date) -> Int {
        let running = activeSegmentStart.map { max(0, now.timeIntervalSince($0)) } ?? 0
        return max(0, Int((accumulatedActiveSeconds + running).rounded(.down)))
    }

    @discardableResult
    mutating func refreshElapsed(at now: Date) -> Int {
        let elapsed = currentElapsedSeconds(at: now)
        sessionSeconds = elapsed
        return elapsed
    }

    mutating func pause(at now: Date) {
        if let start = activeSegmentStart {
            accumulatedActiveSeconds += max(0, now.timeIntervalSince(start))
            activeSegmentStart = nil
        }
        if !isPaused {
            isPaused = true
        }
    }

    mutating func resume(at now: Date) {
        if activeSegmentStart == nil {
            activeSegmentStart = now
        }
        if isPaused {
            isPaused = false
        }
    }

    /// Updates the passive-mode idle countdown. Returns `true` when the idle limit
    /// has expired and the passive session should auto-finish.
    mutating func updatePassiveIdle(at now: Date, isMoving: Bool) -> Bool {
        if isMoving {
            idleSinceDate = nil
            idleFinishRemainingSeconds = nil
            return false
        }

        let start = idleSinceDate ?? now
        if idleSinceDate == nil {
            idleSinceDate = start
        }

        let idleElapsed = max(0, now.timeIntervalSince(start))
        let remaining = Self.passiveIdleFinishSeconds - idleElapsed
        if remaining <= 0 {
            idleFinishRemainingSeconds = nil
            return true
        }
        idleFinishRemainingSeconds = Int(ceil(remaining))
        return false
    }

    static func shouldSplitAtMidnight(
        sessionStartDate: Date?,
        at now: Date,
        splitEnabled: Bool,
        calendar: Calendar = .current
    ) -> Bool {
        guard splitEnabled, let sessionStartDate else { return false }
        return !calendar.isDate(sessionStartDate, inSameDayAs: now)
    }
}
