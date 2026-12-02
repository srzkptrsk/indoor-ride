import SwiftUI

struct SignalBarsView: View {
    let rssi: Int

    private var activeBars: Int {
        MetricFormatter.signalBars(rssi: rssi)
    }

    private var barColor: Color {
        switch activeBars {
        case 3...4: AppTheme.Accent.emerald
        case 2: AppTheme.Accent.amber
        case 1: AppTheme.Accent.coral
        default: .secondary
        }
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 2.5) {
            ForEach(1...4, id: \.self) { level in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(level <= activeBars ? barColor : Color.primary.opacity(0.14))
                    .frame(width: 3.5, height: CGFloat(4 + level * 3))
            }
        }
        .accessibilityLabel("Signal strength \(activeBars) of 4")
    }
}
