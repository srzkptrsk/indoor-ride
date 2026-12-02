import SwiftUI

struct HistoryCalendarCard: View {
    let rides: [Ride]
    let emojiConfig: CalendarEmojiConfig
    let selectedDay: Date?
    let onSelectDay: (Date) -> Void
    let onCustomizeEmojis: () -> Void

    @State private var displayedMonth: Date = Calendar.current.startOfDay(for: Date())

    private let calendar = Calendar.current
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)

    private var grid: CalendarMonthGrid {
        CalendarMonthGrid.build(for: displayedMonth, rides: rides, emojiConfig: emojiConfig, calendar: calendar)
    }

    private var isViewingCurrentMonth: Bool {
        calendar.isDate(displayedMonth, equalTo: Date(), toGranularity: .month)
    }

    var body: some View {
        SurfaceCard(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                header
                weekdayRow
                daysGrid
                legendFooter
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Label(
                grid.monthStart.formatted(.dateTime.month(.wide).year()),
                systemImage: "calendar"
            )
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)

            if grid.activeDaysCount > 0 {
                let distance = MetricFormatter.adaptiveDistance(meters: grid.totalMeters)
                Text("\(grid.activeDaysCount) \(grid.activeDaysCount == 1 ? "day" : "days") · \(distance.combined)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.Accent.emerald)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(AppTheme.Accent.emerald.opacity(0.11), in: Capsule())
                    .monospacedDigit()
            }

            Spacer()

            if !isViewingCurrentMonth {
                Button("Today") {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        displayedMonth = calendar.startOfDay(for: Date())
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            HStack(spacing: 4) {
                Button {
                    shiftMonth(by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.semibold))
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Previous month")

                Button {
                    shiftMonth(by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isViewingCurrentMonth)
                .help("Next month")

                Button(action: onCustomizeEmojis) {
                    Image(systemName: "face.smiling")
                        .font(.caption.weight(.semibold))
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Customize emojis & distance goals")
            }
        }
    }

    private var weekdayRow: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(Array(grid.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                Text(symbol.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var daysGrid: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(0..<grid.leadingEmptySlots, id: \.self) { _ in
                Color.clear
                    .frame(height: 58)
            }

            ForEach(grid.days) { cell in
                CalendarDayTile(
                    cell: cell,
                    isHighlighted: selectedDay.map { calendar.isDate($0, inSameDayAs: cell.date) } ?? false,
                    onTap: {
                        if cell.group != nil {
                            onSelectDay(cell.date)
                        }
                    }
                )
            }
        }
    }

    private var legendFooter: some View {
        HStack(spacing: 12) {
            Spacer()
            ForEach(Array(emojiConfig.legendItems.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 3) {
                    Text(item.emoji)
                        .font(.system(size: 12))
                    Text(item.label)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .padding(.top, 2)
    }

    private func shiftMonth(by delta: Int) {
        guard let next = calendar.date(byAdding: .month, value: delta, to: grid.monthStart) else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            displayedMonth = next
        }
    }
}

private struct CalendarDayTile: View {
    let cell: CalendarDayCell
    let isHighlighted: Bool
    let onTap: () -> Void

    @State private var isHovering = false

    private var accentColor: Color {
        switch cell.tier {
        case .future, .rest: .secondary
        case .light: AppTheme.Accent.sky
        case .moderate: AppTheme.Accent.teal
        case .strong: AppTheme.Accent.emerald
        case .fire: AppTheme.Accent.amber
        case .epic: AppTheme.Accent.coral
        }
    }

    private var tileFill: Color {
        if cell.isFuture {
            return Color.clear
        }
        if cell.totalMeters > 0 {
            return accentColor.opacity(isHovering || isHighlighted ? 0.22 : 0.12)
        }
        return Color.primary.opacity(cell.isToday ? 0.05 : 0.025)
    }

    private var borderColor: Color {
        if cell.isToday {
            return AppTheme.Accent.emerald.opacity(0.85)
        }
        if isHighlighted {
            return accentColor.opacity(0.75)
        }
        if cell.totalMeters > 0 {
            return accentColor.opacity(isHovering ? 0.55 : 0.24)
        }
        if cell.isFuture {
            return Color.primary.opacity(0.03)
        }
        return Color.primary.opacity(0.06)
    }

    private var compactDistanceLabel: String {
        guard cell.totalMeters > 0 else { return " " }
        if cell.totalMeters < 1000 {
            return "\(cell.totalMeters) m"
        }
        let km = Double(cell.totalMeters) / 1000
        return "\(MetricFormatter.number(km, places: 1)) km"
    }

    private var tooltipText: String {
        let dateStr = cell.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        if let group = cell.group {
            let dist = MetricFormatter.adaptiveDistance(meters: group.totalMeters).combined
            let ridesLabel = group.workoutCount == 1 ? "1 ride" : "\(group.workoutCount) rides"
            let time = MetricFormatter.humanDuration(group.totalSeconds)
            return "\(dateStr): \(dist) · \(ridesLabel) · \(time)"
        }
        if cell.isFuture {
            return dateStr
        }
        return "\(dateStr): No rides"
    }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 2) {
                Text("\(cell.dayNumber)")
                    .font(.system(size: 12, weight: cell.isToday || cell.totalMeters > 0 ? .bold : .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(
                        cell.isFuture
                            ? Color.secondary.opacity(0.35)
                            : (cell.totalMeters > 0 || cell.isToday ? Color.primary : Color.secondary)
                    )

                if let emoji = cell.emoji {
                    Text(emoji)
                        .font(.system(size: 18))
                        .opacity(cell.totalMeters > 0 ? 1.0 : 0.68)
                        .frame(height: 22)
                } else {
                    Color.clear
                        .frame(height: 22)
                }

                Text(compactDistanceLabel)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accentColor)
                    .lineLimit(1)
                    .frame(height: 11)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(tileFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: cell.isToday || isHighlighted ? 1.5 : 1)
            }
        }
        .buttonStyle(.plain)
        .disabled(cell.group == nil)
        .help(tooltipText)
        .onHover { hovering in
            if cell.group != nil {
                withAnimation(.easeInOut(duration: 0.12)) {
                    isHovering = hovering
                }
            }
        }
    }
}
