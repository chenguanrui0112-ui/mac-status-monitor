import CoreGraphics
import Foundation

enum DesktopWidgetKind: String, CaseIterable, Codable, Identifiable {
    // Settings follow the default reading order of the six-card desktop.
    case weather, todos, resources, power, usage, quota

    var id: String { rawValue }

    var title: String {
        switch self {
        case .resources: "系统资源"
        case .power: "电池与耳机"
        case .quota: "工具额度"
        case .todos: "待办与久坐"
        case .weather: "天气"
        case .usage: "屏幕使用时间"
        }
    }

    var symbol: String {
        switch self {
        case .resources: "waveform.path.ecg"
        case .power: "battery.75percent"
        case .quota: "chart.pie"
        case .todos: "checklist"
        case .weather: "cloud.sun.fill"
        case .usage: "hourglass"
        }
    }
}

struct DesktopWidgetDisplay: Equatable {
    let id: String
    let visible: CGRect
}

/// Store offsets from the display's usable top-left corner, not global screen coordinates.
struct DesktopWidgetPosition: Codable, Equatable {
    let displayID: String
    let left: CGFloat
    let top: CGFloat
}

enum DesktopWidgetLayout {
    static let size = CGSize(width: 344, height: 164)
    private static let margin: CGFloat = 16
    private static let gap: CGFloat = 16
    private static let snap: CGFloat = 8
    private static let original: [DesktopWidgetKind] = [.resources, .power, .todos, .quota]
    private static let topRow: [DesktopWidgetKind] = [.weather, .usage]

    // An existing 2 x 2 group can keep its exact origin after Apple's first
    // row is removed. Refuse the handoff for irregular or multi-display grids.
    static func replacementRow(above frames: [DesktopWidgetKind: CGRect], on display: DesktopWidgetDisplay)
        -> [DesktopWidgetKind: CGRect]? {
        let dy = size.height + gap
        guard let left = frames[.resources], let right = frames[.power],
              right == left.offsetBy(dx: size.width + gap, dy: 0),
              frames[.todos] == left.offsetBy(dx: 0, dy: -dy),
              frames[.quota] == right.offsetBy(dx: 0, dy: -dy),
              frames.values.allSatisfy(display.visible.contains) else { return nil }
        let weather = left.offsetBy(dx: 0, dy: dy), usage = right.offsetBy(dx: 0, dy: dy)
        guard display.visible.contains(weather), display.visible.contains(usage) else { return nil }
        return [.weather: weather, .usage: usage]
    }

    /// All rectangles are visible bounds in AppKit screen coordinates, without widget shadows.
    static func frames(for enabled: Set<DesktopWidgetKind>, positions: [DesktopWidgetKind: DesktopWidgetPosition],
                       displays: [DesktopWidgetDisplay], native: [CGRect] = []) -> [DesktopWidgetKind: CGRect] {
        guard let main = displays.first else { return [:] }
        // Group the full dashboard by today's plans, hardware and consumption.
        // Keep legacy four-card layouts and the Apple handoff intact.
        let nativeOnMain = native.contains { area(main.visible.intersection($0)) > 0 }
        let useLegacyOrder = nativeOnMain || enabled.isDisjoint(with: topRow)
        let kinds = (useLegacyOrder ? original + topRow : DesktopWidgetKind.allCases).filter(enabled.contains)
        var result: [DesktopWidgetKind: CGRect] = [:]
        var occupied = native
        var displaced: [(DesktopWidgetKind, CGPoint, CGRect)] = []

        // Reserve undisturbed manual positions before rehoming a card that collided
        // with a system widget or no longer fits after a display change.
        for kind in kinds {
            guard let saved = positions[kind],
                  let display = displays.first(where: { $0.id == saved.displayID }) else { continue }
            let origin = CGPoint(x: display.visible.minX + saved.left,
                                 y: display.visible.maxY - saved.top - size.height)
            let rect = CGRect(origin: origin, size: size)
            if display.visible.contains(rect), !occupied.contains(where: { area(rect.intersection($0)) > 0 }) {
                result[kind] = rect
                occupied.append(rect)
            } else {
                displaced.append((kind, origin, display.visible))
            }
        }
        for (kind, origin, screen) in displaced {
            let frame = place(origin, in: screen, others: occupied, snapping: false)
            result[kind] = frame
            occupied.append(frame)
        }

        // A card whose display is disconnected gets a temporary main-screen slot.
        let screen = main.visible
        // If the user has already placed or locked a two-column group, reuse
        // its edges even when the Dock inset has since moved the system grid.
        if let left = result[.resources], let right = result[.power], screen.contains(left),
           right == left.offsetBy(dx: size.width + gap, dy: 0) {
            let dy = size.height + gap
            for (kind, anchor) in zip(topRow, [left, right]) where enabled.contains(kind) && positions[kind] == nil {
                let row = [dy, -dy, -2 * dy].map { anchor.offsetBy(dx: 0, dy: $0) }
                if let slot = row.first(where: { slot in
                    screen.contains(slot) && !occupied.contains { area(slot.intersection($0.insetBy(dx: -gap, dy: -gap))) > 0 }
                }) {
                    result[kind] = slot
                    occupied.append(slot)
                }
            }
        }
        let gridSlots = grid(in: screen, native: native, count: kinds.count)
        let slots = gridSlots.filter { slot in
            !native.contains { area(slot.intersection($0.insetBy(dx: -gap, dy: -gap))) > 0 }
        }
        // A manual move leaves a gap. Keep the remaining cards in their original
        // grid cells across a restart, before filling any displaced cells.
        for (kind, slot) in zip(kinds, slots) where result[kind] == nil {
            guard !occupied.contains(where: { area(slot.intersection($0.insetBy(dx: -gap, dy: -gap))) > 0 })
            else { continue }
            result[kind] = slot
            occupied.append(slot)
        }
        // Even when every native column is full, keep its row as the starting
        // point for the nearest free column on the same screen.
        let fallback = gridSlots.first?.origin
            ?? CGPoint(x: screen.minX + margin, y: screen.maxY - margin - size.height)
        for kind in kinds where result[kind] == nil {
            let frame = slots.first { slot in
                !occupied.contains { area(slot.intersection($0.insetBy(dx: -gap, dy: -gap))) > 0 }
            } ?? place(fallback, in: screen, others: occupied, snapping: false)
            result[kind] = frame
            occupied.append(frame)
        }
        return result
    }

    /// Continue the system's columns below its last occupied row. Two small
    /// widgets share a column, and an extra-large widget spans two columns.
    private static func grid(in screen: CGRect, native: [CGRect], count cardCount: Int) -> [CGRect] {
        let widgets = native.filter { area(screen.intersection($0)) > 0 }.sorted { $0.minX < $1.minX }
        let dx = size.width + gap, dy = size.height + gap
        var columns: [CGFloat] = []
        for widget in widgets {
            let left = widget.minX + size.width <= screen.maxX ? widget.minX : widget.maxX - size.width
            for x in stride(from: left, through: max(left, widget.maxX - size.width), by: dx) {
                if x >= screen.minX, x + size.width <= screen.maxX,
                   columns.last.map({ x - $0 >= dx }) ?? true {
                    columns.append(x)
                }
            }
        }
        // Use two columns by default. On a very short or narrow screen, give up
        // the outside margin before sacrificing the gap between cards.
        let maxColumns = max(1, floor((screen.width + gap) / dx))
        let maxRows = max(1, floor((screen.height + gap) / dy))
        let count = min(maxColumns, max(2, ceil(CGFloat(cardCount) / maxRows)))
        let rows = min(maxRows, ceil(CGFloat(cardCount) / count))
        let leftInset = min(margin, max(0, floor((screen.width + gap - count * dx) / 2)))
        let topInset = min(margin, max(0, floor((screen.height + gap - rows * dy) / 2)))
        if columns.isEmpty {
            columns = (0..<Int(count)).map { screen.minX + leftInset + CGFloat($0) * dx }
        } else if columns.count == 1 {
            let x = columns[0]
            if x + dx + size.width <= screen.maxX {
                columns.append(x + dx)
            } else if x - dx >= screen.minX {
                columns.insert(x - dx, at: 0)
            }
        }

        let first = widgets.map(\.minY).min().map { $0 - dy } ?? (screen.maxY - topInset - size.height)
        let below = stride(from: first, through: screen.minY, by: -dy)
        let above = stride(from: first + dy, through: screen.maxY - size.height, by: dy)
        return (Array(below) + above.reversed()).flatMap { y in
            columns.map { CGRect(origin: CGPoint(x: $0, y: y), size: size) }
        }.filter(screen.contains)
    }

    static func drop(_ frame: CGRect, displays: [DesktopWidgetDisplay], others: [CGRect],
                     native: [CGRect] = []) -> CGRect {
        guard let display = target(for: frame, displays: displays) else { return frame }
        return place(frame.origin, in: display.visible, others: native + others, snapping: true)
    }

    static func position(for frame: CGRect, displays: [DesktopWidgetDisplay]) -> DesktopWidgetPosition? {
        guard let display = target(for: frame, displays: displays) else { return nil }
        return DesktopWidgetPosition(displayID: display.id, left: frame.minX - display.visible.minX,
                                     top: display.visible.maxY - frame.maxY)
    }

    private static func target(for frame: CGRect, displays: [DesktopWidgetDisplay]) -> DesktopWidgetDisplay? {
        func score(_ display: DesktopWidgetDisplay) -> CGFloat {
            let bounds = display.visible
            let shared = area(frame.intersection(bounds))
            if shared > 0 { return shared }
            // A fully off-screen drop belongs to the closest display.
            let dx = max(0, bounds.minX - frame.maxX, frame.minX - bounds.maxX)
            let dy = max(0, bounds.minY - frame.maxY, frame.minY - bounds.maxY)
            return -hypot(dx, dy)
        }
        return displays.max { score($0) < score($1) }
    }

    private static func area(_ rect: CGRect) -> CGFloat { rect.width * rect.height }

    private static func place(_ origin: CGPoint, in screen: CGRect, others: [CGRect], snapping: Bool) -> CGRect {
        let width = min(size.width, screen.width), height = min(size.height, screen.height)
        let neighbors = others.filter { area(screen.intersection($0)) > 0 }
        let right = screen.maxX - width, top = screen.maxY - height
        let xs = [screen.minX, right, screen.minX + margin, right - margin]
            + neighbors.flatMap { [$0.minX, $0.maxX - width, $0.maxX + gap, $0.minX - gap - width] }
        let ys = [screen.minY, top, screen.minY + margin, top - margin]
            + neighbors.flatMap { [$0.minY, $0.maxY - height, $0.maxY + gap, $0.minY - gap - height] }

        func align(_ value: CGFloat, to anchors: [CGFloat]) -> CGFloat {
            guard snapping, let nearest = anchors.min(by: { abs($0 - value) < abs($1 - value) }),
                  abs(nearest - value) <= snap else { return value }
            return nearest
        }
        func rect(_ x: CGFloat, _ y: CGFloat) -> CGRect {
            CGRect(x: max(screen.minX, min(right, x)), y: max(screen.minY, min(top, y)),
                   width: width, height: height)
        }

        let proposed = rect(align(origin.x, to: xs), align(origin.y, to: ys))
        // When space runs out, sacrifice the gap before obscuring a card.
        // Minimize the largest overlap first so each card stays reachable.
        func score(_ frame: CGRect) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
            var worst: CGFloat = 0, total: CGFloat = 0, padding: CGFloat = 0
            for neighbor in neighbors {
                let shared = area(frame.intersection(neighbor))
                worst = max(worst, shared)
                total += shared
                padding += area(frame.intersection(neighbor.insetBy(dx: -gap, dy: -gap)))
            }
            return (worst, total, padding, hypot(frame.minX - proposed.minX, frame.minY - proposed.minY))
        }

        var best = proposed
        var cost = score(best)
        guard cost.2 > 0 else { return best }
        let candidatesX = Set(xs + [proposed.minX] + neighbors.flatMap { [$0.minX - width, $0.maxX] })
        let candidatesY = Set(ys + [proposed.minY] + neighbors.flatMap { [$0.minY - height, $0.maxY] }).sorted()
        for x in candidatesX.sorted() {
            for y in candidatesY {
                let candidate = rect(x, y)
                let value = score(candidate)
                if value < cost {
                    best = candidate
                    cost = value
                }
            }
        }
        return best
    }
}
