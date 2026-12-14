import Foundation
import Observation

@MainActor
@Observable
final class HistoryViewModel {
    static let dayGroupsPageSize = 14

    enum SortOrder: String, CaseIterable, Identifiable {
        case newest = "Newest"
        case longestDistance = "Distance"
        case longestDuration = "Duration"
        case highestPower = "Peak Power"

        var id: String { rawValue }
    }

    private let repository: any RideRepository
    private let trackRepository: any RideTrackRepository
    let healthSync: HealthSyncService
    let preferences: AppPreferences

    private(set) var rides: [Ride] = []
    private(set) var liveRide: Ride?
    private(set) var storageError: String?
    private(set) var visibleDayGroupsLimit = dayGroupsPageSize
    private(set) var isBatchSyncingHR = false
    private(set) var batchSyncProgress: String?
    private(set) var lastBatchSyncMessage: String?
    @ObservationIgnored private var didRunAutoHRCheck = false
    @ObservationIgnored private var didRunMetricsBackfill = false
    var searchText = "" {
        didSet {
            if searchText != oldValue {
                resetPagination()
            }
        }
    }

    var sortOrder: SortOrder {
        get { SortOrder(rawValue: preferences.historySortOrder) ?? .newest }
        set {
            preferences.historySortOrder = newValue.rawValue
            resetPagination()
        }
    }

    var showSummaryCard: Bool {
        get { preferences.historyShowSummary }
        set { preferences.historyShowSummary = newValue }
    }

    var showCalendarCard: Bool {
        get { preferences.historyShowCalendar }
        set { preferences.historyShowCalendar = newValue }
    }

    var showDailyDistanceChart: Bool {
        get { preferences.historyShowDailyDistanceChart }
        set { preferences.historyShowDailyDistanceChart = newValue }
    }

    var allCardsVisible: Bool {
        showSummaryCard && showCalendarCard && showDailyDistanceChart
    }

    func showAllCards() {
        showSummaryCard = true
        showCalendarCard = true
        showDailyDistanceChart = true
    }

    var calendarEmojiConfig: CalendarEmojiConfig {
        get { preferences.calendarEmojiConfig }
        set { preferences.calendarEmojiConfig = newValue }
    }

    var splitWorkoutsAtMidnight: Bool {
        get { preferences.splitWorkoutsAtMidnight }
        set { preferences.splitWorkoutsAtMidnight = newValue }
    }

    init(
        repository: any RideRepository,
        trackRepository: any RideTrackRepository = JSONFileRideTrackRepository(),
        healthSync: HealthSyncService,
        preferences: AppPreferences
    ) {
        self.repository = repository
        self.trackRepository = trackRepository
        self.healthSync = healthSync
        self.preferences = preferences
        load()
    }

    var displayedRides: [Ride] {
        guard let liveRide else { return rides }
        if rides.contains(where: { $0.id == liveRide.id }) {
            return rides
        }
        return [liveRide] + rides
    }

    func setLiveRide(_ ride: Ride?) {
        guard liveRide != ride else { return }
        liveRide = ride
    }

    func isLiveRide(_ ride: Ride) -> Bool {
        liveRide?.id == ride.id
    }

    var filteredRides: [Ride] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return displayedRides }
        return displayedRides.filter { ride in
            ride.device.localizedCaseInsensitiveContains(query)
                || ride.date.formatted(date: .abbreviated, time: .shortened).localizedCaseInsensitiveContains(query)
        }
    }

    var dayGroups: [HistoryDayGroup] {
        let grouped = HistoryDayGroup.group(filteredRides) { lhs, rhs in
            switch sortOrder {
            case .newest:
                return lhs.date > rhs.date
            case .longestDistance:
                return lhs.meters > rhs.meters
            case .longestDuration:
                return lhs.seconds > rhs.seconds
            case .highestPower:
                return (lhs.peakPower ?? -1) > (rhs.peakPower ?? -1)
            }
        }

        switch sortOrder {
        case .newest:
            return grouped.sorted { $0.day > $1.day }
        case .longestDistance:
            return grouped.sorted { $0.totalMeters > $1.totalMeters }
        case .longestDuration:
            return grouped.sorted { $0.totalSeconds > $1.totalSeconds }
        case .highestPower:
            return grouped.sorted { ($0.peakPower ?? -1) > ($1.peakPower ?? -1) }
        }
    }

    var visibleDayGroups: [HistoryDayGroup] {
        Array(dayGroups.prefix(visibleDayGroupsLimit))
    }

    var remainingDayGroupsCount: Int {
        max(0, dayGroups.count - visibleDayGroupsLimit)
    }

    var hasMoreDayGroups: Bool {
        remainingDayGroupsCount > 0
    }

    func loadMoreDayGroups() {
        visibleDayGroupsLimit += Self.dayGroupsPageSize
    }

    func showAllDayGroups() {
        visibleDayGroupsLimit = max(Self.dayGroupsPageSize, dayGroups.count)
    }

    func resetPagination() {
        visibleDayGroupsLimit = Self.dayGroupsPageSize
    }

    /// Ensures the given day is included in `visibleDayGroups` before scrolling to it.
    func revealDay(_ day: Date, calendar: Calendar = .current) {
        guard let index = dayGroups.firstIndex(where: { calendar.isDate($0.day, inSameDayAs: day) }) else {
            return
        }
        if index >= visibleDayGroupsLimit {
            let pagesNeeded = (index / Self.dayGroupsPageSize) + 1
            visibleDayGroupsLimit = pagesNeeded * Self.dayGroupsPageSize
        }
    }

    var activeDaysCount: Int {
        HistoryDayGroup.group(displayedRides).count
    }

    var streak: RideStreak {
        RideStreak.compute(from: displayedRides)
    }

    var totalMeters: Int {
        displayedRides.reduce(0) { $0 + $1.meters }
    }

    var totalKilometers: Double {
        Double(totalMeters) / 1000
    }

    var totalSeconds: Int {
        displayedRides.reduce(0) { $0 + $1.seconds }
    }

    var bestPeakPower: Int? {
        displayedRides.compactMap(\.peakPower).max()
    }

    var bestPeakSpeed: Double? {
        displayedRides.compactMap(\.peakSpeed).max()
    }

    var recentChartDays: [HistoryDayGroup] {
        Array(HistoryDayGroup.group(displayedRides).prefix(14).reversed())
    }

    func load() {
        do {
            rides = try repository.load()
            storageError = nil
        } catch {
            storageError = "Could not load history: \(error.localizedDescription)"
        }
    }

    var unsyncedHealthRidesCount: Int {
        rides.filter { $0.healthExported != true || $0.needsFITReexportAfterHR }.count
    }

    var isHeartRateAPIConfigured: Bool {
        !preferences.heartRateAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func add(_ ride: Ride, trackPoints: [RideTrackPoint] = [], allowAutoExport: Bool = true) {
        var storedRide = ride
        if !trackPoints.isEmpty {
            storedRide.hasTrack = true
            let track = RideTrack(rideID: storedRide.id, points: trackPoints)
            let summary = RidePerformanceAnalyzer.analyze(
                ride: storedRide,
                points: trackPoints,
                heartRateProfile: preferences.heartRateProfile
            )
            storedRide = HeartRateEnrichmentEngine.applying(summary: summary, syncedAt: nil, to: storedRide)
            do {
                try trackRepository.saveTrack(track)
            } catch {
                storageError = "Could not save workout telemetry: \(error.localizedDescription)"
            }
        }
        if allowAutoExport && healthSync.exportIfAutoEnabled(ride: storedRide, points: trackPoints) {
            storedRide.healthExported = true
            storedRide.healthExportedAt = Date()
        }
        rides.insert(storedRide, at: 0)
        persist()
    }

    func ride(withID id: UUID) -> Ride? {
        rides.first { $0.id == id }
    }

    func exportToHealth(ride: Ride) throws {
        let track = loadTrack(for: ride)
        try healthSync.export(
            ride: ride,
            points: track?.points ?? [],
            rawHeartRateSamples: track?.rawHeartRateSamples,
            maxInterpolationGapSeconds: preferences.heartRateProfile.clampedMaxInterpolationGapSeconds
        )
        markExportedToHealth(rideID: ride.id)
    }

    @discardableResult
    func exportAllToHealth(forceAll: Bool = false) -> Int {
        var exported = 0
        let maxGap = preferences.heartRateProfile.clampedMaxInterpolationGapSeconds
        for index in rides.indices where forceAll || rides[index].healthExported != true || rides[index].needsFITReexportAfterHR {
            let track = loadTrack(for: rides[index])
            if (try? healthSync.export(
                ride: rides[index],
                points: track?.points ?? [],
                rawHeartRateSamples: track?.rawHeartRateSamples,
                maxInterpolationGapSeconds: maxGap
            )) != nil {
                rides[index].healthExported = true
                rides[index].healthExportedAt = Date()
                exported += 1
            }
        }
        if exported > 0 {
            persist()
        }
        return exported
    }

    private func markExportedToHealth(rideID: UUID) {
        guard let index = rides.firstIndex(where: { $0.id == rideID }) else { return }
        rides[index].healthExported = true
        rides[index].healthExportedAt = Date()
        persist()
    }

    func loadTrack(for ride: Ride) -> RideTrack? {
        do {
            return try trackRepository.loadTrack(for: ride.id)
        } catch {
            return nil
        }
    }

    func loadTrackPoints(for ride: Ride) -> [RideTrackPoint] {
        loadTrack(for: ride)?.points ?? []
    }

    func makeAnalyticsExportViewModel(selectedRide: Ride? = nil) -> AnalyticsExportViewModel {
        AnalyticsExportViewModel(
            rides: rides,
            selectedRide: selectedRide,
            preferences: preferences,
            trackRepository: trackRepository
        )
    }

    func importHeartRate(for ride: Ride) async throws -> HeartRateEnrichmentOutcome {
        guard let existingTrack = loadTrack(for: ride), !existingTrack.points.isEmpty else {
            throw HeartRateAPIError.noTrackPoints
        }

        let window = HeartRateTrackMerger.requestWindow(ride: ride, points: existingTrack.points)
        let response = try await HeartRateAPIClient.fetchHeartRate(
            from: window.from,
            to: window.to,
            host: preferences.heartRateAPIHost,
            apiKey: preferences.heartRateAPIKey
        )

        let profile = preferences.heartRateProfile
        let outcome = await Task.detached(priority: .userInitiated) {
            HeartRateEnrichmentEngine.enrich(
                ride: ride,
                existingTrack: existingTrack,
                incomingSamples: response.samples,
                syncedAt: Date(),
                profile: profile
            )
        }.value

        guard outcome.summary.hasHeartRate else {
            throw HeartRateAPIError.emptySamples
        }

        try trackRepository.saveTrack(outcome.track)
        if let index = rides.firstIndex(where: { $0.id == ride.id }) {
            rides[index] = outcome.ride
            persist()
        }
        return outcome
    }

    /// Recomputes metrics for a single ride from its locally cached raw HR samples (offline-safe).
    func recomputeFromLocalCache(for ride: Ride) async -> HeartRateEnrichmentOutcome? {
        guard let track = loadTrack(for: ride), !track.points.isEmpty else { return nil }
        let profile = preferences.heartRateProfile
        let outcome = await Task.detached(priority: .userInitiated) {
            HeartRateEnrichmentEngine.recomputeFromLocalCache(ride: ride, track: track, profile: profile)
        }.value

        if outcome.track != track {
            try? trackRepository.saveTrack(outcome.track)
        }
        if let index = rides.firstIndex(where: { $0.id == ride.id }), rides[index] != outcome.ride {
            rides[index] = outcome.ride
            persist()
        }
        return outcome
    }

    /// Automatically checks recent unsynced rides once per session when HealthBridge API is configured.
    func checkPendingHeartRateSyncIfNeeded() async {
        guard !didRunAutoHRCheck, preferences.autoSyncHeartRate, isHeartRateAPIConfigured else { return }
        didRunAutoHRCheck = true

        let candidates = rides.filter { HeartRateEnrichmentEngine.needsAutoEnrichment(ride: $0) }.prefix(5)
        guard !candidates.isEmpty else { return }

        for candidate in candidates {
            _ = try? await importHeartRate(for: candidate)
        }
    }

    func dismissBatchSyncMessage() {
        lastBatchSyncMessage = nil
    }

    private func showTransientBatchSyncMessage(_ message: String) {
        lastBatchSyncMessage = message
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if self?.lastBatchSyncMessage == message {
                self?.lastBatchSyncMessage = nil
            }
        }
    }

    /// Batch-synchronizes heart rate data across historical workouts with tracks.
    func syncHeartRateForHistory(forceAll: Bool = false) async -> BatchHeartRateSyncReport {
        guard !isBatchSyncingHR else {
            return BatchHeartRateSyncReport(checkedCount: 0, enrichedCount: 0, failedCount: 0)
        }
        guard isHeartRateAPIConfigured else {
            showTransientBatchSyncMessage(HeartRateAPIError.missingConfiguration.localizedDescription)
            return BatchHeartRateSyncReport(checkedCount: 0, enrichedCount: 0, failedCount: 0)
        }

        isBatchSyncingHR = true
        defer {
            isBatchSyncingHR = false
            batchSyncProgress = nil
        }

        let targets = rides.filter { ride in
            guard ride.hasTrack == true else { return false }
            return forceAll || ride.hrSyncedAt == nil || (ride.hrCoveragePercent ?? 0) < 85
        }

        var enriched = 0
        var failed = 0
        for (idx, ride) in targets.enumerated() {
            batchSyncProgress = "Syncing \(idx + 1)/\(targets.count)…"
            do {
                let outcome = try await importHeartRate(for: ride)
                if outcome.didUpdateHeartRate || outcome.summary.hasHeartRate {
                    enriched += 1
                }
            } catch HeartRateAPIError.emptySamples {
                // No HR data recorded on HealthBridge for this workout window.
            } catch {
                failed += 1
            }
        }

        if targets.isEmpty {
            showTransientBatchSyncMessage("All workouts with telemetry are already synced.")
        } else {
            showTransientBatchSyncMessage("Synced HR for \(enriched) of \(targets.count) workouts.")
        }
        return BatchHeartRateSyncReport(checkedCount: targets.count, enrichedCount: enriched, failedCount: failed)
    }

    /// Lazily backfills cached cardiovascular & resistance summary fields on legacy rides in the background.
    func backfillCachedRideMetricsIfNeeded() async {
        guard !didRunMetricsBackfill else { return }
        didRunMetricsBackfill = true

        let candidates = rides.filter {
            $0.hasTrack == true && ($0.averageResistance == nil || ($0.hasHeartRateData && $0.powerToHRRatio == nil))
        }
        guard !candidates.isEmpty else { return }

        let profile = preferences.heartRateProfile
        var updatedMap: [UUID: Ride] = [:]

        for ride in candidates {
            guard let track = loadTrack(for: ride), !track.points.isEmpty else { continue }
            let updatedRide = await Task.detached(priority: .utility) {
                let summary = RidePerformanceAnalyzer.analyze(
                    ride: ride,
                    points: track.points,
                    rawHeartRateSamples: track.rawHeartRateSamples,
                    lastSyncedAt: track.heartRateSyncedAt ?? ride.hrSyncedAt,
                    heartRateProfile: profile
                )
                return HeartRateEnrichmentEngine.applying(
                    summary: summary,
                    syncedAt: track.heartRateSyncedAt ?? ride.hrSyncedAt,
                    to: ride
                )
            }.value
            if updatedRide != ride {
                updatedMap[ride.id] = updatedRide
            }
        }

        if !updatedMap.isEmpty {
            for index in rides.indices {
                if let updated = updatedMap[rides[index].id] {
                    rides[index] = updated
                }
            }
            persist()
        }
    }

    func delete(_ ride: Ride) {
        rides.removeAll { $0.id == ride.id }
        try? trackRepository.deleteTrack(for: ride.id)
        persist()
    }

    func resetBestPeakPower() {
        var didChange = false
        for index in rides.indices where rides[index].peakPower != nil {
            rides[index].peakPower = nil
            didChange = true
        }
        if didChange {
            persist()
        }
    }

    private func persist() {
        do {
            try repository.save(rides)
            storageError = nil
        } catch {
            storageError = "Could not save history: \(error.localizedDescription)"
        }
    }
}
