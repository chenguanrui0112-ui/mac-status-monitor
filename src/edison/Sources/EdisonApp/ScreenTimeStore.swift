import AppKit
import Combine
import OSLog

@MainActor
final class ScreenTimeStore: ObservableObject {
    @Published private(set) var scope: ScreenTimeScope
    @Published private(set) var result: ScreenTimeResult?
    @Published private(set) var isRefreshing = false
    @Published private(set) var usesAppStore: Bool
    @Published private(set) var identities: [String: UsageAppIdentity] = [:]

    private static let scopeKey = "desktopScreenTime.scope"
    private static let storeKey = "desktopScreenTime.appStoreIcons"
    private static let logger = Logger(subsystem: "com.edison.macstatus.monitor", category: "ScreenTime")
    private let defaults: UserDefaults
    private let load: @Sendable (ScreenTimeScope, Date) async throws -> ScreenTimeResult
    private let now: () -> Date
    private let appStore: AppStoreIcons
    private let localIcon: @MainActor (String) async -> UsageAppIdentity?
    private var active = false
    private var task: Task<Void, Never>?
    private var iconTask: Task<Void, Never>?
    private var lastRead: Date?
    private var timeZone: TimeZone?

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init,
         appStore: AppStoreIcons = .shared,
         localIcon: @escaping @MainActor (String) async -> UsageAppIdentity? = { await UsageAppIdentity.local($0) },
         load: @escaping @Sendable (ScreenTimeScope, Date) async throws -> ScreenTimeResult = { scope, date in
             try ScreenTimeProvider().read(scope, now: date)
         }) {
        self.defaults = defaults
        self.now = now
        self.load = load
        self.appStore = appStore
        self.localIcon = localIcon
        usesAppStore = defaults.object(forKey: Self.storeKey) as? Bool ?? true
        scope = defaults.string(forKey: Self.scopeKey).flatMap(ScreenTimeScope.init(rawValue:)) ?? .iPhone
    }

    deinit { task?.cancel(); iconTask?.cancel() }

    func setUsesAppStore(_ enabled: Bool) {
        guard usesAppStore != enabled else { return }
        usesAppStore = enabled
        defaults.set(enabled, forKey: Self.storeKey)
        loadIcons(forceRetry: enabled)
    }

    private func loadIcons(forceRetry: Bool = false) {
        iconTask?.cancel()
        guard active, case .ready(let report) = result else { identities = [:]; return }
        let rows = report.summary.topApps.prefix(4)
        let keys = Set(rows.map { $0.bundleID.lowercased() })
        identities = identities.filter { keys.contains($0.key) }
        iconTask = Task { [weak self, localIcon, appStore, scope, usesAppStore] in
            var resolved: [String: UsageAppIdentity] = [:]
            var missing = Set<String>()
            for row in rows {
                guard !Task.isCancelled else { return }
                let id = row.bundleID.lowercased()
                if let icon = await localIcon(row.bundleID) {
                    resolved[id] = icon
                } else if scope != .mac, row.hasRemoteUsage, AppStoreIcons.validID(id) {
                    missing.insert(id)
                }
            }
            guard !Task.isCancelled else { return }
            if !missing.isEmpty {
                for (key, icon) in await appStore.cached(missing) {
                    resolved[key] = UsageAppIdentity(store: icon)
                }
            }
            guard !Task.isCancelled else { return }
            self?.identities = resolved
            guard usesAppStore, !missing.isEmpty else { return }
            let updates = await appStore.refresh(missing, forceRetry: forceRetry)
            guard !Task.isCancelled, !updates.isEmpty else { return }
            for (key, icon) in updates {
                if let value = UsageAppIdentity(store: icon) { resolved[key] = value }
            }
            self?.identities = resolved
        }
    }

    func select(_ value: ScreenTimeScope) {
        guard scope != value else { return }
        cancel()
        scope = value
        defaults.set(value.rawValue, forKey: Self.scopeKey)
        result = nil
        identities = [:]
        lastRead = nil
        read(forceRetry: false)
    }

    func setActive(_ value: Bool) {
        guard active != value else { return }
        active = value
        cancel()
        if active {
            resume()
            // A brief occlusion need not rescan local apps if every row is
            // already resolved. The next scheduled read still checks freshness.
            if !isRefreshing, case .ready(let report) = result,
               report.summary.topApps.prefix(4).contains(where: { identities[$0.bundleID.lowercased()] == nil }) {
                loadIcons()
            }
        }
    }

    private func cancel() {
        iconTask?.cancel()
        iconTask = nil
        task?.cancel()
        task = nil
        isRefreshing = false
    }

    private func resume() {
        guard active else { return }
        let date = now(), calendar = Calendar.current
        guard let lastRead, lastRead <= date, timeZone == calendar.timeZone,
              calendar.isDate(lastRead, inSameDayAs: date) else {
            result = nil
            read(forceRetry: false)
            return
        }
        // Batches can be hours late. Re-read locally every five minutes, or
        // sooner after a permission change, and never show yesterday's total.
        let interval: TimeInterval = result == .needsAccess ? 30 : 300
        let midnight = calendar.dateInterval(of: .day, for: date)?.end ?? (date + interval)
        let delay = min(lastRead + interval, midnight).timeIntervalSince(date)
        guard delay > 0 else { read(forceRetry: false); return }
        task = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.resume()
        }
    }

    func refresh() {
        read(forceRetry: true)
    }

    private func read(forceRetry: Bool) {
        guard active && !isRefreshing else { return }
        task?.cancel()
        isRefreshing = true
        let date = now(), zone = TimeZone.current
        task = Task { [weak self, load, scope] in
            guard !Task.isCancelled else { return }
            // The nonisolated async loader performs all file and SQLite work
            // on a generic executor. A cancelled request cannot publish data.
            let value = (try? await load(scope, date)) ?? .unavailable
            guard !Task.isCancelled, let self, self.active, self.scope == scope else { return }
            self.isRefreshing = false
            self.lastRead = date
            self.timeZone = zone
            // Report transitions only. No identifiers, names or usage figures
            // belong in the system log, even while troubleshooting a new build.
            if self.result?.status != value.status {
                Self.logger.notice("Screen Time widget: \(value.status, privacy: .public)")
            }
            self.result = value
            self.loadIcons(forceRetry: forceRetry)
            self.resume()
        }
    }

    static func openScreenTime() {
        open("x-apple.systempreferences:com.apple.Screen-Time-Settings.extension")
    }

    static func openPrivacy() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
    }

    private static func open(_ link: String) {
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }
}

private extension ScreenTimeResult {
    var status: String {
        switch self {
        case .ready: "ready"
        case .needsAccess: "permission required"
        case .waitingForSync: "waiting for sync"
        case .unidentifiedPhone: "phone platform unknown"
        case .noActivity: "no records"
        case .unsupported: "unsupported records"
        case .unavailable: "unavailable"
        }
    }
}
