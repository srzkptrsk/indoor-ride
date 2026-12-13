import Foundation
import Observation

@MainActor
@Observable
final class HistoryViewModel {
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
    private let preferences: AppPreferences

    private(set) var rides: [Ride] = []
    private(set) var liveRide: Ride?
    private(set) var storageError: String?
    var searchText = ""

    var sortOrder: SortOrder {
        get { SortOrder(rawValue: preferences.historySortOrder) ?? .newest }
        set { preferences.historySortOrder = newValue.rawValue }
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
        rides.filter { $0.healthExported != true }.count
    }

    func add(_ ride: Ride, trackPoints: [RideTrackPoint] = [], allowAutoExport: Bool = true) {
        var storedRide = ride
        if !trackPoints.isEmpty {
            storedRide.hasTrack = true
            do {
                try trackRepository.saveTrack(RideTrack(rideID: storedRide.id, points: trackPoints))
            } catch {
                storageError = "Could not save workout telemetry: \(error.localizedDescription)"
            }
        }
        if allowAutoExport && healthSync.exportIfAutoEnabled(ride: storedRide, points: trackPoints) {
            storedRide.healthExported = true
        }
        rides.insert(storedRide, at: 0)
        persist()
    }

    func ride(withID id: UUID) -> Ride? {
        rides.first { $0.id == id }
    }

    func exportToHealth(ride: Ride) throws {
        let points = loadTrackPoints(for: ride)
        try healthSync.export(ride: ride, points: points)
        markExportedToHealth(rideID: ride.id)
    }

    @discardableResult
    func exportAllToHealth(forceAll: Bool = false) -> Int {
        var exported = 0
        for index in rides.indices where forceAll || rides[index].healthExported != true {
            let points = loadTrackPoints(for: rides[index])
            if (try? healthSync.export(ride: rides[index], points: points)) != nil {
                rides[index].healthExported = true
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
        persist()
    }

    func loadTrackPoints(for ride: Ride) -> [RideTrackPoint] {
        do {
            return try trackRepository.loadTrack(for: ride.id)?.points ?? []
        } catch {
            return []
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
