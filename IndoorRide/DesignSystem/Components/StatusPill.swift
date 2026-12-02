import SwiftUI

struct StatusPill: View {
    let text: String
    let color: Color
    var isPulsing: Bool = false

    @State private var pulse = false

    var body: some View {
        HStack(spacing: 6) {
            ZStack {
                if isPulsing {
                    Circle()
                        .fill(color.opacity(0.45))
                        .frame(width: 12, height: 12)
                        .scaleEffect(pulse ? 1.35 : 0.75)
                        .opacity(pulse ? 0 : 0.9)
                        .animation(.easeOut(duration: 1.2).repeatForever(autoreverses: false), value: pulse)
                }
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
            }
            .frame(width: 12, height: 12)

            Text(text)
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(color.opacity(0.13), in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(color.opacity(0.24), lineWidth: 1)
        }
        .onAppear {
            if isPulsing {
                pulse = true
            }
        }
        .onChange(of: isPulsing) { _, active in
            pulse = active
        }
    }
}
