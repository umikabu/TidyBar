// Cuts Resources/AppIcon-source.png to the macOS icon shape and writes Resources/AppIcon.icns:
// swift scripts/make-icon.swift
import AppKit

let source = NSImage(contentsOfFile: "Resources/AppIcon-source.png")!
let folder = URL(fileURLWithPath: "build/AppIcon.iconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    context.imageInterpolation = .high
    NSGraphicsContext.current = context
    let scale = CGFloat(pixels) / 1024
    context.cgContext.scaleBy(x: scale, y: scale)

    // The same outline as AIStatsBar's icon.
    let shape = NSBezierPath()
    func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x, y: y) }
    shape.move(to: p(383, 100))
    shape.line(to: p(641, 100))
    shape.curve(to: p(924, 383), controlPoint1: p(873.5, 100), controlPoint2: p(924, 150.5))
    shape.line(to: p(924, 641))
    shape.curve(to: p(641, 924), controlPoint1: p(924, 873.5), controlPoint2: p(873.5, 924))
    shape.line(to: p(383, 924))
    shape.curve(to: p(100, 641), controlPoint1: p(150.5, 924), controlPoint2: p(100, 873.5))
    shape.line(to: p(100, 383))
    shape.curve(to: p(383, 100), controlPoint1: p(100, 150.5), controlPoint2: p(150.5, 100))

    context.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 28 * scale
    shadow.shadowOffset = NSSize(width: 0, height: -14 * scale)
    shadow.set()
    NSColor.black.setFill()
    shape.fill()
    context.restoreGraphicsState()

    shape.addClip()
    source.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024))
    return rep.representation(using: .png, properties: [:])!
}

/// Small sizes are scaled from the finished cut-out: scaling the source would blend its background in.
let master = NSImage(data: draw(1024))!

func scaled(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    context.imageInterpolation = .high
    NSGraphicsContext.current = context
    master.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try scaled(size).write(to: folder.appending(path: "icon_\(size)x\(size).png"))
    try scaled(size * 2).write(to: folder.appending(path: "icon_\(size)x\(size)@2x.png"))
}
let task = try Process.run(
    URL(fileURLWithPath: "/usr/bin/iconutil"),
    arguments: ["-c", "icns", folder.path, "-o", "Resources/AppIcon.icns"])
task.waitUntilExit()
