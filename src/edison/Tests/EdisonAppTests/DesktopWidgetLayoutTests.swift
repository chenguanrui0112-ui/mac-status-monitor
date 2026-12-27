import CoreGraphics
import Foundation
import Testing
@testable import EdisonApp

@Suite("Desktop widget placement")
struct DesktopWidgetLayoutTests {
    private typealias Layout = DesktopWidgetLayout
    private let original: Set<DesktopWidgetKind> = [.resources, .power, .todos, .quota]
    private let main = DesktopWidgetDisplay(id: "main", visible: CGRect(x: 0, y: 50, width: 1280, height: 740))
    private let left = DesktopWidgetDisplay(id: "left", visible: CGRect(x: -1400, y: -250, width: 1400, height: 920))

    private func card(_ x: CGFloat, _ y: CGFloat) -> CGRect {
        CGRect(origin: CGPoint(x: x, y: y), size: Layout.size)
    }

    @Test func startsInTwoColumnsWhenThereAreNoSystemWidgets() {
        let frames = Layout.frames(for: original, positions: [:], displays: [main, left])
        #expect(frames[.resources] == card(16, 610))
        #expect(frames[.power] == card(376, 610))
        #expect(frames[.quota] == card(376, 430))
        #expect(frames[.todos] == card(16, 430))
    }

    @Test func continuesTheTwoSystemColumnsAtTheirVisibleEdges() {
        let screen = DesktopWidgetDisplay(id: "built-in", visible: CGRect(x: 71, y: 0, width: 1399, height: 923))
        let native = [card(536, 668), card(176, 668)]
        let frames = Layout.frames(for: original, positions: [:],
                                   displays: [screen], native: native)
        #expect(Layout.size == CGSize(width: 344, height: 164))
        #expect(frames[.resources] == card(176, 488))
        #expect(frames[.power] == card(536, 488))
        #expect(frames[.todos] == card(176, 308))
        #expect(frames[.quota] == card(536, 308))
    }

    @Test func draggingFirstCardDoesNotShuffleItsNeighborsAfterReload() throws {
        let native = [card(93, 598), card(453, 598)]
        let kinds = Set(DesktopWidgetKind.allCases)
        let initial = Layout.frames(for: kinds, positions: [:], displays: [main], native: native)
        let moved = card(830, 55)
        let position = try #require(Layout.position(for: moved, displays: [main]))
        let restored = Layout.frames(for: kinds, positions: [.resources: position], displays: [main], native: native)
        #expect(restored[.resources] == moved)
        for kind in kinds.subtracting([.resources]) { #expect(restored[kind] == initial[kind]) }
    }

    @Test func sixCardsGroupPlansHardwareAndUsageAndRespectExistingSystemWidgets() {
        let all = Set(DesktopWidgetKind.allCases)
        let empty = Layout.frames(for: all, positions: [:], displays: [main])
        #expect(empty == [.weather: card(16, 610), .todos: card(376, 610),
                          .resources: card(16, 430), .power: card(376, 430),
                          .usage: card(16, 250), .quota: card(376, 250)])
        let native = [card(93, 598), card(453, 598)]
        let below = Layout.frames(for: all, positions: [:], displays: [main], native: native)
        #expect(below[.resources] == card(93, 418))
        #expect(below[.weather] == card(93, 58))
        #expect(below[.usage] == card(453, 58))
    }

    @Test func newCardsRespectALockedGridAfterDockInsetsChange() throws {
        let display = DesktopWidgetDisplay(id: "D", visible: CGRect(x: 58, y: 0, width: 1412, height: 923))
        let previous: [DesktopWidgetKind: CGRect] = [
            .resources: card(163, 488), .power: card(523, 488),
            .todos: card(163, 308), .quota: card(523, 308)]
        let positions = try previous.mapValues { try #require(Layout.position(for: $0, displays: [display])) }
        for includesNative in [false, true] {
            let native = includesNative ? [card(176, 668), card(536, 668)] : []
            let result = Layout.frames(for: Set(DesktopWidgetKind.allCases), positions: positions,
                                       displays: [display], native: native)
            for (kind, frame) in previous { #expect(result[kind] == frame) }
            #expect(result[.weather] == card(163, includesNative ? 128 : 668))
            #expect(result[.usage] == card(523, includesNative ? 128 : 668))
        }
    }

    @Test func allSixFitWhenThereIsNoMarginForAnotherRow() {
        for columns in [1, 2, 3, 6] {
            let bounds = CGRect(x: 0, y: 0, width: columns * 360 - 16, height: (6 / columns) * 180 - 16)
            let screen = DesktopWidgetDisplay(id: "small", visible: bounds)
            let frames = Layout.frames(for: Set(DesktopWidgetKind.allCases), positions: [:], displays: [screen])
            for (i, kind) in [DesktopWidgetKind.weather, .todos, .resources, .power, .usage, .quota].enumerated() {
                #expect(frames[kind] == card(CGFloat(i % columns) * 360, bounds.maxY - 164 - CGFloat(i / columns) * 180))
            }
        }
    }

    @Test func smallAndExtraLargeWidgetsDefineTheSameGrid() {
        let first = CGRect(x: 158, y: 600, width: 164, height: 164)
        let large = CGRect(x: 158, y: 420, width: 704, height: 344)
        for native in [[first], [first.offsetBy(dx: 180, dy: 0), first], [large]] {
            let frames = Layout.frames(for: [.resources, .power], positions: [:],
                                       displays: [main], native: native)
            let y = native[0].minY - 180
            #expect(frames[.resources] == card(158, y))
            #expect(frames[.power] == card(518, y))
        }
    }

    @Test func wrapsAboveTheNativeRowWhenTheSpaceBelowRunsOut() {
        let native = [card(180, 100), card(540, 100)]
        let frames = Layout.frames(for: original, positions: [:],
                                   displays: [main], native: native)
        #expect(frames[.resources] == card(180, 460))
        #expect(frames[.power] == card(540, 460))
        #expect(frames[.todos] == card(180, 280))
        #expect(frames[.quota] == card(540, 280))
    }

    @Test func respectsNativeEdgesOnTheDestinationScreen() {
        let native = [CGRect(x: -1150, y: 226, width: 704, height: 344)]
        let displays = [main, left]
        let frames = Layout.frames(for: [.resources], positions: [:], displays: displays, native: native)
        #expect(frames[.resources] == card(16, 610))
        // Right aligned below a wide system widget. Top aligned on its right.
        #expect(Layout.drop(card(-785, 51), displays: displays, others: [], native: native) == card(-790, 46))
        #expect(Layout.drop(card(-425, 412), displays: displays, others: [], native: native) == card(-430, 406))
        #expect(Layout.drop(card(-930, 310), displays: displays, others: [], native: native) == card(-930, 46))
        #expect(Layout.drop(card(-920, -52), displays: displays, others: [], native: native) == card(-920, -52))
    }

    @Test func movesOnlyTheCardCoveredByANewSystemWidget() throws {
        let native = card(140, 580)
        let stable = card(140, 380)
        let above = try #require(Layout.position(for: native, displays: [main]))
        let below = try #require(Layout.position(for: stable, displays: [main]))
        let frames = Layout.frames(for: [.resources, .power], positions: [.resources: above, .power: below],
                                   displays: [main], native: [native])
        #expect(frames[.power] == stable)
        #expect(frames[.resources] == card(500, 580))
    }

    @Test func exactFitsSpendTheAvailableSpaceOnInterWidgetGaps() {
        for columns in [1, 2, 4] {
            let bounds = CGRect(x: 0, y: 0, width: columns * 360 - 16, height: (4 / columns) * 180 - 16)
            let screen = DesktopWidgetDisplay(id: "small", visible: bounds)
            let frames = Layout.frames(for: original, positions: [:], displays: [screen])
            for (i, kind) in [DesktopWidgetKind.resources, .power, .todos, .quota].enumerated() {
                let x = CGFloat(i % columns) * 360
                let y = bounds.maxY - 164 - CGFloat(i / columns) * 180
                #expect(frames[kind] == card(x, y))
            }
        }
    }

    @Test func tightDisplayPrefersZeroGapToAnOverlap() {
        let screen = DesktopWidgetDisplay(id: "narrow", visible: CGRect(x: 12, y: 0, width: 688, height: 164))
        let native = [card(12, 0)]
        let frames = Layout.frames(for: [.power], positions: [:], displays: [screen], native: native)
        #expect(frames[.power] == card(356, 0))
    }

    @Test func keepsManualPositionsAndReservesTheirSpace() {
        let saved = DesktopWidgetPosition(displayID: main.id, left: 20, top: 19)
        let frames = Layout.frames(for: [.power, .todos], positions: [.todos: saved], displays: [main])
        #expect(frames[.todos] == card(20, 607))
        #expect(frames[.power] == card(16, 250))
        #expect(frames.count == 2)
    }

    @Test func snapsWithinEightPointsAndClampsAtScreenBoundary() {
        let obstacle = card(100, 300)
        #expect(Layout.drop(card(468, 296), displays: [main], others: [obstacle]) == card(460, 300))
        #expect(Layout.drop(card(469, 310), displays: [main], others: [obstacle]) == card(469, 310))
        #expect(Layout.drop(card(6, 60), displays: [main], others: []) == card(0, 66))
        #expect(Layout.drop(card(1050, -15), displays: [main], others: []) == card(936, 50))
        #expect(Layout.drop(card(-265, 550), displays: [main, left], others: []) == card(-344, 506))
        #expect(Layout.drop(card(-1800, 200), displays: [main, left], others: []) == card(-1400, 200))
    }

    @Test func avoidsCoveringOtherCardsWhenDroppedOrRestored() throws {
        let existing = [card(0, 50), card(360, 50), card(0, 230)]
        let result = Layout.drop(existing[0], displays: [main], others: existing)
        #expect(main.visible.contains(result))
        #expect(!existing.contains(where: { result.intersects($0) }))
        let position = try #require(Layout.position(for: existing[0], displays: [main]))
        let frames = Layout.frames(for: [.resources, .todos], positions: [.resources: position, .todos: position],
                                   displays: [main])
        let other = try #require(frames[.todos])
        #expect(!other.intersects(existing[0]))
    }

    @Test func reconnectionRestoresOriginalDisplayAfterTemporaryFallback() throws {
        let original = card(-1270, 377)
        let saved = try #require(Layout.position(for: original, displays: [main, left]))
        let data = try JSONEncoder().encode(saved)
        let restored = try JSONDecoder().decode(DesktopWidgetPosition.self, from: data)
        #expect(restored == DesktopWidgetPosition(displayID: "left", left: 130, top: 129))
        let detached = Layout.frames(for: [.power], positions: [.power: restored], displays: [main])
        #expect(detached[.power] == card(16, 610))
        let moved = DesktopWidgetDisplay(id: "left", visible: left.visible.offsetBy(dx: 2680, dy: 150))
        let reattached = Layout.frames(for: [.power], positions: [.power: restored], displays: [main, moved])
        #expect(reattached[.power] == original.offsetBy(dx: 2680, dy: 150))
    }

    @Test func crowdedScreensKeepEachCardReachable() {
        let tiny = DesktopWidgetDisplay(id: "tiny", visible: CGRect(x: 100, y: -50, width: 409, height: 222))
        let frames = Layout.frames(for: Set(DesktopWidgetKind.allCases), positions: [:], displays: [tiny])
        for (kind, frame) in frames {
            #expect(tiny.visible.contains(frame))
            #expect(frames.allSatisfy { $0.key == kind || $0.value != frame })
        }
    }

    @Test func clampsSavedPositionsAndHandlesMissingScreens() {
        let saved = DesktopWidgetPosition(displayID: main.id, left: 1520, top: 850)
        #expect(Layout.frames(for: [.quota], positions: [.quota: saved], displays: [main])[.quota] == card(936, 50))
        #expect(Layout.frames(for: [.todos], positions: [:], displays: []).isEmpty)
        #expect(Layout.position(for: card(128, 64), displays: []) == nil)
        #expect(Layout.drop(card(128, 64), displays: [], others: []) == card(128, 64))
    }
}
