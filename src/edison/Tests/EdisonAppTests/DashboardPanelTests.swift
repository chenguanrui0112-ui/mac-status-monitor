import CoreGraphics
import Testing
@testable import EdisonApp

@Suite("Menu bar dashboard placement")
struct DashboardPanelTests {
    private let size = CGSize(width: 700, height: 492)
    private let screen = CGRect(x: 71, y: 0, width: 1399, height: 923)

    @Test func centersUnderTheStatusItemAndClearsTheMenuBar() {
        let anchor = CGRect(x: 640, y: 923, width: 42, height: 33)
        let frame = DashboardPanel.frame(for: size, anchor: anchor, in: screen)
        #expect(frame.midX == anchor.midX)
        #expect(frame.maxY == anchor.minY - 6)
        #expect(frame.size == size)
    }

    @Test func staysInsideTheUsableDisplayOnEitherEdge() {
        for x in [75, 1420] {
            let anchor = CGRect(x: x, y: 923, width: 42, height: 33)
            let frame = DashboardPanel.frame(for: size, anchor: anchor, in: screen)
            #expect(screen.contains(frame))
            #expect(frame.minX == screen.minX + 8 || frame.maxX == screen.maxX - 8)
        }
    }

    @Test func usesSecondaryDisplayCoordinatesAndHiddenMenuBar() {
        let left = CGRect(x: -1280, y: -480, width: 1280, height: 900)
        let anchor = CGRect(x: -965, y: 396, width: 30, height: 24)
        let frame = DashboardPanel.frame(for: size, anchor: anchor, in: left)
        #expect(left.contains(frame))
        #expect(frame.maxY == 390)
        #expect(frame.minX == left.minX + 8)
    }
}
