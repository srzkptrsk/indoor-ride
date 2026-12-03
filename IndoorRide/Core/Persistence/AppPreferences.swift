import Foundation
import Observation

@MainActor
@Observable
final class AppPreferences {
    private enum Key {
        static let passiveMode = "pref.passiveMode"
        static let autoPause = "pref.autoPause"
        static let splitWorkoutsAtMidnight = "pref.splitWorkoutsAtMidnight"
        static let speedDistanceMode = "pref.speedDistanceMode"
        static let riderWeightKg = "pref.riderWeightKg"
        static let telemetrySeries = "pref.telemetrySeries"
        static let historySortOrder = "pref.historySortOrder"
        static let historyShowSummary = "pref.historyShowSummary"
        static let historyShowCalendar = "pref.historyShowCalendar"
        static let historyShowDailyDistanceChart = "pref.historyShowDailyDistanceChart"
        static let calendarEmojiConfig = "pref.calendarEmojiConfig"
        static let healthSyncAutoExport = "pref.healthSyncAutoExport"
        static let healthSyncMinSeconds = "pref.healthSyncMinSeconds"
    }

    @ObservationIgnored private let defaults: UserDefaults

    var passiveMode: Bool {
        didSet { defaults.set(passiveMode, forKey: Key.passiveMode) }
    }

    var autoPause: Bool {
        didSet { defaults.set(autoPause, forKey: Key.autoPause) }
    }

    var splitWorkoutsAtMidnight: Bool {
        didSet { defaults.set(splitWorkoutsAtMidnight, forKey: Key.splitWorkoutsAtMidnight) }
    }

    var speedDistanceMode: SpeedDistanceMode {
        didSet { defaults.set(speedDistanceMode.rawValue, forKey: Key.speedDistanceMode) }
    }

    var riderWeightKg: Double {
        didSet {
            let clamped = min(max(riderWeightKg, CyclingPhysics.minRiderWeightKg), CyclingPhysics.maxRiderWeightKg)
            if clamped != riderWeightKg {
                riderWeightKg = clamped
                return
            }
            defaults.set(clamped, forKey: Key.riderWeightKg)
        }
    }

    var telemetrySeries: String {
        didSet { defaults.set(telemetrySeries, forKey: Key.telemetrySeries) }
    }

    var historySortOrder: String {
        didSet { defaults.set(historySortOrder, forKey: Key.historySortOrder) }
    }

    var historyShowSummary: Bool {
        didSet { defaults.set(historyShowSummary, forKey: Key.historyShowSummary) }
    }

    var historyShowCalendar: Bool {
        didSet { defaults.set(historyShowCalendar, forKey: Key.historyShowCalendar) }
    }

    var historyShowDailyDistanceChart: Bool {
        didSet { defaults.set(historyShowDailyDistanceChart, forKey: Key.historyShowDailyDistanceChart) }
    }

    var calendarEmojiConfig: CalendarEmojiConfig {
        didSet {
            if let data = try? JSONEncoder().encode(calendarEmojiConfig) {
                defaults.set(data, forKey: Key.calendarEmojiConfig)
            }
        }
    }

    var healthSyncAutoExport: Bool {
        didSet { defaults.set(healthSyncAutoExport, forKey: Key.healthSyncAutoExport) }
    }

    var healthSyncMinSeconds: Int {
        didSet { defaults.set(healthSyncMinSeconds, forKey: Key.healthSyncMinSeconds) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.passiveMode = defaults.bool(forKey: Key.passiveMode)
        if defaults.object(forKey: Key.autoPause) == nil {
            self.autoPause = true
        } else {
            self.autoPause = defaults.bool(forKey: Key.autoPause)
        }
        if defaults.object(forKey: Key.splitWorkoutsAtMidnight) == nil {
            self.splitWorkoutsAtMidnight = true
        } else {
            self.splitWorkoutsAtMidnight = defaults.bool(forKey: Key.splitWorkoutsAtMidnight)
        }
        self.speedDistanceMode = defaults.string(forKey: Key.speedDistanceMode)
            .flatMap(SpeedDistanceMode.init(rawValue:)) ?? .powerPhysics
        let storedWeight = defaults.object(forKey: Key.riderWeightKg) as? Double
        self.riderWeightKg = storedWeight.map {
            min(max($0, CyclingPhysics.minRiderWeightKg), CyclingPhysics.maxRiderWeightKg)
        } ?? CyclingPhysics.defaultRiderWeightKg
        self.telemetrySeries = defaults.string(forKey: Key.telemetrySeries) ?? "Power"
        self.historySortOrder = defaults.string(forKey: Key.historySortOrder) ?? "Newest"
        self.historyShowSummary = defaults.object(forKey: Key.historyShowSummary) as? Bool ?? true
        self.historyShowCalendar = defaults.object(forKey: Key.historyShowCalendar) as? Bool ?? true
        self.historyShowDailyDistanceChart = defaults.object(forKey: Key.historyShowDailyDistanceChart) as? Bool ?? true
        if let emojiData = defaults.data(forKey: Key.calendarEmojiConfig),
           let decoded = try? JSONDecoder().decode(CalendarEmojiConfig.self, from: emojiData)
        {
            self.calendarEmojiConfig = decoded
        } else {
            self.calendarEmojiConfig = .recommendedDefaults
        }
        if defaults.object(forKey: Key.healthSyncAutoExport) == nil {
            self.healthSyncAutoExport = true
        } else {
            self.healthSyncAutoExport = defaults.bool(forKey: Key.healthSyncAutoExport)
        }
        let storedMinSecs = defaults.object(forKey: Key.healthSyncMinSeconds) as? Int
        self.healthSyncMinSeconds = storedMinSecs ?? 60
    }
}
