import AppKit
import Foundation

guard CommandLine.arguments.count >= 3 else {
    fputs("Usage: make_icon.swift <logo-png> <output-1024-png>\n", stderr)
    exit(1)
}

let logoPath = CommandLine.arguments[1]
let outPath = CommandLine.arguments[2]

guard let logo = NSImage(contentsOfFile: logoPath) else {
    fputs("Failed to load logo image: \(logoPath)\n", stderr)
    exit(1)
}

let size = 1024
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: size,
    pixelsHigh: size,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

let rect = NSRect(x: 0, y: 0, width: size, height: size)
let iconInset: CGFloat = 100
let cardRect = rect.insetBy(dx: iconInset, dy: iconInset)
let cornerRadius: CGFloat = 185
let path = NSBezierPath(roundedRect: cardRect, xRadius: cornerRadius, yRadius: cornerRadius)

// 纯白底板 + 细微冷灰描边，贴合白底黑标官方规格与浅色桌面边界识别
NSColor.white.setFill()
path.fill()

NSGraphicsContext.saveGraphicsState()
path.addClip()
let logoSide = cardRect.width * 0.92
let logoRect = NSRect(
    x: cardRect.midX - logoSide / 2,
    y: cardRect.midY - logoSide / 2,
    width: logoSide,
    height: logoSide
)
logo.draw(in: logoRect, from: .zero, operation: .sourceOver, fraction: 1.0)
NSGraphicsContext.restoreGraphicsState()

NSColor(white: 0.0, alpha: 0.10).setStroke()
path.lineWidth = 3
path.stroke()

NSGraphicsContext.restoreGraphicsState()

guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
try pngData.write(to: URL(fileURLWithPath: outPath))
