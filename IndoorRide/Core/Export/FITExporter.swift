import Foundation

/// Pure-Swift Garmin ANT+ FIT v2.0 binary encoder for Indoor Cycling workouts.
/// Compatible with HealthFit (Apple Health), Strava, Intervals.icu, and Garmin Connect.
enum FITExporter {
    /// FIT epoch: 1989-12-31T00:00:00Z in Unix seconds.
    static let fitEpochUnixOffset: Int64 = 631_065_600

    private enum BaseType {
        static let enumType: UInt8 = 0x00
        static let uint8: UInt8 = 0x02
        static let uint16: UInt8 = 0x84
        static let uint32: UInt8 = 0x86
        static let uint32z: UInt8 = 0x8C
    }

    private enum Invalid {
        static let uint8: UInt8 = 0xFF
        static let uint16: UInt16 = 0xFFFF
        static let uint32: UInt32 = 0xFFFF_FFFF
    }

    private enum GlobalMesg {
        static let fileID: UInt16 = 0
        static let session: UInt16 = 18
        static let lap: UInt16 = 19
        static let record: UInt16 = 20
        static let event: UInt16 = 21
        static let activity: UInt16 = 34
    }

    private struct FieldDef {
        let number: UInt8
        let size: UInt8
        let baseType: UInt8
    }

    static func filename(for ride: Ride, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let stamp = formatter.string(from: ride.date)
        return "IndoorRide_\(stamp).fit"
    }

    static func export(
        ride: Ride,
        points: [RideTrackPoint],
        rawHeartRateSamples: [HeartRateSample]? = nil,
        maxInterpolationGapSeconds: TimeInterval = HeartRateProfileConfig.defaultMaxInterpolationGapSeconds,
        timeZone: TimeZone = .current
    ) -> Data {
        let effectivePoints = resolvedTrackPoints(ride: ride, points: points)
        let activeSeconds = max(1, ride.seconds)
        let maxTrackT = effectivePoints.last?.t ?? activeSeconds
        let elapsedSeconds = max(activeSeconds, maxTrackT)

        let startDate = ride.date
        let endDate = ride.endDate ?? ride.date.addingTimeInterval(TimeInterval(elapsedSeconds))
        let startTS = fitTimestamp(startDate)
        let endTS = fitTimestamp(endDate)
        let localEndTS = fitLocalTimestamp(endDate, timeZone: timeZone)

        let totalTimerMs = scaledUInt32(Double(activeSeconds), scale: 1000)
        let totalElapsedMs = scaledUInt32(Double(elapsedSeconds), scale: 1000)
        let totalDistanceCm = scaledUInt32(Double(max(0, ride.meters)), scale: 100)
        let totalCalories = clampUInt16(ride.calories)

        let avgSpeedMps = ride.averageSpeedKmh.map { max(0, $0 / 3.6) }
        let peakSpeedKmh = ride.peakSpeed ?? effectivePoints.compactMap(\.speed).max()
        let maxSpeedMps = peakSpeedKmh.map { max(0, $0 / 3.6) }

        let avgSpeedEncoded = scaledSpeed(avgSpeedMps)
        let maxSpeedEncoded = scaledSpeed(maxSpeedMps)

        let effectiveHRSamples: [HeartRateSample]
        if let rawHeartRateSamples, !rawHeartRateSamples.isEmpty {
            effectiveHRSamples = rawHeartRateSamples
        } else {
            effectiveHRSamples = HeartRateQualityAnalyzer.fallbackSamples(
                from: effectivePoints,
                rideStartDate: startDate
            )
        }
        let hrAnalysis = HeartRateQualityAnalyzer.analyze(
            rawSamples: effectiveHRSamples,
            workoutStartDate: startDate,
            workoutEndDate: endDate,
            maxInterpolationGapSeconds: maxInterpolationGapSeconds
        )
        let hasSufficientHR = hrAnalysis.quality.originalSampleCount > 0
            && (hrAnalysis.quality.coveragePercent >= 10.0 || hrAnalysis.quality.originalSampleCount >= 2)
        let avgHR: UInt8 = hasSufficientHR
            ? (hrAnalysis.timeWeightedAverageBPM.map(clampUInt8) ?? Invalid.uint8)
            : Invalid.uint8
        let maxHR: UInt8 = hasSufficientHR
            ? (hrAnalysis.maxBPM.map { clampUInt8(Double($0)) } ?? Invalid.uint8)
            : Invalid.uint8

        let cadenceSamples = effectivePoints.compactMap(\.cadence).filter { $0 > 0 }
        let avgCadence: UInt8 = ride.averageCadence.map(clampUInt8)
            ?? (cadenceSamples.isEmpty ? Invalid.uint8 : clampUInt8(cadenceSamples.reduce(0, +) / Double(cadenceSamples.count)))
        let maxCadence: UInt8 = cadenceSamples.max().map(clampUInt8) ?? avgCadence

        let powerSamples = effectivePoints.compactMap(\.power).filter { $0 >= 0 }
        let avgPower: UInt16 = clampUInt16(ride.averagePower) != Invalid.uint16
            ? clampUInt16(ride.averagePower)
            : (powerSamples.isEmpty ? Invalid.uint16 : clampUInt16(powerSamples.reduce(0, +) / powerSamples.count))
        let maxPower: UInt16 = clampUInt16(ride.peakPower ?? powerSamples.max())

        var body = Data()
        body.reserveCapacity(512 + effectivePoints.count * 20)

        // 1. file_id (local 0, global 0)
        writeDefinition(
            to: &body,
            localMesg: 0,
            globalMesg: GlobalMesg.fileID,
            fields: [
                FieldDef(number: 0, size: 1, baseType: BaseType.enumType), // type
                FieldDef(number: 1, size: 2, baseType: BaseType.uint16),   // manufacturer
                FieldDef(number: 2, size: 2, baseType: BaseType.uint16),   // product
                FieldDef(number: 3, size: 4, baseType: BaseType.uint32z),  // serial_number
                FieldDef(number: 4, size: 4, baseType: BaseType.uint32)    // time_created
            ]
        )
        body.append(0x00) // data mesg local 0
        body.append(4) // file.activity = 4
        appendLE(UInt16(255), to: &body) // manufacturer.development = 255
        appendLE(UInt16(1), to: &body)   // product = 1
        appendLE(serialNumber(for: ride.id), to: &body)
        appendLE(startTS, to: &body)

        // 2. event (local 1, global 21) — timer start
        writeDefinition(
            to: &body,
            localMesg: 1,
            globalMesg: GlobalMesg.event,
            fields: [
                FieldDef(number: 253, size: 4, baseType: BaseType.uint32),  // timestamp
                FieldDef(number: 0, size: 1, baseType: BaseType.enumType),  // event (0 = timer)
                FieldDef(number: 1, size: 1, baseType: BaseType.enumType),  // event_type (0 = start, 4 = stop_all)
                FieldDef(number: 4, size: 1, baseType: BaseType.uint8)      // event_group
            ]
        )
        body.append(0x01)
        appendLE(startTS, to: &body)
        body.append(0) // timer
        body.append(0) // start
        body.append(0) // group 0

        // 3. record (local 2, global 20) — per-sample telemetry
        writeDefinition(
            to: &body,
            localMesg: 2,
            globalMesg: GlobalMesg.record,
            fields: [
                FieldDef(number: 253, size: 4, baseType: BaseType.uint32), // timestamp
                FieldDef(number: 5, size: 4, baseType: BaseType.uint32),   // distance (m * 100)
                FieldDef(number: 6, size: 2, baseType: BaseType.uint16),   // speed (m/s * 1000)
                FieldDef(number: 7, size: 2, baseType: BaseType.uint16),   // power (W)
                FieldDef(number: 4, size: 1, baseType: BaseType.uint8),    // cadence (rpm)
                FieldDef(number: 3, size: 1, baseType: BaseType.uint8)     // heart_rate (bpm)
            ]
        )
        var lastRecordTS: UInt32 = 0
        for point in effectivePoints {
            let rawTS = fitTimestamp(startDate.addingTimeInterval(TimeInterval(max(0, point.t))))
            let recordTS = max(rawTS, lastRecordTS)
            lastRecordTS = recordTS

            body.append(0x02)
            appendLE(recordTS, to: &body)
            appendLE(scaledUInt32(Double(max(0, point.meters)), scale: 100), to: &body)
            appendLE(scaledSpeed(point.speed.map { max(0, $0 / 3.6) }), to: &body)
            appendLE(clampUInt16(point.power), to: &body)
            body.append(point.cadence.map(clampUInt8) ?? Invalid.uint8)
            body.append(point.heartRate.flatMap { $0 > 0 ? clampUInt8(Double($0)) : nil } ?? Invalid.uint8)
        }

        // 4. event (local 1) — timer stop_all
        body.append(0x01)
        appendLE(endTS, to: &body)
        body.append(0) // timer
        body.append(4) // stop_all
        body.append(0) // group 0

        // 5. lap (local 3, global 19)
        writeDefinition(
            to: &body,
            localMesg: 3,
            globalMesg: GlobalMesg.lap,
            fields: [
                FieldDef(number: 254, size: 2, baseType: BaseType.uint16),  // message_index
                FieldDef(number: 253, size: 4, baseType: BaseType.uint32),  // timestamp
                FieldDef(number: 0, size: 1, baseType: BaseType.enumType),  // event (9 = lap)
                FieldDef(number: 1, size: 1, baseType: BaseType.enumType),  // event_type (1 = stop)
                FieldDef(number: 2, size: 4, baseType: BaseType.uint32),    // start_time
                FieldDef(number: 7, size: 4, baseType: BaseType.uint32),    // total_elapsed_time (ms)
                FieldDef(number: 8, size: 4, baseType: BaseType.uint32),    // total_timer_time (ms)
                FieldDef(number: 9, size: 4, baseType: BaseType.uint32),    // total_distance (m * 100)
                FieldDef(number: 11, size: 2, baseType: BaseType.uint16),   // total_calories
                FieldDef(number: 13, size: 2, baseType: BaseType.uint16),   // avg_speed (m/s * 1000)
                FieldDef(number: 14, size: 2, baseType: BaseType.uint16),   // max_speed (m/s * 1000)
                FieldDef(number: 15, size: 1, baseType: BaseType.uint8),    // avg_heart_rate
                FieldDef(number: 16, size: 1, baseType: BaseType.uint8),    // max_heart_rate
                FieldDef(number: 17, size: 1, baseType: BaseType.uint8),    // avg_cadence
                FieldDef(number: 18, size: 1, baseType: BaseType.uint8),    // max_cadence
                FieldDef(number: 19, size: 2, baseType: BaseType.uint16),   // avg_power
                FieldDef(number: 20, size: 2, baseType: BaseType.uint16),   // max_power
                FieldDef(number: 24, size: 1, baseType: BaseType.enumType), // lap_trigger (7 = session_end)
                FieldDef(number: 25, size: 1, baseType: BaseType.enumType), // sport (2 = cycling)
                FieldDef(number: 39, size: 1, baseType: BaseType.enumType)  // sub_sport (6 = indoor_cycling)
            ]
        )
        body.append(0x03)
        appendLE(UInt16(0), to: &body)
        appendLE(endTS, to: &body)
        body.append(9) // lap
        body.append(1) // stop
        appendLE(startTS, to: &body)
        appendLE(totalElapsedMs, to: &body)
        appendLE(totalTimerMs, to: &body)
        appendLE(totalDistanceCm, to: &body)
        appendLE(totalCalories, to: &body)
        appendLE(avgSpeedEncoded, to: &body)
        appendLE(maxSpeedEncoded, to: &body)
        body.append(avgHR)
        body.append(maxHR)
        body.append(avgCadence)
        body.append(maxCadence)
        appendLE(avgPower, to: &body)
        appendLE(maxPower, to: &body)
        body.append(7) // session_end
        body.append(2) // cycling
        body.append(6) // indoor_cycling

        // 6. session (local 4, global 18)
        writeDefinition(
            to: &body,
            localMesg: 4,
            globalMesg: GlobalMesg.session,
            fields: [
                FieldDef(number: 254, size: 2, baseType: BaseType.uint16),  // message_index
                FieldDef(number: 253, size: 4, baseType: BaseType.uint32),  // timestamp
                FieldDef(number: 0, size: 1, baseType: BaseType.enumType),  // event (8 = session)
                FieldDef(number: 1, size: 1, baseType: BaseType.enumType),  // event_type (1 = stop)
                FieldDef(number: 2, size: 4, baseType: BaseType.uint32),    // start_time
                FieldDef(number: 5, size: 1, baseType: BaseType.enumType),  // sport (2 = cycling)
                FieldDef(number: 6, size: 1, baseType: BaseType.enumType),  // sub_sport (6 = indoor_cycling)
                FieldDef(number: 7, size: 4, baseType: BaseType.uint32),    // total_elapsed_time (ms)
                FieldDef(number: 8, size: 4, baseType: BaseType.uint32),    // total_timer_time (ms)
                FieldDef(number: 9, size: 4, baseType: BaseType.uint32),    // total_distance (m * 100)
                FieldDef(number: 11, size: 2, baseType: BaseType.uint16),   // total_calories
                FieldDef(number: 14, size: 2, baseType: BaseType.uint16),   // avg_speed (m/s * 1000)
                FieldDef(number: 15, size: 2, baseType: BaseType.uint16),   // max_speed (m/s * 1000)
                FieldDef(number: 16, size: 1, baseType: BaseType.uint8),    // avg_heart_rate
                FieldDef(number: 17, size: 1, baseType: BaseType.uint8),    // max_heart_rate
                FieldDef(number: 18, size: 1, baseType: BaseType.uint8),    // avg_cadence
                FieldDef(number: 19, size: 1, baseType: BaseType.uint8),    // max_cadence
                FieldDef(number: 20, size: 2, baseType: BaseType.uint16),   // avg_power
                FieldDef(number: 21, size: 2, baseType: BaseType.uint16),   // max_power
                FieldDef(number: 25, size: 2, baseType: BaseType.uint16),   // first_lap_index
                FieldDef(number: 26, size: 2, baseType: BaseType.uint16),   // num_laps
                FieldDef(number: 28, size: 1, baseType: BaseType.enumType)  // trigger (0 = activity_end)
            ]
        )
        body.append(0x04)
        appendLE(UInt16(0), to: &body)
        appendLE(endTS, to: &body)
        body.append(8) // session
        body.append(1) // stop
        appendLE(startTS, to: &body)
        body.append(2) // cycling
        body.append(6) // indoor_cycling
        appendLE(totalElapsedMs, to: &body)
        appendLE(totalTimerMs, to: &body)
        appendLE(totalDistanceCm, to: &body)
        appendLE(totalCalories, to: &body)
        appendLE(avgSpeedEncoded, to: &body)
        appendLE(maxSpeedEncoded, to: &body)
        body.append(avgHR)
        body.append(maxHR)
        body.append(avgCadence)
        body.append(maxCadence)
        appendLE(avgPower, to: &body)
        appendLE(maxPower, to: &body)
        appendLE(UInt16(0), to: &body) // first_lap_index
        appendLE(UInt16(1), to: &body) // num_laps
        body.append(0) // activity_end

        // 7. activity (local 5, global 34)
        writeDefinition(
            to: &body,
            localMesg: 5,
            globalMesg: GlobalMesg.activity,
            fields: [
                FieldDef(number: 253, size: 4, baseType: BaseType.uint32),  // timestamp
                FieldDef(number: 0, size: 4, baseType: BaseType.uint32),    // total_timer_time (ms)
                FieldDef(number: 1, size: 2, baseType: BaseType.uint16),    // num_sessions
                FieldDef(number: 2, size: 1, baseType: BaseType.enumType),  // type (0 = manual)
                FieldDef(number: 3, size: 1, baseType: BaseType.enumType),  // event (26 = activity)
                FieldDef(number: 4, size: 1, baseType: BaseType.enumType),  // event_type (1 = stop)
                FieldDef(number: 5, size: 4, baseType: BaseType.uint32)     // local_timestamp
            ]
        )
        body.append(0x05)
        appendLE(endTS, to: &body)
        appendLE(totalTimerMs, to: &body)
        appendLE(UInt16(1), to: &body)
        body.append(0)  // manual
        body.append(26) // activity
        body.append(1)  // stop
        appendLE(localEndTS, to: &body)

        // Assemble 14-byte FIT v2.0 header + body + 2-byte trailing CRC
        var header = Data()
        header.reserveCapacity(14)
        header.append(14)   // header size
        header.append(0x20) // protocol version 2.0
        appendLE(UInt16(2140), to: &header) // profile version 21.40
        appendLE(UInt32(body.count), to: &header)
        header.append(contentsOf: [0x2E, 0x46, 0x49, 0x54]) // ".FIT"
        let headerCRC = crc16(header)
        appendLE(headerCRC, to: &header)

        var file = Data()
        file.reserveCapacity(14 + body.count + 2)
        file.append(header)
        file.append(body)
        let fileCRC = crc16(file)
        appendLE(fileCRC, to: &file)
        return file
    }

    // MARK: - FIT CRC-16

    private static let crcTable: [UInt16] = [
        0x0000, 0xCC01, 0xD801, 0x1400, 0xF001, 0x3C00, 0x2800, 0xE401,
        0xA001, 0x6C00, 0x7800, 0xB401, 0x5000, 0x9C01, 0x8801, 0x4400
    ]

    static func crc16(_ data: Data) -> UInt16 {
        var crc: UInt16 = 0
        for byte in data {
            var tmp = crcTable[Int(crc & 0x0F)]
            crc = (crc >> 4) & 0x0FFF
            crc = crc ^ tmp ^ crcTable[Int(byte & 0x0F)]

            tmp = crcTable[Int(crc & 0x0F)]
            crc = (crc >> 4) & 0x0FFF
            crc = crc ^ tmp ^ crcTable[Int((byte >> 4) & 0x0F)]
        }
        return crc
    }

    // MARK: - Helpers

    private static func writeDefinition(
        to buffer: inout Data,
        localMesg: UInt8,
        globalMesg: UInt16,
        fields: [FieldDef]
    ) {
        buffer.append(0x40 | (localMesg & 0x0F)) // definition message header
        buffer.append(0x00)                      // reserved
        buffer.append(0x00)                      // little-endian architecture
        appendLE(globalMesg, to: &buffer)
        buffer.append(UInt8(fields.count))
        for field in fields {
            buffer.append(field.number)
            buffer.append(field.size)
            buffer.append(field.baseType)
        }
    }

    private static func appendLE(_ value: UInt16, to buffer: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { buffer.append(contentsOf: $0) }
    }

    private static func appendLE(_ value: UInt32, to buffer: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { buffer.append(contentsOf: $0) }
    }

    private static func fitTimestamp(_ date: Date) -> UInt32 {
        let unix = Int64(date.timeIntervalSince1970.rounded())
        let fit = max(0, unix - fitEpochUnixOffset)
        return UInt32(min(fit, Int64(UInt32.max - 1)))
    }

    private static func fitLocalTimestamp(_ date: Date, timeZone: TimeZone) -> UInt32 {
        let unix = Int64(date.timeIntervalSince1970.rounded()) + Int64(timeZone.secondsFromGMT(for: date))
        let fit = max(0, unix - fitEpochUnixOffset)
        return UInt32(min(fit, Int64(UInt32.max - 1)))
    }

    private static func scaledUInt32(_ value: Double, scale: Double) -> UInt32 {
        guard value.isFinite, value >= 0 else { return Invalid.uint32 }
        let scaled = (value * scale).rounded()
        guard scaled < Double(UInt32.max) else { return UInt32.max - 1 }
        return UInt32(scaled)
    }

    private static func scaledSpeed(_ mps: Double?) -> UInt16 {
        guard let mps, mps.isFinite, mps >= 0 else { return Invalid.uint16 }
        let scaled = (mps * 1000).rounded()
        guard scaled < Double(UInt16.max) else { return UInt16.max - 1 }
        return UInt16(scaled)
    }

    private static func clampUInt16(_ value: Int?) -> UInt16 {
        guard let value, value >= 0 else { return Invalid.uint16 }
        return UInt16(min(value, Int(UInt16.max - 1)))
    }

    private static func clampUInt8(_ value: Double) -> UInt8 {
        guard value.isFinite, value >= 0 else { return Invalid.uint8 }
        return UInt8(min(Int(value.rounded()), Int(UInt8.max - 1)))
    }

    private static func serialNumber(for id: UUID) -> UInt32 {
        let bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        var hash: UInt32 = 2_166_136_261
        for byte in bytes {
            hash ^= UInt32(byte)
            hash = hash &* 16_777_619
        }
        return hash == 0 ? 1 : hash
    }

    private static func resolvedTrackPoints(ride: Ride, points: [RideTrackPoint]) -> [RideTrackPoint] {
        if points.count >= 2 {
            return points.sorted { $0.t < $1.t }
        }
        let duration = max(1, ride.seconds)
        return [
            RideTrackPoint(
                t: 0,
                power: ride.averagePower,
                speed: ride.averageSpeedKmh,
                cadence: ride.averageCadence,
                resistance: nil,
                heartRate: nil,
                meters: 0
            ),
            RideTrackPoint(
                t: duration,
                power: ride.averagePower,
                speed: ride.averageSpeedKmh,
                cadence: ride.averageCadence,
                resistance: nil,
                heartRate: nil,
                meters: max(0, ride.meters)
            )
        ]
    }
}
