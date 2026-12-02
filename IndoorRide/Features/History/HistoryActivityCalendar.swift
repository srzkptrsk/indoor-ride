import Foundation

enum DailyActivityTier: Int, Equatable, Comparable, Sendable {
    case future = -1
    case rest = 0
    case light = 1
    case moderate = 2
    case strong = 3
    case fire = 4
    case epic = 5

    static func < (lhs: DailyActivityTier, rhs: DailyActivityTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

struct CalendarEmojiMilestone: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var minKm: Double
    var emoji: String

    init(id: UUID = UUID(), minKm: Double, emoji: String) {
        self.id = id
        self.minKm = minKm
        self.emoji = emoji
    }
}

struct CalendarEmojiMatch: Equatable, Sendable {
    let tier: DailyActivityTier
    let emoji: String?
}

struct CalendarEmojiConfig: Codable, Equatable, Sendable {
    var restEmoji: String
    var lightEmoji: String
    var milestones: [CalendarEmojiMilestone]

    /// Defaults calibrated to WHO aerobic activity guidelines (150–300 min/wk ≈ 10–20 km/day)
    /// and British Cycling / USA Cycling indoor endurance milestones (35 km endurance, 50 km metric half-century).
    static let recommendedDefaults = CalendarEmojiConfig(
        restEmoji: "😐",
        lightEmoji: "🙂",
        milestones: [
            CalendarEmojiMilestone(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, minKm: 10, emoji: "😊"),
            CalendarEmojiMilestone(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, minKm: 20, emoji: "💪"),
            CalendarEmojiMilestone(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, minKm: 35, emoji: "🔥"),
            CalendarEmojiMilestone(id: UUID(uuidString: "00000000-0000-0000-0000-000000000004")!, minKm: 50, emoji: "🏆")
        ]
    )

    var sortedMilestones: [CalendarEmojiMilestone] {
        milestones
            .filter { $0.minKm > 0 && !$0.emoji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.minKm < $1.minKm }
    }

    func resolve(meters: Int, isFuture: Bool = false) -> CalendarEmojiMatch {
        if isFuture {
            return CalendarEmojiMatch(tier: .future, emoji: nil)
        }
        if meters <= 0 {
            let trimmed = restEmoji.trimmingCharacters(in: .whitespacesAndNewlines)
            return CalendarEmojiMatch(tier: .rest, emoji: trimmed.isEmpty ? "😐" : trimmed)
        }

        let km = Double(meters) / 1000.0
        let sorted = sortedMilestones
        var matchedIndex: Int?
        for (index, milestone) in sorted.enumerated() where km >= milestone.minKm {
            matchedIndex = index
        }

        if let matchedIndex {
            let milestone = sorted[matchedIndex]
            let tierRaw = min(DailyActivityTier.epic.rawValue, matchedIndex + DailyActivityTier.moderate.rawValue)
            let tier = DailyActivityTier(rawValue: tierRaw) ?? .epic
            return CalendarEmojiMatch(tier: tier, emoji: milestone.emoji)
        }

        let trimmedLight = lightEmoji.trimmingCharacters(in: .whitespacesAndNewlines)
        return CalendarEmojiMatch(tier: .light, emoji: trimmedLight.isEmpty ? "🙂" : trimmedLight)
    }

    var legendItems: [(emoji: String, label: String)] {
        let sorted = sortedMilestones
        var items: [(String, String)] = [(restEmoji.isEmpty ? "😐" : restEmoji, "0")]
        if let first = sorted.first {
            items.append((lightEmoji.isEmpty ? "🙂" : lightEmoji, "<\(Self.formatKm(first.minKm))"))
        } else {
            items.append((lightEmoji.isEmpty ? "🙂" : lightEmoji, ">0 km"))
        }
        for (index, milestone) in sorted.enumerated() {
            let suffix = index == sorted.count - 1 ? "+ km" : "+"
            items.append((milestone.emoji, "\(Self.formatKm(milestone.minKm))\(suffix)"))
        }
        return items
    }

    static func formatKm(_ value: Double) -> String {
        if value.rounded() == value {
            return "\(Int(value))"
        }
        return String(format: "%.1f", value)
    }
}

struct CalendarDayCell: Identifiable, Equatable, Sendable {
    let date: Date
    let dayNumber: Int
    let isToday: Bool
    let isFuture: Bool
    let group: HistoryDayGroup?
    let match: CalendarEmojiMatch

    var id: Date { date }

    var totalMeters: Int {
        group?.totalMeters ?? 0
    }

    var tier: DailyActivityTier {
        match.tier
    }

    var emoji: String? {
        match.emoji
    }
}

struct CalendarMonthGrid: Equatable, Sendable {
    let monthStart: Date
    let weekdaySymbols: [String]
    let leadingEmptySlots: Int
    let days: [CalendarDayCell]

    var activeDaysCount: Int {
        days.filter { $0.totalMeters > 0 }.count
    }

    var totalMeters: Int {
        days.reduce(0) { $0 + $1.totalMeters }
    }

    var totalWorkouts: Int {
        days.reduce(0) { $0 + ($1.group?.workoutCount ?? 0) }
    }

    static func build(
        for monthDate: Date,
        rides: [Ride],
        emojiConfig: CalendarEmojiConfig = .recommendedDefaults,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> CalendarMonthGrid {
        let components = calendar.dateComponents([.year, .month], from: monthDate)
        let monthStart = calendar.date(from: components) ?? calendar.startOfDay(for: monthDate)
        let dayRange = calendar.range(of: .day, in: .month, for: monthStart) ?? (1..<31)
        let todayStart = calendar.startOfDay(for: referenceDate)

        let groupsByDay = Dictionary(
            uniqueKeysWithValues: HistoryDayGroup.group(rides, calendar: calendar).map { ($0.day, $0) }
        )

        let firstWeekdayOfMonth = calendar.component(.weekday, from: monthStart)
        let leadingEmptySlots = (firstWeekdayOfMonth - calendar.firstWeekday + 7) % 7

        let rawSymbols = calendar.shortWeekdaySymbols
        let firstIndex = max(0, min(rawSymbols.count - 1, calendar.firstWeekday - 1))
        let orderedSymbols = Array(rawSymbols[firstIndex...]) + Array(rawSymbols[..<firstIndex])

        let days: [CalendarDayCell] = dayRange.compactMap { dayNumber in
            guard let date = calendar.date(byAdding: .day, value: dayNumber - 1, to: monthStart) else {
                return nil
            }
            let dayStart = calendar.startOfDay(for: date)
            let isToday = calendar.isDate(dayStart, inSameDayAs: todayStart)
            let isFuture = dayStart > todayStart
            let group = groupsByDay[dayStart]
            let match = emojiConfig.resolve(meters: group?.totalMeters ?? 0, isFuture: isFuture)
            return CalendarDayCell(
                date: dayStart,
                dayNumber: dayNumber,
                isToday: isToday,
                isFuture: isFuture,
                group: group,
                match: match
            )
        }

        return CalendarMonthGrid(
            monthStart: monthStart,
            weekdaySymbols: orderedSymbols,
            leadingEmptySlots: leadingEmptySlots,
            days: days
        )
    }
}
