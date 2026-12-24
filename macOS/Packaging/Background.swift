import AppKit

// Finder draws the app and the Applications alias over this Retina artwork.
let size = NSSize(width: 640, height: 340)
let canvas = NSRect(origin: .zero, size: size)
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 680,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
bitmap.size = size
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)

let sky = NSColor(srgbRed: 0.83, green: 0.90, blue: 1, alpha: 1)
let mist = NSColor(srgbRed: 0.98, green: 0.99, blue: 1, alpha: 1)
NSGradient(starting: mist, ending: sky)!.draw(in: canvas, angle: -90)

let caption = NSAttributedString(string: "Drag DockerUI to Applications", attributes: [
    .font: NSFont.systemFont(ofSize: 25, weight: .semibold),
    .foregroundColor: NSColor(srgbRed: 0.07, green: 0.15, blue: 0.29, alpha: 1)
])
caption.draw(at: NSPoint(x: (640 - caption.size().width) / 2, y: 260))

let arrow = NSBezierPath()
arrow.lineWidth = 4
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
arrow.move(to: NSPoint(x: 290, y: 157))
arrow.line(to: NSPoint(x: 350, y: 157))
arrow.move(to: NSPoint(x: 336, y: 171))
arrow.line(to: NSPoint(x: 350, y: 157))
arrow.line(to: NSPoint(x: 336, y: 143))
NSColor(srgbRed: 0.12, green: 0.37, blue: 0.75, alpha: 0.9).setStroke()
arrow.stroke()
NSGraphicsContext.current = nil
try bitmap.tiffRepresentation!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
