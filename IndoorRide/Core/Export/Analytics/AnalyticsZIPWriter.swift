import Foundation
import Compression

/// Pure-Swift PKZIP 2.0 archive writer supporting DEFLATE (via Apple's Compression framework)
/// with automatic STORE fallback for small or incompressible entries.
enum AnalyticsZIPWriter {
    struct Entry: Sendable {
        let path: String
        let data: Data
    }

    static func createArchive(entries: [Entry], modificationDate: Date = Date()) -> Data {
        var archive = Data()
        var centralDirectory = Data()
        let dosTime = encodeDOSTime(modificationDate)
        let dosDate = encodeDOSDate(modificationDate)

        for entry in entries {
            let nameData = Data(entry.path.utf8)
            let uncompressedData = entry.data
            let crc = crc32(uncompressedData)

            let method: UInt16
            let payload: Data
            if uncompressedData.count >= 64,
               let compressed = deflateRaw(uncompressedData),
               compressed.count < uncompressedData.count
            {
                method = 8 // DEFLATE
                payload = compressed
            } else {
                method = 0 // STORE
                payload = uncompressedData
            }

            let localHeaderOffset = UInt32(archive.count)
            let compressedSize = UInt32(payload.count)
            let uncompressedSize = UInt32(uncompressedData.count)
            let nameLength = UInt16(nameData.count)
            let utf8Flag: UInt16 = 0x0800

            // Local file header (30 bytes + filename + payload)
            appendLE(UInt32(0x0403_4B50), to: &archive) // signature
            appendLE(UInt16(20), to: &archive)          // version needed (2.0)
            appendLE(utf8Flag, to: &archive)            // general purpose bit flag (UTF-8)
            appendLE(method, to: &archive)              // compression method
            appendLE(dosTime, to: &archive)             // mod time
            appendLE(dosDate, to: &archive)             // mod date
            appendLE(crc, to: &archive)                 // CRC-32
            appendLE(compressedSize, to: &archive)      // compressed size
            appendLE(uncompressedSize, to: &archive)    // uncompressed size
            appendLE(nameLength, to: &archive)          // filename length
            appendLE(UInt16(0), to: &archive)           // extra field length
            archive.append(nameData)
            archive.append(payload)

            // Central directory file header (46 bytes + filename)
            appendLE(UInt32(0x0201_4B50), to: &centralDirectory) // signature
            appendLE(UInt16(20), to: &centralDirectory)          // version made by
            appendLE(UInt16(20), to: &centralDirectory)          // version needed
            appendLE(utf8Flag, to: &centralDirectory)            // general purpose bit flag
            appendLE(method, to: &centralDirectory)              // compression method
            appendLE(dosTime, to: &centralDirectory)             // mod time
            appendLE(dosDate, to: &centralDirectory)             // mod date
            appendLE(crc, to: &centralDirectory)                 // CRC-32
            appendLE(compressedSize, to: &centralDirectory)      // compressed size
            appendLE(uncompressedSize, to: &centralDirectory)    // uncompressed size
            appendLE(nameLength, to: &centralDirectory)          // filename length
            appendLE(UInt16(0), to: &centralDirectory)           // extra field length
            appendLE(UInt16(0), to: &centralDirectory)           // file comment length
            appendLE(UInt16(0), to: &centralDirectory)           // disk number start
            appendLE(UInt16(0), to: &centralDirectory)           // internal file attributes
            appendLE(UInt32(0), to: &centralDirectory)           // external file attributes
            appendLE(localHeaderOffset, to: &centralDirectory)   // relative offset
            centralDirectory.append(nameData)
        }

        let centralDirOffset = UInt32(archive.count)
        let centralDirSize = UInt32(centralDirectory.count)
        let entryCount = UInt16(entries.count)

        archive.append(centralDirectory)

        // End of central directory record (22 bytes)
        appendLE(UInt32(0x0605_4B50), to: &archive) // signature
        appendLE(UInt16(0), to: &archive)           // disk number
        appendLE(UInt16(0), to: &archive)           // disk with central directory
        appendLE(entryCount, to: &archive)          // entries on this disk
        appendLE(entryCount, to: &archive)          // total entries
        appendLE(centralDirSize, to: &archive)      // size of central directory
        appendLE(centralDirOffset, to: &archive)    // offset of central directory
        appendLE(UInt16(0), to: &archive)           // comment length

        return archive
    }

    // MARK: - Raw DEFLATE via Compression Framework

    private static func deflateRaw(_ input: Data) -> Data? {
        guard !input.isEmpty else { return Data() }
        let dstCapacity = max(input.count + 128, 1024)
        var dstBuffer = [UInt8](repeating: 0, count: dstCapacity)

        let compressedSize: Int = input.withUnsafeBytes { srcPtr in
            guard let baseAddress = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_encode_buffer(
                &dstBuffer,
                dstCapacity,
                baseAddress,
                input.count,
                nil,
                COMPRESSION_ZLIB
            )
        }

        guard compressedSize > 0 else { return nil }
        return Data(dstBuffer.prefix(compressedSize))
    }

    // MARK: - IEEE CRC-32

    private static let crcTable: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            let index = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = crcTable[index] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }

    // MARK: - DOS Timestamp & Little-Endian Helpers

    private static func encodeDOSTime(_ date: Date) -> UInt16 {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let comps = cal.dateComponents([.hour, .minute, .second], from: date)
        let hour = UInt16(min(max(comps.hour ?? 0, 0), 23))
        let minute = UInt16(min(max(comps.minute ?? 0, 0), 59))
        let second = UInt16(min(max(comps.second ?? 0, 0), 59) / 2)
        return (hour << 11) | (minute << 5) | second
    }

    private static func encodeDOSDate(_ date: Date) -> UInt16 {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        let year = UInt16(min(max((comps.year ?? 2026) - 1980, 0), 127))
        let month = UInt16(min(max(comps.month ?? 1, 1), 12))
        let day = UInt16(min(max(comps.day ?? 1, 1), 31))
        return (year << 9) | (month << 5) | day
    }

    private static func appendLE(_ value: UInt16, to buffer: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { buffer.append(contentsOf: $0) }
    }

    private static func appendLE(_ value: UInt32, to buffer: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { buffer.append(contentsOf: $0) }
    }
}

/// Generates a human- and AI-readable `README.md` bundled inside ZIP analytics exports.
enum AnalyticsREADMEGenerator {
    static func generate(document: AnalyticsExportDocument, fileList: [String]) -> String {
        let rangeText: String
        if let start = document.dateRange.startUTC, let end = document.dateRange.endUTC {
            rangeText = "\(start) to \(end)"
        } else {
            rangeText = "All available workouts"
        }

        let filesMarkdown = fileList.map { "- `\($0)`" }.joined(separator: "\n")

        return """
        # Indoor Ride Analytics Export (`\(document.schema)`)

        - **Exported At (UTC):** `\(document.exportedAt)`
        - **App Version:** `\(document.appVersion)`
        - **User Timezone:** `\(document.timezone)`
        - **Scope:** `\(document.dateRange.scope)` (\(rangeText))
        - **Workouts Included:** \(document.workouts.count)
        - **Personal Fitness Profile Included:** \(document.profile != nil ? "Yes" : "No")

        ## Included Files

        \(filesMarkdown)

        ## Units

        | Measurement | Unit |
        | --- | --- |
        | Distance | `\(document.units.distance)` (meters also provided in `distance_m` / `accumulated_distance_m`) |
        | Speed | `\(document.units.speed)` |
        | Power | `\(document.units.power)` |
        | Heart Rate | `\(document.units.heartRate)` |
        | Cadence | `\(document.units.cadence)` |
        | Resistance | `\(document.units.resistance)` |
        | Duration | `\(document.units.duration)` |
        | Estimated Energy | `\(document.units.energy)` |
        | Mechanical Work | `\(document.units.mechanicalWork)` |

        ## Schema & Metric Definitions

        - **Timestamps:** All absolute timestamps are UTC in ISO 8601 format (`YYYY-MM-DDTHH:MM:SSZ`). Local day/week/month aggregation buckets use the user's timezone (`\(document.timezone)`).
        - **Joining Tables:** Every CSV table uses consistent `workout_id` UUIDs matching `workouts[].id` in `analytics.json`.
        - **Mechanical Work vs Estimated Energy:** `mechanical_work_kj` is integrated from measured power over active intervals. `estimated_energy_kcal` is an energy expenditure estimate and is kept distinct from mechanical work.
        - **Raw Heart Rate vs Telemetry Heart Rate:** `heart_rate_samples` (`heart_rate.csv`) preserves original deduplicated UTC heart rate measurements (including pre-workout and post-workout recovery samples). `telemetry` (`telemetry.csv`) marks interpolated values explicitly via `heart_rate_is_interpolated`.
        - **Power-to-HR Ratio (`\(document.methodology.cardiovascularVersion)`):** \(document.methodology.powerToHRMethod)
        - **Aerobic Decoupling:** \(document.methodology.aerobicDecouplingMethod)
        - **Heart Rate Recovery (HRR60 / HRR120):** \(document.methodology.heartRateRecoveryMethod)
        - **Aggregated Statistics (`\(document.methodology.aggregationVersion)`):** Time-weighted averages are computed from valid underlying intervals rather than unweighted averages of workout averages.

        ## Data Quality & Limitations

        - Missing measurements are encoded as `null` in JSON and empty cells in CSV rather than `0`.
        - \(document.methodology.heartRateInterpolationPolicy)
        - Workouts with partial heart rate coverage include `heart_rate_coverage_percent`, `maximum_heart_rate_gap_seconds`, and `partial_coverage_note` in `data_quality`.
        - Personal identifiers, authentication credentials, API keys, and webhook URLs are never exported.
        """
    }
}
