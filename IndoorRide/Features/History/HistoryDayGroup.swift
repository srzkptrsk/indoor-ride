import Foundation

struct HistoryDayGroup: Identifiable, Equatable, Sendable {
    let day: Date
    let rides: [Ride]

    var id: Date { day }

    var totalMeters: Int {
        rides.reduce(0) { $0 + $1.meters }
    }

    var totalKilometers: Double {
        Double(totalMeters) / 1000
    }

    var totalSeconds: Int {
        rides.reduce(0) { $0 + $1.seconds }
    }

    var peakPower: Int? {
        rides.compactMap(\.peakPower).max()
    }

    var totalCalories: Int {
        rides.compactMap(\.calories).reduce(0, +)
    }

    var workoutCount: Int {
        rides.count
    }

    func isToday(relativeTo referenceDate: Date = Date(), calendar: Calendar = .current) -> Bool {
        calendar.isDate(day, inSameDayAs: referenceDate)
    }

    func title(relativeTo referenceDate: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(day, inSameDayAs: referenceDate) {
            return "Today"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: referenceDate),
           calendar.isDate(day, inSameDayAs: yesterday)
        {
            return "Yesterday"
        }
        if calendar.isDate(day, equalTo: referenceDate, toGranularity: .year) {
            return day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
        return day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
    }

    static func group(
        _ rides: [Ride],
        calendar: Calendar = .current,
        sortRidesWithinDay: (Ride, Ride) -> Bool = { $0.date > $1.date }
    ) -> [HistoryDayGroup] {
        let buckets = Dictionary(grouping: rides) { ride in
            calendar.startOfDay(for: ride.date)
        }
        return buckets
            .map { day, dayRides in
                HistoryDayGroup(day: day, rides: dayRides.sorted(by: sortRidesWithinDay))
            }
            .sorted { $0.day > $1.day }
    }
}

struct RideStreak: Equatable, Sendable {
    let current: Int
    let longest: Int
    let isActiveToday: Bool

    static func compute(
        from rides: [Ride],
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> RideStreak {
        let uniqueDays = Set(rides.map { calendar.startOfDay(for: $0.date) })
        guard !uniqueDays.isEmpty else {
            return RideStreak(current: 0, longest: 0, isActiveToday: false)
        }

        let today = calendar.startOfDay(for: referenceDate)
        let isActiveToday = uniqueDays.contains(today)

        var current = 0
        var cursor: Date?
        if isActiveToday {
            cursor = today
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
                  uniqueDays.contains(yesterday)
        {
            cursor = yesterday
        }

        while let day = cursor, uniqueDays.contains(day) {
            current += 1
            cursor = calendar.date(byAdding: .day, value: -1, to: day)
        }

        let sortedDays = uniqueDays.sorted()
        var longest = 1
        var run = 1
        for idx in 1..<sortedDays.count {
            if let expectedNext = calendar.date(byAdding: .day, value: 1, to: sortedDays[idx - 1]),
               calendar.isDate(sortedDays[idx], inSameDayAs: expectedNext)
            {
                run += 1
                if run > longest {
                    longest = run
                }
            } else {
                run = 1
            }
        }

        return RideStreak(current: current, longest: max(longest, current), isActiveToday: isActiveToday)
    }
}
