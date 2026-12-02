import Foundation

enum TCXExporter {
    static func export(ride: Ride, points: [RideTrackPoint]) -> String {
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]
        isoFormatter.timeZone = TimeZone(secondsFromGMT: 0)

        let startISO = isoFormatter.string(from: ride.date)
        let effectivePoints = resolvedTrackPoints(ride: ride, points: points)
        let maxSpeedMps = max(0, (ride.peakSpeed ?? 0) / 3.6)
        let calories = max(0, ride.calories ?? 0)
        let avgCadence = ride.averageCadence.map { min(254, max(0, Int($0.rounded()))) }

        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <TrainingCenterDatabase
          xsi:schemaLocation="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2 http://www.garmin.com/xmlschemas/TrainingCenterDatabasev2.xsd"
          xmlns:ns3="http://www.garmin.com/xmlschemas/ActivityExtension/v2"
          xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2"
          xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
          <Activities>
            <Activity Sport="Biking">
              <Id>\(startISO)</Id>
              <Lap StartTime="\(startISO)">
                <TotalTimeSeconds>\(Double(max(1, ride.seconds)))</TotalTimeSeconds>
                <DistanceMeters>\(String(format: "%.1f", Double(max(0, ride.meters))))</DistanceMeters>
                <MaximumSpeed>\(String(format: "%.3f", maxSpeedMps))</MaximumSpeed>
                <Calories>\(calories)</Calories>
                <Intensity>Active</Intensity>
        """

        if let avgCadence, avgCadence > 0 {
            xml += "\n        <Cadence>\(avgCadence)</Cadence>"
        }

        xml += """

                <TriggerMethod>Manual</TriggerMethod>
                <Track>
        """

        for point in effectivePoints {
            let timestamp = isoFormatter.string(from: ride.date.addingTimeInterval(TimeInterval(point.t)))
            xml += "\n          <Trackpoint>"
            xml += "\n            <Time>\(timestamp)</Time>"
            xml += "\n            <DistanceMeters>\(String(format: "%.1f", Double(max(0, point.meters))))</DistanceMeters>"

            if let hr = point.heartRate, hr > 0 {
                xml += "\n            <HeartRateBpm><Value>\(min(254, hr))</Value></HeartRateBpm>"
            }

            if let cadence = point.cadence, cadence >= 0 {
                let rpm = min(254, max(0, Int(cadence.rounded())))
                xml += "\n            <Cadence>\(rpm)</Cadence>"
            }

            let speedMps = point.speed.map { max(0, $0 / 3.6) }
            let watts = point.power.map { max(0, $0) }
            if speedMps != nil || watts != nil {
                xml += "\n            <Extensions>"
                xml += "\n              <ns3:TPX>"
                if let speedMps {
                    xml += "\n                <ns3:Speed>\(String(format: "%.3f", speedMps))</ns3:Speed>"
                }
                if let watts {
                    xml += "\n                <ns3:Watts>\(watts)</ns3:Watts>"
                }
                xml += "\n              </ns3:TPX>"
                xml += "\n            </Extensions>"
            }

            xml += "\n          </Trackpoint>"
        }

        let safeDevice = escapeXML(ride.device)
        xml += """

                </Track>
              </Lap>
              <Creator xsi:type="Device_t">
                <Name>Indoor Ride (\(safeDevice))</Name>
              </Creator>
            </Activity>
          </Activities>
        </TrainingCenterDatabase>
        """

        return xml + "\n"
    }

    private static func resolvedTrackPoints(ride: Ride, points: [RideTrackPoint]) -> [RideTrackPoint] {
        if points.count >= 2 {
            return points
        }
        // Synthesize minimal start/end trackpoints for older rides without saved time-series.
        let duration = max(1, ride.seconds)
        let avgSpeed = ride.averageSpeedKmh
        let avgPower = ride.averagePower
        let avgCadence = ride.averageCadence
        return [
            RideTrackPoint(t: 0, power: avgPower, speed: avgSpeed, cadence: avgCadence, resistance: nil, heartRate: nil, meters: 0),
            RideTrackPoint(t: duration, power: avgPower, speed: avgSpeed, cadence: avgCadence, resistance: nil, heartRate: nil, meters: max(0, ride.meters))
        ]
    }

    private static func escapeXML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
