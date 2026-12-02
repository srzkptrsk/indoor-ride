import Foundation

protocol RideTrackRepository {
    func loadTrack(for rideID: UUID) throws -> RideTrack?
    func saveTrack(_ track: RideTrack) throws
    func deleteTrack(for rideID: UUID) throws
}

final class JSONFileRideTrackRepository: RideTrackRepository {
    private let tracksDirectoryURL: URL
    private let fileManager: FileManager

    init(directoryURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        if let directoryURL {
            self.tracksDirectoryURL = directoryURL
        } else {
            let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            self.tracksDirectoryURL = base
                .appendingPathComponent("IndoorRide", isDirectory: true)
                .appendingPathComponent("tracks", isDirectory: true)
        }
    }

    func loadTrack(for rideID: UUID) throws -> RideTrack? {
        let url = fileURL(for: rideID)
        guard fileManager.fileExists(atPath: url.path) else {
            return nil
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(RideTrack.self, from: data)
    }

    func saveTrack(_ track: RideTrack) throws {
        guard !track.points.isEmpty else { return }
        try fileManager.createDirectory(at: tracksDirectoryURL, withIntermediateDirectories: true)
        let encoded = try JSONEncoder().encode(track)
        try encoded.write(to: fileURL(for: track.rideID), options: .atomic)
    }

    func deleteTrack(for rideID: UUID) throws {
        let url = fileURL(for: rideID)
        guard fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.removeItem(at: url)
    }

    private func fileURL(for rideID: UUID) -> URL {
        tracksDirectoryURL.appendingPathComponent("\(rideID.uuidString).json")
    }
}
