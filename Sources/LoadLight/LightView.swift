import AppKit

// MARK: - Light icon renderer

enum LightRenderer {
    static let size: CGFloat = 24
    private static let radius: CGFloat = 9.7
    private static let bezelW: CGFloat = 0.8

    static func make(color: LightColor, breath: CGFloat = 1, breathing: Bool = false) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size))
        img.isTemplate = false
        img.lockFocus()
        defer { img.unlockFocus() }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return img }
        let cx = size / 2, cy = size / 2
        let bR = radius + bezelW

        // Glow — drawn as rings *outside* the bezel so they never overlap.
        // This prevents the dark bezel from semi-transparently revealing the red
        // glow underneath, which caused the outer ring to "brighten before fading".
        if breathing, breath > 0.01 {
            let r0 = bR + 1.5 * breath
            let r1 = bR + 0.7 * breath
            for (rOuter, a) in [(r0, 0.10 * breath), (r1, 0.20 * breath)] {
                ctx.addEllipse(in: CGRect(x: cx - rOuter, y: cy - rOuter,
                                          width: rOuter * 2, height: rOuter * 2))
                ctx.addEllipse(in: CGRect(x: cx - bR, y: cy - bR,
                                          width: bR * 2, height: bR * 2))
                ctx.setFillColor(color.base.withAlphaComponent(a).cgColor)
                ctx.fillPath(using: .evenOdd)
            }
        }

        // Bezel — dark ring that frames the light body (breathing only)
        if breathing {
            let bezelRect = CGRect(x: cx - bR, y: cy - bR, width: bR * 2, height: bR * 2)
            ctx.addEllipse(in: bezelRect)
            ctx.setFillColor(CGColor(gray: 0.15, alpha: 0.9 * breath))
            ctx.fillPath()
        }

        // Light body
        let body = CGRect(x: cx - radius, y: cy - radius,
                          width: radius * 2, height: radius * 2)
        if breathing {
            // Breathing: all alpha channels track breath for smooth fade-in/out
            let comps: [CGFloat] = [
                1, 1, 1, breath,
                1, 1, 1, breath * 0.95,
                color.bright.r, color.bright.g, color.bright.b, breath,
                color.base.r, color.base.g, color.base.b, breath * 0.9,
                color.dark.r, color.dark.g, color.dark.b, 0.95 * breath
            ]
            let locs: [CGFloat] = [0, 0.08, 0.35, 0.72, 1]
            if let grad = CGGradient(colorSpace: CGColorSpaceCreateDeviceRGB(),
                                     colorComponents: comps, locations: locs, count: 5) {
                ctx.saveGState(); ctx.addEllipse(in: body); ctx.clip()
                ctx.drawRadialGradient(grad,
                    startCenter: CGPoint(x: cx - radius * 0.18, y: cy + radius * 0.18),
                    startRadius: 0,
                    endCenter: CGPoint(x: cx, y: cy), endRadius: radius, options: [])
                ctx.restoreGState()
            }

            // Inner shadow ring
            ctx.addEllipse(in: body.insetBy(dx: 0.3, dy: 0.3))
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.12 * breath))
            ctx.setLineWidth(0.6); ctx.strokePath()
        } else {
            // Idle: bright enough to be visible on both light and dark menu bars
            let comps: [CGFloat] = [
                color.bright.r, color.bright.g, color.bright.b, 1.00,
                color.base.r, color.base.g, color.base.b, 0.92,
                color.dark.r, color.dark.g, color.dark.b, 0.68,
                color.dark.r, color.dark.g, color.dark.b, 0.38
            ]
            let locs: [CGFloat] = [0, 0.25, 0.55, 1]
            if let grad = CGGradient(colorSpace: CGColorSpaceCreateDeviceRGB(),
                                     colorComponents: comps, locations: locs, count: 4) {
                ctx.saveGState(); ctx.addEllipse(in: body); ctx.clip()
                ctx.drawRadialGradient(grad,
                    startCenter: CGPoint(x: cx - radius * 0.18, y: cy + radius * 0.18),
                    startRadius: 0,
                    endCenter: CGPoint(x: cx, y: cy), endRadius: radius, options: [])
                ctx.restoreGState()
            }
        }
        return img
    }
}

// MARK: - Light color presets

struct LightColor {
    let base, bright, dark: NSColor
    static let green = LightColor(
        base:   NSColor(red: 0.10, green: 0.92, blue: 0.32, alpha: 1),
        bright: NSColor(red: 0.50, green: 1.00, blue: 0.65, alpha: 1),
        dark:   NSColor(red: 0.00, green: 0.60, blue: 0.16, alpha: 1))
    static let red = LightColor(
        base:   NSColor(red: 0.94, green: 0.14, blue: 0.04, alpha: 1),
        bright: NSColor(red: 1.00, green: 0.48, blue: 0.28, alpha: 1),
        dark:   NSColor(red: 0.42, green: 0.02, blue: 0.00, alpha: 1))
}

extension NSColor {
    var r: CGFloat { usingColorSpace(.sRGB)?.redComponent ?? 0 }
    var g: CGFloat { usingColorSpace(.sRGB)?.greenComponent ?? 0 }
    var b: CGFloat { usingColorSpace(.sRGB)?.blueComponent ?? 0 }
}
