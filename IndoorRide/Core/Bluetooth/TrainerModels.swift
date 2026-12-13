import Foundation

struct NearbyBike: Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
    let rssi: Int
    let isRemembered: Bool
}

enum BluetoothHardwareState: Equatable, Sendable {
    case unknown
    case poweredOn
    case poweredOff
    case unauthorized
    case unsupported
    case unavailable

    var isReady: Bool {
        self == .poweredOn
    }

    var statusMessage: String {
        switch self {
        case .unknown:
            "Waiting for Bluetooth…"
        case .poweredOn:
            "Bluetooth ready."
        case .poweredOff:
            "Turn on Bluetooth to find your trainer."
        case .unauthorized:
            "Allow Bluetooth in System Settings → Privacy & Security → Bluetooth."
        case .unsupported:
            "Bluetooth LE is not supported on this Mac."
        case .unavailable:
            "Bluetooth unavailable."
        }
    }
}

enum TrainerConnectionState: Equatable, Sendable {
    case disconnected
    case connecting(deviceName: String)
    case discovering(deviceName: String)
    case connected(deviceName: String)

    var isConnected: Bool {
        switch self {
        case .discovering, .connected:
            true
        case .disconnected, .connecting:
            false
        }
    }

    var isActiveConnection: Bool {
        self != .disconnected
    }

    var deviceName: String {
        switch self {
        case .disconnected:
            "Not connected"
        case .connecting(let name), .discovering(let name), .connected(let name):
            name
        }
    }
}

struct TrainerCapabilities: Equatable, Sendable {
    var dataReady = false
    var controlReady = false
    var initializationComplete = false

    var isTelemetryReady: Bool {
        dataReady && initializationComplete
    }

    var isControlCapable: Bool {
        isTelemetryReady && controlReady
    }
}

struct TelemetryPacket: Equatable, Sendable {
    let data: BikeData
    let rawHex: String
    let receivedAt: Date
    var confirmedPeakPower: Int? = nil
    var wasGlitchFiltered: Bool = false
}
