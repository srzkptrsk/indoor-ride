import Foundation
import AppKit
import Observation

@MainActor
@Observable
final class HealthSyncService {
    private static let bookmarkDefaultsKey = "healthSync.folderBookmark"

    private let defaults: UserDefaults
    private let preferences: AppPreferences
    private let log: DiagnosticLog
    @ObservationIgnored private let fileManager: FileManager

    private(set) var folderURL: URL?
    private(set) var exportedCount = 0
    private(set) var lastError: String?

    var autoExportEnabled: Bool {
        get { preferences.healthSyncAutoExport }
        set { preferences.healthSyncAutoExport = newValue }
    }

    var minDurationSeconds: Int {
        get { preferences.healthSyncMinSeconds }
        set { preferences.healthSyncMinSeconds = newValue }
    }

    var isConfigured: Bool {
        folderURL != nil
    }

    var folderDisplayName: String {
        guard let folderURL else { return "Not selected" }
        let path = folderURL.path
        if path.contains("Mobile Documents/com~apple~CloudDocs") {
            return "iCloud Drive / \(folderURL.lastPathComponent)"
        }
        return folderURL.lastPathComponent
    }

    init(
        defaults: UserDefaults = .standard,
        preferences: AppPreferences,
        log: DiagnosticLog,
        fileManager: FileManager = .default
    ) {
        self.defaults = defaults
        self.preferences = preferences
        self.log = log
        self.fileManager = fileManager

        restoreSavedFolder()
    }

    // MARK: - Folder Selection & Management

    func chooseFolder() {
        lastError = nil
        let panel = NSOpenPanel()
        panel.title = "Choose .FIT Export Folder"
        panel.message = "Select or create a folder where finished workouts will be saved as .fit files."
        panel.prompt = "Select Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        let iCloudRoot = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        if fileManager.fileExists(atPath: iCloudRoot.path) {
            panel.directoryURL = iCloudRoot
        }

        guard panel.runModal() == .OK, let selectedURL = panel.url else { return }

        do {
            let bookmark = try selectedURL.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            defaults.set(bookmark, forKey: Self.bookmarkDefaultsKey)
            folderURL = selectedURL
            refreshCounts()
            log.append(.ble, "Configured iCloud FIT sync folder: \(folderDisplayName)")
        } catch {
            lastError = "Could not save folder access: \(error.localizedDescription)"
            log.append(.error, lastError!)
        }
    }

    func disconnectFolder() {
        defaults.removeObject(forKey: Self.bookmarkDefaultsKey)
        folderURL = nil
        exportedCount = 0
        lastError = nil
        log.append(.ble, "Disconnected iCloud FIT sync folder")
    }

    func openFolderInFinder() {
        guard let url = folderURL else { return }
        withSecurityScope(url) { scopedURL in
            NSWorkspace.shared.activateFileViewerSelecting([scopedURL])
        }
    }

    func refreshCounts() {
        guard let url = folderURL else {
            exportedCount = 0
            return
        }
        withSecurityScope(url) { scopedURL in
            exportedCount = countFITFiles(in: scopedURL)
        }
    }

    // MARK: - Exporting Rides (.FIT)

    @discardableResult
    func export(
        ride: Ride,
        points: [RideTrackPoint],
        rawHeartRateSamples: [HeartRateSample]? = nil,
        maxInterpolationGapSeconds: TimeInterval = HeartRateProfileConfig.defaultMaxInterpolationGapSeconds
    ) throws -> URL {
        lastError = nil
        guard let url = folderURL else {
            throw HealthSyncError.folderNotConfigured
        }

        return try withSecurityScope(url) { scopedURL in
            let targetURL = scopedURL.appendingPathComponent(FITExporter.filename(for: ride))
            let fitData = FITExporter.export(
                ride: ride,
                points: points,
                rawHeartRateSamples: rawHeartRateSamples,
                maxInterpolationGapSeconds: maxInterpolationGapSeconds
            )
            try fitData.write(to: targetURL, options: .atomic)
            exportedCount = countFITFiles(in: scopedURL)
            log.append(.ble, "Exported FIT to iCloud Drive (\(targetURL.lastPathComponent))")
            return targetURL
        }
    }

    func exportIfAutoEnabled(ride: Ride, points: [RideTrackPoint]) -> Bool {
        guard isConfigured, autoExportEnabled, ride.seconds >= minDurationSeconds else {
            return false
        }
        do {
            try export(ride: ride, points: points)
            return true
        } catch {
            lastError = "Auto-export failed: \(error.localizedDescription)"
            log.append(.error, lastError!)
            return false
        }
    }

    // MARK: - Private Helpers

    private func restoreSavedFolder() {
        guard let data = defaults.data(forKey: Self.bookmarkDefaultsKey) else { return }
        var isStale = false
        do {
            let resolved = try URL(
                resolvingBookmarkData: data,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            folderURL = resolved
            if isStale, let fresh = try? resolved.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            ) {
                defaults.set(fresh, forKey: Self.bookmarkDefaultsKey)
            }
            refreshCounts()
        } catch {
            defaults.removeObject(forKey: Self.bookmarkDefaultsKey)
            folderURL = nil
        }
    }

    private func countFITFiles(in directory: URL) -> Int {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        return contents.filter { $0.pathExtension.lowercased() == "fit" }.count
    }

    private func withSecurityScope<T>(_ url: URL, perform: (URL) throws -> T) rethrows -> T {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return try perform(url)
    }
}

enum HealthSyncError: LocalizedError {
    case folderNotConfigured

    var errorDescription: String? {
        switch self {
        case .folderNotConfigured:
            "Choose an export folder first."
        }
    }
}
