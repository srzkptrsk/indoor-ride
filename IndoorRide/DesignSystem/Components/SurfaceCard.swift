import SwiftUI

struct SurfaceCard<Content: View>: View {
    var cornerRadius: CGFloat = AppTheme.Radius.card
    var padding: CGFloat = 16
    var tint: Color? = nil
    var tintOpacity: Double = 0.11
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
                                        colors: [tint.opacity(tintOpacity), tint.opacity(tintOpacity * 0.18)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        }
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                AppTheme.cardBorderGradient(tint: tint),
                                lineWidth: 1
                            )
                    }
                    .shadow(color: (tint ?? Color.black).opacity(tint == nil ? 0.06 : 0.075), radius: 8, x: 0, y: 3)
            }
    }
}
