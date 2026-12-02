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

    @State private var selectedSeries: Series = .power
    @State private var hoveredPoint: RideTrackPoint?

    private var availableSeries: [Series] {
        hasHeartRate ? Series.allCases : Series.allCases.filter { $0 != .heartRate }
    }

    private var seriesAverage: Double? {
        let values = points.compactMap { selectedSeries.value(for: $0) }.filter { $0 > 0 }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    var body: some View {
        SurfaceCard(cornerRadius: AppTheme.Radius.card, padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: "chart.xyaxis.line")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(selectedSeries.color)
                        Text("Performance Timeline")
                            .font(.subheadline.weight(.semibold))
                    }

                    Spacer()

                    Picker("Metric", selection: $selectedSeries) {
                        ForEach(availableSeries) { series in
                            Text(series.rawValue).tag(series)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: hasHeartRate ? 380 : 320)
                }

                inspectorStrip

                Chart {
                    ForEach(points) { point in
                        if let val = selectedSeries.value(for: point) {
                            AreaMark(
                                x: .value("Time", point.t),
                                y: .value(selectedSeries.rawValue, val)
                            )
                            .interpolationMethod(.monotone)
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [
                                        selectedSeries.color.opacity(0.28),
                                        selectedSeries.color.opacity(0.02)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )

                            LineMark(
                                x: .value("Time", point.t),
                                y: .value(selectedSeries.rawValue, val)
                            )
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
                            .foregroundStyle(selectedSeries.color)
                        }
                    }

                    if let avg = seriesAverage {
                        RuleMark(y: .value("Average", avg))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .foregroundStyle(selectedSeries.color.opacity(0.65))
                            .annotation(position: .top, alignment: .trailing) {
                                Text("Avg \(formattedValue(avg)) \(selectedSeries.unit)")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(selectedSeries.color)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(AppTheme.cardFill.opacity(0.9), in: Capsule())
                            }
                    }

                    if let hoveredPoint, let val = selectedSeries.value(for: hoveredPoint) {
                        RuleMark(x: .value("Selected", hoveredPoint.t))
                            .lineStyle(StrokeStyle(lineWidth: 1.2))
                            .foregroundStyle(Color.primary.opacity(0.3))

                        PointMark(
                            x: .value("Selected", hoveredPoint.t),
                            y: .value(selectedSeries.rawValue, val)
                        )
                        .symbolSize(55)
                        .foregroundStyle(selectedSeries.color)
                    }
                }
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
                                Text("\(Int(number.rounded())) \(selectedSeries.unit)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { geometry in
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
                .frame(height: 220)
            }
        }
    }

    @ViewBuilder
    private var inspectorStrip: some View {
        if let point = hoveredPoint {
            let dist = MetricFormatter.adaptiveDistance(meters: point.meters)
            HStack(spacing: 14) {
                Label(MetricFormatter.duration(point.t), systemImage: "clock")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()

                inspectorPill("Power", point.power.map { "\($0) W" } ?? "—", AppTheme.Accent.amber)
                inspectorPill("Speed", point.speed.map { "\(MetricFormatter.number($0, places: 1)) km/h" } ?? "—", AppTheme.Accent.sky)
                inspectorPill("Cadence", point.cadence.map { "\(MetricFormatter.number($0)) rpm" } ?? "—", AppTheme.Accent.teal)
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

    private func updateHoveredPoint(at location: CGPoint, proxy: ChartProxy, geometry: GeometryProxy) {
        guard let plotFrame = proxy.plotFrame else { return }
        let origin = geometry[plotFrame].origin
        let xPosition = location.x - origin.x
        guard xPosition >= 0, xPosition <= proxy.plotSize.width,
              let targetSecond: Int = proxy.value(atX: xPosition)
        else {
            return
        }

        if let nearest = points.min(by: { abs($0.t - targetSecond) < abs($1.t - targetSecond) }) {
            hoveredPoint = nearest
        }
    }

    private func formattedValue(_ value: Double) -> String {
        switch selectedSeries {
        case .speed: MetricFormatter.number(value, places: 1)
        default: MetricFormatter.number(value, places: 0)
        }
    }
}
