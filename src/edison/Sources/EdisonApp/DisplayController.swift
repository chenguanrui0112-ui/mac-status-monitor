import AppKit
import CoreGraphics
import IOKit

struct ManagedScreen: Identifiable, Equatable, Codable {
    let id: CGDirectDisplayID
    let path: String
    let name: String
    let builtIn: Bool
    let online: Bool
    let usable: Bool
}

struct DisplaySelection {
    let wanted: Set<CGDirectDisplayID>
    let initial: [ManagedScreen]

    var valid: Bool { !wanted.isEmpty && wanted.isSubset(of: initial.map(\.id)) }

    func canDisconnect(_ screen: ManagedScreen, current: [ManagedScreen]) -> Bool {
        valid && !wanted.contains(screen.id) && initial.contains { $0.id == screen.id && $0.path == screen.path }
            && current.contains { wanted.contains($0.id) && $0.usable }
    }
}

@MainActor
final class DisplayController: NSObject, ObservableObject {
    @Published private(set) var screens: [ManagedScreen] = []
    @Published private(set) var mainDisplayID = CGMainDisplayID()
    @Published private(set) var switching = false
    @Published private(set) var message: String?
    let available = DisplaySystem.available
    private var owned: [UInt32: ManagedScreen] = [:]
    private var suspended = false
    private var scheduled: Task<Void, Never>?
    private var recoveryTimer: Timer?
    private let journal = "edisonDisabledOutputs"

    func start() {
        let defaults = UserDefaults.standard
        if let session = DisplaySystem.session,
           let saved = defaults.dictionary(forKey: journal), saved["session"] as? String == session,
           let data = saved["screens"] as? Data, let entries = try? JSONDecoder().decode([ManagedScreen].self, from: data) {
            for screen in entries { owned[screen.id] = screen }
        }
        // A previous version journaled just the internal display ID.
        if let old = defaults.dictionary(forKey: "edisonDisconnectedPanel"), let session = DisplaySystem.session,
           old["session"] as? String == session, let id = (old["id"] as? NSNumber)?.uint32Value,
           DisplaySystem.onConsole, DisplaySystem.lidIsOpen, CGDisplayIsOnline(id) == 0,
           DisplaySystem.set(id, enabled: true) { defaults.removeObject(forKey: "edisonDisconnectedPanel") }

        NotificationCenter.default.addObserver(self, selector: #selector(schedule), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self, selector: #selector(pause), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(resume), name: name, object: nil)
        }
        if !owned.isEmpty { restoreOwned() }
        refresh()
    }

    @objc private func schedule() {
        guard !suspended else { return }
        scheduled?.cancel()
        scheduled = Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if !Task.isCancelled { refresh() }
        }
    }

    @objc private func pause() { suspended = true; scheduled?.cancel() }
    @objc private func resume() { suspended = false; schedule() }

    func refresh() {
        guard !switching, !suspended, DisplaySystem.onConsole, let current = DisplaySystem.screens() else { return }
        let main = CGMainDisplayID()
        if main != mainDisplayID { mainDisplayID = main }
        if current != screens { screens = current }
        // On unplug a disabled built-in can disappear even from SkyLight's list.
        if !owned.isEmpty && !current.contains(where: \.online) { restoreOwned() }
        let pending = owned.filter { id, screen in
            guard let item = current.first(where: { $0.id == id && $0.path == screen.path }) else {
                return screen.builtIn
            }
            return !item.online
        }
        if pending != owned {
            owned = pending
            saveJournal()
        }
        watchRecovery()
    }

    func select(_ wanted: Set<UInt32>) async {
        guard !switching, available, !suspended, DisplaySystem.onConsole,
              let initial = DisplaySystem.screens() else { return }
        let selection = DisplaySelection(wanted: wanted, initial: initial)
        guard selection.valid else { message = "请至少保留一块已连接的显示屏"; refresh(); return }
        switching = true
        message = nil
        defer { switching = false; refresh(); schedule() }

        for screen in initial where wanted.contains(screen.id) && !screen.online {
            guard DisplaySystem.set(screen.id, enabled: true) else { message = "无法启用\(screen.name)"; return }
        }
        let removing = initial.filter { $0.online && !wanted.contains($0.id) }
        // Wait for the target to produce a desktop before removing any working output.
        var ready = false
        for _ in 0..<30 {
            guard !suspended, DisplaySystem.onConsole, let current = DisplaySystem.screens() else { return }
            let online = Set(current.filter(\.online).map(\.id))
            if wanted.isSubset(of: online) && (removing.isEmpty || current.contains(where: { wanted.contains($0.id) && $0.usable })) {
                ready = true
                break
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        guard ready else { message = "所选屏幕尚未就绪，已保留当前输出"; return }
        for screen in removing {
            guard !suspended, DisplaySystem.onConsole, let current = DisplaySystem.screens(),
                  let target = current.first(where: { $0.id == screen.id && $0.path == screen.path }),
                  selection.canDisconnect(target, current: current) else {
                message = "所选屏幕尚未就绪，已保留当前输出"; return
            }
            guard target.online else { continue }
            owned[screen.id] = screen
            saveJournal()
            if !DisplaySystem.set(screen.id, enabled: false) {
                owned.removeValue(forKey: screen.id); saveJournal()
                message = "无法停用\(screen.name)"; return
            }
        }
        for _ in 0..<25 {
            if let current = DisplaySystem.screens(), Set(current.filter(\.online).map(\.id)) == wanted { return }
            try? await Task.sleep(nanoseconds: 120_000_000)
        }
        message = "显示配置已变化，请按当前状态重新选择"
    }

    private func saveJournal() {
        if owned.isEmpty { UserDefaults.standard.removeObject(forKey: journal); return }
        if let data = try? JSONEncoder().encode(Array(owned.values)), let session = DisplaySystem.session {
            UserDefaults.standard.set(["session": session, "screens": data], forKey: journal)
        }
    }

    private func restoreOwned() {
        guard DisplaySystem.onConsole, let current = DisplaySystem.screens() else { return }
        for screen in owned.values {
            guard !screen.builtIn || DisplaySystem.lidIsOpen else { continue }
            let match = current.first { $0.id == screen.id && $0.path == screen.path }
            if match?.online == true { continue }
            if match != nil || (screen.builtIn && CGDisplayIsOnline(screen.id) == 0) {
                _ = DisplaySystem.set(screen.id, enabled: true)
            }
        }
    }

    private func watchRecovery() {
        if owned.isEmpty { recoveryTimer?.invalidate(); recoveryTimer = nil }
        else if recoveryTimer == nil {
            recoveryTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            recoveryTimer?.tolerance = 1
        }
    }

    func stop() {
        scheduled?.cancel()
        recoveryTimer?.invalidate()
        if !owned.isEmpty { restoreOwned() }
    }
}

private enum DisplaySystem {
    private typealias Configure = @convention(c) (CGDisplayConfigRef, CGDirectDisplayID, Bool) -> CGError
    private typealias Info = @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?
    private typealias List = @convention(c) (UInt32, UnsafeMutablePointer<UInt32>, UnsafeMutablePointer<UInt32>) -> CGError
    private static let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static let list: List? = {
        guard let sky, let symbol = dlsym(sky, "CGSGetDisplayList") else { return nil }
        return unsafeBitCast(symbol, to: List.self)
    }()
    private static let configure: Configure? = {
        guard let lib = sky,
              let symbol = dlsym(lib, "CGSConfigureDisplayEnabled") else { return nil }
        return unsafeBitCast(symbol, to: Configure.self)
    }()
    private static let info: Info? = {
        guard let lib = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY),
              let symbol = dlsym(lib, "CoreDisplay_DisplayCreateInfoDictionary") else { return nil }
        return unsafeBitCast(symbol, to: Info.self)
    }()

    private static func systemString(_ key: String) -> String? {
        var buffer = [CChar](repeating: 0, count: 128)
        var size = buffer.count
        guard sysctlbyname(key, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    // The base M3 has a known WindowServer hang when reconnecting the built-in panel.
    static let available = list != nil && configure != nil && info != nil && systemString("machdep.cpu.brand_string") != "Apple M3"
    static let session: String? = {
        guard let boot = systemString("kern.bootsessionuuid"),
              let dict = CGSessionCopyCurrentDictionary() as? [String: Any],
              let id = dict["kCGSSessionAuditIDKey"] as? NSNumber else { return nil }
        return "\(boot)-\(id)"
    }()
    static var onConsole: Bool {
        let dict = CGSessionCopyCurrentDictionary() as? [String: Any]
        return dict?[kCGSessionOnConsoleKey as String] as? Bool == true
    }

    static var lidIsOpen: Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        let state = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, nil, 0)?.takeRetainedValue()
        return state as? Bool == false
    }

    static func screens() -> [ManagedScreen]? {
        var ids = [UInt32](repeating: 0, count: 64)
        var count: UInt32 = 0
        guard let list, list(UInt32(ids.count), &ids, &count) == .success, count <= ids.count else { return nil }
        let lidOpen = lidIsOpen
        return ids.prefix(Int(count)).compactMap { id -> ManagedScreen? in
            guard let details = info?(id)?.takeRetainedValue() as? [String: Any],
                  details["kCGDisplayIsVirtualDevice"] as? Bool == false,
                  let path = details["IODisplayLocation"] as? String, path.hasPrefix("IOService:") else { return nil }
            let builtIn = CGDisplayIsBuiltin(id) != 0
            let online = CGDisplayIsOnline(id) != 0
            let products = product(at: path)
            // SkyLight also lists unused ports. Only a physical monitor has a product at an offline port.
            guard (builtIn && lidOpen) || (!builtIn && (online || products?["ProductID"] != nil)) else { return nil }
            let names = details["DisplayProductName"] as? [String: String]
            let name = builtIn ? "内建显示屏" : (products?["ProductName"] as? String ?? names?["en_US"] ?? "")
            return ManagedScreen(id: id, path: path, name: name.isEmpty ? "显示器 \(id)" : name,
                                 builtIn: builtIn, online: online,
                                 usable: online && CGDisplayIsActive(id) != 0 && CGDisplayIsInMirrorSet(id) == 0)
        }.sorted { $0.builtIn != $1.builtIn ? $0.builtIn : $0.id < $1.id }
    }

    private static func product(at path: String) -> [String: Any]? {
        let service = IORegistryEntryFromPath(kIOMainPortDefault, path)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let properties = IORegistryEntryCreateCFProperty(service, "DisplayAttributes" as CFString, nil, 0)?.takeRetainedValue()
        return (properties as? [String: Any])?["ProductAttributes"] as? [String: Any]
    }

    static func set(_ id: CGDirectDisplayID, enabled: Bool) -> Bool {
        guard let configure else { return false }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return false }
        guard configure(config, id, enabled) == .success else {
            CGCancelDisplayConfiguration(config)
            return false
        }
        return CGCompleteDisplayConfiguration(config, .forSession) == .success
    }
}
