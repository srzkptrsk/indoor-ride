import CoreBluetooth

enum FTMSUUID {
    static let service = CBUUID(string: "1826")
    static let indoorBikeData = CBUUID(string: "2AD2")
    static let controlPoint = CBUUID(string: "2AD9")
    static let feature = CBUUID(string: "2ACC")
    static let status = CBUUID(string: "2ADA")
    static let trainingStatus = CBUUID(string: "2AD3")
    static let resistanceRange = CBUUID(string: "2AD6")
    static let powerRange = CBUUID(string: "2AD8")

    static let optionalNotificationCharacteristics: Set<CBUUID> = [
        status,
        trainingStatus
    ]

    static let initializationReadCharacteristics: Set<CBUUID> = [
        feature,
        resistanceRange,
        powerRange
    ]
}
