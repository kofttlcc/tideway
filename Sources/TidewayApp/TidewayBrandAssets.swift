import AppKit
import SwiftUI

@MainActor
enum TidewayBrandAssets {
    static let appIconImage: NSImage = loadAppIconImage()

    private static func loadAppIconImage() -> NSImage {
        if let icnsURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: icnsURL) {
            image.accessibilityDescription = "汐流"
            return image
        }
        if let pngURL = Bundle.main.url(forResource: "AppIcon-1024", withExtension: "png"),
           let image = NSImage(contentsOf: pngURL) {
            image.accessibilityDescription = "汐流"
            return image
        }
        return makeFallbackAppIcon(size: 128)
    }

    static func menuBarTemplateImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.scaleBy(x: rect.width / 18.0, y: rect.height / 18.0)
            ctx.setStrokeColor(NSColor.labelColor.cgColor)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            // Left outer tidal waveguide channel
            let left = CGMutablePath()
            left.move(to: CGPoint(x: 2.0, y: 6.2))
            left.addCurve(
                to: CGPoint(x: 11.2, y: 15.8),
                control1: CGPoint(x: 6.0, y: 7.4),
                control2: CGPoint(x: 6.4, y: 14.0)
            )
            ctx.setLineWidth(1.25)
            ctx.addPath(left)
            ctx.strokePath()

            // Center primary optical waveguide channel
            let center = CGMutablePath()
            center.move(to: CGPoint(x: 2.2, y: 2.4))
            center.addCurve(
                to: CGPoint(x: 15.8, y: 15.6),
                control1: CGPoint(x: 8.4, y: 3.6),
                control2: CGPoint(x: 9.6, y: 14.4)
            )
            ctx.setLineWidth(2.25)
            ctx.addPath(center)
            ctx.strokePath()

            // Right outer tidal waveguide channel
            let right = CGMutablePath()
            right.move(to: CGPoint(x: 6.8, y: 2.2))
            right.addCurve(
                to: CGPoint(x: 16.0, y: 11.8),
                control1: CGPoint(x: 11.6, y: 4.0),
                control2: CGPoint(x: 12.0, y: 10.6)
            )
            ctx.setLineWidth(1.25)
            ctx.addPath(right)
            ctx.strokePath()

            ctx.restoreGState()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "汐流"
        return image
    }

    private static func makeFallbackAppIcon(size: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let inset = rect.width * 0.08
            let body = rect.insetBy(dx: inset, dy: inset)
            let radius = body.width * 0.225
            let path = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            let colors = [
                CGColor(red: 0.075, green: 0.125, blue: 0.231, alpha: 1.0),
                CGColor(red: 0.039, green: 0.067, blue: 0.125, alpha: 1.0),
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: body.midX, y: body.maxY),
                    end: CGPoint(x: body.midX, y: body.minY),
                    options: []
                )
            }

            let scale = body.width / 18.0
            ctx.translateBy(x: body.minX, y: body.minY)
            ctx.scaleBy(x: scale, y: scale)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            let silver = CGColor(red: 0.82, green: 0.86, blue: 0.91, alpha: 0.94)
            let cyan = CGColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 1.0)

            let left = CGMutablePath()
            left.move(to: CGPoint(x: 3.4, y: 6.4))
            left.addCurve(to: CGPoint(x: 11.0, y: 14.4), control1: CGPoint(x: 6.8, y: 7.4), control2: CGPoint(x: 7.2, y: 13.0))
            ctx.setStrokeColor(silver)
            ctx.setLineWidth(1.0)
            ctx.addPath(left)
            ctx.strokePath()

            let center = CGMutablePath()
            center.move(to: CGPoint(x: 3.6, y: 3.6))
            center.addCurve(to: CGPoint(x: 14.4, y: 14.4), control1: CGPoint(x: 8.6, y: 4.8), control2: CGPoint(x: 9.4, y: 13.2))
            ctx.setStrokeColor(cyan)
            ctx.setLineWidth(1.85)
            ctx.addPath(center)
            ctx.strokePath()

            let right = CGMutablePath()
            right.move(to: CGPoint(x: 7.0, y: 3.6))
            right.addCurve(to: CGPoint(x: 14.6, y: 11.6), control1: CGPoint(x: 10.8, y: 5.0), control2: CGPoint(x: 11.2, y: 10.6))
            ctx.setStrokeColor(silver)
            ctx.setLineWidth(1.0)
            ctx.addPath(right)
            ctx.strokePath()

            ctx.restoreGState()
            return true
        }
        image.accessibilityDescription = "汐流"
        return image
    }
}

@MainActor
struct TidewayBrandMarkView: View {
    var size: CGFloat = 32

    var body: some View {
        Image(nsImage: TidewayBrandAssets.appIconImage)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: size * 1.18, height: size * 1.18)
            .frame(width: size, height: size)
            .accessibilityLabel("汐流")
    }
}
