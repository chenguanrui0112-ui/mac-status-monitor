import AppKit
import Combine

// Finder owns the desktop as well as ordinary windows. Clicking the wallpaper can
// leave Finder windows on screen, so remember that click until their layout changes.
struct DesktopFocusState {
    private var desktopSelection: [CGRect]?

    mutating func isFocused(frontFinderPID: pid_t?, windows: [[String: Any]],
                            screens: [CGRect], click: CGPoint? = nil) -> Bool {
        var finderFrames: [CGRect] = []
        var hitWindow = false
        for window in windows {
            guard window[kCGWindowLayer as String] as? Int == 0,
                  (window[kCGWindowAlpha as String] as? CGFloat ?? 1) > 0.01,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  screens.contains(where: {
                      // Show Desktop may leave a narrow strip of a window at the screen edge.
                      let visible = frame.intersection($0)
                      return visible.width >= 48 && visible.height >= 48
                  }) else { continue }
            guard let frontFinderPID else {
                desktopSelection = nil
                return false
            }
            if window[kCGWindowOwnerPID as String] as? pid_t == frontFinderPID {
                finderFrames.append(frame)
            }
            if let click, frame.contains(click) { hitWindow = true }
        }
        if finderFrames.isEmpty {
            desktopSelection = nil
            return true
        }
        if click != nil {
            desktopSelection = hitWindow ? nil : finderFrames
        } else if desktopSelection != finderFrames {
            desktopSelection = nil
        }
        return desktopSelection != nil
    }
}

@MainActor
final class DesktopFocusMonitor {
    private var listeners = Set<AnyCancellable>()
    private var mouseMonitor: Any?
    private var pendingRefresh: Task<Void, Never>?
    private var pendingClick: CGPoint?
    private var state = DesktopFocusState()
    var onNativeLayout: (([CGRect]) -> Void)?
    private var lastFocus: Bool?
    private var changed: (@MainActor (Bool) -> Void)?

    var isRunning: Bool { !listeners.isEmpty }
    var tracksFocus: Bool { changed != nil }

    func start(trackingFocus: Bool, _ changed: @escaping @MainActor (Bool) -> Void) {
        stop()
        if trackingFocus { self.changed = changed }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.didHideApplicationNotification, NSWorkspace.screensDidWakeNotification] {
            center.publisher(for: name).receive(on: DispatchQueue.main).sink { [weak self] _ in
                self?.state = DesktopFocusState()
                self?.scheduleRefresh()
            }.store(in: &listeners)
        }
        if trackingFocus {
            mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
                self?.pendingClick = NSEvent.mouseLocation
                self?.scheduleRefresh()
            }
        }
        // A gesture or Cmd-M may hide the last window without switching apps.
        Timer.publish(every: 2, tolerance: 0.3, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.refresh() }.store(in: &listeners)
        refresh()
    }

    func stop() {
        listeners.removeAll()
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        pendingRefresh?.cancel()
        pendingRefresh = nil
        pendingClick = nil
        changed = nil
        lastFocus = nil
        state = DesktopFocusState()
    }

    isolated deinit { stop() }

    // Coalesce activation, space changes and a click into one check after the target settles.
    func scheduleRefresh() {
        guard isRunning, pendingRefresh == nil else { return }
        pendingRefresh = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            self?.pendingRefresh = nil
            self?.refresh()
        }
    }

    private func refresh() {
        guard isRunning, pendingRefresh == nil else { return }
        // Fixed color modes only need geometry, never mouse or focus tracking.
        guard tracksFocus else {
            onNativeLayout?(NativeDesktopWidgets.current())
            return
        }
        let click = pendingClick
        pendingClick = nil
        let app = NSWorkspace.shared.frontmostApplication
        let finderPID = app?.bundleIdentifier == "com.apple.finder" ? app?.processIdentifier : nil
        // Normal clicks in other apps should not enumerate windows.
        if click != nil, finderPID == nil, lastFocus == false { return }
        let screens = NSScreen.screens
        let desktopClick = click.flatMap { point in
            screens.contains(where: { $0.visibleFrame.contains(point) }) ? point : nil
        }
        // AppKit coordinates start at the bottom left; Quartz uses the top left of the primary screen.
        guard let top = screens.first?.frame.maxY,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else {
            state = DesktopFocusState()
            publish(finderPID != nil)
            return
        }
        // Reuse this snapshot for native widget moves instead of polling twice.
        onNativeLayout?(NativeDesktopWidgets.frames(in: windows, desktopTop: top))
        let frames = screens.map { CGRect(x: $0.frame.minX, y: top - $0.frame.maxY,
                                          width: $0.frame.width, height: $0.frame.height) }
        let focus = state.isFocused(frontFinderPID: finderPID, windows: windows, screens: frames,
                                    click: desktopClick.map { CGPoint(x: $0.x, y: top - $0.y) })
        publish(focus)
    }

    private func publish(_ focused: Bool) {
        guard focused != lastFocus else { return }
        lastFocus = focused
        changed?(focused)
    }
}
