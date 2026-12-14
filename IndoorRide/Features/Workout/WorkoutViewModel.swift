import Foundation
import Observation

@MainActor
@Observable
final class WorkoutViewModel {
    static let minimumRecordedMeters = 1_000
    static let passiveIdleFinishSeconds: TimeInterval = WorkoutSessionClock.passiveIdleFinishSeconds

    let trainer: any TrainerServiceProtocol
    let history: HistoryViewModel
    let preferences: AppPreferences
    private let log: DiagnosticLog

    @ObservationIgnored private var activeSessionID: UUID?
    @ObservationIgnored private var sessionStartDate: Date?
    @ObservationIgnored private var awaitingIdleBeforeAutoStart = false
    @ObservationIgnored private var sessionTimer: Timer?

    private(set) var clock = WorkoutSessionClock()
    private(set) var accumulator = WorkoutMetricsAccumulator()
    private(set) var trackRecorder = WorkoutTrackRecorder()

    private(set) var isRecording = false
    private(set) var isPassiveSession = false
    private(set) var sessionNotice: String?
    private(set) var sessionNoticeUpdatedAt: Date = .distantPast

    var passiveMode: Bool {
        get { preferences.passiveMode }
        set { preferences.passiveMode = newValue }
    }

    var autoPauseEnabled: Bool {
        get { preferences.autoPause }
        set {
            preferences.autoPause = newValue
            handleAutoPauseSettingChanged()
        }
    }

    var splitWorkoutsAtMidnight: Bool {
        get { preferences.splitWorkoutsAtMidnight }
        set { preferences.splitWorkoutsAtMidnight = newValue }
    }

    var speedDistanceMode: SpeedDistanceMode {
        get { preferences.speedDistanceMode }
        set {
            preferences.speedDistanceMode = newValue
            syncLiveRideToHistory()
        }
    }

    var selectedTelemetrySeriesRaw: String {
        get { preferences.telemetrySeries }
        set { preferences.telemetrySeries = newValue }
    }

    init(
        trainer: any TrainerServiceProtocol,
        history: HistoryViewModel,
        preferences: AppPreferences,
        log: DiagnosticLog
    ) {
        self.trainer = trainer
        self.history = history
        self.preferences = preferences
        self.log = log

        bindTrainerCallbacks()
        startClock()
    }

    deinit {
        sessionTimer?.invalidate()
    }

    // MARK: - User Actions

    func startWorkout() {
        guard canStart else { return }
        awaitingIdleBeforeAutoStart = false
        if passiveMode {
            beginLocalSession(passive: true, autoStarted: false)
        } else {
            trainer.sendStartCommand()
        }
    }

    func startFreshWorkout() {
        guard canStartFresh else { return }
        awaitingIdleBeforeAutoStart = false
        trainer.sendFreshStartCommand()
    }

    func finishWorkout() {
        guard isRecording, !trainer.isControlBusy else { return }
        if isPassiveSession {
            awaitingIdleBeforeAutoStart = isCurrentlyPedaling
            finishLocalSession(notice: "Workout saved.")
        } else {
            trainer.sendStopCommand()
        }
    }

    func finishLocallyOnly() {
        guard isRecording, !trainer.isControlBusy else { return }
        awaitingIdleBeforeAutoStart = isCurrentlyPedaling
        finishLocalSession(notice: "Workout saved locally. Trainer was not stopped.")
    }

    func saveActiveSessionIfNeeded() {
        guard isRecording else { return }
        finishLocalSession(notice: "Workout saved.")
    }

    // MARK: - Session Engine

    private var isCurrentlyPedaling: Bool {
        guard !trainer.isTelemetryStale else { return false }
        let m = trainer.metrics
        return (m.speed ?? 0) > WorkoutMetricsAccumulator.movingSpeedThresholdKmh
            || (m.cadence ?? 0) > 0
            || (m.power ?? 0) > 0
    }

    private func bindTrainerCallbacks() {
        trainer.onTelemetryPacket = { [weak self] packet in self?.handleTelemetry(packet) }
        trainer.onControlEvent = { [weak self] event in self?.handleControlEvent(event) }
        trainer.onDisconnected = { [weak self] _ in self?.handleDisconnect() }
    }

    private func startClock() {
        sessionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickSessionClock()
            }
        }
    }

    private func tickSessionClock() {
        let now = Date()
        if awaitingIdleBeforeAutoStart && (!isCurrentlyPedaling || trainer.isTelemetryStale) {
            awaitingIdleBeforeAutoStart = false
        }
        guard isRecording else { return }

        splitSessionAtMidnightIfNeeded(at: now)
        if autoPauseEnabled && trainer.isTelemetryStale && !clock.isPaused {
            clock.pause(at: now)
        }
        if isPassiveSession && clock.updatePassiveIdle(at: now, isMoving: isCurrentlyPedaling) {
            log.append(.ble, "Passive workout auto-finished after 5 min idle")
            finishLocalSession(notice: "Workout auto-saved after 5 min idle.", at: now)
            return
        }

        clock.refreshElapsed(at: now)
        syncLiveRideToHistory()
    }

    private func handleAutoPauseSettingChanged() {
        guard isRecording else { return }
        let now = Date()
        if autoPauseEnabled && !isCurrentlyPedaling {
            clock.pause(at: now)
        } else {
            clock.resume(at: now)
        }
        clock.refreshElapsed(at: now)
        syncLiveRideToHistory()
    }

    private func handleControlEvent(_ event: FTMSControlPoint.Event) {
        switch event {
        case .workoutStarted:
            beginLocalSession(passive: false, autoStarted: false)
        case .workoutStopped:
            finishLocalSession(notice: "Workout saved.")
        case .trainerReset:
            log.append(.ble, "Trainer workout counter reset")
        case .failed, .timedOut:
            break
        }
    }

    private func handleDisconnect() {
        awaitingIdleBeforeAutoStart = false
        if isRecording {
            finishLocalSession(notice: nil)
        }
        accumulator.resetIdle()
        trackRecorder.clearChartSamples()
    }

    private func handleTelemetry(_ packet: TelemetryPacket) {
        let now = packet.receivedAt
        let derivedSpeed = powerDerivedSpeed(from: packet.data)
        let moving = isCurrentlyPedaling

        if awaitingIdleBeforeAutoStart && !moving {
            awaitingIdleBeforeAutoStart = false
        }
        if !isRecording, passiveMode, canStart, moving, !awaitingIdleBeforeAutoStart {
            beginLocalSession(passive: true, autoStarted: true, at: now)
        }

        if !isRecording && !passiveMode {
            accumulator.ingestIdle(data: packet.data, derivedSpeed: derivedSpeed, at: now)
        }

        if isRecording {
            splitSessionAtMidnightIfNeeded(at: now)
            if autoPauseEnabled {
                if moving { clock.resume(at: now) } else { clock.pause(at: now) }
            }
            if isPassiveSession && clock.updatePassiveIdle(at: now, isMoving: moving) {
                log.append(.ble, "Passive workout auto-finished after 5 min idle")
                finishLocalSession(notice: "Workout auto-saved after 5 min idle.", at: now)
            }
            if isRecording {
                accumulator.ingestSession(
                    data: packet.data,
                    derivedSpeed: derivedSpeed,
                    confirmedPeakPower: packet.confirmedPeakPower,
                    wasGlitchFiltered: packet.wasGlitchFiltered,
                    at: now
                )
                let elapsed = clock.refreshElapsed(at: now)
                trackRecorder.recordTrackPointIfNeeded(
                    elapsedSeconds: elapsed,
                    isPaused: clock.isPaused,
                    force: false,
                    metrics: trainer.metrics,
                    currentSpeedKmh: currentSpeedKmh,
                    sessionMeters: sessionMeters
                )
                syncLiveRideToHistory()
            }
        }

        trackRecorder.appendChartSampleIfNeeded(at: now, metrics: trainer.metrics, currentSpeedKmh: currentSpeedKmh)
    }

    private func beginLocalSession(passive: Bool, autoStarted: Bool, at now: Date = Date()) {
        accumulator.beginSession(
            baselineDistance: trainer.latestMachineDistance,
            initialMetrics: trainer.metrics,
            initialDerivedSpeed: powerDerivedSpeed(from: trainer.metrics),
            at: now
        )
        trackRecorder.resetTrack()
        clock.begin(at: now, startPaused: autoPauseEnabled && !isCurrentlyPedaling)

        activeSessionID = UUID()
        sessionStartDate = now
        isPassiveSession = passive
        isRecording = true
        history.setLiveRide(nil)

        if passive {
            setSessionNotice(
                autoStarted
                    ? "Auto-recording passive ride (saves after 5 min idle)."
                    : "Recording telemetry only (auto-saves after 5 min idle)."
            )
            log.append(.ble, autoStarted ? "Auto-started passive session" : "Started passive session")
        } else {
            setSessionNotice("Workout running.")
            log.append(.ble, "Started controlled workout")
        }
    }

    private func finishLocalSession(notice: String?, at now: Date = Date()) {
        guard let startDate = sessionStartDate else { return }
        let duration = clock.refreshElapsed(at: now)
        if !clock.isPaused && duration > 0 {
            trackRecorder.recordTrackPointIfNeeded(
                elapsedSeconds: duration,
                isPaused: false,
                force: true,
                metrics: trainer.metrics,
                currentSpeedKmh: currentSpeedKmh,
                sessionMeters: sessionMeters
            )
        }

        let sessionID = activeSessionID ?? UUID()
        let meters = sessionMeters
        let trackSnapshot = trackRecorder.recordedTrackPoints
        var effectiveNotice = notice

        history.setLiveRide(nil)

        if meters > Self.minimumRecordedMeters {
            let ride = buildRideSnapshot(id: sessionID, startDate: startDate, meters: meters, seconds: duration, hasTrack: !trackSnapshot.isEmpty)
            history.add(ride, trackPoints: trackSnapshot)
            log.append(.ble, "Saved workout (\(meters) m, \(duration) s, \(trackSnapshot.count) pts)")
        } else {
            log.append(.ble, "Discarded short workout (\(meters) m <= \(Self.minimumRecordedMeters) m, \(duration) s)")
            if notice != nil {
                effectiveNotice = "Workout discarded (\(meters) m — requires > 1 km)."
            }
        }

        activeSessionID = nil
        sessionStartDate = nil
        isRecording = false
        isPassiveSession = false
        clock.reset()
        accumulator.resetSession()
        trackRecorder.resetTrack()

        if let effectiveNotice {
            setSessionNotice(effectiveNotice)
        }
    }

    private func splitSessionAtMidnightIfNeeded(at now: Date) {
        guard isRecording,
              WorkoutSessionClock.shouldSplitAtMidnight(
                  sessionStartDate: sessionStartDate,
                  at: now,
                  splitEnabled: preferences.splitWorkoutsAtMidnight
              )
        else {
            return
        }

        let wasPassive = isPassiveSession
        log.append(.ble, "Midnight rollover: saving previous day workout and starting new day session")
        finishLocalSession(notice: nil, at: now)
        beginLocalSession(passive: wasPassive, autoStarted: false, at: now)
        setSessionNotice(
            wasPassive
                ? "New day started — previous ride saved, continuing in Passive Mode."
                : "New day started — previous ride saved, continuing workout."
        )
    }

    private func syncLiveRideToHistory() {
        guard isRecording,
              let sessionID = activeSessionID,
              let startDate = sessionStartDate,
              sessionMeters > Self.minimumRecordedMeters else {
            history.setLiveRide(nil)
            return
        }

        let liveRide = buildRideSnapshot(
            id: sessionID,
            startDate: startDate,
            meters: sessionMeters,
            seconds: clock.sessionSeconds,
            hasTrack: !trackRecorder.recordedTrackPoints.isEmpty
        )
        history.setLiveRide(liveRide)
    }

    private func buildRideSnapshot(id: UUID, startDate: Date, meters: Int, seconds: Int, hasTrack: Bool) -> Ride {
        Ride(
            id: id,
            date: startDate,
            endDate: Date(),
            device: trainer.connectionState.deviceName,
            meters: meters,
            seconds: seconds,
            peakPower: accumulator.peakPower,
            peakSpeed: activePeakSpeed,
            averageSpeed: sessionAverageSpeedKmh,
            averagePower: accumulator.liveAveragePower,
            averageCadence: accumulator.liveAverageCadence,
            calories: accumulator.sessionCalories(for: preferences.speedDistanceMode, trainerCalories: trainer.metrics.calories),
            wasPassive: isPassiveSession ? true : nil,
            hasTrack: hasTrack ? true : nil
        )
    }

    private func setSessionNotice(_ message: String) {
        sessionNotice = message
        sessionNoticeUpdatedAt = Date()
    }
}
