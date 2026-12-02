import Foundation
import Observation

enum DiagnosticCategory: String, CaseIterable, Identifiable, Sendable {
    case ble = "BLE"
    case tx = "TX"
    case rx = "RX"
    case telemetry = "Data"
    case error = "Error"

    var id: String { rawValue }
}

struct DiagnosticEntry: Identifiable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let category: DiagnosticCategory
    let message: String

    init(id: UUID = UUID(), timestamp: Date = Date(), category: DiagnosticCategory, message: String) {
        self.id = id
        self.timestamp = timestamp
        self.category = category
        self.message = message
    }

    var formattedLine: String {
        "\(timestamp.formatted(date: .omitted, time: .standard))  [\(category.rawValue)]  \(message)"
    }
}

@MainActor
@Observable
final class DiagnosticLog {
    private let maxEntries: Int
    private(set) var entries: [DiagnosticEntry] = []

    init(maxEntries: Int = 200) {
        self.maxEntries = maxEntries
    }

    func append(_ category: DiagnosticCategory, _ message: String) {
        entries.append(DiagnosticEntry(category: category, message: message))
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
    }

    func clear() {
        entries.removeAll()
    }

    var fullText: String {
        entries.map(\.formattedLine).joined(separator: "\n")
    }
}
