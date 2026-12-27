import AppKit
import Combine
import SwiftUI

@MainActor
final class SidebarController: NSObject, ObservableObject {
    let widgets: DesktopWidgetController
    private let model: AppModel
    private let battery: BatteryMonitor
    private let defaults: UserDefaults
    private let hotKey = SidebarHotKey()
    private var listeners = Set<AnyCancellable>()
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var layouts: [SidebarLayout] = []
    private var interaction = SidebarInteraction()
    private var pending: SidebarInteraction.Action?
    private var delay: Task<Void, Never>?
    private var window: SidebarWindow?
    private var editing = false
    private var started = false

    @Published var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: "sidebarEnabled")
            if started { configure() }
        }
    }
    @Published var edge: SidebarEdge {
        didSet {
            defaults.set(edge.rawValue, forKey: "sidebarEdge")
            if started { refreshScreens() }
        }
    }
    @Published var shortcutEnabled: Bool {
        didSet {
            defaults.set(shortcutEnabled, forKey: "sidebarShortcutEnabled")
            if started { configureShortcut() }
        }
    }
    @Published private(set) var shortcutUnavailable = false
    @Published private(set) var pinned = false

    init(model: AppModel, battery: BatteryMonitor, widgets: DesktopWidgetController, defaults: UserDefaults = .standard) {
        self.widgets = widgets
        self.model = model
        self.battery = battery
        self.defaults = defaults
        enabled = defaults.object(forKey: "sidebarEnabled") as? Bool ?? true
        edge = SidebarEdge(rawValue: defaults.string(forKey: "sidebarEdge") ?? "") ?? .right
        shortcutEnabled = defaults.object(forKey: "sidebarShortcutEnabled") as? Bool ?? true
        super.init()
    }

    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.refreshScreens() }.store(in: &listeners)
        // Reuse the same sleep, lock and screen saver state as the reminder clock.
        model.$sedentaryClock.map(\.isPaused).removeDuplicates().dropFirst()
            .sink { [weak self] paused in
                if paused { self?.hide(animated: false) }
            }.store(in: &listeners)
        configure()
    }

    func stop() {
        started = false
        listeners.removeAll()
        removeMonitors()
        hotKey.unregister()
        hide(animated: false)
    }

    private func configureShortcut() {
        if enabled && shortcutEnabled {
            shortcutUnavailable = !hotKey.register { [weak self] in self?.toggle() }
        } else {
            hotKey.unregister()
            shortcutUnavailable = false
        }
    }

    private func configure() {
        removeMonitors()
        configureShortcut()
        refreshScreens()
        guard enabled else { return }
        // Global monitors only see other apps. The local pass also covers this
        // panel and the menu bar dashboard. Never intercept or forward input to other apps.
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown,
                                         .leftMouseUp, .rightMouseUp, .otherMouseUp]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handle(event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handle(event)
            return event
        }
    }

    private func removeMonitors() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
    }

    private func refreshScreens() {
        let updated = NSScreen.screens.map { SidebarLayout(screen: $0.frame, visible: $0.visibleFrame, edge: edge) }
        if !enabled || updated != layouts { hide(animated: false) }
        layouts = updated
    }

    private func handle(_ event: NSEvent) {
        guard enabled, !model.sedentaryClock.isPaused else { return }
        let down = event.type == .leftMouseDown || event.type == .rightMouseDown || event.type == .otherMouseDown
        if down, let current = interaction.current, !pinned, !editing,
           !current.frame.contains(NSEvent.mouseLocation) {
            hide()
            return
        }
        reevaluate(mouseDown: down || NSEvent.pressedMouseButtons != 0)
    }

    // Do not poll the pointer while idle. Only arm a timer on entry/exit,
    // then recheck location and focus before committing the transition.
    private func reevaluate(mouseDown: Bool) {
        let action = nextAction(mouseDown: mouseDown)
        guard action != pending else { return }
        cancelDelay()
        guard let action else { return }
        pending = action
        delay = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(action == .dismiss ? 380 : 300)) }
            catch { return }
            guard let self else { return }
            self.pending = nil
            guard self.enabled, !self.model.sedentaryClock.isPaused,
                  self.nextAction(mouseDown: NSEvent.pressedMouseButtons != 0) == action else { return }
            switch action {
            case .reveal(let layout): self.show(layout, fromShortcut: false)
            case .dismiss: self.hide()
            }
        }
    }

    private func nextAction(mouseDown: Bool) -> SidebarInteraction.Action? {
        interaction.action(at: NSEvent.mouseLocation, layouts: layouts,
                           heldOpen: pinned || editing, menuOpen: model.isMenuPanelVisible, mouseDown: mouseDown)
    }

    private func cancelDelay() {
        delay?.cancel()
        delay = nil
        pending = nil
    }

    private func toggle() {
        guard enabled, !model.sedentaryClock.isPaused else { return }
        if interaction.current != nil { hide(); return }
        let point = NSEvent.mouseLocation
        if let layout = layouts.first(where: { $0.screen.contains(point) }) ?? layouts.first {
            show(layout, fromShortcut: true)
        }
    }

    func togglePin() {
        pinned.toggle()
        reevaluate(mouseDown: false)
    }

    func setEditing(_ value: Bool) {
        guard interaction.current != nil else { return }
        editing = value
        reevaluate(mouseDown: false)
    }

    private func show(_ layout: SidebarLayout, fromShortcut: Bool) {
        cancelDelay()
        interaction.show(layout, fromShortcut: fromShortcut && !layout.contains(NSEvent.mouseLocation))
        model.sidebarDidAppear()
        let panel = SidebarWindow(frame: layout.frame)
        let view = SidebarView(model: model, battery: battery, controller: self)
        let host = NSHostingView(rootView: SlidingSidebar(content: view, motion: panel.motion, edge: layout.edge))
        host.sizingOptions = []
        panel.contentView = host
        panel.onEscape = { [weak self] in self?.hide() }
        window = panel
        panel.orderFrontRegardless()
        if fromShortcut { panel.makeKey() }
        panel.motion.present()
    }

    func hide(animated: Bool = true) {
        cancelDelay()
        guard let panel = window else { return }
        window = nil
        interaction.close()
        panel.ignoresMouseEvents = true
        panel.motion.dismiss(animated: animated) {
            panel.orderOut(nil)
            panel.contentView = nil
        }
        pinned = false
        editing = false
        model.sidebarDidDisappear()
    }
}

private final class SidebarWindow: NSPanel {
    let motion = SidebarMotion()
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = "edison 侧边栏"
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        level = .floating
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }

    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

// Animate inside a stationary transparent window so the panel never slides
// across the seam and onto a neighbouring display.
@MainActor
private final class SidebarMotion: ObservableObject {
    @Published var shown = false
    private var closing = false

    func present() {
        Task { @MainActor in
            await Task.yield()
            guard !closing else { return }
            withAnimation(.smooth(duration: 0.25)) { shown = true }
        }
    }

    func dismiss(animated: Bool, completion: @escaping () -> Void) {
        closing = true
        guard animated, shown else { completion(); return }
        withAnimation(.easeIn(duration: 0.16), completionCriteria: .removed) {
            shown = false
        } completion: { completion() }
    }
}

private struct SlidingSidebar: View {
    let content: SidebarView
    @ObservedObject var motion: SidebarMotion
    let edge: SidebarEdge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            content
                .frame(width: proxy.size.width, height: proxy.size.height)
                .offset(x: motion.shown || reduceMotion ? 0 : proxy.size.width * (edge == .left ? -1 : 1))
                .opacity(motion.shown ? 1 : 0)
        }
    }
}

struct SidebarSettings: View {
    @EnvironmentObject private var sidebar: SidebarController

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label("自动隐藏侧边栏", systemImage: "sidebar.\(sidebar.edge.rawValue)")
                Spacer()
                if sidebar.enabled {
                    Picker("唤出位置", selection: $sidebar.edge) {
                        ForEach(SidebarEdge.allCases, id: \.self) { edge in Text(edge.title).tag(edge) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 102)
                }
                Toggle("自动隐藏侧边栏", isOn: $sidebar.enabled).labelsHidden().toggleStyle(.switch)
            }
            if sidebar.enabled {
                HStack(spacing: 3) {
                    Text("在屏幕\(sidebar.edge.title)中段停留 0.3 秒")
                        .foregroundStyle(Color.panelSecondary)
                    Spacer()
                    Toggle("⌃⌥E", isOn: $sidebar.shortcutEnabled)
                        .accessibilityLabel("使用 Control Option E 切换侧边栏")
                        .toggleStyle(.checkbox)
                        .help("按 Control + Option + E 显示或隐藏侧边栏")
                }
                .font(.system(size: 12))
                if sidebar.shortcutUnavailable {
                    Text("快捷键不可用，仍可从屏幕边缘唤出").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
