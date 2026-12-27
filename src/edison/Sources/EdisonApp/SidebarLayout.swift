import Foundation

enum SidebarEdge: String, CaseIterable {
    case left, right

    var title: String { self == .left ? "左侧" : "右侧" }
}

/// Coordinates are in AppKit screen space, including displays with negative origins.
struct SidebarLayout: Equatable {
    let screen: CGRect
    let visible: CGRect
    let edge: SidebarEdge

    var trigger: CGRect {
        let height = min(320, screen.height * 0.4)
        return CGRect(x: edge == .left ? screen.minX : screen.maxX - 3,
                      y: screen.midY - height / 2, width: 3, height: height)
    }

    var frame: CGRect {
        let inset = visible.insetBy(dx: 10, dy: 10)
        let width = min(364, inset.width)
        let height = min(748, inset.height)
        return CGRect(x: edge == .left ? inset.minX : inset.maxX - width,
                      y: (inset.midY - height / 2).rounded(), width: width, height: height)
    }

    // Bridge the margin (and an optional side Dock) so the pointer can enter
    // the panel without crossing an area that starts the dismissal timer.
    func contains(_ point: CGPoint) -> Bool {
        guard screen.contains(point) else { return false }
        let bounds = frame.insetBy(dx: -4, dy: -4)
        let x = edge == .left ? screen.minX : bounds.minX
        let maxX = edge == .left ? bounds.maxX : screen.maxX
        return CGRect(x: x, y: bounds.minY, width: maxX - x, height: bounds.height).contains(point)
    }
}

struct SidebarInteraction {
    enum Action: Equatable {
        case reveal(SidebarLayout)
        case dismiss
    }

    private(set) var current: SidebarLayout?
    private var waitsForEntry = false
    private var suppressed = false

    mutating func show(_ layout: SidebarLayout, fromShortcut: Bool) {
        current = layout
        waitsForEntry = fromShortcut
        suppressed = false
    }

    mutating func close() {
        current = nil
        suppressed = true
    }

    mutating func action(at point: CGPoint, layouts: [SidebarLayout], heldOpen: Bool,
                         menuOpen: Bool, mouseDown: Bool) -> Action? {
        if let current {
            if current.contains(point) {
                waitsForEntry = false
                return nil
            }
            guard !heldOpen, !mouseDown, !waitsForEntry else { return nil }
            return .dismiss
        }
        guard let target = layouts.first(where: { $0.trigger.contains(point) }) else {
            suppressed = false
            return nil
        }
        // A click at the edge normally targets the front app's scrollbar.
        if mouseDown || menuOpen { suppressed = true }
        return suppressed ? nil : .reveal(target)
    }
}
