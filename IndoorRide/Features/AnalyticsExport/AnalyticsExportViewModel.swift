import Foundation
import AppKit
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
final class AnalyticsExportViewModel {
    let rides: [Ride]
    let selectedRide: Ride?
    let profileInput: AnalyticsExportProfileInput
    private let trackLoader: @Sendable (UUID) -> RideTrack?

    var scope: AnalyticsExportScope
    var customStartDate: Date
    var customEndDate: Date
    var format: AnalyticsExportFormat = .json
    var sections = AnalyticsExportSections()

    private(set) var isExporting = false
    private(set) var progress = AnalyticsExportProgress(fractionCompleted: 0, message: "")
    private(set) var errorMessage: String?
    private(set) var lastExportResult: AnalyticsExportResult?

    @ObservationIgnored private var exportTask: Task<Void, Never>?

    init(
        rides: [Ride],
        selectedRide: Ride? = nil,
        preferences: AppPreferences,
        trackRepository: any RideTrackRepository
    ) {
        self.rides = rides
        self.selectedRide = selectedRide
        self.profileInput = AnalyticsExportProfileInput(
            heartRateProfile: preferences.heartRateProfile,
            riderWeightKg: preferences.riderWeightKg,
            dailyDistanceMilestonesKm: preferences.calendarEmojiConfig.sortedMilestones.map(\.minKm)
        )
        self.trackLoader = { rideID in
            try? trackRepository.loadTrack(for: rideID)
        }
        self.scope = selectedRide != nil ? .selectedWorkout : .last30Days
        let now = Date()
        self.customEndDate = now
        self.customStartDate = Calendar.current.date(byAdding: .day, value: -30, to: now) ?? now
    }

    var availableScopes: [AnalyticsExportScope] {
        AnalyticsExportScope.availableScopes(hasSelectedWorkout: selectedRide != nil)
    }

    var currentRequest: AnalyticsExportRequest {
        AnalyticsExportRequest(
            scope: scope,
            selectedRideID: selectedRide?.id,
            customStartDate: customStartDate,
            customEndDate: customEndDate,
            format: format,
            sections: sections,
            appVersion: AnalyticsExportRequest.currentAppVersion,
            timeZone: .current,
            referenceDate: Date()
        )
    }

    var matchedWorkouts: [Ride] {
        AnalyticsDateRangeResolver.filterRides(rides, request: currentRequest)
    }

    var matchedWorkoutsCount: Int {
        matchedWorkouts.count
    }

    var suggestedFilename: String {
        AnalyticsDateRangeResolver.suggestedFilename(
            request: currentRequest,
            filteredRides: matchedWorkouts
        )
    }

    func presentSavePanelAndExport() {
        guard !isExporting else { return }
        errorMessage = nil
        lastExportResult = nil

        let request = currentRequest
        let filtered = AnalyticsDateRangeResolver.filterRides(rides, request: request)
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = AnalyticsDateRangeResolver.suggestedFilename(
            request: request,
            filteredRides: filtered
        )

        switch request.format {
        case .json:
            panel.allowedContentTypes = [.json]
            panel.title = "Export Analytics JSON"
            panel.message = "Choose where to save the indoorride.analytics.v1 JSON file."
        case .csv:
            panel.allowedContentTypes = []
            panel.prompt = "Export Folder"
            panel.title = "Export Analytics CSV Datasets"
            panel.message = "Creates a folder containing separate CSV files joined by workout_id."
        case .zip:
            panel.allowedContentTypes = [.zip]
            panel.title = "Export Analytics ZIP Archive"
            panel.message = "Choose where to save the complete analytics archive."
        }

        guard panel.runModal() == .OK, let destinationURL = panel.url else {
            return
        }

        startExport(request: request, destinationURL: destinationURL)
    }

    func cancelExport() {
        exportTask?.cancel()
    }

    func revealLastExportInFinder() {
        guard let url = lastExportResult?.destinationURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func startExport(request: AnalyticsExportRequest, destinationURL: URL) {
        isExporting = true
        errorMessage = nil
        progress = AnalyticsExportProgress(fractionCompleted: 0.02, message: "Preparing export…")

        let allRides = rides
        let profile = profileInput
        let loader = trackLoader

        exportTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isExporting = false
                self.exportTask = nil
            }

            let result: Result<AnalyticsExportResult, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    let exported = try AnalyticsExportService.export(
                        rides: allRides,
                        request: request,
                        profileInput: profile,
                        destinationURL: destinationURL,
                        loadTrack: loader,
                        onProgress: { update in
                            Task { @MainActor [weak self] in
                                self?.progress = update
                            }
                        }
                    )
                    return .success(exported)
                } catch is CancellationError {
                    return .failure(AnalyticsExportError.cancelled)
                } catch {
                    return .failure(error)
                }
            }.value

            switch result {
            case .success(let exportResult):
                self.lastExportResult = exportResult
                self.progress = AnalyticsExportProgress(fractionCompleted: 1.0, message: "Export complete")
            case .failure(let error):
                if let analyticsError = error as? AnalyticsExportError, analyticsError == .cancelled {
                    self.errorMessage = "Export cancelled."
                } else {
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }
}
