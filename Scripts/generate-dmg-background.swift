import AppKit

let width = 720, height = 440
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
let bounds = NSRect(x: 0, y: 0, width: width, height: height)
NSGradient(starting: NSColor(red: 0.98, green: 0.98, blue: 1, alpha: 1),
           ending: NSColor(red: 0.91, green: 0.9, blue: 0.98, alpha: 1))!.draw(in: bounds, angle: -90)
func centered(_ value: String, y: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
    let text = value as NSString
    let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
    text.draw(at: NSPoint(x: (720 - text.size(withAttributes: attributes).width) / 2, y: y), withAttributes: attributes)
}
let navy = NSColor(red: 0.12, green: 0.14, blue: 0.24, alpha: 1)
let purple = NSColor(red: 0.44, green: 0.35, blue: 0.79, alpha: 1)
centered("ProCue", y: 355, size: 36, weight: .bold, color: navy)
centered("Your slides. Right on time.", y: 324, size: 15, weight: .medium, color: navy.withAlphaComponent(0.65))
let arrow = NSBezierPath(); arrow.lineWidth = 4; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
arrow.move(to: NSPoint(x: 312, y: 230)); arrow.line(to: NSPoint(x: 408, y: 230))
arrow.move(to: NSPoint(x: 393, y: 245)); arrow.line(to: NSPoint(x: 408, y: 230)); arrow.line(to: NSPoint(x: 393, y: 215))
purple.withAlphaComponent(0.75).setStroke(); arrow.stroke()
centered("Drag ProCue into Applications", y: 80, size: 18, weight: .semibold, color: navy)
centered("macOS 13 or later  ·  Apple Silicon + Intel", y: 42, size: 12, weight: .regular, color: navy.withAlphaComponent(0.58))
NSGraphicsContext.restoreGraphicsState()
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
