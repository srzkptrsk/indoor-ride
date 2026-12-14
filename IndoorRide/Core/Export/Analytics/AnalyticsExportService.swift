import Foundation

struct AnalyticsExportResult: Equatable, Sendable {
    let destinationURL: URL
    let format: AnalyticsExportFormat
    let workoutCount: Int
    let writtenFileNames: [String]
}

/// Pure-Swift analytics export coordinator supporting JSON, multi-file CSV folder,
/// and ZIP archive exports with cooperative cancellation and progress reporting.
enum AnalyticsExportService {
    static func encodeJSON(_ document: AnalyticsExportDocument, prettyPrinted: Bool = true) throws -> Data {
        let encoder = JSONEncoder()
        var formatting: JSONEncoder.OutputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        if prettyPrinted {
            formatting.insert(.prettyPrinted)
        }
        encoder.outputFormatting = formatting
        return try encoder.encode(document)
    }

    static func buildZIPData(
        document: AnalyticsExportDocument,
        rides: [Ride],
        request: AnalyticsExportRequest,
        profileInput: AnalyticsExportProfileInput,
        loadTrack: (UUID) -> RideTrack?,
        onProgress: ((AnalyticsExportProgress) -> Void)? = nil
    ) throws -> (data: Data, fileNames: [String]) {
        try Task.checkCancellation()
        onProgress?(AnalyticsExportProgress(fractionCompleted: 0.75, message: "Serializing JSON & CSV datasets…"))

        let usePretty = document.workouts.reduce(0) { $0 + ($1.telemetry?.count ?? 0) } <= 50_000
        let jsonData = try encodeJSON(document, prettyPrinted: usePretty)
        let csvFiles = AnalyticsCSVSerializer.generateDatasets(from: document, sections: request.sections)

        var entries: [AnalyticsZIPWriter.Entry] = []
        var fileNames: [String] = []

        // Reserve manifest.json and README.md after collecting all dataset names.
        entries.append(AnalyticsZIPWriter.Entry(path: "analytics.json", data: jsonData))
        fileNames.append("analytics.json")

        for csv in csvFiles {
            try Task.checkCancellation()
            entries.append(AnalyticsZIPWriter.Entry(path: csv.filename, data: Data(csv.content.utf8)))
            fileNames.append(csv.filename)
        }

        if request.sections.includeOriginalFITFiles {
            let filteredRides = AnalyticsDateRangeResolver.filterRides(rides, request: request)
            let maxGap = profileInput.heartRateProfile.clampedMaxInterpolationGapSeconds
            var usedFITNames: Set<String> = []
            for (idx, ride) in filteredRides.enumerated() {
                try Task.checkCancellation()
                if filteredRides.count > 0 {
                    let frac = 0.8 + (Double(idx) / Double(filteredRides.count)) * 0.1
                    onProgress?(AnalyticsExportProgress(
                        fractionCompleted: frac,
                        message: "Encoding FIT files (\(idx + 1)/\(filteredRides.count))…"
                    ))
                }
                let track = loadTrack(ride.id)
                let fitData = FITExporter.export(
                    ride: ride,
                    points: track?.points ?? [],
                    rawHeartRateSamples: track?.rawHeartRateSamples,
                    maxInterpolationGapSeconds: maxGap,
                    timeZone: request.timeZone
                )
                var fitName = FITExporter.filename(for: ride, timeZone: request.timeZone)
                if usedFITNames.contains(fitName) {
                    let stem = fitName.replacingOccurrences(of: ".fit", with: "")
                    fitName = "\(stem)_\(ride.id.uuidString.prefix(8)).fit"
                }
                usedFITNames.insert(fitName)
                let entryPath = "fit/\(fitName)"
                entries.append(AnalyticsZIPWriter.Entry(path: entryPath, data: fitData))
                fileNames.append(entryPath)
            }
        }

        let allFileNames = ["manifest.json", "README.md"] + fileNames
        let manifest = AnalyticsExportManifest(
            schema: document.schema,
            appVersion: document.appVersion,
            exportedAt: document.exportedAt,
            dateRange: document.dateRange,
            timezone: document.timezone,
            includesPersonalProfile: document.profile != nil,
            files: allFileNames
        )
        let manifestEncoder = JSONEncoder()
        manifestEncoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let manifestData = try manifestEncoder.encode(manifest)
        let readmeText = AnalyticsREADMEGenerator.generate(document: document, fileList: allFileNames)

        entries.insert(AnalyticsZIPWriter.Entry(path: "README.md", data: Data(readmeText.utf8)), at: 0)
        entries.insert(AnalyticsZIPWriter.Entry(path: "manifest.json", data: manifestData), at: 0)

        try Task.checkCancellation()
        onProgress?(AnalyticsExportProgress(fractionCompleted: 0.92, message: "Compressing ZIP archive…"))
        let zipData = AnalyticsZIPWriter.createArchive(entries: entries, modificationDate: request.referenceDate)
        return (zipData, allFileNames)
    }

    static func export(
        rides: [Ride],
        request: AnalyticsExportRequest,
        profileInput: AnalyticsExportProfileInput = AnalyticsExportProfileInput(),
        destinationURL: URL,
        loadTrack: (UUID) -> RideTrack?,
        fileManager: FileManager = .default,
        onProgress: ((AnalyticsExportProgress) -> Void)? = nil
    ) throws -> AnalyticsExportResult {
        if request.scope == .customRange && request.customStartDate > request.customEndDate {
            // Allow reversed dates by normalizing inside resolver, so never fail unnecessarily.
        }

        let document = try AnalyticsDocumentBuilder.build(
            rides: rides,
            request: request,
            profileInput: profileInput,
            loadTrack: loadTrack,
            onProgress: onProgress
        )

        try Task.checkCancellation()

        switch request.format {
        case .json:
            onProgress?(AnalyticsExportProgress(fractionCompleted: 0.82, message: "Serializing JSON…"))
            let totalPoints = document.workouts.reduce(0) { $0 + ($1.telemetry?.count ?? 0) }
            let jsonData = try encodeJSON(document, prettyPrinted: totalPoints <= 50_000)
            try Task.checkCancellation()
            onProgress?(AnalyticsExportProgress(fractionCompleted: 0.95, message: "Writing JSON file…"))
            do {
                try jsonData.write(to: destinationURL, options: .atomic)
            } catch {
                throw AnalyticsExportError.writeFailed(error.localizedDescription)
            }
            onProgress?(AnalyticsExportProgress(fractionCompleted: 1.0, message: "Export complete"))
            return AnalyticsExportResult(
                destinationURL: destinationURL,
                format: .json,
                workoutCount: document.workouts.count,
                writtenFileNames: [destinationURL.lastPathComponent]
            )

        case .csv:
            onProgress?(AnalyticsExportProgress(fractionCompleted: 0.80, message: "Generating CSV datasets…"))
            let datasets = AnalyticsCSVSerializer.generateDatasets(from: document, sections: request.sections)
            try Task.checkCancellation()
            do {
                try fileManager.createDirectory(at: destinationURL, withIntermediateDirectories: true)
                var written: [String] = []
                for (idx, file) in datasets.enumerated() {
                    try Task.checkCancellation()
                    let frac = 0.85 + (Double(idx) / Double(max(1, datasets.count))) * 0.13
                    onProgress?(AnalyticsExportProgress(fractionCompleted: frac, message: "Writing \(file.filename)…"))
                    let fileURL = destinationURL.appendingPathComponent(file.filename)
                    try Data(file.content.utf8).write(to: fileURL, options: .atomic)
                    written.append(file.filename)
                }
                onProgress?(AnalyticsExportProgress(fractionCompleted: 1.0, message: "Export complete"))
                return AnalyticsExportResult(
                    destinationURL: destinationURL,
                    format: .csv,
                    workoutCount: document.workouts.count,
                    writtenFileNames: written
                )
            } catch is CancellationError {
                throw AnalyticsExportError.cancelled
            } catch {
                throw AnalyticsExportError.writeFailed(error.localizedDescription)
            }

        case .zip:
            let built = try buildZIPData(
                document: document,
                rides: rides,
                request: request,
                profileInput: profileInput,
                loadTrack: loadTrack,
                onProgress: onProgress
            )
            try Task.checkCancellation()
            onProgress?(AnalyticsExportProgress(fractionCompleted: 0.97, message: "Writing ZIP archive…"))
            do {
                try built.data.write(to: destinationURL, options: .atomic)
            } catch {
                throw AnalyticsExportError.writeFailed(error.localizedDescription)
            }
            onProgress?(AnalyticsExportProgress(fractionCompleted: 1.0, message: "Export complete"))
            return AnalyticsExportResult(
                destinationURL: destinationURL,
                format: .zip,
                workoutCount: document.workouts.count,
                writtenFileNames: built.fileNames
            )
        }
    }
}
