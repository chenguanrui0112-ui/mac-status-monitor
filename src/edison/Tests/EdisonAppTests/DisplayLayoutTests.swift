import Testing
@testable import EdisonApp

@Suite("Display output selection")
struct DisplayLayoutTests {
    private func screen(_ id: UInt32, usable: Bool = true) -> ManagedScreen {
        ManagedScreen(id: id, path: "port-\(id)", name: "screen", builtIn: id == 1, online: usable, usable: usable)
    }

    @Test func neverDisableTheLastDesktop() {
        let laptop = screen(1), external = screen(2)
        let onlyExternal = DisplaySelection(wanted: [2], initial: [laptop, external])
        #expect(!DisplaySelection(wanted: [], initial: [laptop]).valid)
        #expect(!DisplaySelection(wanted: [3], initial: [laptop, external]).valid)
        #expect(!onlyExternal.canDisconnect(laptop, current: [laptop, screen(2, usable: false)]))
        #expect(!onlyExternal.canDisconnect(laptop, current: [laptop]))
        #expect(onlyExternal.canDisconnect(laptop, current: [laptop, external]))
        #expect(!onlyExternal.canDisconnect(external, current: [laptop, external]))
    }

    @Test func keepAnySubsetOfThreeScreens() {
        let screens = [screen(1), screen(2), screen(3)]
        let selected = DisplaySelection(wanted: [1, 3], initial: screens)
        #expect(selected.valid)
        #expect(selected.canDisconnect(screens[1], current: screens))
        #expect(!selected.canDisconnect(screens[2], current: screens))
    }
}
