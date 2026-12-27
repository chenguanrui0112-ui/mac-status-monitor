import Foundation
import Testing
@testable import EdisonApp

@Suite("Desktop cards and preferences")
struct DesktopWidgetSettingsTests {
    @Test func onlyAutomaticAppearanceFollowsDesktopFocus() {
        #expect(!DesktopWidgetAppearance.automatic.isDimmed(desktopFocused: true))
        #expect(DesktopWidgetAppearance.automatic.isDimmed(desktopFocused: false))
        for focused in [true, false] {
            #expect(!DesktopWidgetAppearance.color.isDimmed(desktopFocused: focused))
            #expect(DesktopWidgetAppearance.monochrome.isDimmed(desktopFocused: focused))
        }
    }

    @Test func defaultsDoNotDisplayPersonalInformation() {
        let prefs = DesktopWidgetPreferences()
        #expect(prefs.displayed == [.resources])
        #expect(!prefs.locked)
    }

    @Test func hidingKeepsSelectionLockAndPlacementAcrossLaunches() throws {
        var prefs = DesktopWidgetPreferences()
        prefs.setDisplayed(.quota, true)
        prefs.setDisplayed(.todos, true)
        prefs.setDisplayed(.resources, false)
        prefs.locked = true
        prefs.positions[.todos] = DesktopWidgetPosition(displayID: "external", left: 189, top: 232)
        prefs.setVisible(false)
        #expect(prefs.displayed.isEmpty)
        var restored = try JSONDecoder().decode(DesktopWidgetPreferences.self, from: JSONEncoder().encode(prefs))
        #expect(restored == prefs)
        restored.setVisible(true)
        #expect(restored.displayed == [.quota, .todos])
        #expect(restored.locked && restored.positions[.todos]?.left == 189)
    }

    @Test func migratesOldAutoStackOnlyOnceAndPreservesCustomOffsets() throws {
        let old = """
        {"selected":["resources","power","todos","quota"],"locked":false,"hidden":false,
         "positions":["resources",{"left":16,"top":16,"displayID":"main"},
                      "power",{"left":16,"top":212,"displayID":"main"},
                      "quota",{"left":16,"top":408,"displayID":"main"},
                      "todos",{"left":37,"top":604,"displayID":"external"}]}
        """
        var prefs = try JSONDecoder().decode(DesktopWidgetPreferences.self, from: Data(old.utf8))
        var locked = prefs
        locked.locked = true
        locked.prepareGrid()
        #expect(locked.positions == prefs.positions)
        prefs.prepareGrid()
        #expect(prefs.displayed == [.resources, .power, .todos, .quota])
        #expect(prefs.positions == [.todos: DesktopWidgetPosition(displayID: "external", left: 37, top: 604)])
        #expect(prefs.automaticPositions == [])

        prefs.positions[.power] = DesktopWidgetPosition(displayID: "main", left: 16, top: 212)
        prefs.automaticPositions = [.power]
        var restored = try JSONDecoder().decode(DesktopWidgetPreferences.self, from: JSONEncoder().encode(prefs))
        restored.prepareGrid()
        #expect(restored == prefs)
        #expect(restored.reservedPositions(alignToNative: false) == prefs.positions)
        #expect(restored.reservedPositions(alignToNative: true) == [.todos: prefs.positions[.todos]!])
        restored.locked = true
        #expect(restored.reservedPositions(alignToNative: true) == prefs.positions)
    }

    @Test func newCardsAreSelectableIndependentlyAndRememberTheirPositions() throws {
        let city = DesktopWidgetPosition(displayID: "main", left: 18, top: 12)
        var prefs = DesktopWidgetPreferences(selected: [.resources, .power, .quota, .todos], locked: true)
        prefs.setDisplayed(.weather, true)
        prefs.positions[.weather] = city
        #expect(!prefs.displayed.contains(.usage))
        prefs.setDisplayed(.usage, true)
        prefs.setVisible(false)
        var restored = try JSONDecoder().decode(DesktopWidgetPreferences.self, from: JSONEncoder().encode(prefs))
        #expect(restored.displayed.isEmpty)
        restored.setVisible(true)
        #expect(restored.displayed == Set(DesktopWidgetKind.allCases))
        restored.setDisplayed(.weather, false)
        #expect(restored.displayed.contains(.usage))
        #expect(restored.positions[.weather] == city && restored.locked)
    }

    @Test func waitsForBothAppleCardsAndMovesOnlyTheNewPairOnce() throws {
        let display = DesktopWidgetDisplay(id: "D", visible: CGRect(x: 58, y: 0, width: 1412, height: 923))
        let native = [CGRect(x: 176, y: 668, width: 344, height: 164), CGRect(x: 536, y: 668, width: 344, height: 164)]
        let old: [DesktopWidgetKind: DesktopWidgetPosition] = [
            .resources: .init(displayID: "D", left: 105, top: 271), .power: .init(displayID: "D", left: 465, top: 271),
            .todos: .init(displayID: "D", left: 105, top: 451), .quota: .init(displayID: "D", left: 465, top: 451)]
        var prefs = DesktopWidgetPreferences(selected: Set(DesktopWidgetKind.allCases), locked: true,
                                             positions: old, automaticPositions: Set(old.keys))
        var frames = DesktopWidgetLayout.frames(for: prefs.selected, positions: old, displays: [display], native: native)
        prefs.finishFirstRow(&frames, displays: [display], native: native)
        #expect(prefs.waitingForFirstRow == true)
        for kind in [DesktopWidgetKind.weather, .usage] {
            prefs.positions[kind] = DesktopWidgetLayout.position(for: try #require(frames[kind]), displays: [display])
            prefs.automaticPositions?.insert(kind)
        }
        var saved = try JSONDecoder().decode(DesktopWidgetPreferences.self, from: JSONEncoder().encode(prefs))
        let parked = frames
        saved.finishFirstRow(&frames, displays: [display], native: [native[1]])
        #expect(frames == parked && saved.waitingForFirstRow == true)
        saved.finishFirstRow(&frames, displays: [display], native: [])
        #expect(saved.waitingForFirstRow == nil && saved.locked)
        #expect(frames[.weather] == native[0].offsetBy(dx: -13, dy: 0))
        #expect(frames[.usage] == native[1].offsetBy(dx: -13, dy: 0))
        for (kind, slot) in old { #expect(saved.positions[kind] == slot) }
        #expect(DesktopWidgetLayout.frames(for: saved.selected, positions: saved.positions, displays: [display]) == frames)
        var manual = prefs
        manual.automaticPositions?.remove(.weather)
        var stationary = parked
        manual.finishFirstRow(&stationary, displays: [display], native: [])
        #expect(stationary == parked)
    }

    @Test func removeLastAndRecoverFromMenu() {
        var prefs = DesktopWidgetPreferences()
        prefs.setDisplayed(.resources, false)
        #expect(prefs.displayed.isEmpty)
        prefs.setVisible(true)
        #expect(prefs.displayed == [.resources])
        prefs.setVisible(false)
        prefs.setDisplayed(.power, true)
        #expect(prefs.displayed == [.resources, .power])
    }

    @Test func draggingDoesNotBlockButtonsOrReminderRows() {
        func drag(_ kind: DesktopWidgetKind, _ x: CGFloat, _ fromTop: CGFloat) -> Bool {
            let size = DesktopWidgetLayout.size
            return DesktopWidgetPanel.isDragPoint(CGPoint(x: x, y: size.height - fromTop), kind: kind, size: size)
        }
        for kind in DesktopWidgetKind.allCases { #expect(drag(kind, 172, 9)) }
        for kind in [DesktopWidgetKind.weather, .usage] {
            #expect(!drag(kind, 44, 24))
            #expect(!drag(kind, 312, 24))
            #expect(!drag(kind, 161, 127))
        }
        #expect(!drag(.todos, 310, 24))
        #expect(!drag(.todos, 24, 58))
        #expect(!drag(.todos, 310, 153))
        #expect(!drag(.quota, 310, 35))
        #expect(!drag(.quota, 125, 36))
        #expect(drag(.resources, 160, 138))
        #expect(drag(.power, 160, 138))
    }
}
