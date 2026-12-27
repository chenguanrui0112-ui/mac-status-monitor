import AppKit
import Testing
@testable import EdisonApp

@MainActor
@Suite("Battery menu icon")
struct BatteryMenuIconTests {
    @Test("Inset numbers change even when the fill rounds to the same width")
    func percentageAndLimits() throws {
        let low = BatteryMenuIcon.render(percent: -1, charging: false, connected: false)
        #expect(low.isTemplate)
        #expect(low.size == NSSize(width: 26, height: 18))
        #expect(low.accessibilityDescription == "电池电量 0%，低电量")
        #expect(try pixels(-1) == pixels(0))
        #expect(try pixels(101) == pixels(100))
        #expect(try pixels(0) != pixels(1))
        #expect(try pixels(79) != pixels(80))
        #expect(try pixels(79, number: false) == pixels(80, number: false))
    }

    @Test("Symbols track AC and charging independently, even without Control Center artwork")
    func powerSourceSymbols() throws {
        for fallback in [false, true] {
            for number in [false, true] {
                let battery = try pixels(100, number: number, fallback: fallback)
                let plug = try pixels(100, connected: true, number: number, fallback: fallback)
                let bolt = try pixels(100, connected: true, charging: true, number: number, fallback: fallback)
                #expect(try pixels(100, charging: true, number: number, fallback: fallback) == battery)
                #expect(battery != plug)
                #expect(battery != bolt)
                #expect(plug != bolt)
            }
        }
    }

    private func pixels(_ percent: Int, connected: Bool = false, charging: Bool = false,
                        number: Bool = true, fallback: Bool = false) throws -> Data {
        let image = BatteryMenuIcon.render(percent: percent, charging: charging, connected: connected,
                                           showPercentage: number, artwork: fallback ? [:] : nil)
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 52, pixelsHigh: 36,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        bitmap.size = image.size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
}
