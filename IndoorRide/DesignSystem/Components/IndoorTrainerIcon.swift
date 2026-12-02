import SwiftUI
import AppKit

/// Clean vector silhouette of an indoor stationary exercise bike trainer.
struct IndoorTrainerShape: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24.0
        let xOffset = rect.minX + (rect.width - 24.0 * scale) / 2.0
        let yOffset = rect.minY + (rect.height - 24.0 * scale) / 2.0

        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: xOffset + x * scale, y: yOffset + y * scale)
        }

        var path = Path()

        // Floor stabilizer base bar
        path.move(to: pt(3.0, 20.2))
        path.addLine(to: pt(21.0, 20.2))

        // Rear stabilizer leg: base -> crank hub -> seat post -> saddle
        path.move(to: pt(5.0, 20.2))
        path.addLine(to: pt(9.2, 16.0))
        path.addLine(to: pt(6.6, 8.2))

        // Saddle
        path.move(to: pt(3.8, 8.0))
        path.addLine(to: pt(9.2, 8.0))

        // Main frame triangle: crank hub -> head tube -> flywheel hub -> front foot
        path.move(to: pt(9.2, 16.0))
        path.addLine(to: pt(15.2, 9.2))
        path.addLine(to: pt(19.2, 20.2))

        // Belt / chainstay connecting crank hub to flywheel axle
        path.move(to: pt(9.2, 16.0))
        path.addLine(to: pt(17.2, 14.7))

        // Handlebar stem & upturned spin handlebars
        path.move(to: pt(15.2, 9.2))
        path.addLine(to: pt(14.6, 6.8))
        path.move(to: pt(13.8, 6.8))
        path.addLine(to: pt(17.8, 6.3))
        path.addLine(to: pt(19.6, 4.4))

        // Front flywheel outer ring (centered on fork axle)
        let flywheelRadius = 3.7 * scale
        let flywheelCenter = pt(17.2, 14.7)
        path.addEllipse(in: CGRect(
            x: flywheelCenter.x - flywheelRadius,
            y: flywheelCenter.y - flywheelRadius,
            width: flywheelRadius * 2,
            height: flywheelRadius * 2
        ))

        // Crank / chainring circle
        let crankRadius = 1.8 * scale
        let crankCenter = pt(9.2, 16.0)
        path.addEllipse(in: CGRect(
            x: crankCenter.x - crankRadius,
            y: crankCenter.y - crankRadius,
            width: crankRadius * 2,
            height: crankRadius * 2
        ))

        return path
    }
}

struct IndoorTrainerIcon: View {
    var lineWidth: CGFloat = 1.9

    var body: some View {
        IndoorTrainerShape()
            .stroke(style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            .aspectRatio(1, contentMode: .fit)
    }

    /// Crisp macOS template NSImage for the system menu bar tray.
    @MainActor
    static func menuBarImage(size: CGFloat = 18) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { bounds in
            let insetRect = bounds.insetBy(dx: size * 0.04, dy: size * 0.04)
            let cgPath = IndoorTrainerShape().path(in: insetRect).cgPath
            guard let context = NSGraphicsContext.current?.cgContext else { return false }

            context.setStrokeColor(NSColor.labelColor.cgColor)
            context.setLineWidth(size * (1.45 / 18.0))
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addPath(cgPath)
            context.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }
}
