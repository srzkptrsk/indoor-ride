import SwiftUI

struct AnalyticsExportSheet: View {
    @Bindable var viewModel: AnalyticsExportViewModel
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    scopeCard
                    formatCard
                    includedDataCard
                }
            }
            .frame(maxHeight: 460)

            if viewModel.isExporting {
                progressCard
            }

            if let errorMessage = viewModel.errorMessage {
                errorBanner(errorMessage)
            }

            if let result = viewModel.lastExportResult {
                successBanner(result)
            }

            footer
        }
        .padding(22)
        .frame(width: 540)
        .background(AppTheme.canvasBackground)
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [AppTheme.Accent.indigo, AppTheme.Accent.sky],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 40, height: 40)
                Image(systemName: "chart.bar.doc.horizontal.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Export Analytics Data")
                    .font(.title3.weight(.bold))
                Text("Export workout history for ChatGPT, Gemini, Python, and spreadsheets")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
    }

    private var scopeCard: some View {
        SurfaceCard(cornerRadius: AppTheme.Radius.card, padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Date Range", systemImage: "calendar")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    StatusPill(
                        text: "\(viewModel.matchedWorkoutsCount) \(viewModel.matchedWorkoutsCount == 1 ? "workout" : "workouts")",
                        color: viewModel.matchedWorkoutsCount > 0 ? AppTheme.Accent.emerald : AppTheme.Accent.amber
                    )
                }

                Picker("Scope", selection: $viewModel.scope) {
                    ForEach(viewModel.availableScopes) { scope in
                        Text(scope.displayName).tag(scope)
                    }
                }
                .labelsHidden()
                .disabled(viewModel.isExporting)

                if viewModel.scope == .customRange {
                    HStack(spacing: 12) {
                        DatePicker(
                            "From",
                            selection: $viewModel.customStartDate,
                            displayedComponents: .date
                        )
                        DatePicker(
                            "To",
                            selection: $viewModel.customEndDate,
                            displayedComponents: .date
                        )
                    }
                    .font(.callout)
                    .disabled(viewModel.isExporting)
                }

                if viewModel.scope == .selectedWorkout, let ride = viewModel.selectedRide {
                    Text("\(ride.date.formatted(date: .abbreviated, time: .shortened)) · \(ride.device)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var formatCard: some View {
        SurfaceCard(cornerRadius: AppTheme.Radius.card, padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Label("Format", systemImage: "doc.zipper")
                    .font(.subheadline.weight(.semibold))

                Picker("Format", selection: $viewModel.format) {
                    ForEach(AnalyticsExportFormat.allCases) { item in
                        Text(item.displayName).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(viewModel.isExporting)

                Text(viewModel.format.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text("Filename: \(viewModel.suggestedFilename)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    private var includedDataCard: some View {
        SurfaceCard(cornerRadius: AppTheme.Radius.card, padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Label("Included Data", systemImage: "checklist")
                    .font(.subheadline.weight(.semibold))

                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Workout summaries", isOn: $viewModel.sections.includeWorkoutSummaries)
                    Toggle("Original workout telemetry", isOn: $viewModel.sections.includeOriginalTelemetry)
                    Toggle("Original heart rate measurements", isOn: $viewModel.sections.includeOriginalHeartRate)
                    Toggle("Cardiovascular performance metrics", isOn: $viewModel.sections.includeCardiovascularMetrics)
                    Toggle("Heart rate zone distribution", isOn: $viewModel.sections.includeHeartRateZones)
                    Toggle("Data quality information", isOn: $viewModel.sections.includeDataQuality)
                    Toggle("Daily, weekly & monthly aggregated statistics", isOn: $viewModel.sections.includeAggregatedStatistics)

                    if viewModel.format == .zip {
                        Divider().opacity(0.5)
                        Toggle("Include original .FIT files in ZIP", isOn: $viewModel.sections.includeOriginalFITFiles)
                    }

                    Divider().opacity(0.5)

                    VStack(alignment: .leading, spacing: 2) {
                        Toggle("Personal fitness profile (optional)", isOn: $viewModel.sections.includePersonalProfile)
                        Text("Off by default. Includes age, weight, resting/max HR, HR zones, and distance milestones. Never exports credentials, API keys, or URLs.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 20)
                    }
                }
                .font(.callout)
                .disabled(viewModel.isExporting)
            }
        }
    }

    private var progressCard: some View {
        SurfaceCard(cornerRadius: AppTheme.Radius.tile, padding: 12, tint: AppTheme.Accent.sky) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(viewModel.progress.message)
                        .font(.caption.weight(.medium))
                    Spacer()
                    Text("\(Int((viewModel.progress.fractionCompleted * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: viewModel.progress.fractionCompleted, total: 1.0)
                    .progressViewStyle(.linear)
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

    private func successBanner(_ result: AnalyticsExportResult) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(AppTheme.Accent.emerald)
            VStack(alignment: .leading, spacing: 1) {
                Text("Exported \(result.workoutCount) \(result.workoutCount == 1 ? "workout" : "workouts") (\(result.format.displayName))")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(AppTheme.Accent.emerald)
                Text(result.destinationURL.lastPathComponent)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button("Show in Finder") {
                viewModel.revealLastExportInFinder()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(10)
        .background(AppTheme.Accent.emerald.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var footer: some View {
        HStack {
            if viewModel.isExporting {
                Button("Cancel Export", role: .destructive) {
                    viewModel.cancelExport()
                }
                .buttonStyle(.bordered)
            } else {
                Button("Close", action: onDismiss)
                    .keyboardShortcut(.cancelAction)
            }

            Spacer()

            Button {
                viewModel.presentSavePanelAndExport()
            } label: {
                Label("Export…", systemImage: "square.and.arrow.up")
                    .font(.callout.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.Accent.indigo)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(viewModel.isExporting)
        }
    }
}
