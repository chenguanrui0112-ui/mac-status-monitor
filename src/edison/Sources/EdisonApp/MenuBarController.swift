import AppKit
import Combine

/// A status item with a transparent host, so the dashboard draws the same single
/// glass surface as the sidebar. AppKit still owns the item and its placement.
@MainActor
final class MenuBarController: NSObject {
    private let content: () -> NSView
    private let item: NSStatusItem
    private var icon: AnyCancellable?
    private var panel: DashboardPanel?
    private var globalClick: Any?
    private var localClick: Any?
    private var dismissal = Set<AnyCancellable>()

    init(battery: BatteryMonitor, defaults: UserDefaults = .standard, content: @escaping () -> NSView) {
        self.content = content
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        // Reuse the position of the original MenuBarExtra.
        item.autosaveName = "Item-0"
        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(toggle)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.setAccessibilityLabel("edison")
        let preference = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .map { _ in () }.prepend(())
            .map { defaults.object(forKey: "showBatteryInMenuBar") as? Bool ?? true }
            .removeDuplicates()
        icon = battery.$smoothedReading.combineLatest(preference)
            .receive(on: DispatchQueue.main)
            .sink { [weak button] reading, showBattery in
                let image = showBattery ? reading.map { BatteryMenuIcon.image(for: $0, showPercentage: true) } : nil
                button?.image = image ?? EdisonImages.menuBarMark
                button?.setAccessibilityValue(reading?.powerSummary ?? "电池数据暂不可用")
                button?.toolTip = reading.map { "edison · " + $0.powerSummary } ?? "edison"
            }
    }

    func stop() {
        hide()
        icon = nil
        NSStatusBar.system.removeStatusItem(item)
    }

    @objc private func toggle() {
        guard panel == nil else { hide(); return }
        guard let button = item.button, let anchor = button.window,
              let screen = anchor.screen ?? NSScreen.main else { return }
        let host = content()
        let frame = DashboardPanel.frame(for: host.fittingSize, anchor: anchor.frame, in: screen.visibleFrame)
        let window = DashboardPanel(frame: frame)
        window.onEscape = { [weak self] in self?.hide() }
        window.contentView = host
        panel = window
        button.highlight(true)
        watchForDismissal()
        window.makeKeyAndOrderFront(nil)
    }

    private func watchForDismissal() {
        // Keep the button click for toggle(). Only observe mouse events while open.
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalClick = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in self?.hide() }
        localClick = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            guard let self, let source = event.window, source !== self.item.button?.window,
                  source !== self.panel, source.parent !== self.panel,
                  source.level.rawValue < NSWindow.Level.popUpMenu.rawValue else { return event }
            self.hide()
            return event
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .filter { note in
                (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                    != ProcessInfo.processInfo.processIdentifier
            }
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.hide() }.store(in: &dismissal)
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.screensDidSleepNotification] {
            workspace.publisher(for: name).receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.hide() }.store(in: &dismissal)
        }
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.hide() }.store(in: &dismissal)
    }

    private func hide() {
        guard let panel else { return }
        dismissal.removeAll()
        if let globalClick { NSEvent.removeMonitor(globalClick) }
        if let localClick { NSEvent.removeMonitor(localClick) }
        globalClick = nil
        localClick = nil
        self.panel = nil
        item.button?.highlight(false)
        panel.orderOut(nil)
        panel.contentView = nil
    }
}

final class DashboardPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = "edison"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .statusBar
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        collectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
    }

    nonisolated static func frame(for size: CGSize, anchor: CGRect, in visible: CGRect) -> CGRect {
        let inset = min(8, max(0, (visible.width - size.width) / 2))
        let left = min(visible.maxX - size.width - inset, (anchor.midX - size.width / 2).rounded())
        let top = min(visible.maxY, anchor.minY) - 6
        return CGRect(x: max(visible.minX + inset, left), y: max(visible.minY, top - size.height),
                      width: size.width, height: size.height)
    }

    override func cancelOperation(_ sender: Any?) { onEscape?() }
}
