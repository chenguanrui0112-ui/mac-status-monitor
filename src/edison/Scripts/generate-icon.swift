import AppKit
import Foundation

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 2 else {
    fputs("Usage: generate-icon <source-png> <destination-png>\n", stderr)
    exit(64)
}

let sourceURL = URL(fileURLWithPath: arguments[0])
let destinationURL = URL(fileURLWithPath: arguments[1])
let canvasSize = NSSize(width: 1024, height: 1024)

guard let sourceImage = NSImage(contentsOf: sourceURL),
      let bitmap = NSBitmapImageRep(
          bitmapDataPlanes: nil,
          pixelsWide: Int(canvasSize.width),
          pixelsHigh: Int(canvasSize.height),
          bitsPerSample: 8,
          samplesPerPixel: 4,
          hasAlpha: true,
          isPlanar: false,
          colorSpaceName: .deviceRGB,
          bytesPerRow: 0,
          bitsPerPixel: 0
      ),
      let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
    fputs("Unable to load source icon or create destination bitmap\n", stderr)
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
NSGraphicsContext.current?.imageInterpolation = .high
NSColor.clear.setFill()
NSRect(origin: .zero, size: canvasSize).fill()

sourceImage.draw(
    in: NSRect(origin: .zero, size: canvasSize),
    from: NSRect(origin: .zero, size: sourceImage.size),
    operation: .copy,
    fraction: 1
)

NSGraphicsContext.restoreGraphicsState()
context.flushGraphics()

guard let png = bitmap.representation(using: .png, properties: [:]) else {
    fputs("Unable to render icon PNG\n", stderr)
    exit(1)
}

try png.write(to: destinationURL, options: .atomic)
