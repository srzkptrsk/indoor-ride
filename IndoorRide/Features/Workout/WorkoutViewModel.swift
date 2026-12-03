import Foundation
import Observation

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

@MainActor
@Observable
final class WorkoutViewModel {
    private static let maxChartSamples = 90
    private static let minSampleInterval: TimeInterval = 0.8
    private static let trackRecordIntervalSeconds = 2
    private static let movingSpeedThresholdKmh = 0.5
    static let minimumRecordedMeters = 1_000
    static let passiveIdleFinishSeconds: TimeInterval = 5 * 60

    let trainer: any TrainerServiceProtocol
    let history: HistoryViewModel
    private let preferences: AppPreferences
    private let log: DiagnosticLog

    @ObservationIgnored private var trainerDistanceTracker = DistanceTracker(baseline: nil)
    @ObservationIgnored private var powerDistanceIntegrator = SpeedDistanceIntegrator()
    @ObservationIgnored private var trainerSpeedIntegrator = SpeedDistanceIntegrator()
    @ObservationIgnored private var powerEnergyIntegrator = EnergyIntegrator()
    @ObservationIgnored private var idlePowerIntegrator = SpeedDistanceIntegrator()
    @ObservationIgnored private var idleTrainerSpeedIntegrator = SpeedDistanceIntegrator()
    @ObservationIgnored private var idleEnergyIntegrator = EnergyIntegrator()

    @ObservationIgnored private var activeSessionID: UUID?
    @ObservationIgnored private var sessionStartDate: Date?
    @ObservationIgnored private var accumulatedActiveSeconds: TimeInterval = 0
    @ObservationIgnored private var activeSegmentStart: Date?
    @ObservationIgnored private var idleSinceDate: Date?
    @ObservationIgnored private var awaitingIdleBeforeAutoStart = false
    @ObservationIgnored private var sessionTimer: Timer?
    @ObservationIgnored private var lastChartSampleDate: Date?
    @ObservationIgnored private var recordedTrackPoints: [RideTrackPoint] = []
    @ObservationIgnored private var lastRecordedTrackSecond = -10

    @ObservationIgnored private var powerSpeedSum = 0.0
    @ObservationIgnored private var powerSpeedCount = 0
    @ObservationIgnored private var trainerSpeedSum = 0.0
    @ObservationIgnored private var trainerSpeedCount = 0
    @ObservationIgnored private var idlePowerSpeedSum = 0.0
    @ObservationIgnored private var idlePowerSpeedCount = 0
    @ObservationIgnored private var idleTrainerSpeedSum = 0.0
    @ObservationIgnored private var idleTrainerSpeedCount = 0

    @ObservationIgnored private var powerSum = 0
    @ObservationIgnored private var powerCount = 0
    @ObservationIgnored private var cadenceSum = 0.0
    @ObservationIgnored private var cadenceCount = 0
    @ObservationIgnored private var baselineCalories: Int?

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

    private(set) var isRecording = false
    private(set) var isPaused = false
    private(set) var isPassiveSession = false
    private(set) var idleFinishRemainingSeconds: Int?

    private(set) var powerIntegratedMeters = 0
    private(set) var trainerSpeedIntegratedMeters = 0
    private(set) var trainerCounterMeters = 0
    private(set) var powerIntegratedKcal = 0
    private(set) var idlePowerMeters = 0
    private(set) var idleTrainerSpeedMeters = 0
    private(set) var idlePowerKcal = 0

    private(set) var sessionSeconds = 0
    private(set) var peakPower: Int?
    private(set) var peakPowerDerivedSpeed: Double?
    private(set) var peakTrainerSpeed: Double?
    private(set) var livePowerAverageSpeed: Double?
    private(set) var liveTrainerAverageSpeed: Double?
    private(set) var idlePowerAverageSpeed: Double?
    private(set) var idleTrainerAverageSpeed: Double?
    private(set) var liveAveragePower: Int?
    private(set) var liveAverageCadence: Double?
    private(set) var sessionCalories: Int?
    private(set) var samples: [TelemetrySample] = []

    private var sessionNotice: String?
    private var sessionNoticeUpdatedAt: Date = .distantPast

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

    // MARK: - Derived Presentation State

    var isConnected: Bool {
        trainer.connectionState.isConnected
    }

    var deviceName: String {
        trainer.connectionState.deviceName
    }

    var metrics: BikeData {
        trainer.metrics
    }

    var isStale: Bool {
        trainer.isTelemetryStale
    }

    var isBusy: Bool {
        trainer.isControlBusy
    }

    var canStart: Bool {
        trainer.connectionState.isConnected
            && trainer.capabilities.isTelemetryReady
            && !trainer.isControlBusy
            && !isRecording
            && (passiveMode || trainer.capabilities.controlReady)
    }

    var canStartFresh: Bool {
        canStart && !passiveMode
    }

    var isPassiveModeIdle: Bool {
        passiveMode && isConnected && !isRecording
    }

    var currentSpeedKmh: Double? {
        switch preferences.speedDistanceMode {
        case .powerPhysics:
            if let power = trainer.metrics.power {
                return CyclingPhysics.speedKmh(fromPowerWatts: power, riderWeightKg: preferences.riderWeightKg)
            }
            return trainer.metrics.speed
        case .trainerSpeed, .trainerCounter:
            return trainer.metrics.speed
        }
    }

    var sessionMeters: Int {
        switch preferences.speedDistanceMode {
        case .powerPhysics: powerIntegratedMeters
        case .trainerSpeed: trainerSpeedIntegratedMeters
        case .trainerCounter: trainerCounterMeters
        }
    }

    var displayedDistanceMeters: Int? {
        if isRecording {
            return sessionMeters
        }
        if passiveMode {
            return isConnected ? 0 : nil
        }
        switch preferences.speedDistanceMode {
        case .powerPhysics:
            return isConnected ? idlePowerMeters : nil
        case .trainerSpeed:
            return isConnected ? idleTrainerSpeedMeters : nil
        case .trainerCounter:
            return trainer.metrics.distanceMeters
        }
    }

    var displayedDurationSeconds: Int {
        if isRecording {
            return sessionSeconds
        }
        if passiveMode {
            return 0
        }
        return trainer.metrics.elapsedSeconds ?? 0
    }

    var sessionAverageSpeedKmh: Double? {
        if isRecording {
            switch preferences.speedDistanceMode {
            case .powerPhysics:
                if let livePowerAverageSpeed { return livePowerAverageSpeed }
            case .trainerSpeed, .trainerCounter:
                if let liveTrainerAverageSpeed { return liveTrainerAverageSpeed }
            }
            guard sessionSeconds > 0, sessionMeters > 0 else { return nil }
            return (Double(sessionMeters) / 1000) / (Double(sessionSeconds) / 3600)
        }
        if passiveMode {
            return nil
        }
        switch preferences.speedDistanceMode {
        case .powerPhysics:
            return idlePowerAverageSpeed
        case .trainerSpeed:
            return idleTrainerAverageSpeed
        case .trainerCounter:
            return trainer.metrics.averageSpeed
        }
    }

    var activePeakSpeed: Double? {
        switch preferences.speedDistanceMode {
        case .powerPhysics:
            peakPowerDerivedSpeed ?? peakTrainerSpeed
        case .trainerSpeed, .trainerCounter:
            peakTrainerSpeed
        }
    }

    var displayedCalories: Int? {
        if isRecording {
            switch preferences.speedDistanceMode {
            case .powerPhysics:
                return powerIntegratedKcal
            case .trainerSpeed, .trainerCounter:
                return sessionCalories ?? trainer.metrics.calories
            }
        }
        if passiveMode {
            return isConnected ? 0 : nil
        }
        switch preferences.speedDistanceMode {
        case .powerPhysics:
            return isConnected ? idlePowerKcal : nil
        case .trainerSpeed, .trainerCounter:
            return trainer.metrics.calories
        }
    }

    var displayedCaloriesPerHour: Int? {
        switch preferences.speedDistanceMode {
        case .powerPhysics:
            guard let power = trainer.metrics.power, power > 0 else { return nil }
            return CyclingPhysics.kilocaloriesPerHour(fromPowerWatts: power)
        case .trainerSpeed, .trainerCounter:
            guard let rate = trainer.metrics.caloriesPerHour, rate > 0 else { return nil }
            return rate
        }
    }

    var displayedStatusMessage: String {
        if let sessionNotice, sessionNoticeUpdatedAt >= trainer.statusUpdatedAt {
            return sessionNotice
        }
        return trainer.statusMessage
    }

    var storageError: String? {
        history.storageError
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

    // MARK: - Private Session Engine

    private var isCurrentlyPedaling: Bool {
        guard !trainer.isTelemetryStale else { return false }
        let m = trainer.metrics
        return (m.speed ?? 0) > Self.movingSpeedThresholdKmh
            || (m.cadence ?? 0) > 0
            || (m.power ?? 0) > 0
    }

    private func powerDerivedSpeed(from data: BikeData) -> Double? {
        if let power = data.power {
            return CyclingPhysics.speedKmh(fromPowerWatts: power, riderWeightKg: preferences.riderWeightKg)
        }
        return data.speed
    }

    private func bindTrainerCallbacks() {
        trainer.onTelemetryPacket = { [weak self] packet in
            self?.handleTelemetry(packet)
        }
        trainer.onControlEvent = { [weak self] event in
            self?.handleControlEvent(event)
        }
        trainer.onDisconnected = { [weak self] _ in
            self?.handleDisconnect()
        }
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

        if autoPauseEnabled && trainer.isTelemetryStale && !isPaused {
            pauseActiveTimer(at: now)
        }

        if isPassiveSession {
            updatePassiveIdleCountdown(at: now, isMoving: isCurrentlyPedaling)
            guard isRecording else { return }
        }

        sessionSeconds = currentElapsedSeconds(at: now)
        syncLiveRideToHistory()
    }

    private func updatePassiveIdleCountdown(at now: Date, isMoving: Bool) {
        if isMoving {
            idleSinceDate = nil
            idleFinishRemainingSeconds = nil
            return
        }

        let start = idleSinceDate ?? now
        if idleSinceDate == nil {
            idleSinceDate = start
        }

        let idleElapsed = max(0, now.timeIntervalSince(start))
        let remaining = Self.passiveIdleFinishSeconds - idleElapsed
        if remaining <= 0 {
            log.append(.ble, "Passive workout auto-finished after 5 min idle")
            finishLocalSession(notice: "Workout auto-saved after 5 min idle.")
        } else {
            idleFinishRemainingSeconds = Int(ceil(remaining))
        }
    }

    private func currentElapsedSeconds(at now: Date) -> Int {
        let running = activeSegmentStart.map { max(0, now.timeIntervalSince($0)) } ?? 0
        return max(0, Int((accumulatedActiveSeconds + running).rounded(.down)))
    }

    private func pauseActiveTimer(at now: Date) {
        if let start = activeSegmentStart {
            accumulatedActiveSeconds += max(0, now.timeIntervalSince(start))
            activeSegmentStart = nil
        }
        if !isPaused {
            isPaused = true
        }
    }

    private func resumeActiveTimer(at now: Date) {
        if activeSegmentStart == nil {
            activeSegmentStart = now
        }
        if isPaused {
            isPaused = false
        }
    }

    private func handleAutoPauseSettingChanged() {
        guard isRecording else { return }
        let now = Date()
        if autoPauseEnabled {
            if isCurrentlyPedaling {
                resumeActiveTimer(at: now)
            } else {
                pauseActiveTimer(at: now)
            }
        } else {
            resumeActiveTimer(at: now)
        }
        sessionSeconds = currentElapsedSeconds(at: now)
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
        resetIdleTracking()
        samples.removeAll()
        lastChartSampleDate = nil
    }

    private func resetIdleTracking() {
        idlePowerIntegrator.reset()
        idleTrainerSpeedIntegrator.reset()
        idleEnergyIntegrator.reset()
        idlePowerMeters = 0
        idleTrainerSpeedMeters = 0
        idlePowerKcal = 0
        idlePowerSpeedSum = 0
        idlePowerSpeedCount = 0
        idleTrainerSpeedSum = 0
        idleTrainerSpeedCount = 0
        idlePowerAverageSpeed = nil
        idleTrainerAverageSpeed = nil
    }

    private func handleTelemetry(_ packet: TelemetryPacket) {
        let data = packet.data
        let now = packet.receivedAt
        let derivedSpeed = powerDerivedSpeed(from: data)
        let moving = isCurrentlyPedaling

        if awaitingIdleBeforeAutoStart && !moving {
            awaitingIdleBeforeAutoStart = false
        }

        // Hands-free Passive Mode: start recording automatically on the first pedal stroke.
        if !isRecording, passiveMode, canStart, moving, !awaitingIdleBeforeAutoStart {
            beginLocalSession(passive: true, autoStarted: true, at: now)
        }

        if !isRecording && !passiveMode {
            if let derivedSpeed {
                idlePowerIntegrator.update(speedKmh: derivedSpeed, at: now)
                idlePowerMeters = idlePowerIntegrator.meters
                if derivedSpeed > Self.movingSpeedThresholdKmh {
                    idlePowerSpeedSum += derivedSpeed
                    idlePowerSpeedCount += 1
                    idlePowerAverageSpeed = idlePowerSpeedSum / Double(idlePowerSpeedCount)
                }
            }
            if let rawSpeed = data.speed {
                idleTrainerSpeedIntegrator.update(speedKmh: rawSpeed, at: now)
                idleTrainerSpeedMeters = idleTrainerSpeedIntegrator.meters
                if rawSpeed > Self.movingSpeedThresholdKmh {
                    idleTrainerSpeedSum += rawSpeed
                    idleTrainerSpeedCount += 1
                    idleTrainerAverageSpeed = idleTrainerSpeedSum / Double(idleTrainerSpeedCount)
                }
            }
            if let power = data.power {
                idleEnergyIntegrator.update(powerWatts: power, at: now)
                idlePowerKcal = idleEnergyIntegrator.kcal
            }
        }

        if isRecording {
            splitSessionAtMidnightIfNeeded(at: now)

            if autoPauseEnabled {
                if moving {
                    resumeActiveTimer(at: now)
                } else {
                    pauseActiveTimer(at: now)
                }
            }

            if isPassiveSession {
                updatePassiveIdleCountdown(at: now, isMoving: moving)
            }

            if isRecording {
                if let distance = data.distanceMeters {
                    trainerDistanceTracker.update(distance)
                    trainerCounterMeters = trainerDistanceTracker.meters
                }

                if let derivedSpeed {
                    powerDistanceIntegrator.update(speedKmh: derivedSpeed, at: now)
                    powerIntegratedMeters = powerDistanceIntegrator.meters
                    peakPowerDerivedSpeed = max(peakPowerDerivedSpeed ?? derivedSpeed, derivedSpeed)
                    if derivedSpeed > Self.movingSpeedThresholdKmh {
                        powerSpeedSum += derivedSpeed
                        powerSpeedCount += 1
                        livePowerAverageSpeed = powerSpeedSum / Double(powerSpeedCount)
                    }
                }

                if let rawSpeed = data.speed {
                    trainerSpeedIntegrator.update(speedKmh: rawSpeed, at: now)
                    trainerSpeedIntegratedMeters = trainerSpeedIntegrator.meters
                    peakTrainerSpeed = max(peakTrainerSpeed ?? rawSpeed, rawSpeed)
                    if rawSpeed > Self.movingSpeedThresholdKmh {
                        trainerSpeedSum += rawSpeed
                        trainerSpeedCount += 1
                        liveTrainerAverageSpeed = trainerSpeedSum / Double(trainerSpeedCount)
                    }
                }

                if let power = data.power {
                    powerEnergyIntegrator.update(powerWatts: power, at: now)
                    powerIntegratedKcal = powerEnergyIntegrator.kcal
                    peakPower = max(peakPower ?? power, power)
                    if power > 0 {
                        powerSum += power
                        powerCount += 1
                        liveAveragePower = Int((Double(powerSum) / Double(powerCount)).rounded())
                    }
                }

                if let cadence = data.cadence, cadence > 0 {
                    cadenceSum += cadence
                    cadenceCount += 1
                    liveAverageCadence = cadenceSum / Double(cadenceCount)
                }

                if let calories = data.calories {
                    if let baseline = baselineCalories {
                        if calories >= baseline {
                            sessionCalories = calories - baseline
                        } else {
                            baselineCalories = 0
                            sessionCalories = calories
                        }
                    } else {
                        baselineCalories = calories
                        sessionCalories = 0
                    }
                }

                sessionSeconds = currentElapsedSeconds(at: now)
                recordTrackPointIfNeeded(force: false)
                syncLiveRideToHistory()
            }
        }

        appendChartSampleIfNeeded(at: now)
    }

    private func recordTrackPointIfNeeded(force: Bool) {
        guard isRecording else { return }
        if !force && isPaused { return }

        let elapsed = sessionSeconds
        if !force && (elapsed - lastRecordedTrackSecond) < Self.trackRecordIntervalSeconds {
            return
        }
        if force, let last = recordedTrackPoints.last, last.t == elapsed {
            return
        }

        let current = trainer.metrics
        let point = RideTrackPoint(
            t: elapsed,
            power: current.power,
            speed: currentSpeedKmh,
            cadence: current.cadence,
            resistance: current.resistance,
            heartRate: current.heartRate,
            meters: sessionMeters
        )
        recordedTrackPoints.append(point)
        lastRecordedTrackSecond = elapsed
    }

    private func appendChartSampleIfNeeded(at timestamp: Date) {
        if let last = lastChartSampleDate, timestamp.timeIntervalSince(last) < Self.minSampleInterval {
            return
        }
        lastChartSampleDate = timestamp

        let current = trainer.metrics
        let sample = TelemetrySample(
            timestamp: timestamp,
            power: Double(max(0, current.power ?? 0)),
            speed: max(0, currentSpeedKmh ?? 0),
            cadence: max(0, current.cadence ?? 0)
        )
        samples.append(sample)
        if samples.count > Self.maxChartSamples {
            samples.removeFirst(samples.count - Self.maxChartSamples)
        }
    }

    private func beginLocalSession(passive: Bool, autoStarted: Bool, at now: Date = Date()) {
        trainerDistanceTracker = DistanceTracker(baseline: trainer.latestMachineDistance)
        powerDistanceIntegrator = SpeedDistanceIntegrator()
        trainerSpeedIntegrator = SpeedDistanceIntegrator()
        powerEnergyIntegrator = EnergyIntegrator()

        if let derivedSpeed = powerDerivedSpeed(from: trainer.metrics) {
            powerDistanceIntegrator.update(speedKmh: derivedSpeed, at: now)
        }
        if let rawSpeed = trainer.metrics.speed {
            trainerSpeedIntegrator.update(speedKmh: rawSpeed, at: now)
        }
        if let currentPower = trainer.metrics.power {
            powerEnergyIntegrator.update(powerWatts: currentPower, at: now)
        }

        resetIdleTracking()

        powerIntegratedMeters = 0
        trainerSpeedIntegratedMeters = 0
        trainerCounterMeters = 0
        powerIntegratedKcal = 0
        sessionSeconds = 0
        accumulatedActiveSeconds = 0
        idleSinceDate = nil
        idleFinishRemainingSeconds = nil
        peakPower = nil
        peakPowerDerivedSpeed = nil
        peakTrainerSpeed = nil
        livePowerAverageSpeed = nil
        liveTrainerAverageSpeed = nil
        liveAveragePower = nil
        liveAverageCadence = nil
        sessionCalories = nil
        powerSpeedSum = 0
        powerSpeedCount = 0
        trainerSpeedSum = 0
        trainerSpeedCount = 0
        powerSum = 0
        powerCount = 0
        cadenceSum = 0
        cadenceCount = 0
        baselineCalories = trainer.metrics.calories
        recordedTrackPoints = []
        lastRecordedTrackSecond = -Self.trackRecordIntervalSeconds

        activeSessionID = UUID()
        sessionStartDate = now
        isPassiveSession = passive
        isRecording = true
        history.setLiveRide(nil)

        if autoPauseEnabled && !isCurrentlyPedaling {
            activeSegmentStart = nil
            isPaused = true
        } else {
            activeSegmentStart = now
            isPaused = false
        }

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
        let duration = currentElapsedSeconds(at: now)
        sessionSeconds = duration
        if !isPaused && duration > 0 {
            recordTrackPointIfNeeded(force: true)
        }
        let sessionID = activeSessionID ?? UUID()
        let meters = sessionMeters
        let trackSnapshot = recordedTrackPoints
        var effectiveNotice = notice

        history.setLiveRide(nil)

        if meters > Self.minimumRecordedMeters {
            let finalCalories = currentSessionCalories()
            let ride = Ride(
                id: sessionID,
                date: startDate,
                device: trainer.connectionState.deviceName,
                meters: meters,
                seconds: duration,
                peakPower: peakPower,
                peakSpeed: activePeakSpeed,
                averageSpeed: sessionAverageSpeedKmh,
                averagePower: liveAveragePower,
                averageCadence: liveAverageCadence,
                calories: finalCalories,
                wasPassive: isPassiveSession ? true : nil,
                hasTrack: !trackSnapshot.isEmpty ? true : nil
            )
            history.add(ride, trackPoints: trackSnapshot)
            log.append(.ble, "Saved workout (\(meters) m, \(duration) s, \(trackSnapshot.count) pts)")
        } else {
            log.append(.ble, "Discarded short workout (\(meters) m <= \(Self.minimumRecordedMeters) m, \(duration) s)")
            if notice != nil {
                effectiveNotice = "Workout discarded (\(meters) m — requires > 1 km)."
            }
        }

        // Reset session metrics cleanly to zero for the next ride.
        activeSessionID = nil
        sessionStartDate = nil
        activeSegmentStart = nil
        accumulatedActiveSeconds = 0
        idleSinceDate = nil
        idleFinishRemainingSeconds = nil
        recordedTrackPoints = []
        lastRecordedTrackSecond = -Self.trackRecordIntervalSeconds
        isRecording = false
        isPaused = false
        isPassiveSession = false

        powerIntegratedMeters = 0
        trainerSpeedIntegratedMeters = 0
        trainerCounterMeters = 0
        powerIntegratedKcal = 0
        sessionSeconds = 0
        peakPower = nil
        peakPowerDerivedSpeed = nil
        peakTrainerSpeed = nil
        livePowerAverageSpeed = nil
        liveTrainerAverageSpeed = nil
        liveAveragePower = nil
        liveAverageCadence = nil
        sessionCalories = nil
        resetIdleTracking()

        if let effectiveNotice {
            setSessionNotice(effectiveNotice)
        }
    }

    private func splitSessionAtMidnightIfNeeded(at now: Date) {
        guard isRecording,
              preferences.splitWorkoutsAtMidnight,
              let startDate = sessionStartDate,
              !Calendar.current.isDate(startDate, inSameDayAs: now) else {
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

    private func currentSessionCalories() -> Int? {
        switch preferences.speedDistanceMode {
        case .powerPhysics: powerIntegratedKcal
        case .trainerSpeed, .trainerCounter: sessionCalories ?? trainer.metrics.calories
        }
    }

    private func syncLiveRideToHistory() {
        guard isRecording,
              let sessionID = activeSessionID,
              let startDate = sessionStartDate,
              sessionMeters > Self.minimumRecordedMeters else {
            history.setLiveRide(nil)
            return
        }

        let liveRide = Ride(
            id: sessionID,
            date: startDate,
            device: trainer.connectionState.deviceName,
            meters: sessionMeters,
            seconds: sessionSeconds,
            peakPower: peakPower,
            peakSpeed: activePeakSpeed,
            averageSpeed: sessionAverageSpeedKmh,
            averagePower: liveAveragePower,
            averageCadence: liveAverageCadence,
            calories: currentSessionCalories(),
            wasPassive: isPassiveSession ? true : nil,
            hasTrack: !recordedTrackPoints.isEmpty ? true : nil
        )
        history.setLiveRide(liveRide)
    }

    private func setSessionNotice(_ message: String) {
        sessionNotice = message
        sessionNoticeUpdatedAt = Date()
    }
}
