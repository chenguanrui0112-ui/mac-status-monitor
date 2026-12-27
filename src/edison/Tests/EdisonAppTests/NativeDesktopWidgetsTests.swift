import CoreGraphics
import Foundation
import Testing
@testable import EdisonApp

@Suite("System desktop widget bounds")
struct NativeDesktopWidgetsTests {
    private let icons = Int(CGWindowLevelForKey(.desktopIconWindow))

    private func window(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 360, _ h: CGFloat = 180,
                        pid: pid_t = 17, layer: Int? = nil, alpha: CGFloat = 1) -> [String: Any] {
        [
            kCGWindowLayer as String: layer ?? icons + 2,
            kCGWindowAlpha as String: alpha,
            kCGWindowOwnerPID as String: pid,
            kCGWindowBounds as String: CGRect(x: x, y: y, width: w, height: h).dictionaryRepresentation
        ]
    }

    @Test func removesSystemRimAndConvertsToAppKitBeforeAligning() {
        let windows = [window(528, 116), window(168, 116), window(168, 116)]
        var resolved: [pid_t] = []
        let native = NativeDesktopWidgets.frames(in: windows, desktopTop: 956) {
            resolved.append($0)
            return "com.apple.notificationcenterui"
        }
        #expect(resolved == [17])
        #expect(native == [CGRect(x: 176, y: 668, width: 344, height: 164),
                           CGRect(x: 536, y: 668, width: 344, height: 164)])
        let screen = DesktopWidgetDisplay(id: "main", visible: CGRect(x: 71, y: 0, width: 1399, height: 923))
        let cards = DesktopWidgetLayout.frames(for: Set(DesktopWidgetKind.allCases), positions: [:],
                                               displays: [screen], native: native)
        #expect(cards[.resources] == native[0].offsetBy(dx: 0, dy: -180))
        #expect(cards[.power] == native[1].offsetBy(dx: 0, dy: -180))
        #expect(cards[.todos] == native[0].offsetBy(dx: 0, dy: -360))
        #expect(cards[.quota] == native[1].offsetBy(dx: 0, dy: -360))
    }

    @Test func ignoresUnrelatedWindowsAndSupportsOtherScreenOrigins() {
        let windows = [
            window(0, 0, 1470, 956), window(0, 0, 720, 180), window(30, 10, pid: 91),
            window(20, 40, layer: 0), window(50, 10, layer: icons), window(0, 0, alpha: 0), [:],
            window(-900, -400, 180, 180), window(-720, -400, 360, 360), window(-900, -40, 720, 360)
        ]
        let native = NativeDesktopWidgets.frames(in: windows, desktopTop: 956) { pid in
            pid == 17 ? "com.apple.notificationcenterui" : "com.edison.macstatus.monitor"
        }
        #expect(native == [
            CGRect(x: -892, y: 1184, width: 164, height: 164),
            CGRect(x: -712, y: 1004, width: 344, height: 344),
            CGRect(x: -892, y: 644, width: 704, height: 344)
        ])
    }
}
