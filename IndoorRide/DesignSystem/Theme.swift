import SwiftUI

enum AppTheme {
    enum Accent {
        static let emerald = Color(red: 0.08, green: 0.75, blue: 0.54)
        static let teal = Color(red: 0.06, green: 0.65, blue: 0.72)
        static let sky = Color(red: 0.22, green: 0.56, blue: 0.98)
        static let amber = Color(red: 0.96, green: 0.62, blue: 0.14)
        static let coral = Color(red: 0.95, green: 0.36, blue: 0.32)
        static let violet = Color(red: 0.58, green: 0.42, blue: 0.96)
        static let indigo = Color(red: 0.38, green: 0.45, blue: 0.96)
        static let crimson = Color(red: 0.92, green: 0.26, blue: 0.38)
    }

    enum Radius {
        static let hero: CGFloat = 22
        static let card: CGFloat = 16
        static let tile: CGFloat = 14
        static let badge: CGFloat = 10
    }

    enum Spacing {
        static let pagePadding: CGFloat = 20
        static let section: CGFloat = 14
        static let grid: CGFloat = 12
    }

    static var canvasBackground: Color {
        Color(nsColor: .windowBackgroundColor)
    }

    static var cardFill: Color {
        Color(nsColor: .controlBackgroundColor)
    }

    static var cardBorder: Color {
        Color.primary.opacity(0.085)
    }

    static func cardBorderGradient(tint: Color? = nil) -> LinearGradient {
        if let tint {
            return LinearGradient(
                colors: [tint.opacity(0.36), tint.opacity(0.14)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        return LinearGradient(
            colors: [Color.primary.opacity(0.13), Color.primary.opacity(0.055)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    static var brandGradient: LinearGradient {
        LinearGradient(
            colors: [Accent.emerald, Accent.teal],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func heroGradient(isRecording: Bool, isPaused: Bool = false, isConnected: Bool) -> LinearGradient {
        if isRecording {
            if isPaused {
                return LinearGradient(
                    colors: [
                        Accent.amber.opacity(0.18),
                        Accent.amber.opacity(0.06),
                        cardFill.opacity(0.95)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            return LinearGradient(
                colors: [
                    Accent.emerald.opacity(0.20),
                    Accent.teal.opacity(0.11),
                    cardFill.opacity(0.95)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else if isConnected {
            return LinearGradient(
                colors: [
                    Accent.sky.opacity(0.14),
                    Accent.indigo.opacity(0.07),
                    cardFill.opacity(0.95)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            return LinearGradient(
                colors: [
                    Color.primary.opacity(0.045),
                    cardFill.opacity(0.92)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}
