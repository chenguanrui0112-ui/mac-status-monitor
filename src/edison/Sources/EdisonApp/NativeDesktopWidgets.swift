import AppKit

/// Only window geometry is needed. Widget contents and window titles stay private.
enum NativeDesktopWidgets {
    private static let bundleID = "com.apple.notificationcenterui"

    @MainActor
    static func current() -> [CGRect] {
        guard let top = NSScreen.screens.first?.frame.maxY,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return [] }
        return frames(in: windows, desktopTop: top)
    }

    static func frames(in windows: [[String: Any]], desktopTop: CGFloat,
                       owner: (pid_t) -> String? = { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier })
        -> [CGRect] {
        let icons = Int(CGWindowLevelForKey(.desktopIconWindow))
        var result: [CGRect] = []
        var owners: [pid_t: Bool] = [:]
        for window in windows {
            guard let level = window[kCGWindowLayer as String] as? Int, level > icons, level < 0,
                  (window[kCGWindowAlpha as String] as? CGFloat ?? 1) > 0.01,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.width.isFinite, frame.height.isFinite, frame.origin.x.isFinite, frame.origin.y.isFinite,
                  frame.width >= 164, frame.height >= 164 else { continue }
            if owners[pid] == nil { owners[pid] = owner(pid) == bundleID }
            guard owners[pid] == true else { continue }
            // Notification Center reserves an 8 pt transparent rim around each
            // desktop tile. Ignore its full-screen editing and notification panels.
            let units = CGSize(width: (frame.width / 180).rounded(), height: (frame.height / 180).rounded())
            guard (units == CGSize(width: 1, height: 1) || units == CGSize(width: 2, height: 1)
                || units == CGSize(width: 2, height: 2) || units == CGSize(width: 4, height: 2)),
                abs(frame.width - 180 * units.width) <= 1,
                abs(frame.height - 180 * units.height) <= 1 else { continue }
            let card = CGRect(x: frame.minX, y: desktopTop - frame.maxY,
                              width: frame.width, height: frame.height).insetBy(dx: 8, dy: 8)
            if !result.contains(card) { result.append(card) }
        }
        return result.sorted { $0.maxY == $1.maxY ? $0.minX < $1.minX : $0.maxY > $1.maxY }
    }
}
