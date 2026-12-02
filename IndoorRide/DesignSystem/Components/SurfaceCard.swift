import SwiftUI

struct SurfaceCard<Content: View>: View {
    var cornerRadius: CGFloat = AppTheme.Radius.card
    var padding: CGFloat = 16
    var tint: Color? = nil
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(AppTheme.cardFill)
                    .overlay {
                        if let tint {
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [tint.opacity(0.11), tint.opacity(0.02)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        }
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                tint?.opacity(0.24) ?? AppTheme.cardBorder,
                                lineWidth: 1
                            )
                    }
                    .shadow(color: Color.black.opacity(0.06), radius: 10, x: 0, y: 4)
            }
    }
}
