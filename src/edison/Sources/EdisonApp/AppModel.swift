import Foundation
import SwiftUI

enum DashboardPage { case home, resources, battery, settings }

@MainActor
final class AppModel: ObservableObject {
    let metricsStore: MetricsStore
    @Published private(set) var sedentaryClock: SedentaryClock
    private let sedentaryNotifications = SedentaryNotifications()
    private var sedentaryTimer: Timer?
    @Published private(set) var airPods = AirPodsSnapshot()

    private struct QuotaState {
        var installed = false
        var snapshot = AIQuotaSnapshot(message: "尚未刷新")
        var lastSuccess: Date?
        var lastResponse: Date?
        var task: Task<Void, Never>?
    }
    @Published private var ai: [AIQuotaTool: QuotaState] = [:]
    var codexQuota: AIQuotaSnapshot { ai[.codex]?.snapshot ?? AIQuotaSnapshot() }
    var geminiQuota: AIQuotaSnapshot { ai[.gemini]?.snapshot ?? AIQuotaSnapshot() }
    var isRefreshingCodex: Bool { ai[.codex]?.task != nil }
    var isRefreshingGemini: Bool { ai[.gemini]?.task != nil }
    var showsCodex: Bool { isVisible(.codex) }
    var showsGemini: Bool { isVisible(.gemini) }

    @Published private(set) var youTuQuota: YouTuQuotaSnapshot
    @Published private(set) var todos = TodoSnapshot(message: "等待连接提醒事项")
    @Published private(set) var isRefreshingYouTu = false
    @Published private(set) var isWorkingOnTodos = false
    @Published private(set) var launchAtLoginEnabled = false
    @Published private(set) var launchAtLoginMessage: String?
    @Published var page = DashboardPage.home

    private let dependencies: AppDependencies
    private let quotaCache: QuotaCache?
    // Restored values are for display only. Always revalidate on the first open after launch.
    private var lastYouTuSuccess: Date?
    private var lastYouTuResponse: Date?
    private var metricsTask: Task<Void, Never>?
    private var airPodsTask: Task<Void, Never>?
    private var detectionTask: Task<Void, Never>?
    private var youTuTask: Task<Void, Never>?
    private var todoTask: Task<Void, Never>?
    private var todoSyncTask: Task<Void, Never>?
    private enum Panel { case menuBar, sidebar }
    private var visiblePanels: Set<Panel> = []
    private var visibleWidgets: Set<DesktopWidgetKind> = []
    private var activeWork: Set<DesktopWidgetKind> = []
    private var systemIsSleeping = false
    private var isShutdown = false
    private var metricsSession: UInt64 = 0
    private var workspaceObservation: WorkspaceObservation?

    private var shouldSampleMetrics: Bool {
        !isShutdown && !systemIsSleeping
    }

    private var metricsSamplingInterval: UInt64 {
        activeWork.contains(.resources) ? 1_000_000_000 : 5_000_000_000
    }

    init(
        dependencies: AppDependencies = .live,
        metricsStore: MetricsStore? = nil,
        quotaCache: QuotaCache? = nil
    ) {
        self.dependencies = dependencies
        self.quotaCache = quotaCache
        self.youTuQuota = quotaCache?.youTu ?? YouTuQuotaSnapshot(message: "尚未刷新")
        self.sedentaryClock = SedentaryClock(now: dependencies.now())
        self.metricsStore = metricsStore ?? MetricsStore()
        for tool in AIQuotaTool.allCases {
            let installed = client(for: tool).isInstalled()
            var state = QuotaState(installed: installed)
            if installed, let cached = quotaCache?.reading(for: tool) {
                state.snapshot = cached
            } else if !installed {
                quotaCache?.clear(tool)
            }
            ai[tool] = state
        }
        startMetricsSampling()
        installWorkspaceObserversIfNeeded()
        sedentaryNotifications.start()
        sedentaryTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.sedentaryClock.shouldRemind(now: self.dependencies.now()) {
                    self.sedentaryNotifications.remind()
                }
            }
        }
    }

    isolated deinit {
        sedentaryTimer?.invalidate()
        metricsTask?.cancel()
        airPodsTask?.cancel()
        detectionTask?.cancel()
        for state in ai.values { state.task?.cancel() }
        youTuTask?.cancel()
        todoTask?.cancel()
        todoSyncTask?.cancel()
        workspaceObservation?.cancel()
    }

    func recordStretch() {
        sedentaryClock.reset(now: dependencies.now())
    }

    var isMenuPanelVisible: Bool { visiblePanels.contains(.menuBar) }

    func panelDidAppear() { show(.menuBar) }
    func panelDidDisappear() { hide(.menuBar) }
    func sidebarDidAppear() { show(.sidebar) }
    func sidebarDidDisappear() { hide(.sidebar) }

    func setVisibleDesktopWidgets(_ kinds: Set<DesktopWidgetKind>) {
        guard !isShutdown, kinds != visibleWidgets else { return }
        visibleWidgets = kinds
        reconcilePanelWork()
    }

    private func show(_ panel: Panel) {
        guard !isShutdown, visiblePanels.insert(panel).inserted else { return }
        if panel == .menuBar { configureDefaultLaunchAtLoginIfNeeded() }
        reconcilePanelWork(openingPanel: true)
    }

    private func hide(_ panel: Panel) {
        guard visiblePanels.remove(panel) != nil else { return }
        if panel == .menuBar, page != .home { page = .home }
        if visiblePanels.isEmpty { reconcilePanelWork() }
    }

    private func stopQuotaWork() {
        detectionTask?.cancel()
        detectionTask = nil
        for tool in AIQuotaTool.allCases where ai[tool]?.task != nil {
            ai[tool]?.task?.cancel()
            ai[tool]?.task = nil
        }
        youTuTask?.cancel()
        youTuTask = nil
        isRefreshingYouTu = false
    }

    // An occluded widget may reappear many times while switching apps. Cache
    // completed failures briefly too, without slowing manual or panel retries.
    private func skipAutomaticRefresh(success: Date?, response: Date?) -> Bool {
        let date = visiblePanels.isEmpty ? response : success
        guard let date else { return false }
        return (0..<60).contains(dependencies.now().timeIntervalSince(date))
    }

    private func client(for tool: AIQuotaTool) -> AIQuotaClient {
        tool == .codex ? dependencies.codexQuota : dependencies.geminiQuota
    }

    private func isVisible(_ tool: AIQuotaTool) -> Bool {
        guard let state = ai[tool], state.installed, !state.snapshot.disconnected else { return false }
        // Keep a known reading full-width until the second client returns its first quota.
        if state.snapshot.hasValidQuota { return true }
        if ai.values.contains(where: { $0.snapshot.hasValidQuota }) { return false }
        // At cold start either service can finish first. Avoid flashing the wrong
        // tool before any readings are known, or showing an empty second column.
        if isRefreshingCodex && isRefreshingGemini { return false }
        if isRefreshingCodex || isRefreshingGemini { return state.task != nil }
        return tool == .codex || ai[.codex]?.installed != true || codexQuota.disconnected
    }

    func refreshCodex() { refresh(.codex) }
    func refreshGemini() { refresh(.gemini) }
    func refreshAITools() {
        for tool in AIQuotaTool.allCases { refresh(tool) }
    }

    private func refresh(_ tool: AIQuotaTool, force: Bool = true) {
        guard !isShutdown, var state = ai[tool] else { return }
        let client = client(for: tool)
        guard client.isInstalled() else {
            if state.installed {
                state.task?.cancel()
                ai[tool] = QuotaState()
                quotaCache?.clear(tool)
            }
            return
        }
        if !force {
            guard state.task == nil, !skipAutomaticRefresh(success: state.lastSuccess, response: state.lastResponse)
            else { return }
        }

        state.installed = true
        state.task?.cancel()
        state.task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let reading = await client.snapshot()
            guard !Task.isCancelled, let self, var next = self.ai[tool] else { return }
            next.task = nil
            next.lastResponse = self.dependencies.now()
            if reading.disconnected {
                next.snapshot = reading
                next.lastSuccess = nil
                self.quotaCache?.clear(tool)
            } else if reading.hasValidQuota, reading.message == nil {
                next.snapshot = reading
                next.lastSuccess = reading.updatedAt
                self.quotaCache?.save(reading, for: tool)
            } else {
                next.snapshot.message = reading.message ?? "额度暂不可用"
            }
            self.ai[tool] = next
        }
        ai[tool] = state
    }

    private func startQuotaDetection() {
        for tool in AIQuotaTool.allCases { refresh(tool, force: false) }
        guard detectionTask == nil else { return }
        // While the panel stays open, only check local installation markers. A change
        // starts or cancels that provider, without polling either remote service.
        detectionTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                guard !Task.isCancelled, let self, self.activeWork.contains(.quota) else { return }
                for tool in AIQuotaTool.allCases where self.ai[tool]?.installed != self.client(for: tool).isInstalled() {
                    self.refresh(tool)
                }
            }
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
            self.lastYouTuResponse = self.dependencies.now()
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
        reconcilePanelWork()
        sedentaryTimer?.invalidate()
        sedentaryTimer = nil
        workspaceObservation?.cancel()
        workspaceObservation = nil
        await dependencies.metrics.shutdown()
    }

    private func reconcilePanelWork(openingPanel: Bool = false) {
        // Menu and sidebar only share these four providers. Weather and
        // screen time are visible exclusively on the desktop.
        let desktop = sedentaryClock.isPaused ? [] : visibleWidgets
        let previous = activeWork
        activeWork = shouldSampleMetrics
            ? (visiblePanels.isEmpty ? desktop : [.resources, .power, .quota, .todos])
            : []

        if !shouldSampleMetrics {
            stopMetricsSampling()
        } else if activeWork.contains(.resources) && !previous.contains(.resources) {
            restartMetricsSampling()
        } else {
            startMetricsSampling()
        }

        if activeWork.contains(.power) {
            startAirPodsSampling()
        } else if previous.contains(.power) {
            airPodsTask?.cancel()
            airPodsTask = nil
            airPods = AirPodsSnapshot()
        }

        if activeWork.contains(.quota) {
            if openingPanel || !previous.contains(.quota) {
                startQuotaDetection()
                refreshYouTuIfNeeded()
            }
        } else if previous.contains(.quota) || !shouldSampleMetrics {
            stopQuotaWork()
        }

        if activeWork.contains(.todos) {
            if openingPanel || !previous.contains(.todos) { refreshTodos() }
        } else if previous.contains(.todos) || !shouldSampleMetrics {
            todoTask?.cancel()
            todoTask = nil
            isWorkingOnTodos = false
        }
        if shouldSampleMetrics && desktop.contains(.todos) {
            startDesktopTodoSync()
        } else {
            todoSyncTask?.cancel()
            todoSyncTask = nil
        }
    }

    private func startDesktopTodoSync() {
        guard todoSyncTask == nil else { return }
        let sleep = dependencies.sleep
        todoSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await sleep(60_000_000_000) } catch { return }
                guard !Task.isCancelled, let self else { return }
                self.refreshTodos()
            }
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
        guard airPodsTask == nil else { return }

        let client = dependencies.airPods
        airPodsTask = Task { [weak self, client] in
            for await _ in client.refreshTriggers() {
                guard !Task.isCancelled else { return }
                let snapshot = await client.snapshot()
                guard !Task.isCancelled else { return }
                guard self != nil else { return }
                self?.airPods = snapshot
            }
        }
    }

    private func refreshYouTuIfNeeded() {
        guard youTuTask == nil,
              !skipAutomaticRefresh(success: lastYouTuSuccess, response: lastYouTuResponse) else { return }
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

    private func applyYouTuSnapshot(_ snapshot: YouTuQuotaSnapshot) {
        guard snapshot.hasValidQuota, snapshot.message == nil else {
            youTuQuota.message = snapshot.message ?? "YouTu 用量暂不可用"
            return
        }
        youTuQuota = snapshot
        lastYouTuSuccess = snapshot.readAt
        quotaCache?.save(snapshot)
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
            guard let self else { return }
            self.sedentaryClock.handle(event, now: self.dependencies.now())
            switch event {
            case .willSleep:
                self.handleSystemWillSleep()
            case .didWake:
                self.handleSystemDidWake()
            case .screensDidSleep, .screensDidWake,
                 .screenSaverDidStart, .screenSaverDidStop, .screenDidLock, .screenDidUnlock:
                if !self.visibleWidgets.isEmpty { self.reconcilePanelWork() }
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
