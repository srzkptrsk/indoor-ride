import Foundation
import AppKit
import Observation

@MainActor
@Observable
final class DiagnosticsViewModel {
    private let trainer: any TrainerServiceProtocol
    private let preferences: AppPreferences
    private let log: DiagnosticLog

    var selectedCategory: DiagnosticCategory? = nil
    private(set) var copiedBadgeText: String?

    var speedDistanceMode: SpeedDistanceMode {
        get { preferences.speedDistanceMode }
        set { preferences.speedDistanceMode = newValue }
    }

    var riderWeightKg: Double {
        get { preferences.riderWeightKg }
        set { preferences.riderWeightKg = newValue }
    }

    init(trainer: any TrainerServiceProtocol, preferences: AppPreferences, log: DiagnosticLog) {
        self.trainer = trainer
        self.preferences = preferences
        self.log = log
    }

    var packetCount: Int {
        trainer.packetCount
    }

    var lastPacketHex: String {
        trainer.lastPacketHex
    }

    var metrics: BikeData {
        trainer.metrics
    }

    var statusMessage: String {
        trainer.statusMessage
    }

    var capabilities: TrainerCapabilities {
        trainer.capabilities
    }

    var connectionState: TrainerConnectionState {
        trainer.connectionState
    }

    var isTelemetryStale: Bool {
        trainer.isTelemetryStale
    }

    var filteredEntries: [DiagnosticEntry] {
        guard let selectedCategory else {
            return log.entries
        }
        return log.entries.filter { $0.category == selectedCategory }
    }

    var totalLogCount: Int {
        log.entries.count
    }

    func copyLastPacket() {
        copyToPasteboard(lastPacketHex, label: "Packet copied")
    }

    func copyAllLogs() {
        let text = filteredEntries.map(\.formattedLine).joined(separator: "\n")
        copyToPasteboard(text, label: "Logs copied")
    }

    func clearLogs() {
        log.clear()
    }

    private func copyToPasteboard(_ string: String, label: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
        copiedBadgeText = label

        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            if self?.copiedBadgeText == label {
                self?.copiedBadgeText = nil
            }
        }
    }
}
