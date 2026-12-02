import Foundation

@MainActor
protocol TrainerServiceProtocol: AnyObject {
    var bluetoothState: BluetoothHardwareState { get }
    var connectionState: TrainerConnectionState { get }
    var capabilities: TrainerCapabilities { get }
    var isScanning: Bool { get }
    var isControlBusy: Bool { get }
    var discoveredBikes: [NearbyBike] { get }
    var rememberedBikeID: UUID? { get }

    var statusMessage: String { get }
    var statusUpdatedAt: Date { get }

    var metrics: BikeData { get }
    var latestMachineDistance: Int? { get }
    var packetCount: Int { get }
    var lastPacketHex: String { get }
    var lastPacketDate: Date? { get }
    var isTelemetryStale: Bool { get }

    var onTelemetryPacket: ((TelemetryPacket) -> Void)? { get set }
    var onControlEvent: ((FTMSControlPoint.Event) -> Void)? { get set }
    var onDisconnected: ((String) -> Void)? { get set }

    func scan()
    func stopScan()
    func connect(to bike: NearbyBike)
    func disconnect()
    func forgetRememberedBike()

    func sendStartCommand()
    func sendFreshStartCommand()
    func sendStopCommand()
}
