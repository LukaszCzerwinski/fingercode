// Draws the app icon and writes App/Assets.xcassets/AppIcon.appiconset.
// Run from the repository root: swift Tools/make-icon.swift
//
// The mark is the app's own prompt: the amber chevron the command palette and the composer start with,
// and a block cursor after it, on the dark surface of the app.
import AppKit

let canvas: CGFloat = 1024
/// Apple's grid for macOS icons: an 824-point rounded square in a 1024 canvas, the rest for its shadow.
let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
let radius: CGFloat = 186

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func draw(in context: CGContext) {
    let shape = CGPath(roundedRect: plate, cornerWidth: radius, cornerHeight: radius, transform: nil)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!

    // The plate and its shadow.
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.45))
    context.addPath(shape)
    context.setFillColor(color(0x191718))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(shape)
    context.clip()
    let surface = CGGradient(
        colorsSpace: space, colors: [color(0x2B2726), color(0x151314)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(
        surface, start: CGPoint(x: 0, y: plate.maxY), end: CGPoint(x: 0, y: plate.minY), options: [])
    // A faint warmth behind the mark, so the amber does not sit on flat black.
    let glow = CGGradient(
        colorsSpace: space, colors: [color(0xE0A84A, 0.16), color(0xE0A84A, 0)] as CFArray, locations: [0, 1])!
    context.drawRadialGradient(
        glow, startCenter: CGPoint(x: 512, y: 500), startRadius: 0, endCenter: CGPoint(x: 512, y: 500),
        endRadius: 430, options: [])
    context.restoreGState()

    // A hairline of light on the plate's edge.
    context.addPath(CGPath(
        roundedRect: plate.insetBy(dx: 2, dy: 2), cornerWidth: radius - 2, cornerHeight: radius - 2, transform: nil))
    context.setStrokeColor(color(0xFFFFFF, 0.09))
    context.setLineWidth(4)
    context.strokePath()

    // The chevron: two strokes meeting at a point, round ends.
    let amber = color(0xE0A84A)
    let chevron = CGMutablePath()
    chevron.move(to: CGPoint(x: 318, y: 688))
    chevron.addLine(to: CGPoint(x: 506, y: 512))
    chevron.addLine(to: CGPoint(x: 318, y: 336))
    context.addPath(chevron)
    context.setStrokeColor(amber)
    context.setLineWidth(86)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.strokePath()

    // The cursor: a block, as a terminal draws it.
    let cursor = CGRect(x: 592, y: 318, width: 128, height: 388)
    context.addPath(CGPath(roundedRect: cursor, cornerWidth: 22, cornerHeight: 22, transform: nil))
    context.setFillColor(color(0xF2EDE6))
    context.fillPath()
}

func render(pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
    context.scaleBy(x: CGFloat(pixels) / canvas, y: CGFloat(pixels) / canvas)
    draw(in: context)
    return bitmap.representation(using: .png, properties: [:])!
}

let folder = URL(fileURLWithPath: "App/Assets.xcassets/AppIcon.appiconset", isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try render(pixels: points * scale).write(to: folder.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: folder.appendingPathComponent("Contents.json"))
print("Wrote \(images.count) images to \(folder.path)")
