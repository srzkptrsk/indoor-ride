import SwiftUI
import Charts

struct RidePerformanceChart: View {
    enum Series: String, CaseIterable, Identifiable {
        case power = "Power"
        case speed = "Speed"
        case cadence = "Cadence"
        case resistance = "Resistance"
        case heartRate = "HR"

        var id: String { rawValue }

        var unit: String {
            switch self {
            case .power: "W"
            case .speed: "km/h"
            case .cadence: "rpm"
            case .resistance: "lvl"
            case .heartRate: "bpm"
            }
        }

        var color: Color {
            switch self {
            case .power: AppTheme.Accent.amber
            case .speed: AppTheme.Accent.sky
            case .cadence: AppTheme.Accent.teal
            case .resistance: AppTheme.Accent.violet
            case .heartRate: AppTheme.Accent.crimson
            }
        }

        func value(for point: RideTrackPoint) -> Double? {
            switch self {
            case .power: point.power.map { Double(max(0, $0)) }
            case .speed: point.speed.map { max(0, $0) }
            case .cadence: point.cadence.map { max(0, $0) }
            case .resistance: point.resistance.map { Double(max(0, $0)) }
            case .heartRate: point.heartRate.flatMap { $0 > 0 ? Double($0) : nil }
            }
        }
    }

    let points: [RideTrackPoint]
    let hasHeartRate: Bool
    var maxHRGapSeconds: TimeInterval = HeartRateProfileConfig.defaultMaxInterpolationGapSeconds
    var hrZones: [ResolvedHRZone] = []
    @Binding var smoothingEnabled: Bool
    @Binding var showHRZones: Bool

    @State private var selectedSeries: Series = .power
    @State private var showHeartRateOverlay = true
    @State private var hoveredPoint: RideTrackPoint?
    @State private var cachedSnapshot: ChartRenderSnapshot?

    private var availableSeries: [Series] {
        hasHeartRate ? Series.allCases : Series.allCases.filter { $0 != .heartRate }
    }

    private var isOverlayActive: Bool {
        hasHeartRate && showHeartRateOverlay && selectedSeries != .heartRate
    }

    private var isHRVisible: Bool {
        hasHeartRate && (selectedSeries == .heartRate || showHeartRateOverlay)
    }

    private func rebuildSnapshot() {
        cachedSnapshot = ChartRenderSnapshot.build(
            from: points,
            series: selectedSeries,
            includeHROverlay: isOverlayActive,
            maxHRGapSeconds: maxHRGapSeconds,
            smoothingEnabled: smoothingEnabled,
            showHRZones: showHRZones,
            hrZones: hrZones
        )
    }

    var body: some View {
        let snapshot = cachedSnapshot ?? ChartRenderSnapshot.build(
            from: points,
            series: selectedSeries,
            includeHROverlay: isOverlayActive,
            maxHRGapSeconds: maxHRGapSeconds,
            smoothingEnabled: smoothingEnabled,
            showHRZones: showHRZones,
            hrZones: hrZones
        )
        SurfaceCard(cornerRadius: AppTheme.Radius.card, padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                headerRow
                inspectorStrip
                StaticPerformanceChart(
                    snapshot: snapshot,
                    hoveredPoint: $hoveredPoint,
                    allPoints: points
                )
            }
        }
        .onAppear { rebuildSnapshot() }
        .onChange(of: selectedSeries) { _, _ in rebuildSnapshot() }
        .onChange(of: showHeartRateOverlay) { _, _ in rebuildSnapshot() }
        .onChange(of: hasHeartRate) { _, _ in rebuildSnapshot() }
        .onChange(of: smoothingEnabled) { _, _ in rebuildSnapshot() }
        .onChange(of: showHRZones) { _, _ in rebuildSnapshot() }
        .onChange(of: maxHRGapSeconds) { _, _ in rebuildSnapshot() }
        .onChange(of: hrZones) { _, _ in rebuildSnapshot() }
        .onChange(of: points) { _, _ in rebuildSnapshot() }
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "chart.xyaxis.line")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(selectedSeries.color)
                Text("Performance Timeline")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            togglePill(
                title: smoothingEnabled ? "Smooth" : "Raw",
                systemImage: smoothingEnabled ? "waveform.path" : "chart.line.uptrend.xyaxis",
                isActive: smoothingEnabled,
                color: AppTheme.Accent.indigo
            ) {
                smoothingEnabled.toggle()
            }
            .help("Toggle visual curve smoothing (never alters underlying measurements or statistics)")

            if isHRVisible && !hrZones.isEmpty {
                togglePill(
                    title: "Zones",
                    systemImage: "line.3.horizontal",
                    isActive: showHRZones,
                    color: AppTheme.Accent.crimson
                ) {
                    showHRZones.toggle()
                }
                .help("Show or hide heart rate zone boundaries on the chart")
            }

            if hasHeartRate && selectedSeries != .heartRate {
                togglePill(
                    title: "HR",
                    systemImage: "heart.fill",
                    isActive: showHeartRateOverlay,
                    color: AppTheme.Accent.crimson
                ) {
                    showHeartRateOverlay.toggle()
                }
                .help("Overlay Heart Rate curve on top of \(selectedSeries.rawValue)")
            }

            Picker("Metric", selection: $selectedSeries) {
                ForEach(availableSeries) { series in
                    Text(series.rawValue).tag(series)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }

    private func togglePill(
        title: String,
        systemImage: String,
        isActive: Bool,
        color: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .bold))
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(isActive ? .white : color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                isActive ? color : color.opacity(0.12),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    @ViewBuilder
    private var inspectorStrip: some View {
        if let point = hoveredPoint {
            let dist = MetricFormatter.adaptiveDistance(meters: point.meters)
            HStack(spacing: 12) {
                Label(MetricFormatter.duration(point.t), systemImage: "clock")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()

                inspectorPill("Power", point.power.map { "\($0) W" } ?? "—", AppTheme.Accent.amber)
                inspectorPill("Speed", point.speed.map { "\(MetricFormatter.number($0, places: 1)) km/h" } ?? "—", AppTheme.Accent.sky)
                inspectorPill("Cadence", point.cadence.map { "\(MetricFormatter.number($0)) rpm" } ?? "—", AppTheme.Accent.teal)

                if hasHeartRate {
                    if let hr = point.heartRate, hr > 0 {
                        let suffix = point.heartRateIsInterpolated == true ? " bpm ·" : " bpm"
                        inspectorPill("HR", "\(hr)\(suffix)", AppTheme.Accent.crimson)
                    } else {
                        inspectorPill("HR", "No HR", .secondary)
                    }
                }

                inspectorPill("Res", point.resistance.map { "\($0) lvl" } ?? "—", AppTheme.Accent.violet)
                inspectorPill("Dist", dist.combined, AppTheme.Accent.emerald)

                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            HStack {
                Text("Hover or drag across the chart to inspect exact metrics at any second.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Spacer()
                Text("\(points.count) samples")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
            .frame(height: 26)
        }
    }

    private func inspectorPill(_ label: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text("\(label):")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
        }
    }
}

// MARK: - Static Chart + Lightweight Hover Crosshair

private struct StaticPerformanceChart: View {
    let snapshot: ChartRenderSnapshot
    @Binding var hoveredPoint: RideTrackPoint?
    let allPoints: [RideTrackPoint]

    var body: some View {
        StaticChartCanvas(snapshot: snapshot)
            .equatable()
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    ZStack(alignment: .topLeading) {
                        crosshairLayer(proxy: proxy, geometry: geometry)

                        Rectangle()
                            .fill(.clear)
                            .contentShape(Rectangle())
                            .onContinuousHover { phase in
                                switch phase {
                                case .active(let location):
                                    updateHoveredPoint(at: location, proxy: proxy, geometry: geometry)
                                case .ended:
                                    hoveredPoint = nil
                                }
                            }
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        updateHoveredPoint(at: value.location, proxy: proxy, geometry: geometry)
                                    }
                                    .onEnded { _ in
                                        hoveredPoint = nil
                                    }
                            )
                    }
                }
            }
            .frame(height: 228)
    }

    @ViewBuilder
    private func crosshairLayer(proxy: ChartProxy, geometry: GeometryProxy) -> some View {
        if let point = hoveredPoint,
           let plotFrame = proxy.plotFrame,
           let xInPlot = proxy.position(forX: point.t)
        {
            let rect = geometry[plotFrame]
            let xPos = rect.origin.x + xInPlot

            Path { path in
                path.move(to: CGPoint(x: xPos, y: rect.minY))
                path.addLine(to: CGPoint(x: xPos, y: rect.maxY))
            }
            .stroke(Color.primary.opacity(0.32), lineWidth: 1.2)

            if let val = snapshot.series.value(for: point),
               let yInPlot = proxy.position(forY: val)
            {
                Circle()
                    .fill(snapshot.series.color)
                    .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                    .frame(width: 9, height: 9)
                    .position(x: xPos, y: rect.origin.y + yInPlot)
            }

            if snapshot.isOverlayActive,
               let hr = point.heartRate, hr > 0,
               let hrYInPlot = proxy.position(forY: snapshot.scaledOverlayHR(hr))
            {
                Circle()
                    .fill(AppTheme.Accent.crimson)
                    .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                    .frame(width: 8, height: 8)
                    .position(x: xPos, y: rect.origin.y + hrYInPlot)
            }
        }
    }

    private func updateHoveredPoint(at location: CGPoint, proxy: ChartProxy, geometry: GeometryProxy) {
        guard let plotFrame = proxy.plotFrame else { return }
        let origin = geometry[plotFrame].origin
        let xPosition = location.x - origin.x
        guard xPosition >= 0, xPosition <= proxy.plotSize.width,
              let targetSecond: Int = proxy.value(atX: xPosition)
        else {
            return
        }

        let nearest = binarySearchNearest(in: allPoints, targetSecond: targetSecond)
        if hoveredPoint?.t != nearest?.t {
            hoveredPoint = nearest
        }
    }

    private func binarySearchNearest(in points: [RideTrackPoint], targetSecond: Int) -> RideTrackPoint? {
        guard !points.isEmpty else { return nil }
        var low = 0
        var high = points.count - 1
        while low < high {
            let mid = (low + high) / 2
            if points[mid].t < targetSecond {
                low = mid + 1
            } else {
                high = mid
            }
        }
        if low > 0 && abs(points[low - 1].t - targetSecond) < abs(points[low].t - targetSecond) {
            return points[low - 1]
        }
        return points[low]
    }
}

private struct StaticChartCanvas: View, Equatable {
    let snapshot: ChartRenderSnapshot

    static func == (lhs: StaticChartCanvas, rhs: StaticChartCanvas) -> Bool {
        lhs.snapshot == rhs.snapshot
    }

    private var interpolation: InterpolationMethod {
        snapshot.smoothingEnabled ? .catmullRom : .linear
    }

    var body: some View {
        Chart {
            // Subtle shading for missing HR intervals when HR is displayed.
            ForEach(snapshot.hrGapRanges) { gap in
                RectangleMark(
                    xStart: .value("Gap Start", gap.startT),
                    xEnd: .value("Gap End", gap.endT),
                    yStart: .value("Min", 0),
                    yEnd: .value("Max", snapshot.primaryDomainMax)
                )
                .foregroundStyle(AppTheme.Accent.crimson.opacity(0.055))
            }

            // Optional HR zone boundaries mapped to the HR Y-axis scale.
            if snapshot.showHRZones {
                ForEach(snapshot.hrZones) { zone in
                    let yVal = snapshot.chartYForHR(zone.lowerBPM)
                    if yVal > 0 && yVal < snapshot.primaryDomainMax {
                        RuleMark(y: .value("Zone \(zone.id)", yVal))
                            .lineStyle(StrokeStyle(lineWidth: 0.75, dash: [2, 4]))
                            .foregroundStyle(AppTheme.Accent.crimson.opacity(0.28))
                            .annotation(position: .top, alignment: .leading) {
                                Text("Z\(zone.id) \(zone.lowerBPM)")
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(AppTheme.Accent.crimson.opacity(0.65))
                                    .monospacedDigit()
                            }
                    }
                }
            }

            ForEach(snapshot.primarySegments) { segment in
                ForEach(segment.points) { point in
                    AreaMark(
                        x: .value("Time", point.t),
                        y: .value(snapshot.series.rawValue, point.value),
                        series: .value("Series", "\(snapshot.series.rawValue)-\(segment.id)")
                    )
                    .interpolationMethod(interpolation)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [
                                snapshot.series.color.opacity(0.24),
                                snapshot.series.color.opacity(0.02)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(
                        x: .value("Time", point.t),
                        y: .value(snapshot.series.rawValue, point.value),
                        series: .value("Series", "\(snapshot.series.rawValue)-\(segment.id)")
                    )
                    .interpolationMethod(interpolation)
                    .lineStyle(StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(snapshot.series.color)
                }
            }

            if snapshot.isOverlayActive {
                ForEach(snapshot.hrOverlaySegments) { segment in
                    ForEach(segment.points) { point in
                        LineMark(
                            x: .value("Time", point.t),
                            y: .value("Heart Rate", point.value),
                            series: .value("Series", "HR-Overlay-\(segment.id)")
                        )
                        .interpolationMethod(interpolation)
                        .lineStyle(StrokeStyle(lineWidth: 1.9, lineCap: .round))
                        .foregroundStyle(AppTheme.Accent.crimson.opacity(0.88))
                    }
                }
            }

            if let avg = snapshot.seriesAverage {
                RuleMark(y: .value("Average", avg))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(snapshot.series.color.opacity(0.65))
                    .annotation(position: .top, alignment: .trailing) {
                        Text("Avg \(snapshot.formattedAverage(avg)) \(snapshot.series.unit)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(snapshot.series.color)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(AppTheme.cardFill.opacity(0.9), in: Capsule())
                    }
            }
        }
        .chartYScale(domain: 0...snapshot.primaryDomainMax)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    .foregroundStyle(Color.primary.opacity(0.08))
                AxisValueLabel {
                    if let seconds = value.as(Int.self) {
                        Text(MetricFormatter.duration(seconds))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    .foregroundStyle(Color.primary.opacity(0.1))
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text("\(Int(number.rounded())) \(snapshot.series.unit)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }

            if snapshot.isOverlayActive {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                    AxisValueLabel {
                        if let number = value.as(Double.self) {
                            Text("\(snapshot.bpmFromScaledY(number)) bpm")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(AppTheme.Accent.crimson.opacity(0.85))
                                .monospacedDigit()
                        }
                    }
                }
            }
        }
    }
}
