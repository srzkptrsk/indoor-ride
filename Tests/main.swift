import Foundation

func data(_ hex: String) -> Data {
    let clean = hex.filter { !$0.isWhitespace }
    var output = [UInt8]()
    var i = clean.startIndex
    while i < clean.endIndex {
        let j = clean.index(i, offsetBy: 2)
        output.append(UInt8(clean[i..<j], radix: 16)!)
        i = j
    }
    return Data(output)
}

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError("FAILED: \(message)") }
}

// 1. Real OVICX packets
let p1 = data("F609 9C08 C100 7400 0500 0005 003D 0035 0000 0000 0000 0B00")
let p2 = data("F609 E808 B900 7800 0E00 0005 0040 0039 0000 0000 0000 1C00")
let a = try FTMSParser.parse(p1)
let b = try FTMSParser.parse(p2)
check(a.speed == 22.04 && b.speed == 22.8, "speed")
check(a.averageSpeed == 1.93 && b.averageSpeed == 1.85, "average speed")
check(a.cadence == 58 && b.cadence == 60, "cadence")
check(a.distanceMeters == 5 && b.distanceMeters == 14, "distance")
check(a.power == 61 && b.power == 64 && a.averagePower == 53 && b.averagePower == 57, "power")
check(a.resistance == 5 && b.resistance == 5, "resistance")
check(a.elapsedSeconds == 11 && b.elapsedSeconds == 28, "elapsed")
check(a.calories == 0 && b.calories == 0, "energy")

// 2. Trailing bytes, split flags, signed power, truncation
let extra = try FTMSParser.parse(p1 + Data([0xFF, 0xAA]))
check(extra == a, "trailing bytes")
let split = try FTMSParser.parse(data("1100 010203"))
check(split.speed == nil && split.distanceMeters == 197121, "more data flag")
let negative = try FTMSParser.parse(data("4000 0000 FFFF"))
check(negative.power == -1, "signed power")
for size in 0..<p1.count {
    do {
        _ = try FTMSParser.parse(Data(p1.prefix(size)))
        fatalError("accepted truncated packet \(size)")
    } catch FTMSParser.ParseError.truncated {
    }
}

// 3. BikeData split-packet merging preserves all optional fields including HR/MET/averageCadence
var merged = a.merging(split)
check(merged.speed == 22.04 && merged.distanceMeters == 197121, "merge keeps speed and updates distance")
let hrPacket = BikeData(averageCadence: 62.5, heartRate: 144, metabolicEquivalent: 6.4, remainingSeconds: 300)
merged = merged.merging(hrPacket)
check(merged.heartRate == 144 && merged.averageCadence == 62.5 && merged.metabolicEquivalent == 6.4 && merged.remainingSeconds == 300, "merge preserves all optional fields")

// 4. Control Point response parsing
let okResponse = FTMSParser.parseControlResponse(data("80 07 01"))
check(okResponse?.requestOpCode == 0x07 && okResponse?.isSuccess == true, "control response success")
let failResponse = FTMSParser.parseControlResponse(data("80 07 04"))
check(failResponse?.resultCode == .operationFailed && failResponse?.isSuccess == false, "control response fail")
check(FTMSParser.parseControlResponse(data("80 07")) == nil, "short control response rejected")

// 5. DistanceTracker
var tracker = DistanceTracker(baseline: 0)
tracker.update(5); tracker.update(14); tracker.update(14)
check(tracker.meters == 14, "accumulate distance")
tracker.update(0); tracker.update(3)
check(tracker.meters == 17, "counter reset")
var unknown = DistanceTracker(baseline: nil)
unknown.update(5); unknown.update(14)
check(unknown.meters == 9, "unknown baseline")

// 6. FTMSControlPoint state machine (normal start, fresh start, stop, error)
MainActor.assumeIsolated {
    var sent: [[UInt8]] = []
    var events: [FTMSControlPoint.Event] = []
    let cp = FTMSControlPoint(
        timeoutInterval: 60,
        writeCommand: { bytes in sent.append(bytes); return true },
        logTX: { _ in },
        logRX: { _ in },
        onEvent: { events.append($0) }
    )

    // Normal start: 00 -> 07 -> workoutStarted
    cp.requestStart()
    check(sent == [[0x00]] && cp.isBusy, "normal start sends requestControl")
    cp.handleResponse(data("80 00 01"))
    check(sent == [[0x00], [0x07]], "normal start sends startOrResume")
    cp.handleResponse(data("80 07 01"))
    check(events == [.workoutStarted] && !cp.isBusy, "normal start emits workoutStarted")

    // Stop: 08 01 -> workoutStopped
    sent.removeAll(); events.removeAll()
    cp.requestStop()
    check(sent == [[0x08, 0x01]], "stop sends stop parameter")
    cp.handleResponse(data("80 08 01"))
    check(events == [.workoutStopped] && !cp.isBusy, "stop emits workoutStopped")

    // Fresh start: 00 -> 08 01 -> 01 -> trainerReset -> 00 -> 07 -> workoutStarted
    sent.removeAll(); events.removeAll()
    cp.requestFreshStart()
    cp.handleResponse(data("80 00 01"))
    cp.handleResponse(data("80 08 01"))
    cp.handleResponse(data("80 01 01"))
    cp.handleResponse(data("80 00 01"))
    cp.handleResponse(data("80 07 01"))
    check(sent == [[0x00], [0x08, 0x01], [0x01], [0x00], [0x07]], "fresh start full sequence")
    check(events == [.trainerReset, .workoutStarted] && !cp.isBusy, "fresh start events")

    // Error handling: 80 07 04
    sent.removeAll(); events.removeAll()
    cp.requestStart()
    cp.handleResponse(data("80 00 01"))
    cp.handleResponse(data("80 07 04"))
    if case .failed(let msg) = events.last {
        check(msg.contains("04") && msg.contains("Start fresh"), "error includes code and hint")
    } else {
        fatalError("expected failed event")
    }
    check(!cp.isBusy, "not busy after failure")
}

// 7. Ride JSON backward compatibility + repository persistence
let legacyJSON = """
[{"id":"11111111-1111-1111-1111-111111111111","date":750000000,"device":"OVICX","meters":3600,"seconds":600,"peakPower":180,"peakSpeed":28.5}]
"""
let decodedLegacy = try JSONDecoder().decode([Ride].self, from: Data(legacyJSON.utf8))
check(decodedLegacy.count == 1 && decodedLegacy[0].meters == 3600 && decodedLegacy[0].averagePower == nil, "legacy JSON decode")
check(abs((decodedLegacy[0].averageSpeedKmh ?? 0) - 21.6) < 0.001, "derived average speed")

let tempURL = FileManager.default.temporaryDirectory
    .appendingPathComponent("indoorride-test-\(UUID().uuidString)")
    .appendingPathComponent("rides.json")
defer { try? FileManager.default.removeItem(at: tempURL.deletingLastPathComponent()) }
let repo = JSONFileRideRepository(fileURL: tempURL)
let initialRides = try repo.load()
check(initialRides.isEmpty, "empty repo load")
try repo.save(decodedLegacy)
let reloaded = try repo.load()
check(reloaded == decodedLegacy, "repository round-trip")

// 8. MetricFormatter
check(MetricFormatter.duration(65) == "01:05", "duration mm:ss")
check(MetricFormatter.duration(3665) == "1:01:05", "duration h:mm:ss")
check(MetricFormatter.humanDuration(4500) == "1h 15m", "human duration")
check(MetricFormatter.signalBars(rssi: -50) == 4 && MetricFormatter.signalBars(rssi: -75) == 2 && MetricFormatter.signalBars(rssi: 127) == 0, "signal bars")
check(MetricFormatter.adaptiveDistance(meters: nil) == FormattedDistance(value: "—", unit: "m"), "adaptive nil")
check(MetricFormatter.adaptiveDistance(meters: 0).combined == "0 m", "adaptive 0m")
check(MetricFormatter.adaptiveDistance(meters: 35).combined == "35 m", "adaptive 35m")
check(MetricFormatter.adaptiveDistance(meters: 999).combined == "999 m", "adaptive 999m")
check(MetricFormatter.adaptiveDistance(meters: 1000).unit == "km", "adaptive switches at 1000m")
check(MetricFormatter.adaptiveDistance(meters: 1250).unit == "km", "adaptive 1250m unit km")

// 9. AppPreferences persistence + Ride explicit averageSpeed
MainActor.assumeIsolated {
    let suiteName = "com.piatrouski.indoorride.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let prefs = AppPreferences(defaults: defaults)
    check(prefs.passiveMode == false, "default passiveMode is false")
    check(prefs.autoPause == true, "default autoPause is true")
    check(prefs.speedDistanceMode == .powerPhysics, "default speedDistanceMode is powerPhysics")
    check(prefs.riderWeightKg == 75, "default riderWeightKg is 75")
    prefs.passiveMode = true
    prefs.autoPause = false
    prefs.speedDistanceMode = .trainerCounter
    prefs.riderWeightKg = 82
    prefs.telemetrySeries = "Speed"
    prefs.historySortOrder = "Distance"

    let reloadedPrefs = AppPreferences(defaults: defaults)
    check(reloadedPrefs.passiveMode == true, "persisted passiveMode")
    check(reloadedPrefs.autoPause == false, "persisted autoPause")
    check(reloadedPrefs.speedDistanceMode == .trainerCounter, "persisted speedDistanceMode")
    check(reloadedPrefs.riderWeightKg == 82, "persisted riderWeightKg")
    check(reloadedPrefs.telemetrySeries == "Speed", "persisted telemetrySeries")
    check(reloadedPrefs.historySortOrder == "Distance", "persisted historySortOrder")
}

// 10. CyclingPhysics (Power -> Speed on flat road)
check(CyclingPhysics.speedKmh(fromPowerWatts: 0) == 0, "0W -> 0 km/h")
let s18 = CyclingPhysics.speedKmh(fromPowerWatts: 18)
check(s18 > 9.5 && s18 < 11.8, "18W realistic flat-road speed (~10.6 km/h), got \(s18)")
let s82 = CyclingPhysics.speedKmh(fromPowerWatts: 82)
check(s82 > 21.5 && s82 < 24.0, "82W realistic flat-road speed (~22.8 km/h), got \(s82)")
let s200 = CyclingPhysics.speedKmh(fromPowerWatts: 200)
check(s200 > 31.5 && s200 < 33.8, "200W realistic flat-road speed (~32.5 km/h), got \(s200)")
check(CyclingPhysics.speedKmh(fromPowerWatts: 100, riderWeightKg: 60) > CyclingPhysics.speedKmh(fromPowerWatts: 100, riderWeightKg: 100), "lighter rider faster at same power")
check(CyclingPhysics.kilocaloriesPerHour(fromPowerWatts: 100) == 359, "100W burn rate ~359 kcal/hr")
check(CyclingPhysics.kilocaloriesPerHour(fromPowerWatts: 0) == 0, "0W burn rate 0")

var energyInt = EnergyIntegrator()
let et0 = Date(timeIntervalSince1970: 2_000)
energyInt.update(powerWatts: 100, at: et0)
for step in 1...600 {
    energyInt.update(powerWatts: 100, at: et0.addingTimeInterval(Double(step)))
}
check(energyInt.kcal == 60, "10 min at 100W equals ~60 kcal, got \(energyInt.kcal)")
energyInt.update(powerWatts: 200, at: et0.addingTimeInterval(720))
check(energyInt.kcal == 60, "stale gap does not invent calories")

// 11. SpeedDistanceIntegrator (5 min at 15 km/h = 1250 m; ignores stale gaps > 3s)
var speedInt = SpeedDistanceIntegrator()
let t0 = Date(timeIntervalSince1970: 1_000)
speedInt.update(speedKmh: 15.0, at: t0)
for step in 1...300 {
    speedInt.update(speedKmh: 15.0, at: t0.addingTimeInterval(Double(step)))
}
check(speedInt.meters == 1250, "5 minutes at 15 km/h equals 1250 m, got \(speedInt.meters)")
// Stale gap of 120 seconds must NOT invent distance
speedInt.update(speedKmh: 25.0, at: t0.addingTimeInterval(420))
check(speedInt.meters == 1250, "stale gap does not invent distance")
// Zero speed adds nothing
speedInt.update(speedKmh: 0, at: t0.addingTimeInterval(421))
let afterDecel = speedInt.exactMeters
speedInt.update(speedKmh: 0, at: t0.addingTimeInterval(422))
check(speedInt.exactMeters == afterDecel, "zero speed adds zero distance")

let rideWithAvgSpeed = Ride(date: Date(), device: "OVICX", meters: 1250, seconds: 300, averageSpeed: 15.0)
check(rideWithAvgSpeed.averageSpeedKmh == 15.0, "explicit averageSpeed")

// 12. HistoryDayGroup daily grouping & totals
var utcCal = Calendar(identifier: .gregorian)
utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
let day1Morning = utcCal.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 9, minute: 0))!
let day1Evening = utcCal.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 19, minute: 30))!
let day2Noon = utcCal.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 12, minute: 0))!
let sampleRides = [
    Ride(date: day1Morning, device: "OVICX", meters: 600, seconds: 120, peakPower: 110),
    Ride(date: day1Evening, device: "OVICX", meters: 1400, seconds: 240, peakPower: 150),
    Ride(date: day2Noon, device: "OVICX", meters: 850, seconds: 180, peakPower: 130)
]
let groupedDays = HistoryDayGroup.group(sampleRides, calendar: utcCal)
check(groupedDays.count == 2, "grouped into 2 days")
check(groupedDays[0].totalMeters == 850 && groupedDays[0].workoutCount == 1, "newest day first")
check(groupedDays[1].totalMeters == 2000 && groupedDays[1].totalSeconds == 360 && groupedDays[1].peakPower == 150, "day 1 totals aggregated")
check(groupedDays[0].title(relativeTo: day2Noon, calendar: utcCal) == "Today", "today label")
check(groupedDays[1].title(relativeTo: day2Noon, calendar: utcCal) == "Yesterday", "yesterday label")

// 13. RideTrackRepository & RidePerformanceAnalyzer + CSV export
let trackDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("indoorride-tracks-test-\(UUID().uuidString)")
defer { try? FileManager.default.removeItem(at: trackDir) }
let trackRepo = JSONFileRideTrackRepository(directoryURL: trackDir)
let rideID = UUID()
let trackPoints: [RideTrackPoint] = stride(from: 0, through: 120, by: 2).map { sec in
    let watts = sec < 60 ? 90 : 150
    return RideTrackPoint(
        t: sec,
        power: watts,
        speed: CyclingPhysics.speedKmh(fromPowerWatts: watts),
        cadence: 72,
        resistance: sec < 60 ? 5 : 8,
        heartRate: nil,
        meters: sec * 6
    )
}
let track = RideTrack(rideID: rideID, points: trackPoints)
try trackRepo.saveTrack(track)
let loadedTrack = try trackRepo.loadTrack(for: rideID)
check(loadedTrack == track, "track repository round-trip")

let perfRide = Ride(id: rideID, date: Date(), device: "OVICX", meters: 720, seconds: 120, peakPower: 150, averagePower: 120, hasTrack: true)
let summary = RidePerformanceAnalyzer.analyze(ride: perfRide, points: trackPoints)
check(summary.maxResistance == 8 && summary.hasHeartRate == false, "resistance & HR summary")
check((summary.mechanicalWorkKJ ?? 0) > 13.5 && (summary.mechanicalWorkKJ ?? 0) < 15.0, "mechanical work kJ")
check(summary.powerZones.count == 5, "5 power zones")
check(summary.bestEfforts.contains(where: { $0.id == 30 && $0.averagePower == 150 }), "best 30s power")
check(summary.bestEfforts.contains(where: { $0.id == 60 && $0.averagePower == 150 }), "best 1m power")
let csv = RidePerformanceAnalyzer.exportCSV(ride: perfRide, points: trackPoints)
check(csv.hasPrefix("elapsed_s,distance_m,power_w") && csv.contains("60,360,150,"), "CSV export")

try trackRepo.deleteTrack(for: rideID)
let afterDelete = try trackRepo.loadTrack(for: rideID)
check(afterDelete == nil, "track deleted cleanly")

// 14. TCXExporter & FITExporter (binary Garmin FIT v2.0 verification)
let tcx = TCXExporter.export(ride: perfRide, points: trackPoints)
check(tcx.contains("<Activity Sport=\"Biking\">"), "TCX biking sport")
check(tcx.contains("<ns3:Watts>150</ns3:Watts>"), "TCX watts extension")
check(tcx.contains("<Cadence>72</Cadence>"), "TCX cadence")
check(tcx.contains("<DistanceMeters>720.0</DistanceMeters>"), "TCX total distance")
let fallbackTcx = TCXExporter.export(ride: perfRide, points: [])
check(fallbackTcx.contains("<Trackpoint>") && fallbackTcx.contains("<ns3:Watts>120</ns3:Watts>"), "TCX legacy ride fallback")

let healthRideID = UUID(uuidString: "11223344-5566-7788-99AA-BBCCDDEEFF00")!
let healthRideDate = utcCal.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 8, minute: 15, second: 30))!
let healthRide = Ride(
    id: healthRideID,
    date: healthRideDate,
    device: "OVICX",
    meters: 9_850,
    seconds: 1_251,
    peakPower: 210,
    averageSpeed: 28.34,
    averagePower: 145,
    averageCadence: 74.6,
    calories: 189,
    hasTrack: true,
    healthExported: true
)
let utcTZ = TimeZone(secondsFromGMT: 0)!
let fitFilename = FITExporter.filename(for: healthRide, timeZone: utcTZ)
check(fitFilename == "IndoorRide_2026-11-27_08-15-30.fit", "FIT filename, got \(fitFilename)")

func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
    UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
}

func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
    UInt32(data[offset])
        | (UInt32(data[offset + 1]) << 8)
        | (UInt32(data[offset + 2]) << 16)
        | (UInt32(data[offset + 3]) << 24)
}

func verifyFITBinary(_ fit: Data, expectedRecords: Int, expectedDistanceCm: UInt32, expectedCalories: UInt16, expectedAvgPower: UInt16, expectedMaxPower: UInt16) {
    check(fit.count > 16, "FIT minimum size")
    check(fit[0] == 14 && fit[1] == 0x20, "FIT v2.0 14-byte header")
    check(String(decoding: fit[8..<12], as: UTF8.self) == ".FIT", "FIT magic signature")
    let dataSize = Int(readUInt32LE(fit, at: 4))
    check(dataSize == fit.count - 16, "FIT dataSize matches payload length")

    let headerCRC = readUInt16LE(fit, at: 12)
    check(headerCRC == FITExporter.crc16(Data(fit[0..<12])), "FIT header CRC-16 valid")
    let fileCRC = readUInt16LE(fit, at: fit.count - 2)
    check(fileCRC == FITExporter.crc16(Data(fit[0..<(fit.count - 2)])), "FIT full-file CRC-16 valid")
    check(fileCRC == FITExporter.crc16(Data(fit[14..<(fit.count - 2)])), "FIT body CRC-16 matches full CRC-16")

    // Walk every definition and data message to verify structural framing and session fields
    struct DefInfo {
        let globalNum: UInt16
        let fields: [(num: UInt8, size: Int)]
        var totalSize: Int { fields.reduce(0) { $0 + $1.size } }
    }
    var defs: [UInt8: DefInfo] = [:]
    var counts: [UInt16: Int] = [:]
    var sessionFields: [UInt8: Data] = [:]
    var offset = 14
    let endOffset = 14 + dataSize

    while offset < endOffset {
        let header = fit[offset]
        offset += 1
        let localNum = header & 0x0F
        if (header & 0x40) != 0 {
            // Definition message
            offset += 1 // reserved
            let arch = fit[offset]; offset += 1
            check(arch == 0, "FIT little-endian architecture")
            let globalNum = readUInt16LE(fit, at: offset); offset += 2
            let fieldCount = Int(fit[offset]); offset += 1
            var fields: [(UInt8, Int)] = []
            for _ in 0..<fieldCount {
                let num = fit[offset]
                let size = Int(fit[offset + 1])
                offset += 3
                fields.append((num, size))
            }
            defs[localNum] = DefInfo(globalNum: globalNum, fields: fields)
        } else {
            // Data message
            guard let def = defs[localNum] else { fatalError("FAILED: undefined FIT local mesg \(localNum)") }
            counts[def.globalNum, default: 0] += 1
            if def.globalNum == 18 {
                var fieldOffset = offset
                for field in def.fields {
                    sessionFields[field.num] = Data(fit[fieldOffset..<(fieldOffset + field.size)])
                    fieldOffset += field.size
                }
            }
            offset += def.totalSize
        }
    }
    check(offset == endOffset, "FIT messages consumed exact dataSize bytes")
    check(counts[0] == 1, "FIT has 1 file_id")
    check(counts[21] == 2, "FIT has 2 timer events (start + stop_all)")
    check(counts[20] == expectedRecords, "FIT record count \(counts[20] ?? 0) == \(expectedRecords)")
    check(counts[19] == 1, "FIT has 1 lap")
    check(counts[18] == 1, "FIT has 1 session")
    check(counts[34] == 1, "FIT has 1 activity")

    check(sessionFields[5]?.first == 2, "FIT session sport == cycling (2)")
    check(sessionFields[6]?.first == 6, "FIT session sub_sport == indoor_cycling (6)")
    check(readUInt32LE(sessionFields[9]!, at: 0) == expectedDistanceCm, "FIT session total_distance")
    check(readUInt16LE(sessionFields[11]!, at: 0) == expectedCalories, "FIT session total_calories")
    check(readUInt16LE(sessionFields[20]!, at: 0) == expectedAvgPower, "FIT session avg_power")
    check(readUInt16LE(sessionFields[21]!, at: 0) == expectedMaxPower, "FIT session max_power")
    check(readUInt16LE(sessionFields[26]!, at: 0) == 1, "FIT session num_laps == 1")
}

let fitData = FITExporter.export(ride: healthRide, points: trackPoints, timeZone: utcTZ)
verifyFITBinary(
    fitData,
    expectedRecords: trackPoints.count,
    expectedDistanceCm: 985_000,
    expectedCalories: 189,
    expectedAvgPower: 145,
    expectedMaxPower: 210
)
let fallbackFitData = FITExporter.export(ride: healthRide, points: [], timeZone: utcTZ)
verifyFITBinary(
    fallbackFitData,
    expectedRecords: 2,
    expectedDistanceCm: 985_000,
    expectedCalories: 189,
    expectedAvgPower: 145,
    expectedMaxPower: 210
)

// Health sync preferences defaults & persistence
MainActor.assumeIsolated {
    let healthSuiteName = "com.piatrouski.indoorride.tests.health.\(UUID().uuidString)"
    let healthDefaults = UserDefaults(suiteName: healthSuiteName)!
    defer { healthDefaults.removePersistentDomain(forName: healthSuiteName) }
    let healthPrefs = AppPreferences(defaults: healthDefaults)
    check(healthPrefs.healthSyncAutoExport == true && healthPrefs.healthSyncMinSeconds == 60, "Health sync default prefs")
    check(healthPrefs.historyShowSummary && healthPrefs.historyShowCalendar && healthPrefs.historyShowDailyDistanceChart, "History card visibility defaults")
    healthPrefs.healthSyncAutoExport = false
    healthPrefs.healthSyncMinSeconds = 180
    healthPrefs.historyShowDailyDistanceChart = false
    healthPrefs.historyShowSummary = false
    let reloadedHealthPrefs = AppPreferences(defaults: healthDefaults)
    check(reloadedHealthPrefs.healthSyncAutoExport == false && reloadedHealthPrefs.healthSyncMinSeconds == 180, "Health sync persisted prefs")
    check(reloadedHealthPrefs.historyShowDailyDistanceChart == false && reloadedHealthPrefs.historyShowSummary == false && reloadedHealthPrefs.historyShowCalendar == true, "History card visibility persisted")
}

// 15. CalendarEmojiConfig (WHO/Cycling defaults + custom persistence) & CalendarMonthGrid
let defaultEmojis = CalendarEmojiConfig.recommendedDefaults
check(defaultEmojis.resolve(meters: 0).emoji == "😐", "0m -> neutral face")
check(defaultEmojis.resolve(meters: 0, isFuture: true).emoji == nil, "future day -> nil emoji")
check(defaultEmojis.resolve(meters: 7_740).emoji == "🙂", "<10km -> recovery")
check(defaultEmojis.resolve(meters: 12_500).emoji == "😊", "10-20km -> WHO daily health")
check(defaultEmojis.resolve(meters: 26_080).emoji == "💪", "20-35km -> fitness base")
check(defaultEmojis.resolve(meters: 38_000).emoji == "🔥", "35-50km -> endurance")
check(defaultEmojis.resolve(meters: 52_000).emoji == "🏆", "50+km -> metric half-century")

let customEmojis = CalendarEmojiConfig(
    restEmoji: "😴",
    lightEmoji: "🚴",
    milestones: [
        CalendarEmojiMilestone(minKm: 5, emoji: "⚡️"),
        CalendarEmojiMilestone(minKm: 15, emoji: "🚀")
    ]
)
check(customEmojis.resolve(meters: 0).emoji == "😴", "custom rest emoji")
check(customEmojis.resolve(meters: 3_000).emoji == "🚴", "custom light emoji")
check(customEmojis.resolve(meters: 8_000).emoji == "⚡️", "custom first milestone")
check(customEmojis.resolve(meters: 15_000).emoji == "🚀", "custom second milestone")

MainActor.assumeIsolated {
    let emojiSuite = "com.piatrouski.indoorride.tests.emoji.\(UUID().uuidString)"
    let emojiDefaults = UserDefaults(suiteName: emojiSuite)!
    defer { emojiDefaults.removePersistentDomain(forName: emojiSuite) }
    let prefs = AppPreferences(defaults: emojiDefaults)
    check(prefs.calendarEmojiConfig == .recommendedDefaults, "default calendarEmojiConfig")
    check(prefs.splitWorkoutsAtMidnight == true, "default splitWorkoutsAtMidnight")
    prefs.calendarEmojiConfig = customEmojis
    prefs.splitWorkoutsAtMidnight = false
    let reloaded = AppPreferences(defaults: emojiDefaults)
    check(reloaded.calendarEmojiConfig == customEmojis, "persisted custom calendarEmojiConfig")
    check(reloaded.splitWorkoutsAtMidnight == false, "persisted splitWorkoutsAtMidnight")
}

var mondayCal = Calendar(identifier: .gregorian)
mondayCal.timeZone = TimeZone(secondsFromGMT: 0)!
mondayCal.firstWeekday = 2 // Monday-first
let nov27 = mondayCal.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 10))!
let nov28 = mondayCal.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 12))!
let nov30 = mondayCal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 15))!
let calRides = [
    Ride(date: nov27, device: "OVICX", meters: 36_000, seconds: 5_400),
    Ride(date: nov28, device: "OVICX", meters: 7_740, seconds: 1_380),
    Ride(date: nov30, device: "OVICX", meters: 26_650, seconds: 4_920)
]
let novGrid = CalendarMonthGrid.build(for: nov30, rides: calRides, emojiConfig: defaultEmojis, referenceDate: nov30, calendar: mondayCal)
check(novGrid.days.count == 30, "November has 30 days")
check(novGrid.leadingEmptySlots == 6, "Nov 1 2026 is Sunday -> 6 leading slots in Monday-first calendar, got \(novGrid.leadingEmptySlots)")
check(novGrid.activeDaysCount == 3 && novGrid.totalMeters == 70_390, "November calendar totals")
check(novGrid.days[26].emoji == "🔥", "Nov 27 (36 km) -> endurance fire")
check(novGrid.days[27].emoji == "🙂", "Nov 28 (7.74 km) -> recovery spin")
check(novGrid.days[28].emoji == "😐", "Nov 29 (0 km) -> neutral face")
check(novGrid.days[29].emoji == "💪" && novGrid.days[29].isToday, "Nov 30 (26.65 km) -> fitness base + today")

let todayGroups = HistoryDayGroup.group(calRides, calendar: mondayCal)
check(todayGroups[0].isToday(relativeTo: nov30, calendar: mondayCal) == true, "Nov 30 group isToday")
check(todayGroups[1].isToday(relativeTo: nov30, calendar: mondayCal) == false, "Nov 28 group not isToday")

// 16. RideStreak calculation (active today, active yesterday, broken streak, longest streak, multi-ride day)
let emptyStreak = RideStreak.compute(from: [], referenceDate: nov30, calendar: mondayCal)
check(emptyStreak == RideStreak(current: 0, longest: 0, isActiveToday: false), "empty streak")

let nov25 = mondayCal.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 10))!
let nov26 = mondayCal.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 10))!
let nov29 = mondayCal.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 18))!
let nov29Second = mondayCal.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 20))!
let activeTodayRides = [
    Ride(date: nov28, device: "OVICX", meters: 5_000, seconds: 900),
    Ride(date: nov29, device: "OVICX", meters: 5_000, seconds: 900),
    Ride(date: nov29Second, device: "OVICX", meters: 3_000, seconds: 600),
    Ride(date: nov30, device: "OVICX", meters: 6_000, seconds: 1_000)
]
let sActiveToday = RideStreak.compute(from: activeTodayRides, referenceDate: nov30, calendar: mondayCal)
check(sActiveToday == RideStreak(current: 3, longest: 3, isActiveToday: true), "3-day streak ending today, got \(sActiveToday)")

let activeYesterdayRides = [
    Ride(date: nov28, device: "OVICX", meters: 5_000, seconds: 900),
    Ride(date: nov29, device: "OVICX", meters: 5_000, seconds: 900)
]
let sActiveYesterday = RideStreak.compute(from: activeYesterdayRides, referenceDate: nov30, calendar: mondayCal)
check(sActiveYesterday == RideStreak(current: 2, longest: 2, isActiveToday: false), "2-day streak alive from yesterday, got \(sActiveYesterday)")

let brokenWithBestRides = [
    Ride(date: nov25, device: "OVICX", meters: 5_000, seconds: 900),
    Ride(date: nov26, device: "OVICX", meters: 5_000, seconds: 900),
    Ride(date: nov27, device: "OVICX", meters: 5_000, seconds: 900),
    Ride(date: nov28, device: "OVICX", meters: 5_000, seconds: 900),
    Ride(date: nov30, device: "OVICX", meters: 6_000, seconds: 1_000)
]
let sBroken = RideStreak.compute(from: brokenWithBestRides, referenceDate: nov30, calendar: mondayCal)
check(sBroken == RideStreak(current: 1, longest: 4, isActiveToday: true), "1-day current streak with 4-day best, got \(sBroken)")

let expiredRides = [
    Ride(date: nov25, device: "OVICX", meters: 5_000, seconds: 900),
    Ride(date: nov26, device: "OVICX", meters: 5_000, seconds: 900),
    Ride(date: nov27, device: "OVICX", meters: 5_000, seconds: 900)
]
let sExpired = RideStreak.compute(from: expiredRides, referenceDate: nov30, calendar: mondayCal)
check(sExpired == RideStreak(current: 0, longest: 3, isActiveToday: false), "expired streak is 0 with best 3, got \(sExpired)")

// 17. TelemetrySanitizer (resistance oscillation 6-10-20-5-1-20 & power spike protection)
var sanitizer = TelemetrySanitizer()
let st0 = Date(timeIntervalSince1970: 10_000)
var maxConfirmedPeak = 0

// Establish steady baseline at resistance 6, ~80 W
for i in 0..<3 {
    let out = sanitizer.sanitize(BikeData(cadence: 65, resistance: 6, power: 80 + i), at: st0.addingTimeInterval(Double(i)))
    check(out.data.resistance == 6 && !out.resistanceGlitchDetected && !out.powerSpikeDetected, "steady baseline \(i)")
    if let peak = out.confirmedPeakPower { maxConfirmedPeak = max(maxConfirmedPeak, peak) }
}
check(maxConfirmedPeak == 81, "3-sample median peak is 81W, got \(maxConfirmedPeak)")

// Simulate wild resistance oscillation after stop/resume: 10, 20, 5, 1, 20 with bogus power spikes
let glitchSequence: [(res: Int, pwr: Int)] = [(10, 180), (20, 490), (5, 70), (1, 18), (20, 540)]
for (offset, pair) in glitchSequence.enumerated() {
    let out = sanitizer.sanitize(
        BikeData(cadence: 65, resistance: pair.res, power: pair.pwr),
        at: st0.addingTimeInterval(Double(10 + offset))
    )
    check(out.resistanceGlitchDetected, "glitch detected at res=\(pair.res)")
    check(out.data.resistance == 6, "resistance stays locked at 6 during oscillation, got \(String(describing: out.data.resistance))")
    check((out.data.power ?? 0) < 100, "bogus power \(pair.pwr)W suppressed, got \(String(describing: out.data.power))")
    check(out.confirmedPeakPower == nil, "glitch packet never emits peak power")
}

// Recovery back to 6
for i in 0..<3 {
    let out = sanitizer.sanitize(BikeData(cadence: 65, resistance: 6, power: 82), at: st0.addingTimeInterval(Double(16 + i)))
    check(out.data.resistance == 6 && !out.resistanceGlitchDetected, "clean recovery to 6")
}

// Normal 1-click knob change 6 -> 7 -> 8 takes effect immediately
let step7 = sanitizer.sanitize(BikeData(cadence: 65, resistance: 7, power: 95), at: st0.addingTimeInterval(20))
check(step7.data.resistance == 7 && !step7.resistanceGlitchDetected, "1-click resistance change immediate")
let step8 = sanitizer.sanitize(BikeData(cadence: 65, resistance: 8, power: 110), at: st0.addingTimeInterval(21))
check(step8.data.resistance == 8 && !step8.resistanceGlitchDetected, "next 1-click change immediate")

// Legitimate fast knob jump 8 -> 14 sustained for 3 packets is accepted on 3rd packet
let jump1 = sanitizer.sanitize(BikeData(cadence: 65, resistance: 14, power: 185), at: st0.addingTimeInterval(22))
let jump2 = sanitizer.sanitize(BikeData(cadence: 65, resistance: 14, power: 188), at: st0.addingTimeInterval(23))
let jump3 = sanitizer.sanitize(BikeData(cadence: 65, resistance: 14, power: 190), at: st0.addingTimeInterval(24))
check(jump1.data.resistance == 8 && jump2.data.resistance == 8, "fast jump awaits confirmation")
check(jump3.data.resistance == 14 && !jump3.resistanceGlitchDetected, "fast jump confirmed after 3 consistent packets")

// Isolated single-packet power spike (190 -> 850 -> 192) is rejected
let spikeOut = sanitizer.sanitize(BikeData(cadence: 70, resistance: 14, power: 850), at: st0.addingTimeInterval(25))
check(spikeOut.powerSpikeDetected && (spikeOut.data.power ?? 0) < 250 && spikeOut.confirmedPeakPower == nil, "isolated 850W spike rejected")

// Negative signed16 power is clamped to 0
let negOut = sanitizer.sanitize(BikeData(cadence: 0, resistance: 14, power: -1), at: st0.addingTimeInterval(26))
check(negOut.data.power == 0 && negOut.confirmedPeakPower == nil, "negative power clamped to 0")

// 18. WorkoutSessionClock, WorkoutMetricsAccumulator & WorkoutTrackRecorder
var clock = WorkoutSessionClock()
let c0 = Date(timeIntervalSince1970: 50_000)
clock.begin(at: c0, startPaused: false)
check(clock.refreshElapsed(at: c0.addingTimeInterval(15)) == 15, "clock counts active seconds")
clock.pause(at: c0.addingTimeInterval(15))
check(clock.isPaused && clock.refreshElapsed(at: c0.addingTimeInterval(45)) == 15, "clock freezes while paused")
clock.resume(at: c0.addingTimeInterval(45))
check(!clock.isPaused && clock.refreshElapsed(at: c0.addingTimeInterval(55)) == 25, "clock resumes from paused total")
check(clock.updatePassiveIdle(at: c0.addingTimeInterval(60), isMoving: false) == false, "passive idle starts countdown")
check(clock.idleFinishRemainingSeconds == 300, "passive idle remaining 300s")
check(clock.updatePassiveIdle(at: c0.addingTimeInterval(360), isMoving: false) == true, "passive idle expires after 5 min")
check(WorkoutSessionClock.shouldSplitAtMidnight(sessionStartDate: nov28, at: nov29, splitEnabled: true, calendar: mondayCal) == true, "midnight rollover detected")
check(WorkoutSessionClock.shouldSplitAtMidnight(sessionStartDate: nov28, at: nov28.addingTimeInterval(300), splitEnabled: true, calendar: mondayCal) == false, "same day does not split")

var acc = WorkoutMetricsAccumulator()
acc.beginSession(baselineDistance: 100, initialMetrics: BikeData(speed: 20, cadence: 70, power: 120, calories: 10), initialDerivedSpeed: 26, at: c0)
acc.ingestSession(data: BikeData(speed: 20, cadence: 70, distanceMeters: 150, power: 120, calories: 14), derivedSpeed: 26, confirmedPeakPower: 120, wasGlitchFiltered: false, at: c0.addingTimeInterval(1))
acc.ingestSession(data: BikeData(speed: 45, cadence: 70, distanceMeters: 160, power: 500, calories: 15), derivedSpeed: 45, confirmedPeakPower: nil, wasGlitchFiltered: true, at: c0.addingTimeInterval(2))
check(acc.sessionMeters(for: .trainerCounter) == 60, "trainer counter distance accumulated")
check(acc.peakPower == 120, "glitch packet did not corrupt accumulator peakPower")
check(acc.activePeakSpeed(for: .powerPhysics) == 26, "glitch packet did not corrupt accumulator peakSpeed")
check(acc.sessionCalories(for: .trainerCounter, trainerCalories: 15) == 5, "trainer calories delta from baseline")

var recorder = WorkoutTrackRecorder()
recorder.recordTrackPointIfNeeded(elapsedSeconds: 0, isPaused: false, force: false, metrics: BikeData(power: 100), currentSpeedKmh: 22, sessionMeters: 0)
recorder.recordTrackPointIfNeeded(elapsedSeconds: 1, isPaused: false, force: false, metrics: BikeData(power: 105), currentSpeedKmh: 23, sessionMeters: 6)
recorder.recordTrackPointIfNeeded(elapsedSeconds: 2, isPaused: false, force: false, metrics: BikeData(power: 110), currentSpeedKmh: 24, sessionMeters: 12)
check(recorder.recordedTrackPoints.count == 2 && recorder.recordedTrackPoints.last?.t == 2, "track recorder throttles to 2s interval")
recorder.appendChartSampleIfNeeded(at: c0, metrics: BikeData(power: 100), currentSpeedKmh: 22)
recorder.appendChartSampleIfNeeded(at: c0.addingTimeInterval(0.3), metrics: BikeData(power: 105), currentSpeedKmh: 23)
recorder.appendChartSampleIfNeeded(at: c0.addingTimeInterval(1.0), metrics: BikeData(power: 110), currentSpeedKmh: 24)
check(recorder.samples.count == 2, "chart recorder throttles to 0.8s interval")

print("PASS: FTMS parser, split-packet merging, control point, telemetry sanitizer, workout clock/accumulator/recorder, distance trackers, physics, tracks & analytics, TCX export, Garmin FIT v2.0 binary export, emoji activity calendar, day streak, daily history grouping, legacy Ride JSON + repository, preferences, and formatters.")
