import SwiftUI

enum AppSection: String, CaseIterable, Identifiable {
    case workout = "Workout"
    case history = "History"
    case diagnostics = "Diagnostics"

    var id: String { rawValue }

    var symbol: String? {
        switch self {
        case .workout: nil
        case .history: "clock.arrow.circlepath"
        case .diagnostics: "waveform.path"
        }
    }
}

struct AppShellView: View {
    @Bindable var container: AppContainer

    @State private var selectedSection: AppSection? = .workout

    private var activeSection: AppSection {
        selectedSection ?? .workout
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 205, ideal: 225, max: 260)
        } detail: {
            detailContent
                .navigationTitle(activeSection.rawValue)
                .toolbar {
                    ToolbarItem(placement: .automatic) {
                        trainerToolbarButton
                    }
                }
        }
        .background(WindowConfigurator(windowManager: container.windowManager))
        .sheet(isPresented: $container.showDevicePicker) {
            DevicePickerSheet(viewModel: container.devicesViewModel) {
                container.showDevicePicker = false
            }
        }
        .sheet(isPresented: $container.showHealthSync) {
            HealthSyncSheet(
                healthSync: container.healthSyncService,
                unsyncedCount: container.historyViewModel.unsyncedHealthRidesCount,
                totalRidesCount: container.historyViewModel.rides.count,
                onExportRides: { forceAll in
                    container.historyViewModel.exportAllToHealth(forceAll: forceAll)
                },
                onDismiss: {
                    container.showHealthSync = false
                }
            )
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            brandHeader
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)

            List(AppSection.allCases, selection: $selectedSection) { section in
                HStack(spacing: 10) {
                    sectionIcon(section)
                        .frame(width: 20, height: 16)

                    Text(section.rawValue)
                        .font(.body.weight(.medium))

                    Spacer()

                    if section == .workout && container.workoutViewModel.isRecording {
                        Circle()
                            .fill(AppTheme.Accent.emerald)
                            .frame(width: 8, height: 8)
                    } else if section == .history && !container.historyViewModel.displayedRides.isEmpty {
                        Text("\(container.historyViewModel.displayedRides.count)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                }
                .padding(.vertical, 4)
                .tag(section)
            }
            .listStyle(.sidebar)

            Divider()
                .opacity(0.6)

            VStack(spacing: 8) {
                sidebarHealthSyncRow
                sidebarTrainerFooter
            }
            .padding(12)
        }
    }

    private var sidebarHealthSyncRow: some View {
        let isConfigured = container.healthSyncService.isConfigured
        let fitCount = container.healthSyncService.exportedCount
        return Button {
            container.showHealthSync = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isConfigured ? AppTheme.Accent.crimson : .secondary)

                Text(isConfigured ? "Apple Health (.FIT)" : "Apple Health Sync")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isConfigured ? .primary : .secondary)
                    .lineLimit(1)

                Spacer()

                if isConfigured && fitCount > 0 {
                    Text("\(fitCount) FIT")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AppTheme.Accent.emerald)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(AppTheme.Accent.emerald.opacity(0.13), in: Capsule())
                } else if isConfigured && container.healthSyncService.autoExportEnabled {
                    Text("iCloud")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AppTheme.Accent.emerald)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(AppTheme.Accent.emerald.opacity(0.13), in: Capsule())
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(AppTheme.cardBorder, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func sectionIcon(_ section: AppSection) -> some View {
        if let symbol = section.symbol {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
        } else {
            IndoorTrainerIcon(lineWidth: 1.55)
                .frame(width: 16, height: 16)
        }
    }

    private var brandHeader: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(AppTheme.brandGradient)
                    .frame(width: 34, height: 34)
                IndoorTrainerIcon(lineWidth: 1.8)
                    .foregroundStyle(.white)
                    .frame(width: 21, height: 21)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("Indoor Ride")
                    .font(.headline.weight(.bold))
                Text("FTMS Cycling")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
    }

    private var sidebarTrainerFooter: some View {
        let state = container.trainerService.connectionState
        let isLive = state.isConnected && !container.trainerService.isTelemetryStale

        return Button {
            container.showDevicePicker = true
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(
                        state.isConnected
                            ? (isLive ? AppTheme.Accent.emerald : AppTheme.Accent.amber)
                            : Color.secondary.opacity(0.45)
                    )
                    .frame(width: 9, height: 9)

                VStack(alignment: .leading, spacing: 2) {
                    Text(state.isConnected ? state.deviceName : "Connect Trainer")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(
                        state.isConnected
                            ? (isLive ? "Live telemetry" : "Connected · Idle")
                            : (container.trainerService.isScanning ? "Scanning…" : "Tap to pair FTMS bike")
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(10)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(AppTheme.cardBorder, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch activeSection {
        case .workout:
            WorkoutView(
                viewModel: container.workoutViewModel,
                onOpenDevices: { container.showDevicePicker = true },
                onContentHeightChange: { height in
                    container.windowManager.updateWorkoutContentHeight(height)
                }
            )
        case .history:
            HistoryView(
                viewModel: container.historyViewModel,
                onGoToWorkout: { selectedSection = .workout },
                onOpenHealthSync: { container.showHealthSync = true }
            )
        case .diagnostics:
            DiagnosticsView(viewModel: container.diagnosticsViewModel)
        }
    }

    private var trainerToolbarButton: some View {
        let state = container.trainerService.connectionState
        return Button {
            container.showDevicePicker = true
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(state.isConnected ? AppTheme.Accent.emerald : Color.secondary)
                    .frame(width: 7, height: 7)
                Text(state.isConnected ? state.deviceName : "Connect Trainer")
                    .font(.callout.weight(.medium))
            }
        }
    }
}
