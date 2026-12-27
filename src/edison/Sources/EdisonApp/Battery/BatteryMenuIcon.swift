import AppKit
import SwiftUI

/// The 26 × 18 pt, inset-number variant from the local BatteryBar project.
/// One template lets the menu bar tint the whole item for its actual background.
@MainActor
enum BatteryMenuIcon {
    private static let artwork: [String: NSImage] = {
        // Use this Mac's vector artwork when available. Nothing is bundled from macOS.
        let bundle = Bundle(path: "/System/Library/CoreServices/ControlCenter.app")
        var images: [String: NSImage] = [:]
        for name in ["battery-cap", "battery-bolt", "battery-plug"] {
            guard let source = bundle?.image(forResource: name) else { continue }
            if let pdf = source.representations.first(where: { $0 is NSPDFImageRep }) {
                let vector = NSImage(size: source.size)
                vector.addRepresentation(pdf)
                images[name] = vector
            } else {
                images[name] = source
            }
        }
        return images
    }()

    static func image(for reading: BatteryReading, showPercentage: Bool) -> NSImage {
        render(percent: reading.socPercent, charging: reading.isCharging,
               connected: reading.externalConnected, showPercentage: showPercentage)
    }

    static func render(percent: Int, charging: Bool, connected: Bool,
                       showPercentage: Bool = true, artwork: [String: NSImage]? = nil) -> NSImage {
        let percent = min(max(percent, 0), 100)
        let artwork = artwork ?? Self.artwork
        let cap = artwork["battery-cap"]
        let symbol: NSImage? = connected
            ? artwork[charging ? "battery-bolt" : "battery-plug"]
                ?? NSImage(systemSymbolName: charging ? "bolt.fill" : "powerplug.fill",
                           accessibilityDescription: nil)
            : nil
        let size = NSSize(width: 26, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            defer {
                context.endTransparencyLayer()
                context.restoreGState()
            }

            let body = CGRect(x: 0, y: 3, width: 23, height: 12)
            context.saveGState()
            context.addPath(Path(roundedRect: body, cornerRadius: 4, style: .continuous).cgPath)
            context.clip()
            context.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
            context.fill(body)
            context.setFillColor(NSColor.black.cgColor)
            let fill = max(2, (body.width * CGFloat(percent) / 100).rounded())
            context.fill(CGRect(x: body.minX, y: body.minY, width: fill, height: body.height))
            context.restoreGState()
            if let cap {
                cap.draw(in: NSRect(x: 24, y: 3, width: 2, height: 12),
                         from: .zero, operation: .sourceOver, fraction: 0.5)
            } else {
                context.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
                context.addPath(CGPath(roundedRect: CGRect(x: 24, y: 6.5, width: 2, height: 5),
                                       cornerWidth: 1, cornerHeight: 1, transform: nil))
                context.fillPath()
            }

            let text = NSAttributedString(string: showPercentage ? "\(percent)" : "", attributes: [
                .font: NSFont.systemFont(ofSize: percent == 100 ? 9 : 10),
                .foregroundColor: NSColor.black
            ])
            let textSize = text.size()
            let compact = showPercentage && percent == 100
            let symbolSize = NSSize(width: compact ? 5.5 : 7, height: compact ? 7 : 8.9)
            let gap: CGFloat = showPercentage && symbol != nil ? -1 : 0
            let width = textSize.width + gap + (symbol == nil ? 0 : symbolSize.width)
            let x = body.midX - width / 2
            context.setBlendMode(.destinationOut)
            if showPercentage {
                text.draw(at: NSPoint(x: x, y: body.midY - textSize.height / 2))
            }
            if let symbol {
                symbol.draw(in: NSRect(x: x + textSize.width + gap, y: body.midY - symbolSize.height / 2,
                                       width: symbolSize.width, height: symbolSize.height),
                            from: .zero, operation: .destinationOut, fraction: 1)
            }
            return true
        }
        image.isTemplate = true
        let state = connected ? (charging ? "，充电中" : "，已接电") : (percent <= 20 ? "，低电量" : "")
        image.accessibilityDescription = "电池电量 \(percent)%\(state)"
        return image
    }
}
