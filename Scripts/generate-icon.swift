import AppKit
import Foundation

let size = 1024
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
let base = NSBezierPath(roundedRect: NSRect(x: 48, y: 48, width: 928, height: 928), xRadius: 205, yRadius: 205)
NSGradient(starting: NSColor(red: 0.19, green: 0.20, blue: 0.32, alpha: 1), ending: NSColor(red: 0.065, green: 0.075, blue: 0.13, alpha: 1))!.draw(in: base, angle: -65)
NSColor(red: 0.67, green: 0.6, blue: 1, alpha: 1).setStroke()
let wave = NSBezierPath(); wave.lineWidth = 34; wave.lineCapStyle = .round; wave.lineJoinStyle = .round
wave.move(to: NSPoint(x: 205, y: 530))
for point in [(290,530),(335,650),(400,365),(470,725),(550,430),(610,570),(660,530)] { wave.line(to: NSPoint(x: point.0, y: point.1)) }
wave.stroke()
let play = NSBezierPath(); play.move(to: NSPoint(x: 715, y: 630)); play.line(to: NSPoint(x: 835, y: 550)); play.line(to: NSPoint(x: 715, y: 470)); play.close()
NSColor(red: 0.35, green: 0.9, blue: 0.74, alpha: 1).setFill(); play.fill()
let text = "PRO CUE" as NSString
let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 69, weight: .bold), .foregroundColor: NSColor.white, .kern: 10]
text.draw(at: NSPoint(x: 510 - text.size(withAttributes: attrs).width / 2, y: 245), withAttributes: attrs)
NSGraphicsContext.restoreGraphicsState()
let url = URL(fileURLWithPath: CommandLine.arguments[1])
try bitmap.representation(using: .png, properties: [:])!.write(to: url)
