import SwiftUI
import Charts

struct LiveTelemetryChart: View {
    enum MetricSeries: String, CaseIterable, Identifiable {
        case power = "Power"
        case speed = "Speed"
        case cadence = "Cadence"

        var id: String { rawValue }

        var unit: String {
            switch self {
            case .power: "W"
            case .speed: "km/h"
            case .cadence: "rpm"
            }
        }

        var color: Color {
            switch self {
            case .power: AppTheme.Accent.amber
            case .speed: AppTheme.Accent.sky
            case .cadence: AppTheme.Accent.teal
            }
        }

        func value(for sample: TelemetrySample) -> Double {
            switch self {
            case .power: sample.power
            case .speed: sample.speed
            case .cadence: sample.cadence
            }
        }
    }

    let samples: [TelemetrySample]
    let isStale: Bool
    @Binding var selectedSeries: MetricSeries

    var body: some View {
        SurfaceCard(cornerRadius: AppTheme.Radius.card, padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    HStack(spacing: 8) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(selectedSeries.color)
                        Text("Live Telemetry Trend")
                            .font(.subheadline.weight(.semibold))
                    }

                    Spacer()

                    Picker("Series", selection: $selectedSeries) {
                        ForEach(MetricSeries.allCases) { series in
                            Text(series.rawValue).tag(series)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 230)
                }

                if samples.count < 2 {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
                            .foregroundStyle(Color.primary.opacity(0.12))

                        VStack(spacing: 6) {
                            Image(systemName: "chart.xyaxis.line")
                                .font(.title3)
                                .foregroundStyle(.tertiary)
                            Text("Pedal to stream live \(selectedSeries.rawValue.lowercased()) telemetry")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(height: 112)
                } else {
                    Chart(Array(samples.enumerated()), id: \.element.id) { index, sample in
                        let val = selectedSeries.value(for: sample)

                        AreaMark(
                            x: .value("Sample", index),
                            y: .value(selectedSeries.rawValue, val)
                        )
                        .interpolationMethod(.catmullRom)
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
                            x: .value("Sample", index),
                            y: .value(selectedSeries.rawValue, val)
                        )
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .foregroundStyle(selectedSeries.color)
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis {
                        AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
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
                    .frame(height: 112)
                    .opacity(isStale ? 0.55 : 1)
                    .animation(.easeInOut(duration: 0.25), value: isStale)
                }
            }
        }
    }
}
