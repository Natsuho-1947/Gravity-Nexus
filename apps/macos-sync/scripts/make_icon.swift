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

// 曜石深空渐层底色（与 GNX 官方图标规范一致）
let bgGrad = NSGradient(
    colors: [
        NSColor(srgbRed: 0.105, green: 0.100, blue: 0.145, alpha: 1.0),
        NSColor(srgbRed: 0.055, green: 0.052, blue: 0.080, alpha: 1.0)
    ]
)!
bgGrad.draw(in: path, angle: -90)

// 顶部柔和微光与克制金色内框
NSGraphicsContext.saveGraphicsState()
path.addClip()
let topGlow = NSGradient(
    colors: [
        NSColor(srgbRed: 0.831, green: 0.686, blue: 0.216, alpha: 0.18),
        NSColor.clear
    ]
)!
topGlow.draw(in: NSRect(x: cardRect.minX, y: cardRect.midY, width: cardRect.width, height: cardRect.height / 2), angle: -90)
NSGraphicsContext.restoreGraphicsState()

NSColor(srgbRed: 0.831, green: 0.686, blue: 0.216, alpha: 0.35).setStroke()
path.lineWidth = 4
path.stroke()

// 居中绘制官方金色 GNX Logo（保留清晰外边距）
let logoSide = cardRect.width * 0.64
let logoRect = NSRect(
    x: cardRect.midX - logoSide / 2,
    y: cardRect.midY - logoSide / 2,
    width: logoSide,
    height: logoSide
)
logo.draw(in: logoRect, from: .zero, operation: .sourceOver, fraction: 1.0)

NSGraphicsContext.restoreGraphicsState()

guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
try pngData.write(to: URL(fileURLWithPath: outPath))
