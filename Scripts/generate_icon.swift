#!/usr/bin/env swift
import AppKit

// Renders the red "high load" lamp from Sources/LoadLight/LightView.swift as the
// app icon and packs it into Resources/AppIcon.icns.
//
//   swift Scripts/generate_icon.swift
//
// Keep the drawing code below roughly in sync with LightView.swift: this script
// has to compile standalone (no module import), so the renderer is duplicated.

struct LightColor {
    let base, bright, dark: NSColor
    static let red = LightColor(
        base:   NSColor(red: 0.94, green: 0.14, blue: 0.04, alpha: 1),
        bright: NSColor(red: 1.00, green: 0.48, blue: 0.28, alpha: 1),
        dark:   NSColor(red: 0.42, green: 0.02, blue: 0.00, alpha: 1))
}

enum LED {
    static func rgba(_ color: NSColor, _ alpha: CGFloat) -> [CGFloat] {
        let c = color.usingColorSpace(.sRGB) ?? .black
        return [c.redComponent, c.greenComponent, c.blueComponent, alpha]
    }

    static func rect(_ center: CGPoint, _ radius: CGFloat) -> CGRect {
        CGRect(x: center.x - radius, y: center.y - radius,
               width: radius * 2, height: radius * 2)
    }

    /// `radius` / `bezelW` are in points; the caller scales them to the canvas.
    static func draw(in ctx: CGContext, center c: CGPoint,
                     radius: CGFloat, bezelW: CGFloat, color: LightColor) {
        let bR = radius + bezelW

        // Halo just outside the bezel
        for (rOuter, alpha) in [(bR + radius * 0.10, 0.10), (bR + radius * 0.04, 0.18)] {
            ctx.addEllipse(in: rect(c, rOuter))
            ctx.addEllipse(in: rect(c, bR))
            ctx.setFillColor(color.base.withAlphaComponent(alpha).cgColor)
            ctx.fillPath(using: .evenOdd)
        }

        // Bezel
        ctx.addEllipse(in: rect(c, bR))
        ctx.setFillColor(CGColor(gray: 0.18, alpha: 1))
        ctx.fillPath()

        // Bezel top highlight
        ctx.saveGState()
        ctx.addEllipse(in: rect(c, bR))
        ctx.clip()
        if let g = CGGradient(colorSpace: CGColorSpaceCreateDeviceRGB(),
                              colorComponents: [1, 1, 1, 0.18, 0, 0, 0, 0, 0, 0, 0, 0] as [CGFloat],
                              locations: [0, 0.35, 1], count: 3) {
            ctx.drawLinearGradient(g,
                start: CGPoint(x: c.x, y: c.y + bR),
                end:   CGPoint(x: c.x, y: c.y - bR), options: [])
        }
        ctx.restoreGState()

        // Inner bezel ring
        ctx.addEllipse(in: rect(c, radius))
        ctx.setStrokeColor(CGColor(gray: 0.28, alpha: 0.6))
        ctx.setLineWidth(bezelW * 0.6)
        ctx.strokePath()

        // Light body
        let comps: [CGFloat] = rgba(.white, 1) + rgba(.white, 0.95)
            + rgba(color.bright, 1) + rgba(color.base, 0.9) + rgba(color.dark, 0.95)
        if let g = CGGradient(colorSpace: CGColorSpaceCreateDeviceRGB(),
                              colorComponents: comps,
                              locations: [0, 0.08, 0.35, 0.72, 1], count: 5) {
            ctx.saveGState()
            ctx.addEllipse(in: rect(c, radius))
            ctx.clip()
            ctx.drawRadialGradient(g,
                startCenter: CGPoint(x: c.x - radius * 0.18, y: c.y + radius * 0.18),
                startRadius: 0,
                endCenter: c, endRadius: radius, options: [])
            ctx.restoreGState()
        }

        // Inner shadow ring
        ctx.addEllipse(in: rect(c, radius).insetBy(dx: radius * 0.04, dy: radius * 0.04))
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.12))
        ctx.setLineWidth(radius * 0.08)
        ctx.strokePath()
    }
}

// MARK: - Render

let projectDir = URL(fileURLWithPath: #file)
    .deletingLastPathComponent()   // Scripts/
    .deletingLastPathComponent()   // project root
let iconsetDir = projectDir.appendingPathComponent(".build/AppIcon.iconset")
let icnsURL = projectDir.appendingPathComponent("Resources/AppIcon.icns")

// The 10 slots Apple's iconset format expects.
let entries: [(name: String, px: Int)] = [
    ("icon_16x16", 16),      ("icon_16x16@2x", 32),
    ("icon_32x32", 32),      ("icon_32x32@2x", 64),
    ("icon_128x128", 128),   ("icon_128x128@2x", 256),
    ("icon_256x256", 256),   ("icon_256x256@2x", 512),
    ("icon_512x512", 512),   ("icon_512x512@2x", 1024),
]

try? FileManager.default.removeItem(at: iconsetDir)
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
try? FileManager.default.createDirectory(at: icnsURL.deletingLastPathComponent(),
                                         withIntermediateDirectories: true)

for entry in entries {
    let side = CGFloat(entry.px)
    let img = NSImage(size: NSSize(width: side, height: side))
    img.lockFocus()

    // Dark rounded-square backdrop, macOS Big Sur proportions
    NSColor(red: 0.075, green: 0.075, blue: 0.095, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: side, height: side),
                 xRadius: side * 0.225, yRadius: side * 0.225).fill()

    if let ctx = NSGraphicsContext.current?.cgContext {
        let radius = side * 0.27
        LED.draw(in: ctx, center: CGPoint(x: side / 2, y: side / 2),
                 radius: radius, bezelW: radius * 0.13, color: .red)
    }

    img.unlockFocus()

    guard let tiff = img.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("failed to render \(entry.name)")
    }
    try png.write(to: iconsetDir.appendingPathComponent("\(entry.name).png"))
    print("  \(entry.name).png  (\(entry.px)px)")
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", "-o", icnsURL.path, iconsetDir.path]
try iconutil.run()
iconutil.waitUntilExit()

guard iconutil.terminationStatus == 0 else {
    fatalError("iconutil failed (exit \(iconutil.terminationStatus))")
}
print("✅ \(icnsURL.path)")
