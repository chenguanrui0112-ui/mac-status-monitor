import CoreGraphics
import Foundation
import Testing
@testable import EdisonApp

@Suite("Desktop widget focus")
struct DesktopFocusMonitorTests {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let finder: pid_t = 101

    private func window(_ pid: pid_t, layer: Int = 0, alpha: CGFloat = 1,
                        x: CGFloat = 40, y: CGFloat = 80) -> [String: Any] {
        let frame = CGRect(x: x, y: y, width: 640, height: 480)
        return [kCGWindowLayer as String: layer, kCGWindowOwnerPID as String: NSNumber(value: pid),
                kCGWindowAlpha as String: alpha, kCGWindowBounds as String: frame.dictionaryRepresentation]
    }

    @Test func switchingToFinderDoesNotAlwaysMeanDesktop() {
        var state = DesktopFocusState()
        let apps = [window(123)]
        #expect(state.isFocused(frontFinderPID: nil, windows: apps, screens: [screen]) == false)
        #expect(state.isFocused(frontFinderPID: finder, windows: apps, screens: [screen]) == true)
        #expect(state.isFocused(frontFinderPID: finder, windows: [window(finder)] + apps, screens: [screen]) == false)
    }

    @Test func wallpaperClickPersistsUntilWindowInteraction() {
        var state = DesktopFocusState()
        let windows = [window(finder)]
        let wallpaper = CGPoint(x: 1050, y: 700)
        let file = CGPoint(x: 100, y: 150)
        #expect(state.isFocused(frontFinderPID: finder, windows: windows, screens: [screen], click: wallpaper) == true)
        #expect(state.isFocused(frontFinderPID: finder, windows: windows, screens: [screen]) == true)
        #expect(state.isFocused(frontFinderPID: finder, windows: windows, screens: [screen], click: file) == false)
        #expect(state.isFocused(frontFinderPID: finder, windows: windows, screens: [screen], click: wallpaper) == true)
        #expect(state.isFocused(frontFinderPID: finder, windows: [window(finder, x: 200)], screens: [screen]) == false)
    }

    @Test func returningToTheSameFinderWindowClearsAWallpaperClick() {
        var state = DesktopFocusState()
        let windows = [window(123), window(finder)]
        let desktop = CGPoint(x: 980, y: 720)
        #expect(state.isFocused(frontFinderPID: finder, windows: windows, screens: [screen], click: desktop) == true)
        #expect(state.isFocused(frontFinderPID: nil, windows: windows, screens: [screen]) == false)
        #expect(state.isFocused(frontFinderPID: finder, windows: windows, screens: [screen]) == false)
    }

    @Test func minimizingLastWindowIgnoresWidgetsMenusAndHiddenWindows() {
        var state = DesktopFocusState()
        let overlays = [window(201, layer: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1),
                        window(202, layer: 25), window(203, alpha: 0)]
        #expect(state.isFocused(frontFinderPID: nil, windows: overlays + [window(123)], screens: [screen]) == false)
        #expect(state.isFocused(frontFinderPID: nil, windows: overlays, screens: [screen]) == true)
        #expect(state.isFocused(frontFinderPID: nil, windows: [], screens: [screen]) == true)
    }

    @Test func showDesktopIgnoresSliversButRespectsOtherScreens() {
        var state = DesktopFocusState()
        let second = CGRect(x: -1280, y: -200, width: 1280, height: 800)
        let windows = [window(201, x: 1410), window(202, y: 880), window(203, x: -620)]
        #expect(state.isFocused(frontFinderPID: nil, windows: windows, screens: [screen]) == true)
        #expect(state.isFocused(frontFinderPID: nil, windows: windows, screens: [screen, second]) == false)
    }
}
