import AppKit
import Combine
import SwiftUI

enum DesktopWidgetAppearance: String, CaseIterable {
    case automatic, color, monochrome

    var title: String {
        switch self {
        case .automatic: "自动"
        case .color: "彩色"
        case .monochrome: "单色"
        }
    }

    func isDimmed(desktopFocused: Bool) -> Bool {
        switch self {
        case .automatic: !desktopFocused
        case .color: false
        case .monochrome: true
        }
    }
}

struct DesktopWidgetPreferences: Codable, Equatable {
    var selected: Set<DesktopWidgetKind> = [.resources]
    var hidden = false
    var locked = false
    var positions: [DesktopWidgetKind: DesktopWidgetPosition] = [:]

    // nil identifies v1 layouts, which stored automatically placed cards and
    // manual placements together. Keep the last location for login and Spaces
    // where the system widgets haven't appeared yet.
    var automaticPositions: Set<DesktopWidgetKind>?
    var waitingForFirstRow: Bool?
    var displayed: Set<DesktopWidgetKind> { hidden ? [] : selected }

    mutating func prepareGrid() {
        guard automaticPositions == nil else { return }
        automaticPositions = []
        guard !locked else { return }
        // The old default was a 16 pt inset, 344×184 cards and 12 pt gutters.
        positions = positions.filter { _, p in
            let oldColumn = (p.left - 16) / 356
            let oldRow = (p.top - 16) / 196
            return oldColumn < 0 || oldRow < 0 || oldColumn.rounded() != oldColumn || oldRow.rounded() != oldRow
        }
    }

    func reservedPositions(alignToNative: Bool) -> [DesktopWidgetKind: DesktopWidgetPosition] {
        guard alignToNative, !locked, waitingForFirstRow != true, let automaticPositions else { return positions }
        return positions.filter { !automaticPositions.contains($0.key) }
    }

    // Only newly added automatic cards can wait for a pair of system widgets.
    // Move both once, never a hand-placed card or an existing locked card.
    mutating func finishFirstRow(_ frames: inout [DesktopWidgetKind: CGRect],
                                 displays: [DesktopWidgetDisplay], native: [CGRect]) {
        guard !hidden, let main = displays.first, frames[.weather] != nil, frames[.usage] != nil,
              let row = DesktopWidgetLayout.replacementRow(above: frames, on: main),
              row.keys.allSatisfy({ positions[$0] == nil || automaticPositions?.contains($0) == true })
        else { return }
        if waitingForFirstRow != true {
            guard row.keys.contains(where: { positions[$0] == nil }),
                  row.values.allSatisfy({ slot in
                      native.contains { $0.size == slot.size && abs($0.minX - slot.minX) <= 16
                          && abs($0.minY - slot.minY) <= 2 }
                  }) else { return }
            waitingForFirstRow = true
            return
        }
        guard row.values.allSatisfy({ slot in
            !native.contains { $0.intersects(slot.insetBy(dx: -16, dy: -16)) }
        }) else { return }
        for (kind, slot) in row {
            frames[kind] = slot
            positions[kind] = DesktopWidgetLayout.position(for: slot, displays: displays)
        }
        waitingForFirstRow = nil
    }

    mutating func setDisplayed(_ kind: DesktopWidgetKind, _ display: Bool) {
        if display {
            selected.insert(kind)
            hidden = false
        } else {
            selected.remove(kind)
            waitingForFirstRow = nil
        }
    }

    mutating func setVisible(_ visible: Bool) {
        hidden = !visible
        if visible && selected.isEmpty { selected = [.resources] }
    }
}

@MainActor
final class DesktopWidgetController: NSObject, ObservableObject, NSWindowDelegate {
    private static let key = "desktopWidgets.v1"
    // Keep the appearance independent from the layout saved by previous versions.
    private static let appearanceKey = "desktopWidgetAppearance"
    @Published private(set) var preferences: DesktopWidgetPreferences
    @Published private(set) var appearance: DesktopWidgetAppearance
    @Published private(set) var desktopFocused = true
    private let focus = DesktopFocusMonitor()
    private var allOccluded = false
    private var nativeFrames: [CGRect] = []
    private var pauseObservation: AnyCancellable?
    var dimmed: Bool { appearance.isDimmed(desktopFocused: desktopFocused) }
    private let defaults: UserDefaults
    private let model: AppModel
    private let battery: BatteryMonitor
    let weather: WeatherStore
    let usage: ScreenTimeStore
    private var windows: [DesktopWidgetKind: DesktopWidgetPanel] = [:]
    private var active = false
    private var updateTask: Task<Void, Never>?
    private var dragTask: Task<Void, Never>?
    private var screenTask: Task<Void, Never>?

    init(model: AppModel, battery: BatteryMonitor, defaults: UserDefaults = .standard,
         weather: WeatherStore? = nil, usage: ScreenTimeStore? = nil) {
        self.model = model
        self.battery = battery
        self.defaults = defaults
        self.weather = weather ?? WeatherStore(defaults: defaults)
        self.usage = usage ?? ScreenTimeStore(defaults: defaults)
        appearance = defaults.string(forKey: Self.appearanceKey)
            .flatMap(DesktopWidgetAppearance.init(rawValue:)) ?? .automatic
        preferences = defaults.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode(DesktopWidgetPreferences.self, from: $0)
        } ?? DesktopWidgetPreferences()
        super.init()
    }

    func start() {
        guard !active else { return }
        active = true
        allOccluded = false
        preferences.prepareGrid()
        focus.onNativeLayout = { [weak self] frames in
            guard let self, frames != self.nativeFrames,
                  self.preferences.waitingForFirstRow == true || (!frames.isEmpty && !self.preferences.locked),
                  self.dragTask == nil, NSEvent.pressedMouseButtons & 1 == 0 else { return }
            self.screenChange()
        }
        pauseObservation = model.$sedentaryClock.map(\.isPaused).removeDuplicates().dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateFocusMonitoring()
                self?.updateCardData()
            }
        NotificationCenter.default.addObserver(self, selector: #selector(screenChange),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        arrange()
    }

    func stop() {
        active = false
        pauseObservation = nil
        focus.onNativeLayout = nil
        updateFocusMonitoring()
        NotificationCenter.default.removeObserver(self)
        updateTask?.cancel()
        dragTask?.cancel()
        dragTask = nil
        screenTask?.cancel()
        for kind in Array(windows.keys) { remove(kind) }
        updateCardData()
        model.setVisibleDesktopWidgets([])
    }

    func setAppearance(_ value: DesktopWidgetAppearance) {
        guard appearance != value else { return }
        appearance = value
        defaults.set(value.rawValue, forKey: Self.appearanceKey)
        updateFocusMonitoring()
    }

    private func updateFocusMonitoring() {
        let trackFocus = appearance == .automatic
        let required = active && (trackFocus || !preferences.locked || preferences.waitingForFirstRow == true)
            && !preferences.displayed.isEmpty
            && !allOccluded && !model.sedentaryClock.isPaused
        guard required != focus.isRunning || (required && trackFocus != focus.tracksFocus) else { return }
        if required {
            focus.start(trackingFocus: trackFocus) { [weak self] focused in
                guard let self, self.desktopFocused != focused else { return }
                self.desktopFocused = focused
            }
        } else {
            focus.stop()
        }
    }

    func setVisible(_ visible: Bool) {
        preferences.setVisible(visible)
        arrange()
    }

    func setDisplayed(_ kind: DesktopWidgetKind, _ display: Bool) {
        preferences.setDisplayed(kind, display)
        arrange()
    }

    func setLocked(_ locked: Bool) {
        preferences.locked = locked
        for panel in windows.values { panel.isMovable = !locked }
        updateFocusMonitoring()
        save()
    }

    func resetPositions() {
        guard !preferences.locked else { return }
        preferences.positions.removeAll()
        preferences.automaticPositions = []
        preferences.waitingForFirstRow = nil
        arrange()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(preferences) { defaults.set(data, forKey: Self.key) }
    }

    private var displays: [DesktopWidgetDisplay] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { return nil }
            let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue()
            let id = uuid.map { CFUUIDCreateString(nil, $0) as String } ?? number.stringValue
            return DesktopWidgetDisplay(id: id, visible: screen.visibleFrame)
        }
    }

    @objc private func screenChange() {
        screenTask?.cancel()
        screenTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            self?.arrange()
        }
    }

    private func arrange() {
        guard active else { save(); return }
        let enabled = preferences.displayed
        let screens = displays
        nativeFrames = enabled.isEmpty ? [] : NativeDesktopWidgets.current()
        let reserved = preferences.reservedPositions(alignToNative: !nativeFrames.isEmpty)
        var frames = DesktopWidgetLayout.frames(for: enabled, positions: reserved, displays: screens, native: nativeFrames)
        preferences.finishFirstRow(&frames, displays: screens, native: nativeFrames)
        updateFocusMonitoring()
        for kind in DesktopWidgetKind.allCases {
            guard let frame = frames[kind] else { remove(kind); continue }
            if let panel = windows[kind] {
                if panel.frame != frame { panel.setFrame(frame, display: true) }
            } else {
                let panel = DesktopWidgetPanel(kind: kind, frame: frame)
                panel.isMovable = !preferences.locked
                panel.delegate = self
                panel.dragBegan = { [weak self] in self?.beginDrag(kind) }
                let view = DesktopWidgetView(kind: kind, model: model, battery: battery, controller: self)
                let host = WidgetHost(rootView: view)
                host.sizingOptions = []
                panel.contentView = host
                windows[kind] = panel
                panel.orderFrontRegardless()
            }
            // A temporary fallback for a disconnected display must not replace a manual slot.
            if reserved[kind] == nil,
               let position = DesktopWidgetLayout.position(for: frame, displays: screens),
               preferences.positions[kind] != position {
                preferences.positions[kind] = position
                preferences.automaticPositions?.insert(kind)
            }
        }
        updateCardData()
        save()
        scheduleVisibilityUpdate()
    }

    private func remove(_ kind: DesktopWidgetKind) {
        guard let window = windows.removeValue(forKey: kind) else { return }
        window.delegate = nil
        window.orderOut(nil)
        window.contentView = nil
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        // Uncovering a card can signal Show Desktop without a change of frontmost app.
        if let panel = notification.object as? DesktopWidgetPanel, panel.occlusionState.contains(.visible) {
            allOccluded = false
            updateFocusMonitoring()
            focus.scheduleRefresh()
        }
        scheduleVisibilityUpdate()
    }

    private func scheduleVisibilityUpdate() {
        guard active else { return }
        updateTask?.cancel()
        updateTask = Task { [weak self] in
            // Ignore short-lived occlusion changes during Space animations.
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            guard let self, self.active else { return }
            let visible = self.windows.filter { $0.value.isVisible && $0.value.occlusionState.contains(.visible) }
            self.allOccluded = visible.isEmpty
            self.updateFocusMonitoring()
            self.updateCardData()
            self.model.setVisibleDesktopWidgets(Set(visible.keys))
        }
    }

    // Neither service belongs to the menu or sidebar. Do not make a network
    // request or read activity just because the settings page is open.
    private func updateCardData() {
        func visible(_ kind: DesktopWidgetKind) -> Bool {
            guard active, !model.sedentaryClock.isPaused, let panel = windows[kind] else { return false }
            return panel.isVisible && panel.occlusionState.contains(.visible)
        }
        weather.setActive(visible(.weather))
        usage.setActive(visible(.usage))
    }

    private func beginDrag(_ kind: DesktopWidgetKind) {
        guard let panel = windows[kind], !preferences.locked else { return }
        dragTask?.cancel()
        let initialFrame = panel.frame
        // performDrag hands off to WindowServer, which can consume the mouse-up.
        // Check the button only for the duration of this drag.
        dragTask = Task { [weak self, weak panel] in
            repeat {
                do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
            } while NSEvent.pressedMouseButtons & 1 != 0
            guard let self else { return }
            self.dragTask = nil
            guard let panel, self.windows[kind] === panel, panel.frame != initialFrame else { return }
            let screens = self.displays
            let others = self.windows.filter { $0.key != kind }.map { $0.value.frame }
            let frame = DesktopWidgetLayout.drop(panel.frame, displays: screens, others: others,
                                                 native: NativeDesktopWidgets.current())
            panel.setFrame(frame, display: true)
            self.preferences.automaticPositions?.remove(kind)
            self.preferences.waitingForFirstRow = nil
            self.preferences.positions[kind] = DesktopWidgetLayout.position(for: frame, displays: screens)
            self.save()
        }
    }
}

private final class WidgetHost: NSHostingView<DesktopWidgetView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class DesktopWidgetPanel: NSPanel {
    private let kind: DesktopWidgetKind
    var dragBegan: (() -> Void)?
    override var canBecomeKey: Bool { kind == .todos || kind == .weather }
    override var canBecomeMain: Bool { false }

    init(kind: DesktopWidgetKind, frame: NSRect) {
        self.kind = kind
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = "edison · \(kind.title)"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        collectionBehavior = [.stationary, .canJoinAllSpaces, .ignoresCycle, .fullScreenNone]
        animationBehavior = .none
    }

    // Reserve the top edge for dragging. Keep action buttons, text fields,
    // scrollable reminders and quota rings fully interactive.
    override func sendEvent(_ event: NSEvent) {
        if isMovable, event.type == .leftMouseDown, !event.modifierFlags.contains(.control),
           Self.isDragPoint(event.locationInWindow, kind: kind, size: frame.size) {
            dragBegan?()
            performDrag(with: event)
            return
        }
        super.sendEvent(event)
    }

    nonisolated static func isDragPoint(_ point: CGPoint, kind: DesktopWidgetKind, size: CGSize) -> Bool {
        let top = size.height - point.y
        switch kind {
        case .resources, .power: return true
        case .todos: return top < 40 && point.x < size.width - 56
        case .weather, .usage, .quota: return top < 12
        }
    }
}
