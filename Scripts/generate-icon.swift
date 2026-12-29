#!/usr/bin/env swift
// Generates Assets/AppIcon.icns from scratch (no external assets): a rounded
// gradient square with a white "sparkles" glyph, rendered at every size
// macOS expects in an .iconset. Run with: swift Scripts/generate-icon.swift
import AppKit

let sizes: [(name: String, px: CGFloat)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]

/// Recolors a template-style SF Symbol image (which otherwise renders black)
/// by drawing its alpha shape, then filling that shape with a solid color.
func tinted(_ image: NSImage, color: NSColor) -> NSImage {
    let size = image.size
    let result = NSImage(size: size)
    result.lockFocus()
    let rect = NSRect(origin: .zero, size: size)
    image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
    if let ctx = NSGraphicsContext.current?.cgContext {
        ctx.setBlendMode(.sourceAtop)
        ctx.setFillColor(color.cgColor)
        ctx.fill(rect)
    }
    result.unlockFocus()
    return result
}

func drawIcon(px: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(px), pixelsHigh: Int(px),
        bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = NSRect(x: 0, y: 0, width: px, height: px)
    let corner = px * 0.225
    let path = NSBezierPath(roundedRect: rect, xRadius: corner, yRadius: corner)
    path.addClip() // keep the highlight gradient from bleeding past the rounded corners
    // Nebula's violet identity: deep #2B0E6D -> bright #7724FD.
    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.471, green: 0.141, blue: 0.992, alpha: 1.0), // #7724FD
        NSColor(calibratedRed: 0.169, green: 0.055, blue: 0.427, alpha: 1.0), // #2B0E6D
    ])
    gradient?.draw(in: path, angle: -90)

    // Glossy top-left highlight, same trick as the in-app IconBadge.
    let highlight = NSGradient(colors: [
        NSColor.white.withAlphaComponent(0.5),
        NSColor.white.withAlphaComponent(0.0),
    ])
    highlight?.draw(fromCenter: NSPoint(x: px * 0.3, y: px * 0.78), radius: 0,
                     toCenter: NSPoint(x: px * 0.3, y: px * 0.78), radius: px * 0.7,
                     options: [])

    let config = NSImage.SymbolConfiguration(pointSize: px * 0.52, weight: .semibold)
    if let glyph = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)?
        .withSymbolConfiguration(config) {
        let symbol = tinted(glyph, color: .white)
        let symSize = symbol.size
        let drawRect = NSRect(
            x: (px - symSize.width) / 2,
            y: (px - symSize.height) / 2,
            width: symSize.width, height: symSize.height
        )
        symbol.draw(in: drawRect, from: NSRect(origin: .zero, size: symSize), operation: .sourceOver, fraction: 1.0)
    }

    NSGraphicsContext.current?.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let fm = FileManager.default
let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let iconsetDir = root.appendingPathComponent("Assets/AppIcon.iconset")
try? fm.removeItem(at: iconsetDir)
try fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

for entry in sizes {
    let rep = drawIcon(px: entry.px)
    guard let data = rep.representation(using: .png, properties: [:]) else { continue }
    let dest = iconsetDir.appendingPathComponent("\(entry.name).png")
    try data.write(to: dest)
    print("wrote \(dest.lastPathComponent)")
}

print("done: \(iconsetDir.path)")
