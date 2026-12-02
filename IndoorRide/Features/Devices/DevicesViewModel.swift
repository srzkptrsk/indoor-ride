import Foundation
import Observation

@MainActor
@Observable
final class DevicesViewModel {
    private let trainer: any TrainerServiceProtocol

    init(trainer: any TrainerServiceProtocol) {
        self.trainer = trainer
    }

    var bluetoothState: BluetoothHardwareState {
        trainer.bluetoothState
    }

    var connectionState: TrainerConnectionState {
        trainer.connectionState
    }

    var capabilities: TrainerCapabilities {
        trainer.capabilities
    }

    var isScanning: Bool {
        trainer.isScanning
    }

    var isControlBusy: Bool {
        trainer.isControlBusy
    }

    var bikes: [NearbyBike] {
        trainer.discoveredBikes
    }

    var hasRememberedBike: Bool {
        trainer.rememberedBikeID != nil
    }

    var statusMessage: String {
        trainer.statusMessage
    }

    func toggleScan() {
        if trainer.isScanning {
            trainer.stopScan()
        } else {
            trainer.scan()
        }
    }

    func connect(to bike: NearbyBike) {
        trainer.connect(to: bike)
    }

    func disconnect() {
        trainer.disconnect()
    }

    func forgetRememberedBike() {
        trainer.forgetRememberedBike()
    }
}
