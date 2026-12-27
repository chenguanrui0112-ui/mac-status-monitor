import Foundation
import Testing
@testable import EdisonApp

@Suite("Sidebar placement and pointer transitions")
struct SidebarTests {
    private let right = SidebarLayout(
        screen: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visible: CGRect(x: 0, y: 75, width: 1440, height: 790), edge: .right)
    private let left = SidebarLayout(
        screen: CGRect(x: -1280, y: -220, width: 1280, height: 720),
        visible: CGRect(x: -1220, y: -220, width: 1220, height: 680), edge: .left)
    private let outside = CGPoint(x: 655, y: 300)
    private let trigger = CGPoint(x: 1439, y: 450)

    @Test func respectsMenuBarDockAndDisplayOrigin() {
        #expect(right.frame == CGRect(x: 1066, y: 96, width: 364, height: 748))
        #expect(left.frame == CGRect(x: -1210, y: -210, width: 364, height: 660))
        #expect(right.visible.contains(right.frame))
        #expect(left.visible.contains(left.frame))
        #expect(left.trigger.minX == -1280)
        #expect(left.trigger.midY == left.screen.midY)
        #expect(left.contains(CGPoint(x: -1221, y: 20)))
        #expect(!left.contains(CGPoint(x: -1281, y: 20)))
        #expect(!right.contains(CGPoint(x: 1440, y: 450)))
    }

    @Test func triggerExcludesCornersAndInterior() {
        #expect(right.trigger.contains(trigger))
        #expect(!right.trigger.contains(CGPoint(x: 1436, y: 450)))
        #expect(!right.trigger.contains(CGPoint(x: 1439, y: 830)))
        #expect(!right.trigger.contains(CGPoint(x: 1439, y: 5)))
        #expect(!right.trigger.contains(CGPoint(x: 0, y: 450)))
    }

    private func action(_ state: inout SidebarInteraction, _ point: CGPoint,
                        held: Bool = false, menu: Bool = false, pressed: Bool = false) -> SidebarInteraction.Action? {
        state.action(at: point, layouts: [right, left], heldOpen: held, menuOpen: menu, mouseDown: pressed)
    }

    @Test func movementBeforeDelayCancelsRevealAndReturnCancelsDismissal() {
        var state = SidebarInteraction()
        #expect(action(&state, trigger) == .reveal(right))
        #expect(action(&state, outside) == nil)
        #expect(action(&state, CGPoint(x: -1279, y: 140)) == .reveal(left))
        state.show(right, fromShortcut: false)
        #expect(action(&state, trigger) == nil)
        #expect(action(&state, CGPoint(x: 1432, y: 450)) == nil)
        #expect(action(&state, outside) == .dismiss)
        #expect(action(&state, CGPoint(x: 1350, y: 320)) == nil)
        #expect(action(&state, outside, held: true) == nil)
        #expect(action(&state, outside, pressed: true) == nil)
        #expect(action(&state, outside) == .dismiss)
    }

    @Test func clicksAndOpenMenuRequireFreshEdgeEntry() {
        var state = SidebarInteraction()
        #expect(action(&state, trigger, pressed: true) == nil)
        #expect(action(&state, trigger) == nil)
        #expect(action(&state, outside) == nil)
        #expect(action(&state, trigger, menu: true) == nil)
        #expect(action(&state, trigger) == nil)
        #expect(action(&state, outside) == nil)
        #expect(action(&state, trigger) == .reveal(right))
    }

    @Test func keyboardOpenStaysUntilEntryAndManualDismissDoesNotReopen() {
        var state = SidebarInteraction()
        state.show(right, fromShortcut: true)
        #expect(action(&state, outside) == nil)
        #expect(action(&state, trigger) == nil)
        #expect(action(&state, outside) == .dismiss)
        state.close()
        #expect(action(&state, trigger) == nil)
        #expect(action(&state, outside) == nil)
        #expect(action(&state, trigger) == .reveal(right))
    }
}
