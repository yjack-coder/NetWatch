// Original, editable vector artwork. Run from the project root with `swift Scripts/generate-icon.swift`.
import AppKit
import Foundation

let directory = URL(fileURLWithPath: "Resources/Assets.xcassets/AppIcon.appiconset", isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
let slots = [16, 32, 128, 256, 512]
var images: [[String: String]] = []
for size in slots {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let context = NSGraphicsContext.current!.cgContext
        context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        context.setFillColor(NSColor(srgbRed: 0.10, green: 0.16, blue: 0.21, alpha: 1).cgColor)
        context.addPath(CGPath(roundedRect: CGRect(x: 82, y: 82, width: 860, height: 860), cornerWidth: 190, cornerHeight: 190, transform: nil))
        context.fillPath()
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setStrokeColor(NSColor(srgbRed: 0.75, green: 0.83, blue: 0.86, alpha: 1).cgColor)
        context.setLineWidth(pixels <= 32 ? 28 : 22)
        context.strokeEllipse(in: CGRect(x: 252, y: 252, width: 520, height: 520))
        // The meridian makes the orbit read as Internet connectivity at larger sizes.
        if pixels > 32 {
            context.setStrokeColor(NSColor(srgbRed: 0.45, green: 0.59, blue: 0.65, alpha: 1).cgColor)
            context.setLineWidth(16)
            context.strokeEllipse(in: CGRect(x: 398, y: 252, width: 228, height: 520))
        }
        let pulse = CGMutablePath()
        pulse.move(to: CGPoint(x: 200, y: 486))
        pulse.addLine(to: CGPoint(x: 364, y: 486))
        pulse.addLine(to: CGPoint(x: 435, y: 599))
        pulse.addLine(to: CGPoint(x: 538, y: 384))
        pulse.addLine(to: CGPoint(x: 616, y: 486))
        pulse.addLine(to: CGPoint(x: 820, y: 486))
        context.setStrokeColor(NSColor(srgbRed: 0.10, green: 0.16, blue: 0.21, alpha: 1).cgColor)
        context.setLineWidth(76)
        context.addPath(pulse)
        context.strokePath()
        context.setStrokeColor(NSColor(srgbRed: 0.35, green: 0.86, blue: 0.69, alpha: 1).cgColor)
        context.setLineWidth(38)
        context.addPath(pulse)
        context.strokePath()
        context.setFillColor(NSColor(srgbRed: 0.35, green: 0.86, blue: 0.69, alpha: 1).cgColor)
        context.fillEllipse(in: CGRect(x: 692, y: 670, width: 64, height: 64))
        NSGraphicsContext.restoreGraphicsState()
        let filename = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(filename))
        images.append(["filename": filename, "idiom": "mac", "scale": "\(scale)x", "size": "\(size)x\(size)"])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]).write(to: directory.appendingPathComponent("Contents.json"))
try Data("{\"info\":{\"author\":\"xcode\",\"version\":1}}\n".utf8).write(to: directory.deletingLastPathComponent().appendingPathComponent("Contents.json"))
