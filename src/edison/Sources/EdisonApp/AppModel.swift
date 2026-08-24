import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    let metricsStore: MetricsStore
    @Published private(set) var airPods = AirPodsSnapshot(message: "等待连接 AirPods")
    @Published private(set) var codexQuota = CodexQuotaSnapshot(message: "尚未刷新")
    @Published private(set) var youTuQuota = YouTuQuotaSnapshot(message: "尚未刷新")
    @Published private(set) var todos = TodoSnapshot(message: "等待连接提醒事项")
    @Published private(set) var isRefreshingCodex = false
    @Published private(set) var isRefreshingYouTu = false
    @Published private(set) var isWorkingOnTodos = false
    @Published private(set) var launchAtLoginEnabled = false
    @Published private(set) var launchAtLoginMessage: String?
    @Published var showsSettings = false {
        didSet {
            guard oldValue != showsSettings else { return }
            reconcilePanelWork()
        }
    }

    private let dependencies: AppDependencies
    private var metricsTask: Task<Void, Never>?
    private var airPodsTask: Task<Void, Never>?
    private var codexTask: Task<Void, Never>?
    private var youTuTask: Task<Void, Never>?
    private var todoTask: Task<Void, Never>?
    private var panelIsVisible = false
    private var systemIsSleeping = false
    private var isShutdown = false
    private var metricsSession: UInt64 = 0
    private var workspaceObservation: WorkspaceObservation?

    private var shouldSampleMetrics: Bool {
        !isShutdown && !systemIsSleeping && !showsSettings
    }

    private var metricsSamplingInterval: UInt64 {
        panelIsVisible && !showsSettings ? 1_000_000_000 : 5_000_000_000
    }

    init(
        dependencies: AppDependencies = .live,
        metricsStore: MetricsStore? = nil
    ) {
        self.dependencies = dependencies
        self.metricsStore = metricsStore ?? MetricsStore()
        startMetricsSampling()
    }

    deinit {
        metricsTask?.cancel()
        airPodsTask?.cancel()
        codexTask?.cancel()
        youTuTask?.cancel()
        todoTask?.cancel()
        workspaceObservation?.cancel()
    }

    func panelDidAppear() {
        guard !panelIsVisible else { return }
        panelIsVisible = true
        installWorkspaceObserversIfNeeded()
        configureDefaultLaunchAtLoginIfNeeded()
        restartMetricsSampling()
        reconcilePanelWork()
    }

    func panelDidDisappear() {
        guard panelIsVisible else { return }
        panelIsVisible = false
        reconcilePanelWork()
    }

    private func stopPanelWork() {
        airPodsTask?.cancel()
        airPodsTask = nil
        codexTask?.cancel()
        codexTask = nil
        youTuTask?.cancel()
        youTuTask = nil
        todoTask?.cancel()
        todoTask = nil
        isRefreshingCodex = false
        isRefreshingYouTu = false
        isWorkingOnTodos = false
    }

    func refreshCodex() {
        guard !isShutdown else { return }
        codexTask?.cancel()
        isRefreshingCodex = true
        let client = dependencies.codexQuota
        codexTask = Task { [weak self, client] in
            let snapshot = await client.snapshot()
            guard !Task.isCancelled else { return }
            guard let self else { return }
            self.applyCodexSnapshot(snapshot)
            self.isRefreshingCodex = false
            self.codexTask = nil
        }
    }

    func refreshYouTu() {
        guard !isShutdown else { return }
        youTuTask?.cancel()
        isRefreshingYouTu = true
        let client = dependencies.youTuQuota
        youTuTask = Task { [weak self, client] in
            let snapshot = await client.snapshot()
            guard !Task.isCancelled else { return }
            guard let self else { return }
            self.applyYouTuSnapshot(snapshot)
            self.isRefreshingYouTu = false
            self.youTuTask = nil
        }
    }

    func requestTodoAccess() {
        guard !isShutdown else { return }
        performTodoOperation(dependencies.todos.requestAccess)
    }

    func addTodo(title: String) {
        guard !isShutdown else { return }
        let add = dependencies.todos.add
        performTodoOperation {
            await add(title)
        }
    }

    func completeTodo(id: String) {
        guard !isShutdown else { return }
        let complete = dependencies.todos.complete
        performTodoOperation {
            await complete(id)
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        let client = dependencies.launchAtLogin
        do {
            if enabled {
                try client.register()
            } else {
                try client.unregister()
            }
            launchAtLoginMessage = nil
        } catch {
            launchAtLoginMessage = friendlyLoginItemError(error)
        }
        client.markConfigured()
        updateLaunchAtLoginStatus()
    }

    func terminateApplication() {
        let terminate = dependencies.terminateApplication
        Task { [weak self] in
            await self?.shutdown()
            terminate()
        }
    }

    func shutdown() async {
        guard !isShutdown else { return }
        isShutdown = true
        stopPanelWork()
        stopMetricsSampling()
        workspaceObservation?.cancel()
        workspaceObservation = nil
        await dependencies.metrics.shutdown()
    }

    private var shouldRunPanelWork: Bool {
        !isShutdown && panelIsVisible && !showsSettings && !systemIsSleeping
    }

    private func reconcilePanelWork() {
        if shouldSampleMetrics {
            startMetricsSampling()
        } else {
            stopMetricsSampling()
        }

        if shouldRunPanelWork {
            startAirPodsSampling()
            refreshCodexIfNeeded()
            refreshYouTuIfNeeded()
            refreshTodos()
        } else {
            stopPanelWork()
        }
    }

    private func startMetricsSampling() {
        guard shouldSampleMetrics, metricsTask == nil else { return }

        metricsSession &+= 1
        let session = metricsSession
        let client = dependencies.metrics
        let sleep = dependencies.sleep
        let now = dependencies.now
        metricsTask = Task(priority: .utility) { [weak self, client, sleep, now] in
            guard !Task.isCancelled else { return }
            guard await client.start(session) else { return }

            while !Task.isCancelled {
                guard let snapshot = await client.snapshot(session),
                      !Task.isCancelled else {
                    break
                }
                guard self != nil else { break }
                self?.metricsStore.apply(snapshot, at: now())

                do {
                    let interval = self?.metricsSamplingInterval ?? 5_000_000_000
                    try await sleep(interval)
                } catch {
                    break
                }
            }

            await client.stop(session)
        }
    }

    private func stopMetricsSampling() {
        let task = metricsTask
        metricsTask = nil
        task?.cancel()
    }

    private func restartMetricsSampling() {
        stopMetricsSampling()
        startMetricsSampling()
    }

    private func startAirPodsSampling() {
        guard shouldRunPanelWork, airPodsTask == nil else { return }

        let client = dependencies.airPods
        let sleep = dependencies.sleep
        airPodsTask = Task { [weak self, client, sleep] in
            while !Task.isCancelled {
                let snapshot = await client.snapshot()
                guard !Task.isCancelled else { return }
                guard self != nil else { return }
                self?.airPods = snapshot

                do {
                    try await sleep(30_000_000_000)
                } catch {
                    break
                }
            }
        }
    }

    private func refreshCodexIfNeeded() {
        guard codexTask == nil else { return }
        if let updatedAt = codexQuota.updatedAt,
           dependencies.now().timeIntervalSince(updatedAt) < 60 {
            return
        }
        refreshCodex()
    }

    private func refreshYouTuIfNeeded() {
        guard youTuTask == nil else { return }
        if let readAt = youTuQuota.readAt,
           dependencies.now().timeIntervalSince(readAt) < 60 {
            return
        }
        refreshYouTu()
    }

    private func refreshTodos() {
        guard todoTask == nil else { return }
        performTodoOperation(dependencies.todos.snapshot)
    }

    private func performTodoOperation(
        _ operation: @escaping @Sendable () async -> TodoSnapshot
    ) {
        todoTask?.cancel()
        isWorkingOnTodos = true
        todoTask = Task { [weak self] in
            let snapshot = await operation()
            guard !Task.isCancelled else { return }
            guard let self else { return }
            self.todos = snapshot
            self.isWorkingOnTodos = false
            self.todoTask = nil
        }
    }

    private func applyCodexSnapshot(_ snapshot: CodexQuotaSnapshot) {
        guard snapshot.windows.isEmpty, !codexQuota.windows.isEmpty else {
            codexQuota = snapshot
            return
        }

        // 查询暂时失败时，保留最后一次成功的窗口和时间，避免面板突然变成空白。
        codexQuota.message = snapshot.message ?? "Codex 用量暂不可用"
    }

    private func applyYouTuSnapshot(_ snapshot: YouTuQuotaSnapshot) {
        guard snapshot.totalBytes == nil, youTuQuota.totalBytes != nil else {
            youTuQuota = snapshot
            return
        }

        // 本地缓存短暂被 YouTu 占用时，保留最近一次成功额度。
        youTuQuota.message = snapshot.message ?? "YouTu 用量暂不可用"
    }

    private func configureDefaultLaunchAtLoginIfNeeded() {
        let client = dependencies.launchAtLogin
        guard !client.hasConfiguredDefault() else {
            updateLaunchAtLoginStatus()
            return
        }

        guard client.canRegisterDefault() else { return }
        do {
            try client.register()
            client.markConfigured()
            launchAtLoginMessage = nil
        } catch {
            launchAtLoginMessage = friendlyLoginItemError(error)
        }
        updateLaunchAtLoginStatus()
    }

    private func updateLaunchAtLoginStatus() {
        let approvalMessage = "需要在系统设置的登录项中允许"
        switch dependencies.launchAtLogin.status() {
        case .enabled:
            launchAtLoginEnabled = true
            launchAtLoginMessage = nil
        case .requiresApproval:
            launchAtLoginEnabled = false
            launchAtLoginMessage = approvalMessage
        default:
            launchAtLoginEnabled = false
            if launchAtLoginMessage == approvalMessage {
                launchAtLoginMessage = nil
            }
        }
    }

    private func friendlyLoginItemError(_ error: Error) -> String {
        let nsError = error as NSError
        if nsError.localizedDescription.isEmpty {
            return "无法更新登录启动设置"
        }
        return nsError.localizedDescription
    }

    private func installWorkspaceObserversIfNeeded() {
        guard workspaceObservation == nil else { return }
        workspaceObservation = dependencies.workspace.install { [weak self] event in
            switch event {
            case .willSleep:
                self?.handleSystemWillSleep()
            case .didWake:
                self?.handleSystemDidWake()
            }
        }
    }

    private func handleSystemWillSleep() {
        systemIsSleeping = true
        reconcilePanelWork()
    }

    private func handleSystemDidWake() {
        // Re-establish the CPU differential baseline and fetch fresh AirPods
        // state instead of treating all sleep time as a sample interval.
        systemIsSleeping = false
        reconcilePanelWork()
    }
}
