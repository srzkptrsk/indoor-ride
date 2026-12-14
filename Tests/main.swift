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

// 19. HeartRateTrackMerger & HeartRateAPIClient URL/JSON parsing
let hrJSON = """
{"from":"2026-12-13T22:00:00Z","to":"2026-12-13T22:50:00Z","tz":"UTC","count":2,"stats":{"min":100,"max":120,"avg":110.0},"samples":[{"ts":1797199200,"time":"2026-12-13T23:00:00+01:00","bpm":100,"source":"minute"},{"ts":1797199260,"time":"2026-12-13T23:01:00+01:00","bpm":120,"source":"minute"}]}
"""
let decodedHR = try JSONDecoder().decode(HeartRateAPIResponse.self, from: Data(hrJSON.utf8))
check(decodedHR.count == 2 && decodedHR.samples[0].bpm == 100 && decodedHR.samples[1].bpm == 120, "decode HR API response")

let hrStart = Date(timeIntervalSince1970: 1_797_199_200)
let hrTrack: [RideTrackPoint] = [
    RideTrackPoint(t: 0, power: 100, speed: 22, cadence: 70, resistance: 6, heartRate: nil, meters: 0),
    RideTrackPoint(t: 30, power: 110, speed: 23, cadence: 72, resistance: 6, heartRate: nil, meters: 190),
    RideTrackPoint(t: 60, power: 120, speed: 24, cadence: 74, resistance: 6, heartRate: nil, meters: 380)
]
let hrMerged = HeartRateTrackMerger.merge(samples: decodedHR.samples, into: hrTrack, rideStartDate: hrStart)
check(hrMerged.matchedPointsCount == 3, "matched all 3 track points")
check(hrMerged.points[0].heartRate == 100 && hrMerged.points[1].heartRate == 110 && hrMerged.points[2].heartRate == 120, "linear HR interpolation at 30s -> 110 bpm, got \(String(describing: hrMerged.points[1].heartRate))")

let builtHRURL = HeartRateAPIClient.buildURL(host: "https://health.piatrouski.com/", from: hrStart, to: hrStart.addingTimeInterval(600))
check(builtHRURL?.absoluteString.contains("https://health.piatrouski.com/api/heart-rate?") == true && builtHRURL?.absoluteString.contains("tz=UTC") == true, "HR API URL builder")

// 20. HR Data Quality: irregular sampling, duplicates, invalid BPM=0, no extrapolation, gap exclusion, time-weighted avg
let qStart = Date(timeIntervalSince1970: 1_800_000_000)
let qEnd = qStart.addingTimeInterval(120)
let irregularSamples: [HeartRateSample] = [
    // Duplicate at t=10s and invalid bpm=0 at t=15s
    HeartRateSample(ts: qStart.timeIntervalSince1970 + 10, bpm: 100),
    HeartRateSample(ts: qStart.timeIntervalSince1970 + 10, bpm: 100),
    HeartRateSample(ts: qStart.timeIntervalSince1970 + 15, bpm: 0),
    HeartRateSample(ts: qStart.timeIntervalSince1970 + 20, bpm: 100), // 10s segment @ 100 bpm
    // 50s gap (20 -> 70) exceeds maxGap=30 -> must be excluded!
    HeartRateSample(ts: qStart.timeIntervalSince1970 + 70, bpm: 160),
    HeartRateSample(ts: qStart.timeIntervalSince1970 + 100, bpm: 160) // 30s segment @ 160 bpm
    // Trailing 20s (100 -> 120) has no sample -> must NOT extrapolate!
]
let qAnalysis = HeartRateQualityAnalyzer.analyze(
    rawSamples: irregularSamples,
    workoutStartDate: qStart,
    workoutEndDate: qEnd,
    maxInterpolationGapSeconds: 30
)
check(qAnalysis.quality.originalSampleCount == 4, "deduplicated valid original sample count == 4, got \(qAnalysis.quality.originalSampleCount)")
check(abs(qAnalysis.quality.monitoredDurationSeconds - 40.0) < 0.01, "monitored duration == 40s (10s + 30s), got \(qAnalysis.quality.monitoredDurationSeconds)")
check(abs(qAnalysis.quality.missingDurationSeconds - 80.0) < 0.01, "missing duration == 80s, got \(qAnalysis.quality.missingDurationSeconds)")
check(abs(qAnalysis.quality.coveragePercent - (40.0 / 120.0 * 100.0)) < 0.1, "coverage == 33.3%, got \(qAnalysis.quality.coveragePercent)")
check(abs(qAnalysis.quality.maxGapSeconds - 50.0) < 0.01, "max gap == 50s, got \(qAnalysis.quality.maxGapSeconds)")
// Time-weighted avg = (100*10 + 160*30) / 40 = 5800 / 40 = 145.0 bpm (unweighted would be 130!)
check(abs((qAnalysis.timeWeightedAverageBPM ?? 0) - 145.0) < 0.01, "time-weighted avg == 145.0 bpm, got \(String(describing: qAnalysis.timeWeightedAverageBPM))")

// Verify HeartRateTrackMerger does NOT extrapolate before first or after last sample, and clears gaps
let gapTrack: [RideTrackPoint] = [
    RideTrackPoint(t: 0, power: 100, speed: 22, cadence: 70, resistance: 6, heartRate: 99, meters: 0),
    RideTrackPoint(t: 15, power: 100, speed: 22, cadence: 70, resistance: 6, heartRate: nil, meters: 80),
    RideTrackPoint(t: 45, power: 100, speed: 22, cadence: 70, resistance: 6, heartRate: 130, meters: 240),
    RideTrackPoint(t: 115, power: 100, speed: 22, cadence: 70, resistance: 6, heartRate: 160, meters: 600)
]
let gapMerged = HeartRateTrackMerger.merge(samples: irregularSamples, into: gapTrack, rideStartDate: qStart, maxGapSeconds: 30)
check(gapMerged.points[0].heartRate == nil, "no extrapolation before first sample")
check(gapMerged.points[1].heartRate == 100 && gapMerged.points[1].heartRateIsInterpolated == true, "interpolated inside valid segment")
check(gapMerged.points[2].heartRate == nil, "no interpolation across gap > maxGap")
check(gapMerged.points[3].heartRate == nil, "no extrapolation after last sample")

// 21. Heart Rate Profile: Estimated vs Manual HRmax, %HRmax vs Karvonen HRR zones
let estProfile = HeartRateProfileConfig(age: 40, restingHeartRate: 60, maxHRSource: .estimated, zoneMethod: .percentMaxHR)
let estMax = estProfile.resolvedMaxHR()
check(estMax.isEstimated && estMax.bpm == 180, "Tanaka estimated HRmax for age 40 == 180, got \(estMax.bpm)")
let pctZones = estProfile.resolvedZones()
check(pctZones[0].lowerBPM == 90 && pctZones[0].upperBPM == 108, "%HRmax Z1 50-60% of 180 == 90-108")

let karvonenProfile = HeartRateProfileConfig(age: 40, restingHeartRate: 60, maxHRSource: .manual, configuredMaxHR: 190, zoneMethod: .karvonen)
let manualMax = karvonenProfile.resolvedMaxHR()
check(!manualMax.isEstimated && manualMax.bpm == 190, "manual HRmax == 190")
let karvZones = karvonenProfile.resolvedZones()
// HRR = 190 - 60 = 130; 50% -> 60 + 65 = 125; 60% -> 60 + 78 = 138
check(karvZones[0].lowerBPM == 125 && karvZones[0].upperBPM == 138, "Karvonen Z1 == 125-138, got \(karvZones[0].lowerBPM)-\(karvZones[0].upperBPM)")

// 22. Power-to-HR Ratio, Aerobic Decoupling, HRR60/HRR120, and HR Zones (including Below Z1 & Above Max)
let steadyStart = Date(timeIntervalSince1970: 1_800_010_000)
let steadyDuration = 1800 // 30 minutes
let steadyRide = Ride(
    date: steadyStart,
    endDate: steadyStart.addingTimeInterval(TimeInterval(steadyDuration)),
    device: "TestTrainer",
    meters: 15_000,
    seconds: steadyDuration,
    averagePower: 150,
    calories: 320,
    hasTrack: true
)
var steadyPoints: [RideTrackPoint] = []
var steadyHRSamples: [HeartRateSample] = []
for t in stride(from: 0, through: steadyDuration, by: 10) {
    steadyPoints.append(RideTrackPoint(t: t, power: 150, speed: 30, cadence: 80, resistance: 7, heartRate: nil, meters: t * 8))
    // First half (0..900s): HR 140 bpm (EF = 150/140 = 1.0714); Second half (900..1800s): HR 150 bpm (EF = 1.0)
    // Expected decoupling = (1.0714 - 1.0) / 1.0714 = ~6.67%
    let bpm = t < 900 ? 140 : 150
    steadyHRSamples.append(HeartRateSample(ts: steadyStart.timeIntervalSince1970 + Double(t), bpm: bpm))
}
// Add post-workout recovery samples at +60s (125 bpm -> HRR60 = 25) and +120s (110 bpm -> HRR120 = 40)
steadyHRSamples.append(HeartRateSample(ts: steadyStart.timeIntervalSince1970 + Double(steadyDuration) + 60, bpm: 125))
steadyHRSamples.append(HeartRateSample(ts: steadyStart.timeIntervalSince1970 + Double(steadyDuration) + 120, bpm: 110))

let cardioSummary = CardiovascularAnalyzer.analyze(
    ride: steadyRide,
    points: steadyPoints,
    rawHeartRateSamples: steadyHRSamples,
    profile: estProfile
)
check(abs((cardioSummary.powerToHRRatio ?? 0) - (150.0 / 145.0)) < 0.02, "Power-to-HR ratio ~1.03 W/bpm, got \(String(describing: cardioSummary.powerToHRRatio))")
if case .measured(let drift, _, _) = cardioSummary.aerobicDecoupling {
    check(drift > 5.0 && drift < 8.0, "steady-state cardiac drift ~6.7%, got \(drift)")
} else {
    fatalError("FAILED: expected measured aerobic decoupling, got \(cardioSummary.aerobicDecoupling)")
}
check(cardioSummary.heartRateRecovery.hrr60 == 25, "HRR60 == 25, got \(String(describing: cardioSummary.heartRateRecovery.hrr60))")
check(cardioSummary.heartRateRecovery.hrr120 == 40, "HRR120 == 40, got \(String(describing: cardioSummary.heartRateRecovery.hrr120))")
check(!cardioSummary.heartRateZones.isEmpty, "HR zones computed")

// Short workout (< 20 min) must report Insufficient Data for aerobic decoupling
let shortRide = Ride(date: steadyStart, device: "TestTrainer", meters: 3000, seconds: 600, averagePower: 150)
let shortCardio = CardiovascularAnalyzer.analyze(
    ride: shortRide,
    points: Array(steadyPoints.prefix(61)),
    rawHeartRateSamples: Array(steadyHRSamples.prefix(61)),
    profile: estProfile
)
if case .insufficientData = shortCardio.aerobicDecoupling {
    // expected
} else {
    fatalError("FAILED: short ride should return insufficientData for aerobic decoupling")
}

// 23. Historical Workout Enrichment idempotency & deduplication + Progress / Comparable filtering
let baseTrack = RideTrack(rideID: steadyRide.id, points: steadyPoints)
let enrich1 = HeartRateEnrichmentEngine.enrich(
    ride: steadyRide,
    existingTrack: baseTrack,
    incomingSamples: steadyHRSamples,
    syncedAt: steadyStart.addingTimeInterval(2000),
    profile: estProfile
)
let enrich2 = HeartRateEnrichmentEngine.enrich(
    ride: enrich1.ride,
    existingTrack: enrich1.track,
    incomingSamples: steadyHRSamples,
    syncedAt: steadyStart.addingTimeInterval(2000),
    profile: estProfile
)
check(enrich1.track.rawHeartRateSamples == enrich2.track.rawHeartRateSamples, "enrichment is idempotent with no duplicate samples")
check(enrich1.ride.hrr60 == 25 && enrich1.ride.hrr120 == 40, "enriched ride caches HRR60/120")

let compFilter = ComparableWorkoutFilter(device: "TestTrainer", minPower: 140, maxPower: 160, minHRCoveragePercent: 80)
check(compFilter.matches(enrich1.ride), "comparable filter matches qualifying ride")
let strictFilter = ComparableWorkoutFilter(device: "OtherBike")
check(!strictFilter.matches(enrich1.ride), "comparable filter excludes different trainer")

// 24. Analytics Data Export (indoorride.analytics.v1 — JSON, CSV, ZIP, aggregation, integrity)
do {
    let warsawTZ = TimeZone(identifier: "Europe/Warsaw")!
    let refDate = ISO8601DateFormatter().date(from: "2026-12-14T00:00:00Z")!

    // Ride A: 10 minutes (600s), high power 200 W, HR 160 bpm, irregular HR sampling & duplicates
    let rideADate = ISO8601DateFormatter().date(from: "2026-12-10T18:00:00Z")!
    let rideA = Ride(
        id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
        date: rideADate,
        endDate: rideADate.addingTimeInterval(660), // 60s paused
        device: "OVICX Q200X",
        meters: 5000,
        seconds: 600,
        peakPower: 240,
        peakSpeed: 32.0,
        averageSpeed: 30.0,
        averagePower: 200,
        averageCadence: 85.0,
        calories: 140,
        wasPassive: false,
        hasTrack: true
    )
    // Include duplicate t=10 point and a 20s pause gap between t=100 and t=120
    let rideAPoints: [RideTrackPoint] = [
        RideTrackPoint(t: 0, power: 200, speed: 30.0, cadence: 85, resistance: 8, heartRate: 158, meters: 0, heartRateIsInterpolated: false),
        RideTrackPoint(t: 10, power: 195, speed: 29.5, cadence: 84, resistance: 8, heartRate: 160, meters: 80, heartRateIsInterpolated: true),
        RideTrackPoint(t: 10, power: 200, speed: 30.0, cadence: 85, resistance: 8, heartRate: 160, meters: 83, heartRateIsInterpolated: false),
        RideTrackPoint(t: 100, power: 200, speed: 30.0, cadence: 85, resistance: 8, heartRate: 160, meters: 833, heartRateIsInterpolated: false),
        RideTrackPoint(t: 120, power: 200, speed: 30.0, cadence: 85, resistance: 8, heartRate: 162, meters: 1000, heartRateIsInterpolated: true),
        RideTrackPoint(t: 600, power: 200, speed: 30.0, cadence: 85, resistance: 8, heartRate: 160, meters: 5000, heartRateIsInterpolated: false)
    ]
    let rideAStartTS = rideADate.timeIntervalSince1970
    // Irregular intervals (0s, 30s, 30s duplicate, 120s, 300s, 600s, 660s end, 720s recovery +60s, invalid bpm=0)
    let rideAHRSamples: [HeartRateSample] = [
        HeartRateSample(ts: rideAStartTS - 15, bpm: 80, source: "Apple Watch"),
        HeartRateSample(ts: rideAStartTS, bpm: 158, source: "Apple Watch"),
        HeartRateSample(ts: rideAStartTS + 30, bpm: 160, source: "Apple Watch"),
        HeartRateSample(ts: rideAStartTS + 30, bpm: 162, source: "Apple Watch"), // duplicate timestamp
        HeartRateSample(ts: rideAStartTS + 35, bpm: 0, source: "Apple Watch"),   // invalid bpm
        HeartRateSample(ts: rideAStartTS + 120, bpm: 160, source: "Apple Watch"),
        HeartRateSample(ts: rideAStartTS + 200, bpm: 160, source: "Apple Watch"),
        HeartRateSample(ts: rideAStartTS + 280, bpm: 160, source: "Apple Watch"),
        HeartRateSample(ts: rideAStartTS + 360, bpm: 160, source: "Apple Watch"),
        HeartRateSample(ts: rideAStartTS + 440, bpm: 160, source: "Apple Watch"),
        HeartRateSample(ts: rideAStartTS + 520, bpm: 160, source: "Apple Watch"),
        HeartRateSample(ts: rideAStartTS + 600, bpm: 160, source: "Apple Watch"),
        HeartRateSample(ts: rideAStartTS + 660, bpm: 160, source: "Apple Watch"),
        HeartRateSample(ts: rideAStartTS + 720, bpm: 135, source: "Apple Watch")
    ]
    let rideATrack = RideTrack(
        rideID: rideA.id,
        points: rideAPoints,
        rawHeartRateSamples: rideAHRSamples,
        heartRateSyncedAt: rideADate.addingTimeInterval(900)
    )

    // Ride B: 30 minutes (1800s), lower power 100 W, NO heart rate data (missing HR)
    let rideBDate = ISO8601DateFormatter().date(from: "2026-12-13T21:28:00Z")!
    let rideB = Ride(
        id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
        date: rideBDate,
        endDate: rideBDate.addingTimeInterval(1800),
        device: "OVICX Q200X",
        meters: 10000,
        seconds: 1800,
        peakPower: 130,
        peakSpeed: 24.0,
        averageSpeed: 20.0,
        averagePower: 100,
        averageCadence: 65.0,
        calories: 210,
        wasPassive: false,
        hasTrack: true
    )
    let rideBPoints: [RideTrackPoint] = stride(from: 0, through: 1800, by: 10).map { t in
        RideTrackPoint(t: t, power: 100, speed: 20.0, cadence: 65, resistance: 5, heartRate: nil, meters: Int(Double(t) * (10000.0 / 1800.0)))
    }
    let rideBTrack = RideTrack(rideID: rideB.id, points: rideBPoints, rawHeartRateSamples: nil, heartRateSyncedAt: nil)

    // Ride C: 45 days ago (excluded by 30-day filter, included by 90-day and all)
    let rideCDate = ISO8601DateFormatter().date(from: "2026-10-30T10:00:00Z")!
    let rideC = Ride(
        id: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!,
        date: rideCDate,
        endDate: rideCDate.addingTimeInterval(1200),
        device: "Wahoo KICKR",
        meters: 8000,
        seconds: 1200,
        averagePower: 150,
        calories: 180
    )

    let allRides = [rideA, rideB, rideC]
    let tracksMap: [UUID: RideTrack] = [rideA.id: rideATrack, rideB.id: rideBTrack]

    // 24a. Date range filtering & suggested filename
    let req7d = AnalyticsExportRequest(scope: .last7Days, format: .json, appVersion: "0.2.0", timeZone: warsawTZ, referenceDate: refDate)
    check(AnalyticsDateRangeResolver.filterRides(allRides, request: req7d).map(\.id) == [rideA.id, rideB.id], "last7Days filters rides A & B")

    let req30d = AnalyticsExportRequest(scope: .last30Days, format: .json, appVersion: "0.2.0", timeZone: warsawTZ, referenceDate: refDate)
    check(AnalyticsDateRangeResolver.filterRides(allRides, request: req30d).count == 2, "last30Days excludes 45-day-old ride")

    let req90d = AnalyticsExportRequest(scope: .last90Days, format: .json, appVersion: "0.2.0", timeZone: warsawTZ, referenceDate: refDate)
    check(AnalyticsDateRangeResolver.filterRides(allRides, request: req90d).count == 3, "last90Days includes all 3 rides")

    let reqSingle = AnalyticsExportRequest(scope: .selectedWorkout, selectedRideID: rideB.id, format: .json, appVersion: "0.2.0", timeZone: warsawTZ, referenceDate: refDate)
    check(AnalyticsDateRangeResolver.filterRides(allRides, request: reqSingle).map(\.id) == [rideB.id], "selectedWorkout filters exact ride")

    let customStart = ISO8601DateFormatter().date(from: "2026-12-01T00:00:00Z")!
    let customEnd = ISO8601DateFormatter().date(from: "2026-12-31T00:00:00Z")!
    let reqCustom = AnalyticsExportRequest(scope: .customRange, customStartDate: customStart, customEndDate: customEnd, format: .json, appVersion: "0.2.0", timeZone: warsawTZ, referenceDate: refDate)
    let customFilename = AnalyticsDateRangeResolver.suggestedFilename(request: reqCustom, filteredRides: [rideA, rideB])
    check(customFilename == "indoorride-analytics-2026-12-01_to_2026-12-31.json", "suggested filename matches spec, got \(customFilename)")

    // 24b. JSON schema serialization, UTC timestamps, explicit nulls, personal profile exclusion by default
    let profileInput = AnalyticsExportProfileInput(
        heartRateProfile: HeartRateProfileConfig(age: 34, restingHeartRate: 54, maxHRSource: .measured, configuredMaxHR: 188, zoneMethod: .karvonen),
        riderWeightKg: 74.5,
        dailyDistanceMilestonesKm: [10, 20, 35]
    )
    let doc30 = try AnalyticsDocumentBuilder.build(
        rides: allRides,
        request: req30d,
        profileInput: profileInput,
        loadTrack: { tracksMap[$0] }
    )
    check(doc30.schema == "indoorride.analytics.v1", "schema version")
    check(doc30.timezone == "Europe/Warsaw", "user timezone preserved")
    check(doc30.exportedAt == "2026-12-14T00:00:00Z", "exported_at is UTC ISO 8601")
    check(doc30.units == .standard && doc30.units.distance == "km" && doc30.units.mechanicalWork == "kJ", "unit consistency")
    check(doc30.profile == nil, "personal profile excluded by default")
    check(doc30.workouts.count == 2, "2 workouts in 30d export")

    let jsonBytes = try AnalyticsExportService.encodeJSON(doc30, prettyPrinted: true)
    let jsonText = String(data: jsonBytes, encoding: .utf8)!
    check(jsonText.contains("\"schema\" : \"indoorride.analytics.v1\""), "JSON contains schema identifier")
    check(jsonText.contains("\"profile\" : null"), "JSON explicitly emits null for excluded profile")
    check(jsonText.contains("\"heart_rate_bpm\" : null"), "JSON uses null instead of zero for missing HR")
    check(!jsonText.contains("health.piatrouski.com"), "JSON never leaks API host or credentials")
    let roundTripped = try JSONDecoder().decode(AnalyticsExportDocument.self, from: jsonBytes)
    check(roundTripped == doc30, "JSON round-trips cleanly")

    // 24c. Duplicate telemetry & HR handling, pause intervals, raw HR separation, missing HR workout
    let exportedA = doc30.workouts[0]
    let exportedB = doc30.workouts[1]
    check(exportedA.startedAt.hasSuffix("Z") && exportedA.endedAt.hasSuffix("Z"), "workout timestamps are UTC")
    check(exportedA.activeDurationSeconds == 600 && exportedA.totalElapsedDurationSeconds == 660 && exportedA.pausedDurationSeconds == 60, "active vs elapsed vs paused duration")
    check(exportedA.pauseIntervals.contains(where: { $0.startElapsedSeconds == 100 && $0.endElapsedSeconds == 120 && $0.durationSeconds == 20 }), "detected pause interval from telemetry gap")
    check(exportedA.telemetry?.count == 5, "duplicate telemetry point at t=10 deduplicated from 6 to 5")
    check(exportedA.telemetry?[1].powerW == 200 && exportedA.telemetry?[1].heartRateIsInterpolated == false, "kept latest point on duplicate t")
    // Raw HR samples: 14 input - 1 duplicate (t+30) - 1 invalid (bpm=0) = 12 sanitized samples
    check(exportedA.heartRateSamples?.count == 12, "raw HR deduplicated and invalid filtered, got \(exportedA.heartRateSamples?.count ?? -1)")
    check(exportedA.heartRateSamples?.first?.windowPhase == "pre_workout", "pre-workout HR phase preserved")
    check(exportedA.heartRateSamples?.last?.windowPhase == "post_workout_recovery", "post-workout recovery HR phase preserved")
    check(exportedA.analytics?.heartRateRecovery60s == 25, "HRR60 computed from post-workout recovery sample")

    // Ride B missing HR checks
    check(exportedB.summary?.averageHeartRateBPM == nil && exportedB.summary?.maximumHeartRateBPM == nil, "missing HR remains nil in summary")
    check(exportedB.heartRateZones == nil, "missing HR produces nil heart_rate_zones")
    check(exportedB.dataQuality?.heartRateQualityTier == "none" && exportedB.dataQuality?.validHeartRateSamples == 0, "missing HR quality tier is none")
    check(exportedB.dataQuality?.heartRateSyncStatus == "not_synced", "missing HR sync status")

    // 24d. Time-weighted aggregated statistics (NOT naive average of workout averages)
    // Ride A has 600s @ 200W (track intervals <= 10s: only t=0..10 (10s) => 200W; wait: Ride A track has gaps >10s except 0..10 = 10s @ 200W)
    // Ride B has 1800s @ 100W (180 intervals * 10s = 1800s @ 100W)
    // Time-weighted avg power across A+B must be much closer to 100W than the naive (200+100)/2 = 150W!
    let overallAgg = doc30.aggregates?.overall
    check(overallAgg != nil, "overall aggregate present")
    check(overallAgg?.workoutCount == 2 && overallAgg?.activeDays == 2, "workout count & active days")
    check(abs((overallAgg?.totalDistanceKm ?? 0) - 15.0) < 0.01, "total distance 15.0 km")
    check(overallAgg?.totalActiveDurationSeconds == 2400, "total active duration 2400s")
    check((overallAgg?.timeWeightedAveragePowerW ?? 999) < 110.0, "time-weighted avg power weights by valid interval duration, not naive 150W")
    check(overallAgg?.maximumPowerW == 240 && overallAgg?.maximumHeartRateBPM == 161, "max power and max HR preserved")
    check(doc30.aggregates?.daily.count == 2, "2 daily buckets")
    check(doc30.aggregates?.weekly.count == 1, "1 ISO weekly bucket (Dec 10 Thu & Dec 13 Sun share same ISO week)")
    check(doc30.aggregates?.monthly.count == 1 && doc30.aggregates?.monthly[0].periodKey == "2026-12", "1 monthly bucket 2026-12")

    // 24e. Explicit personal profile inclusion (still excludes credentials/PII)
    var profileReq = req30d
    profileReq.sections.includePersonalProfile = true
    let docWithProfile = try AnalyticsDocumentBuilder.build(
        rides: allRides,
        request: profileReq,
        profileInput: profileInput,
        loadTrack: { tracksMap[$0] }
    )
    check(docWithProfile.profile != nil, "profile included when explicitly enabled")
    check(docWithProfile.profile?.age.value == 34 && docWithProfile.profile?.age.source == "manual", "profile age & source")
    check(docWithProfile.profile?.heightCm.value == nil && docWithProfile.profile?.heightCm.source == "unavailable", "unavailable height is null")
    check(docWithProfile.profile?.weightKg.value == 74.5, "profile weight")
    check(docWithProfile.profile?.maximumHeartRateBPM.value == 188 && docWithProfile.profile?.maximumHeartRateBPM.source == "measured", "profile max HR & source")
    check(docWithProfile.profile?.heartRateZoneConfig.method == "karvonen", "profile zone method")
    check(docWithProfile.profile?.fitnessGoals?.dailyDistanceMilestonesKm == [10, 20, 35], "profile distance milestones")

    // 24f. Empty workout history
    let emptyDoc = try AnalyticsDocumentBuilder.build(
        rides: [],
        request: req30d,
        profileInput: profileInput,
        loadTrack: { _ in nil }
    )
    check(emptyDoc.workouts.isEmpty && emptyDoc.aggregates?.overall == nil && emptyDoc.aggregates?.daily.isEmpty == true, "empty workout history produces valid empty document")
    let emptyCSVs = AnalyticsCSVSerializer.generateDatasets(from: emptyDoc, sections: req30d.sections)
    check(emptyCSVs.count == 7, "empty export still produces 7 CSV headers")

    // 24g. CSV datasets & ZIP archive generation (including optional FIT files)
    let csvDatasets = AnalyticsCSVSerializer.generateDatasets(from: doc30, sections: req30d.sections)
    let csvNames = Set(csvDatasets.map(\.filename))
    for requiredCSV in ["workouts.csv", "telemetry.csv", "heart_rate.csv", "cardiovascular_analytics.csv", "heart_rate_zones.csv", "daily_summary.csv", "weekly_summary.csv"] {
        check(csvNames.contains(requiredCSV), "CSV bundle contains \(requiredCSV)")
    }
    let workoutsCSV = csvDatasets.first { $0.filename == "workouts.csv" }!.content
    check(workoutsCSV.contains(rideA.id.uuidString) && workoutsCSV.contains(rideB.id.uuidString), "workouts.csv contains consistent workout IDs")

    var zipReq = req30d
    zipReq.format = .zip
    zipReq.sections.includeOriginalFITFiles = true
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("indoorride-analytics-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let zipURL = tempDir.appendingPathComponent("test-export.zip")
    let zipResult = try AnalyticsExportService.export(
        rides: allRides,
        request: zipReq,
        profileInput: profileInput,
        destinationURL: zipURL,
        loadTrack: { tracksMap[$0] }
    )
    check(zipResult.writtenFileNames.contains("manifest.json"), "ZIP contains manifest.json")
    check(zipResult.writtenFileNames.contains("analytics.json"), "ZIP contains analytics.json")
    check(zipResult.writtenFileNames.contains("README.md"), "ZIP contains README.md")
    check(zipResult.writtenFileNames.contains("workouts.csv"), "ZIP contains workouts.csv")
    check(zipResult.writtenFileNames.contains { $0.hasPrefix("fit/") && $0.hasSuffix(".fit") }, "ZIP contains optional FIT files")
    let zipBytes = try Data(contentsOf: zipURL)
    check(zipBytes.count > 100 && zipBytes[0] == 0x50 && zipBytes[1] == 0x4B && zipBytes[2] == 0x03 && zipBytes[3] == 0x04, "ZIP has valid PK magic header")

    // Verify ZIP archive integrity with macOS /usr/bin/unzip -t
    let unzipProcess = Process()
    unzipProcess.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
    unzipProcess.arguments = ["-t", "-q", zipURL.path]
    try unzipProcess.run()
    unzipProcess.waitUntilExit()
    check(unzipProcess.terminationStatus == 0, "macOS unzip -t validates ZIP archive integrity")

    // 24h. CSV folder export on disk
    var csvReq = req30d
    csvReq.format = .csv
    let csvFolderURL = tempDir.appendingPathComponent("csv-bundle")
    let csvResult = try AnalyticsExportService.export(
        rides: allRides,
        request: csvReq,
        profileInput: profileInput,
        destinationURL: csvFolderURL,
        loadTrack: { tracksMap[$0] }
    )
    check(csvResult.writtenFileNames.count >= 7, "CSV folder export writes all datasets")
    check(FileManager.default.fileExists(atPath: csvFolderURL.appendingPathComponent("workouts.csv").path), "workouts.csv exists on disk")

    // 24i. Large telemetry export (5,000 points)
    let largeRide = Ride(
        id: UUID(),
        date: rideBDate,
        endDate: rideBDate.addingTimeInterval(10000),
        device: "LargeTrainer",
        meters: 50000,
        seconds: 10000,
        averagePower: 140,
        calories: 1400,
        hasTrack: true
    )
    let largePoints: [RideTrackPoint] = (0..<5000).map { idx in
        RideTrackPoint(t: idx * 2, power: 130 + (idx % 25), speed: 25.0, cadence: 80.0, resistance: 6, heartRate: 135 + (idx % 10), meters: idx * 10, heartRateIsInterpolated: idx % 3 == 0)
    }
    let largeTrack = RideTrack(rideID: largeRide.id, points: largePoints)
    let largeZipURL = tempDir.appendingPathComponent("large-export.zip")
    var largeReq = AnalyticsExportRequest(scope: .allWorkouts, format: .zip, appVersion: "0.2.0", timeZone: warsawTZ, referenceDate: refDate)
    largeReq.sections.includeOriginalFITFiles = false
    let largeResult = try AnalyticsExportService.export(
        rides: [largeRide],
        request: largeReq,
        profileInput: profileInput,
        destinationURL: largeZipURL,
        loadTrack: { $0 == largeRide.id ? largeTrack : nil }
    )
    let largeZipSize = (try Data(contentsOf: largeZipURL)).count
    check(largeResult.workoutCount == 1 && largeZipSize > 1000 && largeZipSize < 500_000, "large 5000-point telemetry export compresses cleanly (\(largeZipSize) bytes)")
}

print("PASS: FTMS parser, split-packet merging, control point, telemetry sanitizer, workout clock/accumulator/recorder, heart rate merger, quality, zones, cardiovascular analytics, enrichment, progress comparisons, FIT/TCX/Analytics export, calendar, streak, persistence, and formatters.")
