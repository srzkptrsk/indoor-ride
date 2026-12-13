import Foundation
import CoreBluetooth
import Observation

@MainActor
@Observable
final class BluetoothTrainerService: TrainerServiceProtocol {
    private static let rememberedBikeDefaultsKey = "rememberedBike"
    private static let scanTimeoutSeconds: TimeInterval = 15
    private static let staleThresholdSeconds: TimeInterval = 5

    private let log: DiagnosticLog
    private let defaults: UserDefaults

    @ObservationIgnored private var delegateProxy: BLEDelegateProxy!
    @ObservationIgnored private var central: CBCentralManager!
    @ObservationIgnored private var controlPoint: FTMSControlPoint!
    @ObservationIgnored private var discoveredPeripherals: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var activePeripheral: CBPeripheral?
    @ObservationIgnored private var controlCharacteristic: CBCharacteristic?
    @ObservationIgnored private var pendingInitReads: Set<CBUUID> = []
    @ObservationIgnored private var scanTimeoutItem: DispatchWorkItem?
    @ObservationIgnored private var stalenessTimer: Timer?
    @ObservationIgnored private var wantsRemembered = true
    @ObservationIgnored private var isIntentionalDisconnect = false
    @ObservationIgnored private var telemetrySanitizer = TelemetrySanitizer()
    @ObservationIgnored private var lastGlitchLogDate: Date = .distantPast

    private(set) var bluetoothState: BluetoothHardwareState = .unknown
    private(set) var connectionState: TrainerConnectionState = .disconnected
    private(set) var capabilities = TrainerCapabilities()
    private(set) var isScanning = false
    private(set) var isControlBusy = false
    private(set) var discoveredBikes: [NearbyBike] = []
    private(set) var rememberedBikeID: UUID?

    private(set) var statusMessage = "Waiting for Bluetooth…"
    private(set) var statusUpdatedAt = Date()

    private(set) var metrics = BikeData()
    private(set) var latestMachineDistance: Int?
    private(set) var packetCount = 0
    private(set) var lastPacketHex = "—"
    private(set) var lastPacketDate: Date?
    private(set) var isTelemetryStale = true

    @ObservationIgnored var onTelemetryPacket: ((TelemetryPacket) -> Void)?
    @ObservationIgnored var onControlEvent: ((FTMSControlPoint.Event) -> Void)?
    @ObservationIgnored var onDisconnected: ((String) -> Void)?

    init(log: DiagnosticLog, defaults: UserDefaults = .standard) {
        self.log = log
        self.defaults = defaults
        self.rememberedBikeID = defaults.string(forKey: Self.rememberedBikeDefaultsKey).flatMap(UUID.init)

        self.controlPoint = FTMSControlPoint(
            writeCommand: { [weak self] bytes in
                self?.writeToControlPoint(bytes) ?? false
            },
            logTX: { [weak self] text in
                self?.log.append(.tx, text)
            },
            logRX: { [weak self] text in
                self?.log.append(.rx, text)
            },
            onEvent: { [weak self] event in
                self?.handleControlEvent(event)
            }
        )

        self.delegateProxy = BLEDelegateProxy(owner: self)
        self.central = CBCentralManager(delegate: delegateProxy, queue: .main)
        self.stalenessTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshStaleness()
            }
        }
    }

    deinit {
        stalenessTimer?.invalidate()
        scanTimeoutItem?.cancel()
    }

    // MARK: - Public Actions

    func scan() {
        guard bluetoothState.isReady, activePeripheral == nil else { return }
        discoveredBikes = []
        discoveredPeripherals = [:]
        isScanning = true
        setStatus("Looking for FTMS trainers…")
        log.append(.ble, "Scanning for FTMS service (1826)")

        central.scanForPeripherals(
            withServices: [FTMSUUID.service],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )

        scanTimeoutItem?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.isScanning else { return }
            self.stopScan()
            let message = self.discoveredBikes.isEmpty
                ? "No trainers found. Wake your bike and scan again."
                : "Choose your trainer."
            self.setStatus(message)
        }
        scanTimeoutItem = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.scanTimeoutSeconds, execute: timeout)
    }

    func stopScan() {
        central.stopScan()
        isScanning = false
        scanTimeoutItem?.cancel()
        scanTimeoutItem = nil
    }

    func connect(to bike: NearbyBike) {
        guard activePeripheral == nil, let peripheral = discoveredPeripherals[bike.id] else { return }
        stopScan()
        wantsRemembered = false
        isIntentionalDisconnect = false
        activePeripheral = peripheral
        peripheral.delegate = delegateProxy
        connectionState = .connecting(deviceName: bike.name)
        setStatus("Connecting to \(bike.name)…")
        log.append(.ble, "Connecting to \(bike.name)")
        central.connect(peripheral)
    }

    func disconnect() {
        guard let peripheral = activePeripheral else { return }
        isIntentionalDisconnect = true
        onDisconnected?("Disconnected. Scan to reconnect.")
        controlPoint.cancel()
        syncControlBusy()
        central.cancelPeripheralConnection(peripheral)
    }

    func forgetRememberedBike() {
        defaults.removeObject(forKey: Self.rememberedBikeDefaultsKey)
        rememberedBikeID = nil
        wantsRemembered = false
        rebuildDiscoveredBikesList()
        log.append(.ble, "Cleared remembered trainer")
    }

    func sendStartCommand() {
        guard capabilities.isControlCapable else {
            setStatus("Control Point unavailable.")
            return
        }
        controlPoint.requestStart()
        syncControlBusy()
    }

    func sendFreshStartCommand() {
        guard capabilities.isControlCapable else {
            setStatus("Control Point unavailable.")
            return
        }
        controlPoint.requestFreshStart()
        syncControlBusy()
    }

    func sendStopCommand() {
        guard capabilities.isControlCapable else {
            setStatus("Control Point unavailable.")
            return
        }
        controlPoint.requestStop()
        syncControlBusy()
    }

    // MARK: - Internal BLE Delegate Handlers

    fileprivate func handleCentralStateUpdate(_ state: CBManagerState) {
        let mapped: BluetoothHardwareState = switch state {
        case .poweredOn: .poweredOn
        case .poweredOff: .poweredOff
        case .unauthorized: .unauthorized
        case .unsupported: .unsupported
        case .unknown, .resetting: .unknown
        @unknown default: .unavailable
        }

        bluetoothState = mapped

        if mapped.isReady {
            if activePeripheral == nil {
                scan()
            }
        } else {
            let wasConnected = connectionState.isConnected
            resetConnectionState(reason: mapped.statusMessage, notifyUnexpectedDisconnect: wasConnected)
            isScanning = false
            scanTimeoutItem?.cancel()
            log.append(.error, "Bluetooth state changed: \(mapped.statusMessage)")
        }
    }

    fileprivate func handleDiscovered(peripheral: CBPeripheral, advertisementData: [String: Any], rssi: Int) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String
            ?? peripheral.name
            ?? "FTMS trainer"
        let id = peripheral.identifier
        let bike = NearbyBike(
            id: id,
            name: name,
            rssi: rssi,
            isRemembered: rememberedBikeID == id
        )

        discoveredPeripherals[id] = peripheral
        if let index = discoveredBikes.firstIndex(where: { $0.id == id }) {
            discoveredBikes[index] = bike
        } else {
            discoveredBikes.append(bike)
        }
        sortDiscoveredBikes()

        if wantsRemembered, rememberedBikeID == id {
            connect(to: bike)
        }
    }

    fileprivate func handleConnected(peripheral: CBPeripheral) {
        guard activePeripheral === peripheral else { return }
        let name = connectionState.deviceName
        connectionState = .discovering(deviceName: name)
        capabilities = TrainerCapabilities()
        metrics = BikeData()
        telemetrySanitizer.reset()
        packetCount = 0
        lastPacketHex = "—"
        lastPacketDate = nil
        latestMachineDistance = nil
        isTelemetryStale = true
        pendingInitReads = []

        setStatus("Discovering FTMS services…")
        log.append(.ble, "Connected to \(name)")
        peripheral.discoverServices([FTMSUUID.service])
    }

    fileprivate func handleFailedToConnect(peripheral: CBPeripheral, error: Error?) {
        guard activePeripheral === peripheral else { return }
        let reason = "Connection failed: \(error?.localizedDescription ?? "unknown error")"
        resetConnectionState(reason: reason, notifyUnexpectedDisconnect: false)
    }

    fileprivate func handleDisconnected(peripheral: CBPeripheral, error: Error?) {
        guard activePeripheral === peripheral else { return }
        let wasIntentional = isIntentionalDisconnect
        isIntentionalDisconnect = false
        let reason = error.map { "Disconnected: \($0.localizedDescription)" }
            ?? "Disconnected. Scan to reconnect."
        resetConnectionState(reason: reason, notifyUnexpectedDisconnect: !wasIntentional)
    }

    fileprivate func handleDiscoveredServices(peripheral: CBPeripheral, error: Error?) {
        guard activePeripheral === peripheral else { return }
        guard error == nil,
              let service = peripheral.services?.first(where: { $0.uuid == FTMSUUID.service })
        else {
            setStatus("FTMS service not found.")
            log.append(.error, "FTMS service (1826) not found")
            return
        }
        peripheral.discoverCharacteristics(nil, for: service)
    }

    fileprivate func handleDiscoveredCharacteristics(peripheral: CBPeripheral, service: CBService, error: Error?) {
        guard activePeripheral === peripheral else { return }
        guard error == nil, let characteristics = service.characteristics else {
            setStatus("Characteristic discovery failed.")
            log.append(.error, "Characteristic discovery failed: \(error?.localizedDescription ?? "unknown")")
            return
        }

        guard let dataChar = characteristics.first(where: { $0.uuid == FTMSUUID.indoorBikeData }),
              dataChar.properties.contains(.notify) || dataChar.properties.contains(.indicate)
        else {
            setStatus("This FTMS device does not expose Indoor Bike Data notifications.")
            log.append(.error, "Missing Indoor Bike Data (2AD2) notify/indicate characteristic")
            return
        }

        controlCharacteristic = characteristics.first {
            $0.uuid == FTMSUUID.controlPoint
                && $0.properties.contains(.write)
                && $0.properties.contains(.indicate)
        }

        peripheral.setNotifyValue(true, for: dataChar)
        if let controlCharacteristic {
            peripheral.setNotifyValue(true, for: controlCharacteristic)
        }

        for characteristic in characteristics {
            if FTMSUUID.optionalNotificationCharacteristics.contains(characteristic.uuid),
               characteristic.properties.contains(.notify) || characteristic.properties.contains(.indicate)
            {
                peripheral.setNotifyValue(true, for: characteristic)
            }
            if FTMSUUID.initializationReadCharacteristics.contains(characteristic.uuid),
               characteristic.properties.contains(.read)
            {
                pendingInitReads.insert(characteristic.uuid)
                peripheral.readValue(for: characteristic)
            }
        }

        capabilities.initializationComplete = pendingInitReads.isEmpty
        evaluateReadiness()
    }

    fileprivate func handleUpdatedNotificationState(
        peripheral: CBPeripheral,
        characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard activePeripheral === peripheral else { return }
        let suffix = error.map { " (\($0.localizedDescription))" } ?? ""
        log.append(.ble, "\(characteristic.uuid): notifications \(characteristic.isNotifying ? "on" : "off")\(suffix)")

        if characteristic.uuid == FTMSUUID.indoorBikeData {
            capabilities.dataReady = characteristic.isNotifying && error == nil
        } else if characteristic.uuid == FTMSUUID.controlPoint {
            capabilities.controlReady = characteristic.isNotifying && error == nil
        }

        evaluateReadiness()
    }

    fileprivate func handleWriteValue(peripheral: CBPeripheral, characteristic: CBCharacteristic, error: Error?) {
        guard activePeripheral === peripheral,
              characteristic.uuid == FTMSUUID.controlPoint,
              let error
        else {
            return
        }
        controlPoint.handleWriteError(error.localizedDescription)
        syncControlBusy()
    }

    fileprivate func handleUpdatedValue(peripheral: CBPeripheral, characteristic: CBCharacteristic, error: Error?) {
        guard activePeripheral === peripheral else { return }
        let id = characteristic.uuid

        if pendingInitReads.remove(id) != nil {
            let detail = error?.localizedDescription
                ?? characteristic.value.map(FTMSParser.formatHex)
                ?? ""
            log.append(.ble, "Read \(id): \(detail)")
            capabilities.initializationComplete = pendingInitReads.isEmpty
            evaluateReadiness()
            return
        }

        guard error == nil, let data = characteristic.value else { return }

        if id == FTMSUUID.controlPoint {
            controlPoint.handleResponse(data)
            syncControlBusy()
        } else if id == FTMSUUID.indoorBikeData {
            handleTelemetryData(data)
        } else {
            log.append(.telemetry, "\(id): \(FTMSParser.formatHex(data))")
        }
    }

    // MARK: - Private Helpers

    private func writeToControlPoint(_ bytes: [UInt8]) -> Bool {
        guard let peripheral = activePeripheral,
              let characteristic = controlCharacteristic,
              capabilities.controlReady
        else {
            return false
        }
        peripheral.writeValue(Data(bytes), for: characteristic, type: .withResponse)
        return true
    }

    private func handleControlEvent(_ event: FTMSControlPoint.Event) {
        syncControlBusy()
        switch event {
        case .trainerReset:
            latestMachineDistance = 0
        case .failed(let message):
            setStatus(message)
            log.append(.error, message)
        case .timedOut:
            let message = "FTMS command timed out. Try Passive mode or reconnect."
            setStatus(message)
            log.append(.error, message)
        case .workoutStarted, .workoutStopped:
            break
        }
        onControlEvent?(event)
    }

    private func handleTelemetryData(_ data: Data) {
        do {
            let parsed = try FTMSParser.parse(data)
            let now = Date()
            let hex = FTMSParser.formatHex(data)
            let sanitized = telemetrySanitizer.sanitize(parsed, at: now)

            if sanitized.resistanceGlitchDetected || sanitized.powerSpikeDetected {
                if now.timeIntervalSince(lastGlitchLogDate) >= 2.0 {
                    lastGlitchLogDate = now
                    let rawRes = parsed.resistance.map(String.init) ?? "—"
                    let cleanRes = sanitized.data.resistance.map(String.init) ?? "—"
                    let rawPwr = parsed.power.map(String.init) ?? "—"
                    let cleanPwr = sanitized.data.power.map(String.init) ?? "—"
                    log.append(.telemetry, "Filtered sensor glitch (res \(rawRes)→\(cleanRes), pwr \(rawPwr)→\(cleanPwr) W)")
                }
            }

            packetCount += 1
            lastPacketDate = now
            lastPacketHex = hex
            isTelemetryStale = false

            metrics = metrics.merging(sanitized.data)
            if let distance = sanitized.data.distanceMeters {
                latestMachineDistance = distance
            }

            onTelemetryPacket?(
                TelemetryPacket(
                    data: sanitized.data,
                    rawHex: hex,
                    receivedAt: now,
                    confirmedPeakPower: sanitized.confirmedPeakPower,
                    wasGlitchFiltered: sanitized.resistanceGlitchDetected || sanitized.powerSpikeDetected
                )
            )
        } catch {
            log.append(.error, "Invalid FTMS packet (\(data.count) bytes)")
        }
    }

    private func evaluateReadiness() {
        guard capabilities.isTelemetryReady else { return }
        if case .discovering(let name) = connectionState {
            connectionState = .connected(deviceName: name)
            if let id = activePeripheral?.identifier {
                defaults.set(id.uuidString, forKey: Self.rememberedBikeDefaultsKey)
                rememberedBikeID = id
            }
            if !isControlBusy {
                let message = capabilities.controlReady
                    ? "Ready. Start a workout or pedal in passive mode."
                    : "Telemetry ready. Use passive mode if control is unavailable."
                setStatus(message)
            }
        }
    }

    private func resetConnectionState(reason: String, notifyUnexpectedDisconnect: Bool) {
        if notifyUnexpectedDisconnect {
            onDisconnected?(reason)
        }
        controlPoint.cancel()
        syncControlBusy()
        activePeripheral = nil
        controlCharacteristic = nil
        pendingInitReads = []
        capabilities = TrainerCapabilities()
        connectionState = .disconnected
        metrics = BikeData()
        telemetrySanitizer.reset()
        latestMachineDistance = nil
        lastPacketDate = nil
        lastPacketHex = "—"
        isTelemetryStale = true
        setStatus(reason)
        log.append(.ble, reason)
    }

    private func refreshStaleness() {
        let stale = lastPacketDate.map { Date().timeIntervalSince($0) > Self.staleThresholdSeconds } ?? true
        if isTelemetryStale != stale {
            isTelemetryStale = stale
        }
    }

    private func syncControlBusy() {
        isControlBusy = controlPoint.isBusy
    }

    private func setStatus(_ message: String) {
        statusMessage = message
        statusUpdatedAt = Date()
    }

    private func rebuildDiscoveredBikesList() {
        discoveredBikes = discoveredBikes.map {
            NearbyBike(id: $0.id, name: $0.name, rssi: $0.rssi, isRemembered: rememberedBikeID == $0.id)
        }
        sortDiscoveredBikes()
    }

    private func sortDiscoveredBikes() {
        discoveredBikes.sort { lhs, rhs in
            if lhs.isRemembered != rhs.isRemembered {
                return lhs.isRemembered
            }
            let leftSignal = lhs.rssi < 0 ? lhs.rssi : -200
            let rightSignal = rhs.rssi < 0 ? rhs.rssi : -200
            if leftSignal != rightSignal {
                return leftSignal > rightSignal
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
}

private final class BLEDelegateProxy: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private weak var owner: BluetoothTrainerService?

    init(owner: BluetoothTrainerService) {
        self.owner = owner
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            owner?.handleCentralStateUpdate(central.state)
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        MainActor.assumeIsolated {
            owner?.handleDiscovered(peripheral: peripheral, advertisementData: advertisementData, rssi: RSSI.intValue)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            owner?.handleConnected(peripheral: peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            owner?.handleFailedToConnect(peripheral: peripheral, error: error)
        }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            owner?.handleDisconnected(peripheral: peripheral, error: error)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            owner?.handleDiscoveredServices(peripheral: peripheral, error: error)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            owner?.handleDiscoveredCharacteristics(peripheral: peripheral, service: service, error: error)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            owner?.handleUpdatedNotificationState(peripheral: peripheral, characteristic: characteristic, error: error)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            owner?.handleWriteValue(peripheral: peripheral, characteristic: characteristic, error: error)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            owner?.handleUpdatedValue(peripheral: peripheral, characteristic: characteristic, error: error)
        }
    }
}
