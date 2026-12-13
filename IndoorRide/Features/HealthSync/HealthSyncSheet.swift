import SwiftUI

struct HealthSyncSheet: View {
    @Bindable var healthSync: HealthSyncService
    let unsyncedCount: Int
    let totalRidesCount: Int
    let onExportRides: (_ forceAll: Bool) -> Int
    let onDismiss: () -> Void

    @State private var feedbackMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            folderCard

            if healthSync.isConfigured {
                optionsCard
            }

            if let error = healthSync.lastError {
                errorBanner(error)
            }

            if let feedbackMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.Accent.emerald)
                    Text(feedbackMessage)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(AppTheme.Accent.emerald)
                    Spacer()
                }
                .padding(10)
                .background(AppTheme.Accent.emerald.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            footer
        }
        .padding(24)
        .frame(width: 480)
        .background(AppTheme.canvasBackground)
        .onAppear {
            healthSync.refreshCounts()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AppTheme.brandGradient)
                    .frame(width: 40, height: 40)
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Export .FIT")
                    .font(.title3.weight(.bold))
                Text("Automatically save completed workouts as .FIT files")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
    }

    private var folderCard: some View {
        SurfaceCard(
            cornerRadius: AppTheme.Radius.card,
            padding: 16,
            tint: healthSync.isConfigured ? AppTheme.Accent.emerald : nil
        ) {
            if healthSync.isConfigured {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(healthSync.folderDisplayName)
                                    .font(.headline)
                                    .lineLimit(1)
                                StatusPill(text: "Active", color: AppTheme.Accent.emerald)
                            }
                            Text("Destination folder for .fit files")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()
                    }

                    Divider()
                        .opacity(0.6)

                    HStack(spacing: 8) {
                        Button {
                            healthSync.openFolderInFinder()
                        } label: {
                            Label("Show in Finder", systemImage: "folder")
                        }
                        .buttonStyle(.bordered)

                        Button("Change Folder…") {
                            healthSync.chooseFolder()
                        }
                        .buttonStyle(.bordered)

                        Spacer()

                        Button("Disconnect", role: .destructive) {
                            healthSync.disconnectFolder()
                        }
                        .buttonStyle(.borderless)
                        .font(.callout)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Choose a folder (for example in **iCloud Drive**) where finished workouts will be saved as **`.fit`** files.")
                        .font(.callout)
                        .foregroundStyle(.secondary)

                    Button {
                        healthSync.chooseFolder()
                    } label: {
                        Label("Choose Folder…", systemImage: "folder.badge.plus")
                            .font(.callout.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.Accent.emerald)
                    .controlSize(.large)
                }
            }
        }
    }

    private var optionsCard: some View {
        SurfaceCard(cornerRadius: AppTheme.Radius.card, padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-Export Finished Rides")
                            .font(.callout.weight(.semibold))
                        Text("Write each completed workout as a .fit file automatically")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Auto-Export", isOn: $healthSync.autoExportEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                if healthSync.autoExportEnabled {
                    Divider()
                        .opacity(0.6)

                    HStack {
                        Text("Minimum duration")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("Minimum duration", selection: $healthSync.minDurationSeconds) {
                            Text("30 s").tag(30)
                            Text("1 min").tag(60)
                            Text("2 min").tag(120)
                            Text("5 min").tag(300)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 240)
                    }
                }

                if totalRidesCount > 0 {
                    Divider()
                        .opacity(0.6)

                    let needsFullExport = healthSync.exportedCount == 0 || unsyncedCount == 0
                    HStack {
                        if unsyncedCount > 0 && healthSync.exportedCount > 0 {
                            Text("\(unsyncedCount) \(unsyncedCount == 1 ? "workout" : "workouts") not yet exported")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Export all saved workouts as .FIT")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            let exported = onExportRides(needsFullExport)
                            feedbackMessage = "Exported \(exported) .fit \(exported == 1 ? "file" : "files")."
                        } label: {
                            Label(
                                needsFullExport ? "Export All .FIT" : "Export Unsynced",
                                systemImage: "square.and.arrow.up.on.square"
                            )
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(AppTheme.Accent.coral)
            Text(message)
                .font(.caption)
                .foregroundStyle(AppTheme.Accent.coral)
            Spacer()
        }
        .padding(10)
        .background(AppTheme.Accent.coral.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button("Done", action: onDismiss)
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
        }
    }
}
