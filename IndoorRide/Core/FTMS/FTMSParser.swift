import Foundation

enum FTMSControlOpCode: UInt8, Sendable {
    case requestControl = 0x00
    case reset = 0x01
    case startOrResume = 0x07
    case stopOrPause = 0x08
    case responseCode = 0x80

    var displayName: String {
        switch self {
        case .requestControl: "Request Control"
        case .reset: "Reset"
        case .startOrResume: "Start/Resume"
        case .stopOrPause: "Stop/Pause"
        case .responseCode: "Response"
        }
    }
}

enum FTMSStopParameter: UInt8, Sendable {
    case stop = 0x01
    case pause = 0x02
}

enum FTMSResultCode: UInt8, Equatable, Sendable {
    case success = 0x01
    case opCodeNotSupported = 0x02
    case invalidParameter = 0x03
    case operationFailed = 0x04
    case controlNotPermitted = 0x05

    var hexString: String {
        String(format: "%02X", rawValue)
    }

    var description: String {
        switch self {
        case .success: "Success"
        case .opCodeNotSupported: "Op code not supported"
        case .invalidParameter: "Invalid parameter"
        case .operationFailed: "Operation failed"
        case .controlNotPermitted: "Control not permitted"
        }
    }
}

struct FTMSControlResponse: Equatable, Sendable {
    let requestOpCode: UInt8
    let rawResultCode: UInt8

    var resultCode: FTMSResultCode? {
        FTMSResultCode(rawValue: rawResultCode)
    }

    var isSuccess: Bool {
        rawResultCode == FTMSResultCode.success.rawValue
    }

    var resultHex: String {
        String(format: "%02X", rawResultCode)
    }
}

enum FTMSParser {
    enum ParseError: Error, Equatable {
        case truncated
    }

    private struct Reader {
        let bytes: [UInt8]
        var index = 0

        mutating func unsigned(_ count: Int) throws -> Int {
            guard index + count <= bytes.count else { throw ParseError.truncated }
            var result = 0
            for n in 0..<count {
                result |= Int(bytes[index + n]) << (8 * n)
            }
            index += count
            return result
        }

        mutating func signed16() throws -> Int {
            Int(Int16(bitPattern: UInt16(try unsigned(2))))
        }
    }

    static func parse(_ data: Data) throws -> BikeData {
        var reader = Reader(bytes: Array(data))
        let flags = try reader.unsigned(2)

        func has(_ bit: Int) -> Bool {
            flags & (1 << bit) != 0
        }

        var metrics = BikeData()
        // Bit zero is inverted: speed is absent when More Data is set.
        if !has(0) { metrics.speed = Double(try reader.unsigned(2)) / 100 }
        if has(1) { metrics.averageSpeed = Double(try reader.unsigned(2)) / 100 }
        if has(2) { metrics.cadence = Double(try reader.unsigned(2)) / 2 }
        if has(3) { metrics.averageCadence = Double(try reader.unsigned(2)) / 2 }
        if has(4) { metrics.distanceMeters = try reader.unsigned(3) }
        if has(5) { metrics.resistance = try reader.signed16() }
        if has(6) { metrics.power = try reader.signed16() }
        if has(7) { metrics.averagePower = try reader.signed16() }
        if has(8) {
            metrics.calories = try reader.unsigned(2)
            metrics.caloriesPerHour = try reader.unsigned(2)
            metrics.caloriesPerMinute = try reader.unsigned(1)
        }
        if has(9) { metrics.heartRate = try reader.unsigned(1) }
        if has(10) { metrics.metabolicEquivalent = Double(try reader.unsigned(1)) / 10 }
        if has(11) { metrics.elapsedSeconds = try reader.unsigned(2) }
        if has(12) { metrics.remainingSeconds = try reader.unsigned(2) }
        // Some devices append reserved bytes. Ignore them without overreading.
        return metrics
    }

    static func parseControlResponse(_ data: Data) -> FTMSControlResponse? {
        let bytes = Array(data)
        guard bytes.count >= 3, bytes[0] == FTMSControlOpCode.responseCode.rawValue else {
            return nil
        }
        return FTMSControlResponse(requestOpCode: bytes[1], rawResultCode: bytes[2])
    }

    static func formatHex(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    static func formatHex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}
