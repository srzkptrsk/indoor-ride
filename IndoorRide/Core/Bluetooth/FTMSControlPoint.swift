import Foundation

@MainActor
final class FTMSControlPoint {
    enum Event: Equatable, Sendable {
        case workoutStarted
        case workoutStopped
        case trainerReset
        case failed(String)
        case timedOut
    }

    private(set) var pendingOpCode: UInt8?
    private(set) var isBusy = false
    private var freshStart = false
    private var timeoutWorkItem: DispatchWorkItem?

    private let timeoutInterval: TimeInterval
    private let writeCommand: ([UInt8]) -> Bool
    private let logTX: (String) -> Void
    private let logRX: (String) -> Void
    private let onEvent: (Event) -> Void

    init(
        timeoutInterval: TimeInterval = 5,
        writeCommand: @escaping ([UInt8]) -> Bool,
        logTX: @escaping (String) -> Void,
        logRX: @escaping (String) -> Void,
        onEvent: @escaping (Event) -> Void
    ) {
        self.timeoutInterval = timeoutInterval
        self.writeCommand = writeCommand
        self.logTX = logTX
        self.logRX = logRX
        self.onEvent = onEvent
    }

    func requestStart() {
        freshStart = false
        send([FTMSControlOpCode.requestControl.rawValue])
    }

    func requestFreshStart() {
        freshStart = true
        send([FTMSControlOpCode.requestControl.rawValue])
    }

    func requestStop() {
        send([FTMSControlOpCode.stopOrPause.rawValue, FTMSStopParameter.stop.rawValue])
    }

    func handleWriteError(_ description: String) {
        clearPending()
        freshStart = false
        onEvent(.failed("Control write failed: \(description)"))
    }

    func handleResponse(_ data: Data) {
        logRX("RX \(FTMSParser.formatHex(data))")
        guard let response = FTMSParser.parseControlResponse(data),
              response.requestOpCode == pendingOpCode
        else {
            return
        }

        let opCode = response.requestOpCode
        clearPending()

        guard response.isSuccess else {
            freshStart = false
            let detail = response.resultCode.map { "\(response.resultHex) — \($0.description)" } ?? response.resultHex
            let hint = opCode == FTMSControlOpCode.startOrResume.rawValue
                ? "Try Start fresh (resets trainer) or Passive mode."
                : "You may save locally if needed."
            onEvent(.failed("FTMS command failed (\(detail)). \(hint)"))
            return
        }

        switch opCode {
        case FTMSControlOpCode.requestControl.rawValue:
            if freshStart {
                send([FTMSControlOpCode.stopOrPause.rawValue, FTMSStopParameter.stop.rawValue])
            } else {
                send([FTMSControlOpCode.startOrResume.rawValue])
            }

        case FTMSControlOpCode.startOrResume.rawValue:
            onEvent(.workoutStarted)

        case FTMSControlOpCode.stopOrPause.rawValue:
            if freshStart {
                send([FTMSControlOpCode.reset.rawValue])
            } else {
                onEvent(.workoutStopped)
            }

        case FTMSControlOpCode.reset.rawValue where freshStart:
            freshStart = false
            onEvent(.trainerReset)
            send([FTMSControlOpCode.requestControl.rawValue])

        default:
            break
        }
    }

    func cancel() {
        clearPending()
        freshStart = false
    }

    private func clearPending() {
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        pendingOpCode = nil
        isBusy = false
    }

    private func send(_ bytes: [UInt8]) {
        guard pendingOpCode == nil, let opCode = bytes.first else {
            onEvent(.failed("Control Point unavailable."))
            return
        }

        pendingOpCode = opCode
        isBusy = true
        logTX("TX \(FTMSParser.formatHex(bytes))")

        guard writeCommand(bytes) else {
            clearPending()
            freshStart = false
            onEvent(.failed("Control Point unavailable."))
            return
        }

        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.pendingOpCode == opCode else { return }
            self.clearPending()
            self.freshStart = false
            self.onEvent(.timedOut)
        }
        timeoutWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + timeoutInterval, execute: workItem)
    }
}
