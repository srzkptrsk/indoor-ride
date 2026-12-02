import Foundation

protocol RideRepository {
    func load() throws -> [Ride]
    func save(_ rides: [Ride]) throws
}

final class JSONFileRideRepository: RideRepository {
    private let fileURL: URL
    private let fileManager: FileManager

    init(fileURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            self.fileURL = base
                .appendingPathComponent("IndoorRide", isDirectory: true)
                .appendingPathComponent("rides.json")
        }
    }

    func load() throws -> [Ride] {
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return []
        }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode([Ride].self, from: data)
    }

    func save(_ rides: [Ride]) throws {
        let directory = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoded = try JSONEncoder().encode(rides)
        try encoded.write(to: fileURL, options: .atomic)
    }
}
