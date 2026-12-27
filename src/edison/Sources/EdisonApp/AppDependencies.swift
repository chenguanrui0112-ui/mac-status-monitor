import AppKit
import Foundation
import ServiceManagement

enum WorkspaceEvent: Sendable {
    case willSleep
    case didWake
    case screensDidSleep
    case screensDidWake
    case screenSaverDidStart
    case screenSaverDidStop
    case screenDidLock
    case screenDidUnlock
}

typealias WorkspaceEventHandler = @MainActor @Sendable (WorkspaceEvent) -> Void

final class WorkspaceObservation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelAction: (@Sendable () -> Void)?

    init(cancel: @escaping @Sendable () -> Void = {}) {
        cancelAction = cancel
    }

    func cancel() {
        let action: (@Sendable () -> Void)?
        lock.lock()
        action = cancelAction
        cancelAction = nil
        lock.unlock()
        action?()
    }

    deinit {
        cancel()
    }
}

struct MetricsClient: Sendable {
    let start: @Sendable (_ session: UInt64) async -> Bool
    let snapshot: @Sendable (_ session: UInt64) async -> SystemMetricsSnapshot?
    let stop: @Sendable (_ session: UInt64) async -> Void
    let shutdown: @Sendable () async -> Void
}

struct AirPodsClient: Sendable {
    let snapshot: @Sendable () async -> AirPodsSnapshot
    var refreshTriggers: @Sendable () -> AsyncStream<Void> = { AirPodsProvider.refreshTriggers() }
}

struct AIQuotaClient: Sendable {
    let isInstalled: @Sendable () -> Bool
    let snapshot: @Sendable () async -> AIQuotaSnapshot
}

struct YouTuQuotaClient: Sendable {
    let snapshot: @Sendable () async -> YouTuQuotaSnapshot
}

struct TodoClient: Sendable {
    let snapshot: @Sendable () async -> TodoSnapshot
    let requestAccess: @Sendable () async -> TodoSnapshot
    let add: @Sendable (_ title: String) async -> TodoSnapshot
    let complete: @Sendable (_ id: String) async -> TodoSnapshot
}

enum LaunchAtLoginState: Sendable {
    case enabled
    case requiresApproval
    case disabled
}

struct LaunchAtLoginClient: Sendable {
    let status: @MainActor @Sendable () -> LaunchAtLoginState
    let register: @MainActor @Sendable () throws -> Void
    let unregister: @MainActor @Sendable () throws -> Void
    let hasConfiguredDefault: @MainActor @Sendable () -> Bool
    let markConfigured: @MainActor @Sendable () -> Void
    let canRegisterDefault: @MainActor @Sendable () -> Bool
}

struct WorkspaceClient: Sendable {
    let install: @MainActor @Sendable (
        _ handler: @escaping WorkspaceEventHandler
    ) -> WorkspaceObservation
}

struct AppDependencies: Sendable {
    let metrics: MetricsClient
    let airPods: AirPodsClient
    let codexQuota: AIQuotaClient
    let geminiQuota: AIQuotaClient
    let youTuQuota: YouTuQuotaClient
    let todos: TodoClient
    let launchAtLogin: LaunchAtLoginClient
    let workspace: WorkspaceClient
    let now: @Sendable () -> Date
    let sleep: @Sendable (_ nanoseconds: UInt64) async throws -> Void
    let terminateApplication: @MainActor @Sendable () -> Void
}

extension AppDependencies {
    static var live: AppDependencies {
        let metricsSampler = MetricsSampler()
        let airPodsProvider = AirPodsProvider()
        let codexProvider = CodexQuotaProvider()
        let geminiProvider = GeminiQuotaProvider()
        let youTuProvider = YouTuQuotaProvider()
        let todoProvider = LazyValue<TodoProvider> { TodoProvider() }

        return AppDependencies(
            metrics: MetricsClient(
                start: { session in
                    await metricsSampler.start(session: session)
                },
                snapshot: { session in
                    await metricsSampler.snapshot(session: session)
                },
                stop: { session in
                    await metricsSampler.stop(session: session)
                },
                shutdown: {
                    await metricsSampler.shutdown()
                }
            ),
            airPods: AirPodsClient(
                snapshot: {
                    await airPodsProvider.snapshot()
                }
            ),
            codexQuota: AIQuotaClient(
                isInstalled: { CodexQuotaProvider.isInstalled },
                snapshot: { await codexProvider.snapshot() }
            ),
            geminiQuota: AIQuotaClient(
                isInstalled: { geminiProvider.isInstalled },
                snapshot: { await geminiProvider.snapshot() }
            ),
            youTuQuota: YouTuQuotaClient(
                snapshot: {
                    await youTuProvider.snapshot()
                }
            ),
            todos: TodoClient(
                snapshot: {
                    let provider = await todoProvider.resolve()
                    return await provider.snapshot()
                },
                requestAccess: {
                    let provider = await todoProvider.resolve()
                    return await provider.requestAccess()
                },
                add: { title in
                    let provider = await todoProvider.resolve()
                    return await provider.add(title: title)
                },
                complete: { id in
                    let provider = await todoProvider.resolve()
                    return await provider.complete(id: id)
                }
            ),
            launchAtLogin: .live,
            workspace: .live,
            now: { Date() },
            sleep: { nanoseconds in
                try await Task<Never, Never>.sleep(nanoseconds: nanoseconds)
            },
            terminateApplication: {
                NSApplication.shared.terminate(nil)
            }
        )
    }
}

private extension LaunchAtLoginClient {
    static var live: LaunchAtLoginClient {
        LaunchAtLoginClient(
            status: {
                switch SMAppService.mainApp.status {
                case .enabled:
                    return .enabled
                case .requiresApproval:
                    return .requiresApproval
                default:
                    return .disabled
                }
            },
            register: {
                try SMAppService.mainApp.register()
            },
            unregister: {
                try SMAppService.mainApp.unregister()
            },
            hasConfiguredDefault: {
                UserDefaults.standard.bool(forKey: "hasConfiguredLaunchAtLogin")
            },
            markConfigured: {
                UserDefaults.standard.set(true, forKey: "hasConfiguredLaunchAtLogin")
            },
            canRegisterDefault: {
                Bundle.main.bundleURL.pathExtension == "app"
            }
        )
    }
}

extension WorkspaceClient {
    static var live: WorkspaceClient {
        observing(NSWorkspace.shared.notificationCenter, sessionCenter: DistributedNotificationCenter.default())
    }

    static func observing(_ center: NotificationCenter, sessionCenter: NotificationCenter) -> WorkspaceClient {
        WorkspaceClient { handler in
            let observers = LiveWorkspaceObservers(center: center)
            observers.replace(with: [
                center.addObserver(
                    forName: NSWorkspace.willSleepNotification,
                    object: nil,
                    queue: .main
                ) { _ in
                    MainActor.assumeIsolated {
                        handler(.willSleep)
                    }
                },
                center.addObserver(
                    forName: NSWorkspace.didWakeNotification,
                    object: nil,
                    queue: .main
                ) { _ in
                    MainActor.assumeIsolated {
                        handler(.didWake)
                    }
                },
                center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { handler(.screensDidSleep) }
                },
                center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { handler(.screensDidWake) }
                }
            ])
            let sessionObservers = LiveWorkspaceObservers(center: sessionCenter)
            // shortcut: macOS has no public screen-saver notification constants; recheck these names on OS upgrades.
            let sessionEvents: [(String, WorkspaceEvent)] = [
                ("com.apple.screensaver.didstart", .screenSaverDidStart),
                ("com.apple.screensaver.didstop", .screenSaverDidStop),
                ("com.apple.screenIsLocked", .screenDidLock),
                ("com.apple.screenIsUnlocked", .screenDidUnlock)
            ]
            sessionObservers.replace(with: sessionEvents.map { name, event in
                sessionCenter.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { handler(event) }
                }
            })
            return WorkspaceObservation {
                observers.cancel()
                sessionObservers.cancel()
            }
        }
    }
}

private actor LazyValue<Value: Sendable> {
    private let makeValue: @Sendable () -> Value
    private var value: Value?

    init(makeValue: @escaping @Sendable () -> Value) {
        self.makeValue = makeValue
    }

    func resolve() -> Value {
        if let value {
            return value
        }
        let value = makeValue()
        self.value = value
        return value
    }
}

private final class LiveWorkspaceObservers: @unchecked Sendable {
    private let center: NotificationCenter
    private let lock = NSLock()
    private var observers: [NSObjectProtocol] = []

    init(center: NotificationCenter) {
        self.center = center
    }

    func replace(with observers: [NSObjectProtocol]) {
        lock.lock()
        let previous = self.observers
        self.observers = observers
        lock.unlock()
        previous.forEach(center.removeObserver)
    }

    func cancel() {
        lock.lock()
        let observers = self.observers
        self.observers.removeAll()
        lock.unlock()
        observers.forEach(center.removeObserver)
    }

    deinit {
        cancel()
    }
}
