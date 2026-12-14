import Foundation

struct ChartPlotPoint: Identifiable, Equatable {
    let t: Int
    let value: Double
    var id: Int { t }
}

struct ChartPlotSegment: Identifiable, Equatable {
    let id: Int
    let points: [ChartPlotPoint]
}

struct ChartGapRange: Identifiable, Equatable {
    let startT: Int
    let endT: Int
    var id: Int { startT }
}

/// Precomputed, downsampled snapshot for `RidePerformanceChart` so hover interactions
/// stay crisp while missing HR intervals render as true visual gaps.
struct ChartRenderSnapshot: Equatable {
    let series: RidePerformanceChart.Series
    let primarySegments: [ChartPlotSegment]
    let hrOverlaySegments: [ChartPlotSegment]
    let hrGapRanges: [ChartGapRange]
    let primaryDomainMax: Double
    let seriesAverage: Double?
    let hrMin: Double
    let hrMax: Double
    let isOverlayActive: Bool
    let smoothingEnabled: Bool
    let showHRZones: Bool
    let hrZones: [ResolvedHRZone]

    static func build(
        from points: [RideTrackPoint],
        series: RidePerformanceChart.Series,
        includeHROverlay: Bool,
        maxHRGapSeconds: TimeInterval,
        smoothingEnabled: Bool,
        showHRZones: Bool,
        hrZones: [ResolvedHRZone]
    ) -> ChartRenderSnapshot {
        let sortedPoints = points.sorted { $0.t < $1.t }
        let gapThreshold = max(2, Int(maxHRGapSeconds.rounded()))

        var sum = 0.0
        var positiveCount = 0
        var maxPrimary = 0.0
        var minHR = Int.max
        var maxHR = 0

        for point in sortedPoints {
            if let val = series.value(for: point) {
                if val > maxPrimary { maxPrimary = val }
                if val > 0 {
                    sum += val
                    positiveCount += 1
                }
            }
            if let hr = point.heartRate, hr > 0 {
                if hr < minHR { minHR = hr }
                if hr > maxHR { maxHR = hr }
            }
        }

        let domainMax = max(10, maxPrimary * 1.12)
        let average = positiveCount > 0 ? sum / Double(positiveCount) : nil

        let primarySegments: [ChartPlotSegment]
        if series == .heartRate {
            primarySegments = buildSegmentedSeries(
                from: sortedPoints,
                gapThresholdSeconds: gapThreshold,
                maxTotalPoints: 240
            ) { point in
                series.value(for: point)
            }
        } else {
            let rawPrimary = sortedPoints.compactMap { point in
                series.value(for: point).map { ChartPlotPoint(t: point.t, value: $0) }
            }
            let downsampled = downsample(rawPrimary, maxPoints: 240)
            primarySegments = downsampled.isEmpty ? [] : [ChartPlotSegment(id: 0, points: downsampled)]
        }

        let hrLo: Double
        let hrHi: Double
        var hrOverlaySegments: [ChartPlotSegment] = []

        if maxHR > 0 && minHR <= maxHR {
            hrLo = floor(Double(max(40, minHR - 5)) / 10.0) * 10.0
            hrHi = max(hrLo + 20, ceil(Double(maxHR + 5) / 10.0) * 10.0)
            if includeHROverlay {
                let hrSpan = max(1, hrHi - hrLo)
                hrOverlaySegments = buildSegmentedSeries(
                    from: sortedPoints,
                    gapThresholdSeconds: gapThreshold,
                    maxTotalPoints: 140
                ) { point in
                    guard let hr = point.heartRate, hr > 0 else { return nil }
                    let normalized = min(max((Double(hr) - hrLo) / hrSpan, 0), 1)
                    return normalized * domainMax
                }
            }
        } else {
            hrLo = 60
            hrHi = 180
        }

        let hrGapRanges: [ChartGapRange]
        if (includeHROverlay || series == .heartRate) && maxHR > 0 {
            hrGapRanges = computeHRGapRanges(from: sortedPoints, gapThresholdSeconds: gapThreshold)
        } else {
            hrGapRanges = []
        }

        return ChartRenderSnapshot(
            series: series,
            primarySegments: primarySegments,
            hrOverlaySegments: hrOverlaySegments,
            hrGapRanges: hrGapRanges,
            primaryDomainMax: domainMax,
            seriesAverage: average,
            hrMin: hrLo,
            hrMax: hrHi,
            isOverlayActive: includeHROverlay && !hrOverlaySegments.isEmpty,
            smoothingEnabled: smoothingEnabled,
            showHRZones: showHRZones && (series == .heartRate || (includeHROverlay && !hrOverlaySegments.isEmpty)),
            hrZones: hrZones
        )
    }

    func scaledOverlayHR(_ bpm: Int) -> Double {
        let span = max(1, hrMax - hrMin)
        let normalized = min(max((Double(bpm) - hrMin) / span, 0), 1)
        return normalized * primaryDomainMax
    }

    func chartYForHR(_ bpm: Int) -> Double {
        if series == .heartRate {
            return Double(bpm)
        }
        return scaledOverlayHR(bpm)
    }

    func bpmFromScaledY(_ y: Double) -> Int {
        let ratio = min(max(y / max(1, primaryDomainMax), 0), 1)
        return Int((hrMin + ratio * (hrMax - hrMin)).rounded())
    }

    func formattedAverage(_ value: Double) -> String {
        switch series {
        case .speed: MetricFormatter.number(value, places: 1)
        default: MetricFormatter.number(value, places: 0)
        }
    }

    private static func buildSegmentedSeries(
        from points: [RideTrackPoint],
        gapThresholdSeconds: Int,
        maxTotalPoints: Int,
        extractor: (RideTrackPoint) -> Double?
    ) -> [ChartPlotSegment] {
        var rawSegments: [[ChartPlotPoint]] = []
        var current: [ChartPlotPoint] = []
        var lastValidT: Int?

        for point in points {
            if let value = extractor(point) {
                if let prevT = lastValidT, (point.t - prevT) > gapThresholdSeconds, !current.isEmpty {
                    rawSegments.append(current)
                    current = []
                }
                current.append(ChartPlotPoint(t: point.t, value: value))
                lastValidT = point.t
            } else if !current.isEmpty {
                rawSegments.append(current)
                current = []
                lastValidT = nil
            }
        }
        if !current.isEmpty {
            rawSegments.append(current)
        }

        let totalRaw = rawSegments.reduce(0) { $0 + $1.count }
        guard totalRaw > 0 else { return [] }

        return rawSegments.enumerated().map { index, seg in
            let share = Double(seg.count) / Double(totalRaw)
            let budget = max(4, Int((Double(maxTotalPoints) * share).rounded()))
            return ChartPlotSegment(id: index, points: downsample(seg, maxPoints: budget))
        }
    }

    private static func computeHRGapRanges(
        from points: [RideTrackPoint],
        gapThresholdSeconds: Int
    ) -> [ChartGapRange] {
        guard points.count >= 2 else { return [] }
        var gaps: [ChartGapRange] = []
        var gapStart: Int?
        var lastValidT: Int?

        for point in points {
            let hasValidHR = (point.heartRate ?? 0) > 0
            if hasValidHR {
                if let start = gapStart {
                    if point.t > start {
                        gaps.append(ChartGapRange(startT: start, endT: point.t))
                    }
                    gapStart = nil
                } else if let prevT = lastValidT, (point.t - prevT) > gapThresholdSeconds {
                    gaps.append(ChartGapRange(startT: prevT, endT: point.t))
                }
                lastValidT = point.t
            } else if gapStart == nil {
                gapStart = lastValidT ?? point.t
            }
        }

        if let start = gapStart, let lastT = points.last?.t, lastT > start {
            gaps.append(ChartGapRange(startT: start, endT: lastT))
        }

        return gaps
    }

    private static func downsample(_ input: [ChartPlotPoint], maxPoints: Int) -> [ChartPlotPoint] {
        guard input.count > maxPoints, maxPoints >= 4 else { return input }
        let step = Double(input.count - 1) / Double(maxPoints - 1)
        var result: [ChartPlotPoint] = []
        result.reserveCapacity(maxPoints)
        for i in 0..<maxPoints {
            let index = min(input.count - 1, Int((Double(i) * step).rounded()))
            result.append(input[index])
        }
        return result
    }
}
