import SwiftUI
import Charts

struct HistoryView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case workouts = "Workouts"
        case progress = "Progress"

        var id: String { rawValue }
    }

    @Bindable var viewModel: HistoryViewModel
    let onGoToWorkout: () -> Void
    let onOpenHealthSync: () -> Void

    @State private var mode: Mode = .workouts
    @State private var selectedRideID: UUID?
    @State private var ridePendingDeletion: Ride?
    @State private var expandedPastDays: Set<Date> = []
    @State private var collapsedTodayDay: Date?
    @State private var highlightedCalendarDay: Date?
    @State private var showEmojiSettings = false
    @State private var confirmResetPeakPower = false
    @State private var analyticsExportViewModel: AnalyticsExportViewModel?

    var body: some View {
        NavigationStack {
            Group {
                switch mode {
                case .workouts:
                    workoutsListContent
                case .progress:
                    ProgressDashboardView(
                        viewModel: viewModel,
                        onSelectRide: { ride in
                            selectedRideID = ride.id
                        }
                    )
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .automatic) {
                    Picker("View", selection: $mode) {
                        ForEach(Mode.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    syncHeartRateMenu

                    Button {
                        analyticsExportViewModel = viewModel.makeAnalyticsExportViewModel()
                    } label: {
                        Label("Export Analytics Data", systemImage: "chart.bar.doc.horizontal")
                    }
                    .help("Export complete workout analytics (JSON, CSV, or ZIP) for external analysis")

                    if mode == .workouts {
                        cardsVisibilityMenu
                    }
                }
            }
            .background(AppTheme.canvasBackground)
            .navigationDestination(item: $selectedRideID) { rideID in
                if let ride = viewModel.ride(withID: rideID) {
                    RideDetailView(
                        ride: ride,
                        preferences: viewModel.preferences,
                        loadTrack: { viewModel.loadTrack(for: ride) },
                        onLoadHeartRate: { try await viewModel.importHeartRate(for: ride) },
                        onRecomputeFromLocalCache: { await viewModel.recomputeFromLocalCache(for: ride) },
                        healthSync: viewModel.healthSync,
                        onExportToHealth: {
                            try viewModel.exportToHealth(ride: ride)
                        },
                        onExportAnalytics: {
                            analyticsExportViewModel = viewModel.makeAnalyticsExportViewModel(selectedRide: ride)
                        },
                        onOpenHealthSync: onOpenHealthSync,
                        onDelete: {
                            viewModel.delete(ride)
                            selectedRideID = nil
                        }
                    )
                }
            }
        }
        .task {
            await viewModel.backfillCachedRideMetricsIfNeeded()
            await viewModel.checkPendingHeartRateSyncIfNeeded()
        }
        .sheet(isPresented: $showEmojiSettings) {
            CalendarEmojiSettingsSheet(
                config: $viewModel.calendarEmojiConfig,
                onDismiss: {
                    showEmojiSettings = false
                }
            )
        }
        .sheet(isPresented: Binding(
            get: { analyticsExportViewModel != nil },
            set: { if !$0 { analyticsExportViewModel = nil } }
        )) {
            if let exportVM = analyticsExportViewModel {
                AnalyticsExportSheet(
                    viewModel: exportVM,
                    onDismiss: {
                        analyticsExportViewModel = nil
                    }
                )
            }
        }
        .confirmationDialog(
            "Delete this workout?",
            isPresented: Binding(
                get: { ridePendingDeletion != nil },
                set: { if !$0 { ridePendingDeletion = nil } }
            )
        ) {
            Button("Delete", role: .destructive) {
                if let ride = ridePendingDeletion {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        viewModel.delete(ride)
                    }
                }
                ridePendingDeletion = nil
            }
            Button("Cancel", role: .cancel) {
                ridePendingDeletion = nil
            }
        } message: {
            Text("This workout will be permanently removed from local history.")
        }
        .confirmationDialog("Clear Best Peak Power?", isPresented: $confirmResetPeakPower) {
            Button("Clear Peak Power", role: .destructive) {
                viewModel.resetBestPeakPower()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears saved peak power values from past rides while keeping all workouts, distances, and times intact.")
        }
    }

    private var workoutsListContent: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.section) {
                    if let syncMessage = viewModel.lastBatchSyncMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "heart.fill")
                                .foregroundStyle(AppTheme.Accent.crimson)
                            Text(syncMessage)
                                .font(.callout)
                            Spacer()
                            Button {
                                viewModel.dismissBatchSyncMessage()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(10)
                        .background(AppTheme.Accent.crimson.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    if viewModel.showSummaryCard {
                        HistorySummaryHeader(
                            totalMeters: viewModel.totalMeters,
                            streak: viewModel.streak,
                            totalSeconds: viewModel.totalSeconds,
                            bestPeakPower: viewModel.bestPeakPower
                        )
                        .contextMenu {
                            if viewModel.bestPeakPower != nil {
                                Button("Clear Best Peak Power…", role: .destructive) {
                                    confirmResetPeakPower = true
                                }
                                Divider()
                            }
                            Button("Hide Summary Metrics") {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    viewModel.showSummaryCard = false
                                }
                            }
                        }
                    }

                    if let error = viewModel.storageError {
                        errorBanner(error)
                    }

                    if !viewModel.displayedRides.isEmpty && viewModel.showCalendarCard {
                        HistoryCalendarCard(
                            rides: viewModel.displayedRides,
                            emojiConfig: viewModel.calendarEmojiConfig,
                            selectedDay: highlightedCalendarDay,
                            onSelectDay: { day in
                                focusDay(day, scrollProxy: scrollProxy)
                            },
                            onCustomizeEmojis: {
                                showEmojiSettings = true
                            }
                        )
                        .contextMenu {
                            Button("Customize Emojis & Goals…") {
                                showEmojiSettings = true
                            }
                            Button("Hide Activity Calendar") {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    viewModel.showCalendarCard = false
                                }
                            }
                        }
                    }

                    if viewModel.recentChartDays.count >= 2 && viewModel.showDailyDistanceChart {
                        recentDistanceChart
                            .contextMenu {
                                Button("Hide Daily Distance") {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        viewModel.showDailyDistanceChart = false
                                    }
                                }
                            }
                    }

                    if viewModel.displayedRides.isEmpty {
                        emptyState
                    } else {
                        filterControls

                        if viewModel.dayGroups.isEmpty {
                            SurfaceCard(padding: 36) {
                                VStack(spacing: 8) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.title2)
                                        .foregroundStyle(.secondary)
                                    Text("No matching workouts")
                                        .font(.headline)
                                    Text("Try clearing your search filter.")
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        } else {
                            LazyVStack(spacing: 14) {
                                ForEach(viewModel.visibleDayGroups) { group in
                                    HistoryDaySection(
                                        group: group,
                                        emojiConfig: viewModel.calendarEmojiConfig,
                                        liveRideID: viewModel.liveRide?.id,
                                        isExpanded: isDayExpanded(group),
                                        onToggleExpanded: {
                                            toggleDayExpanded(group)
                                        },
                                        onSelectRide: { ride in
                                            if viewModel.isLiveRide(ride) {
                                                onGoToWorkout()
                                            } else {
                                                selectedRideID = ride.id
                                            }
                                        },
                                        onDeleteRide: { ride in
                                            guard !viewModel.isLiveRide(ride) else { return }
                                            ridePendingDeletion = ride
                                        }
                                    )
                                    .id(group.day)
                                }

                                if viewModel.hasMoreDayGroups {
                                    paginationFooter
                                }
                            }
                        }
                    }
                }
                .padding(AppTheme.Spacing.pagePadding)
            }
        }
    }

    private var syncHeartRateMenu: some View {
        Menu {
            Button {
                Task {
                    _ = await viewModel.syncHeartRateForHistory(forceAll: false)
                }
            } label: {
                Label("Sync Missing Heart Rate", systemImage: "heart.fill")
            }
            .disabled(viewModel.isBatchSyncingHR)

            Button {
                Task {
                    _ = await viewModel.syncHeartRateForHistory(forceAll: true)
                }
            } label: {
                Label("Re-sync All Workouts", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(viewModel.isBatchSyncingHR)
        } label: {
            if viewModel.isBatchSyncingHR {
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.small)
                    Text(viewModel.batchSyncProgress ?? "Syncing…")
                        .font(.caption)
                }
            } else {
                Label("Sync HR", systemImage: "heart.fill")
            }
        }
        .help("Batch synchronize heart rate samples from HealthBridge for historical workouts")
    }

    private var recentDistanceChart: some View {
        SurfaceCard(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Daily Distance", systemImage: "chart.bar.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text("Last \(viewModel.recentChartDays.count) active days (km)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Chart(viewModel.recentChartDays) { group in
                    BarMark(
                        x: .value("Day", group.day.formatted(.dateTime.day().month(.abbreviated))),
                        y: .value("Distance", group.totalKilometers)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [AppTheme.Accent.emerald, AppTheme.Accent.teal.opacity(0.75)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .cornerRadius(6)
                }
                .chartXAxis {
                    AxisMarks { value in
                        AxisValueLabel {
                            if let label = value.as(String.self) {
                                Text(label)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                            .foregroundStyle(Color.primary.opacity(0.1))
                        AxisValueLabel {
                            if let km = value.as(Double.self) {
                                Text(MetricFormatter.number(km, places: 1))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(height: 128)
            }
        }
    }

    private var filterControls: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Filter by trainer or date…", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(AppTheme.cardFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(AppTheme.cardBorder, lineWidth: 1)
            }

            Picker("Sort", selection: $viewModel.sortOrder) {
                ForEach(HistoryViewModel.SortOrder.allCases) { order in
                    Text(order.rawValue).tag(order)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 340)
        }
    }

    private var emptyState: some View {
        SurfaceCard(padding: 44) {
            VStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(AppTheme.Accent.emerald.opacity(0.12))
                        .frame(width: 64, height: 64)
                    IndoorTrainerIcon(lineWidth: 2.0)
                        .foregroundStyle(AppTheme.Accent.emerald)
                        .frame(width: 34, height: 34)
                }

                Text("No workouts recorded yet")
                    .font(.title3.weight(.semibold))

                Text("Connect your FTMS indoor bike and start a session to track distance, power, and speed here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)

                Button(action: onGoToWorkout) {
                    Label("Go to Workout", systemImage: "play.fill")
                        .font(.callout.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.Accent.emerald)
                .controlSize(.large)
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var cardsVisibilityMenu: some View {
        Menu {
            Toggle(
                "Summary Metrics",
                isOn: Binding(
                    get: { viewModel.showSummaryCard },
                    set: { value in
                        withAnimation(.easeInOut(duration: 0.2)) {
                            viewModel.showSummaryCard = value
                        }
                    }
                )
            )
            Toggle(
                "Activity Calendar",
                isOn: Binding(
                    get: { viewModel.showCalendarCard },
                    set: { value in
                        withAnimation(.easeInOut(duration: 0.2)) {
                            viewModel.showCalendarCard = value
                        }
                    }
                )
            )
            Toggle(
                "Daily Distance",
                isOn: Binding(
                    get: { viewModel.showDailyDistanceChart },
                    set: { value in
                        withAnimation(.easeInOut(duration: 0.2)) {
                            viewModel.showDailyDistanceChart = value
                        }
                    }
                )
            )

            Divider()

            Toggle(
                "Split Rides at Midnight",
                isOn: $viewModel.splitWorkoutsAtMidnight
            )

            Button("Calendar Emojis & Goals…") {
                showEmojiSettings = true
            }

            Button("Show All Cards") {
                withAnimation(.easeInOut(duration: 0.2)) {
                    viewModel.showAllCards()
                }
            }
            .disabled(viewModel.allCardsVisible)
        } label: {
            Label("Cards", systemImage: "slider.horizontal.3")
        }
        .help("Show or hide History cards")
    }

    private func isDayExpanded(_ group: HistoryDayGroup) -> Bool {
        if group.isToday() || group.rides.contains(where: { viewModel.isLiveRide($0) }) {
            return collapsedTodayDay != group.day
        }
        return expandedPastDays.contains(group.day)
    }

    private func toggleDayExpanded(_ group: HistoryDayGroup) {
        if group.isToday() || group.rides.contains(where: { viewModel.isLiveRide($0) }) {
            if collapsedTodayDay == group.day {
                collapsedTodayDay = nil
            } else {
                collapsedTodayDay = group.day
            }
        } else if expandedPastDays.contains(group.day) {
            expandedPastDays.remove(group.day)
        } else {
            expandedPastDays.insert(group.day)
        }
    }

    private var paginationFooter: some View {
        let nextBatch = min(HistoryViewModel.dayGroupsPageSize, viewModel.remainingDayGroupsCount)
        return HStack(spacing: 12) {
            Text("Showing \(viewModel.visibleDayGroups.count) of \(viewModel.dayGroups.count) days")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            Spacer()

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    viewModel.loadMoreDayGroups()
                }
            } label: {
                Label("Load \(nextBatch) More", systemImage: "chevron.down.circle")
                    .font(.callout.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)

            if viewModel.remainingDayGroupsCount > HistoryViewModel.dayGroupsPageSize {
                Button("Show All") {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        viewModel.showAllDayGroups()
                    }
                }
                .buttonStyle(.borderless)
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(AppTheme.cardFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(AppTheme.cardBorder, lineWidth: 1)
        }
    }

    private func focusDay(_ day: Date, scrollProxy: ScrollViewProxy) {
        if !viewModel.searchText.isEmpty {
            viewModel.searchText = ""
        }
        viewModel.revealDay(day)
        highlightedCalendarDay = day
        withAnimation(.easeInOut(duration: 0.25)) {
            if Calendar.current.isDateInToday(day) {
                collapsedTodayDay = nil
            } else {
                expandedPastDays.insert(day)
            }
            scrollProxy.scrollTo(day, anchor: .top)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(AppTheme.Accent.coral)
            Text(message)
                .font(.callout)
                .foregroundStyle(.primary)
            Spacer()
        }
        .padding(12)
        .background(AppTheme.Accent.coral.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(AppTheme.Accent.coral.opacity(0.3), lineWidth: 1)
        }
    }
}
