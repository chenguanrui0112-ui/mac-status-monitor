import Foundation
import os
import Testing

@testable import EdisonApp

@Suite("App model lifecycle", .serialized)
struct AppModelLifecycleTests {
    @Test("Screen-saver and lock notifications reach the clock and are removed on shutdown")
    @MainActor
    func sessionNotificationsResetClock() async {
        let center = NotificationCenter()
        let sessionCenter = NotificationCenter()
        let harness = LifecycleHarness()
        harness.workspaceClient = .observing(center, sessionCenter: sessionCenter)
        let model = AppModel(dependencies: harness.dependencies(spy: LifecycleSpy()))

        sessionCenter.post(name: Notification.Name("com.apple.screensaver.didstart"), object: nil)
        #expect(model.sedentaryClock.isPaused)
        sessionCenter.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        sessionCenter.post(name: Notification.Name("com.apple.screensaver.didstop"), object: nil)
        #expect(model.sedentaryClock.isPaused)
        sessionCenter.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        #expect(!model.sedentaryClock.isPaused)

        await model.shutdown()
        sessionCenter.post(name: Notification.Name("com.apple.screensaver.didstart"), object: nil)
        #expect(!model.sedentaryClock.isPaused)
    }

    @Test("Initialization starts low-frequency metric history")
    @MainActor
    func initializationStartsMetricHistory() async {
        let spy = LifecycleSpy()
        let harness = LifecycleHarness()
        var model: AppModel? = AppModel(
            dependencies: harness.dependencies(spy: spy)
        )
        let weakModel = WeakModelBox(model)

        #expect(await eventually { await spy.totalStarts() >= 1 })
        #expect(harness.workspaceInstallCount == 1)
        #expect(harness.launchAtLoginCallCount == 0)

        model = nil
        await Task.yield()
        #expect(weakModel.value == nil)
    }

    @Test("Opening settings keeps the visible dashboard running")
    @MainActor
    func settingsOverlayKeepsDashboardRunning() async {
        let spy = LifecycleSpy()
        let harness = LifecycleHarness()
        let model = AppModel(dependencies: harness.dependencies(spy: spy))

        model.panelDidAppear()
        #expect(await eventually { await spy.allStarted(atLeast: 1) })
        let starts = await spy.totalStarts()
        model.page = .settings
        await Task.yield()
        #expect(await spy.totalStarts() == starts)
        #expect(await !spy.allPanelTasksCancelled(atLeast: 1))
        model.panelDidDisappear()
        #expect(await eventually { await spy.allPanelTasksCancelled(atLeast: 1) })
        #expect(model.page == .home)
        await model.shutdown()
    }

    @Test("Reopening the panel starts at home after visiting any secondary page")
    @MainActor
    func reopeningReturnsHome() async {
        let harness = LifecycleHarness()
        let model = AppModel(dependencies: harness.dependencies(spy: LifecycleSpy()))
        for page in [DashboardPage.resources, .battery, .settings] {
            model.panelDidAppear()
            model.page = page
            model.panelDidAppear()
            #expect(model.page == page)
            model.panelDidDisappear()
            model.panelDidAppear()
            #expect(model.page == .home)
        }
        await model.shutdown()
    }

    @Test("The menu and sidebar share one sampler until the last window closes",
          arguments: [true, false], [true, false])
    @MainActor
    func sharedVisibility(sidebarOpensFirst: Bool, sidebarClosesFirst: Bool) async {
        let harness = LifecycleHarness()
        let spy = LifecycleSpy(metricTick: 5_000_000)
        let model = AppModel(dependencies: harness.dependencies(spy: spy))
        #expect(!model.isMenuPanelVisible)
        #expect(await eventually { await spy.metricIntervals.last == 5_000_000_000 })

        if sidebarOpensFirst {
            model.sidebarDidAppear()
            #expect(harness.launchAtLoginCallCount == 0)
        } else {
            model.panelDidAppear()
        }
        #expect(model.isMenuPanelVisible == !sidebarOpensFirst)
        #expect(await eventually { await spy.allStarted(atLeast: 1) })
        #expect(await eventually { await spy.metricIntervals.last == 1_000_000_000 })
        let starts = await spy.totalStarts()

        // Duplicate callbacks must not add a second owner for the same window.
        model.sidebarDidAppear()
        model.panelDidAppear()
        model.sidebarDidAppear()
        #expect(model.isMenuPanelVisible)
        #expect(harness.launchAtLoginCallCount > 0)
        model.page = .battery
        if sidebarClosesFirst {
            model.sidebarDidDisappear()
            model.sidebarDidDisappear()
            #expect(model.page == .battery)
        } else {
            model.panelDidDisappear()
            model.panelDidDisappear()
            #expect(model.page == .home)
        }
        #expect(model.isMenuPanelVisible == sidebarClosesFirst)
        let ticks = await spy.metricIntervals.count
        #expect(await eventually { await spy.metricIntervals.count > ticks })
        #expect(await spy.metricIntervals.last == 1_000_000_000)
        #expect(await spy.totalStarts() == starts)
        #expect(model.isWorkingOnTodos && model.isRefreshingCodex && model.isRefreshingYouTu)

        if sidebarClosesFirst { model.panelDidDisappear() } else { model.sidebarDidDisappear() }
        #expect(!model.isMenuPanelVisible)
        #expect(model.page == .home)
        #expect(await eventually { await spy.allPanelTasksCancelled(atLeast: 1) })
        #expect(await eventually { await spy.metricIntervals.last == 5_000_000_000 })
        await model.shutdown()
    }

    @Test("Desktop appearance changes preserve the previous widget layout without rewriting it")
    @MainActor
    func desktopAppearancePersistence() async throws {
        let name = "EdisonAppTests.desktopAppearance.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let harness = LifecycleHarness()
        let model = AppModel(dependencies: harness.dependencies(spy: LifecycleSpy()))
        let battery = BatteryMonitor(workspaceCenter: NotificationCenter(), sample: { nil })
        let layout = DesktopWidgetPreferences(selected: [.power, .todos], hidden: false, locked: true,
            positions: [.power: .init(displayID: "external", left: 140, top: 250)])
        let data = try JSONEncoder().encode(layout)
        defaults.set(data, forKey: "desktopWidgets.v1")
        func load() -> DesktopWidgetController {
            DesktopWidgetController(model: model, battery: battery, defaults: defaults)
        }

        let controller = load()
        #expect(controller.preferences == layout)
        #expect(controller.appearance == .automatic)
        for mode in [DesktopWidgetAppearance.monochrome, .color, .automatic] {
            controller.setAppearance(mode)
            let saved = load()
            #expect(saved.appearance == mode)
            #expect(saved.preferences == layout)
            #expect(defaults.data(forKey: "desktopWidgets.v1") == data)
        }
        defaults.set("unknown", forKey: "desktopWidgetAppearance")
        #expect(load().appearance == .automatic)
        await model.shutdown()
    }

    @Test("Each desktop widget requests only the data it displays", arguments: DesktopWidgetKind.allCases)
    @MainActor
    func desktopProviders(kind: DesktopWidgetKind) async {
        let harness = LifecycleHarness()
        let spy = LifecycleSpy(metricTick: 5_000_000)
        let model = AppModel(dependencies: harness.dependencies(spy: spy))
        #expect(await eventually { await spy.metricIntervals.last == 5_000_000_000 })
        let work: Set<DashboardWork> = switch kind {
        case .resources, .weather, .usage: []
        case .power: [.airPods]
        case .quota: [.codexQuota, .geminiQuota, .youTuQuota]
        case .todos: [.todos]
        }
        model.setVisibleDesktopWidgets([kind])
        let interval: UInt64 = kind == .resources ? 1_000_000_000 : 5_000_000_000
        #expect(await eventually { await spy.activeProviders == work })
        #expect(await eventually { await spy.metricIntervals.last == interval })
        let starts = await spy.totalStarts()
        model.setVisibleDesktopWidgets([kind])
        await Task.yield()
        #expect(await spy.totalStarts() == starts)
        #expect(!model.isMenuPanelVisible && harness.launchAtLoginCallCount == 0)

        model.setVisibleDesktopWidgets([])
        #expect(await eventually { await spy.activeProviders.isEmpty })
        #expect(await eventually { await spy.metricIntervals.last == 5_000_000_000 })
        #expect(!model.isWorkingOnTodos && !model.isRefreshingCodex && !model.isRefreshingYouTu)
        await model.shutdown()
    }

    @Test("Only the last owner of a data source releases it")
    @MainActor
    func widgetsSharePanelWork() async {
        let harness = LifecycleHarness()
        let spy = LifecycleSpy(metricTick: 5_000_000)
        let model = AppModel(dependencies: harness.dependencies(spy: spy))
        model.setVisibleDesktopWidgets([.resources, .todos])
        #expect(await eventually { await spy.metricIntervals.last == 1_000_000_000 })
        #expect(await eventually { await spy.activeProviders == [.todos] })
        let starts = await spy.totalStarts()
        model.panelDidAppear()
        model.page = .settings
        model.sidebarDidAppear()
        #expect(await eventually { await spy.allStarted(atLeast: 1) })
        #expect(await spy.totalStarts() == starts + 4)

        model.setVisibleDesktopWidgets([.power, .quota])
        #expect(model.page == .settings)
        model.sidebarDidDisappear()
        #expect(model.isWorkingOnTodos)
        model.panelDidDisappear()
        #expect(model.page == .home && !model.isWorkingOnTodos)
        #expect(await eventually { await spy.activeProviders == [.airPods, .codexQuota, .geminiQuota, .youTuQuota] })
        #expect(await eventually { await spy.metricIntervals.last == 5_000_000_000 })
        #expect(await spy.totalStarts() == starts + 4)
        await model.shutdown()
        #expect(await eventually { await spy.allPanelTasksCancelled(atLeast: 1) })
    }

    @Test("Desktop sampling resumes only after both wake and unlock using the latest visibility")
    @MainActor
    func desktopSleepAndLock() async {
        let harness = LifecycleHarness()
        let spy = LifecycleSpy(metricTick: 5_000_000)
        let model = AppModel(dependencies: harness.dependencies(spy: spy))
        model.setVisibleDesktopWidgets(Set(DesktopWidgetKind.allCases))
        #expect(await eventually { await spy.allStarted(atLeast: 1) })
        harness.send(.screenDidLock)
        #expect(await eventually { await spy.allPanelTasksCancelled(atLeast: 1) })
        #expect(await eventually { await spy.metricIntervals.last == 5_000_000_000 })
        harness.send(.willSleep)
        model.setVisibleDesktopWidgets([.resources, .todos])
        harness.send(.didWake)
        #expect(await spy.activeProviders.isEmpty)
        harness.send(.screenDidUnlock)
        #expect(await eventually { await spy.activeProviders == [.todos] })
        #expect(await eventually { await spy.metricIntervals.last == 1_000_000_000 })
        await model.shutdown()
        model.setVisibleDesktopWidgets([.quota])
        #expect(await eventually { await spy.activeProviders.isEmpty })
        #expect(!model.isRefreshingCodex)
    }

    @Test("Desktop quota failures are throttled on occlusion but can be retried manually")
    @MainActor
    func desktopQuotaRetry() async {
        let harness = LifecycleHarness()
        let offline = AIQuotaSnapshot(message: "offline")
        let model = AppModel(dependencies: harness.dependencies(
            spy: LifecycleSpy(), codex: offline, traffic: .init(message: "offline"), gemini: offline))
        model.setVisibleDesktopWidgets([.quota])
        #expect(model.isRefreshingCodex && model.isRefreshingGemini && model.isRefreshingYouTu)
        #expect(await eventually {
            await MainActor.run { !model.isRefreshingCodex && !model.isRefreshingGemini && !model.isRefreshingYouTu }
        })
        model.setVisibleDesktopWidgets([])
        model.setVisibleDesktopWidgets([.quota])
        #expect(!model.isRefreshingCodex && !model.isRefreshingGemini && !model.isRefreshingYouTu)
        model.refreshAITools()
        model.refreshYouTu()
        #expect(model.isRefreshingCodex && model.isRefreshingGemini && model.isRefreshingYouTu)
        await model.shutdown()
    }

    @Test("The minute timer only syncs visible reminders and leaves the metrics cadence unchanged")
    @MainActor
    func desktopTodoSync() async throws {
        let harness = LifecycleHarness()
        let spy = LifecycleSpy()
        let model = AppModel(dependencies: harness.dependencies(spy: spy, todoSnapshot: .init(access: .authorized)))
        model.setVisibleDesktopWidgets([.todos])
        try #require(await eventually { await spy.todoReads >= 2 })
        #expect(await spy.metricIntervals == [5_000_000_000])
        model.setVisibleDesktopWidgets([])
        let reads = await spy.todoReads
        try await Task.sleep(for: .milliseconds(30))
        #expect(await spy.todoReads == reads)
        await model.shutdown()
    }

    @Test("Cold starts show the last quotas through a cancelled or failed refresh", arguments: [true, false])
    @MainActor
    func quotasSurviveRestart(cancel: Bool) async throws {
        let suite = "edison.tests.quotas.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let harness = LifecycleHarness()
        let spy = LifecycleSpy()
        let now = harness.dependencies(spy: spy).now()
        let previous = now.addingTimeInterval(-10)
        let codex = CodexQuotaSnapshot(windows: [
            CodexQuotaWindow(id: "weekly", title: "1 周", durationMinutes: 10_080,
                             remainingPercent: 31, resetsAt: now.addingTimeInterval(3600))
        ], updatedAt: previous)
        let traffic = YouTuQuotaSnapshot(usedBytes: 15, totalBytes: 100, expiresAt: now.addingTimeInterval(86400),
                                         cacheUpdatedAt: previous, readAt: previous)

        func model(_ c: CodexQuotaSnapshot? = nil, _ t: YouTuQuotaSnapshot? = nil) -> AppModel {
            AppModel(dependencies: harness.dependencies(spy: spy, codex: c, traffic: t),
                     quotaCache: QuotaCache(defaults: defaults))
        }
        func checkPrevious(_ app: AppModel) {
            #expect(app.codexQuota.windows == codex.windows)
            #expect(app.codexQuota.updatedAt == previous)
            var restored = app.youTuQuota
            restored.message = nil
            #expect(restored == traffic)
        }
        func refresh(_ app: AppModel) async throws {
            app.refreshCodex()
            app.refreshYouTu()
            try #require(await eventually {
                await MainActor.run { !app.isRefreshingCodex && !app.isRefreshingYouTu }
            })
        }

        let seed = model(codex, traffic)
        try await refresh(seed)
        await seed.shutdown()

        let reopened = cancel ? model() : model(.init(message: "offline"), .init(message: "offline"))
        checkPrevious(reopened)
        reopened.panelDidAppear()
        #expect(reopened.isRefreshingCodex && reopened.isRefreshingYouTu)
        checkPrevious(reopened)
        if cancel {
            try #require(await eventually { await spy.allStarted(atLeast: 1) })
            reopened.panelDidDisappear()
            try #require(await eventually { await spy.allPanelTasksCancelled(atLeast: 1) })
        } else {
            try #require(await eventually {
                await MainActor.run { reopened.codexQuota.message == "offline" && reopened.youTuQuota.message == "offline" }
            })
        }
        checkPrevious(reopened)
        await reopened.shutdown()

        let empty = CodexQuotaSnapshot(windows: [
            CodexQuotaWindow(id: "weekly", title: "1 周", durationMinutes: 10_080,
                             remainingPercent: 0, resetsAt: now.addingTimeInterval(3600))
        ], updatedAt: now)
        let exhausted = YouTuQuotaSnapshot(usedBytes: 100, totalBytes: 100, cacheUpdatedAt: now, readAt: now)
        let replacement = model(empty, exhausted)
        checkPrevious(replacement)
        try await refresh(replacement)
        await replacement.shutdown()
        let latest = model()
        #expect(latest.codexQuota.windows == empty.windows)
        #expect(latest.codexQuota.updatedAt == now)
        #expect(latest.youTuQuota.remainingPercent == 0)
        #expect(latest.youTuQuota.readAt == now)
        await latest.shutdown()
    }

    @Test("Only detected clients are queried and shown", arguments: [0, 1, 2, 3])
    @MainActor
    func detectedQuotas(_ mask: Int) async throws {
        let harness = LifecycleHarness()
        let spy = LifecycleSpy()
        let c = mask & 1 != 0
        let g = mask & 2 != 0
        let snapshot = AIQuotaSnapshot(windows: [
            .init(id: "5h", title: "5 小时", durationMinutes: 300, remainingPercent: 100, resetsAt: nil)
        ], updatedAt: harness.dependencies(spy: spy).now())
        let model = AppModel(dependencies: harness.dependencies(
            spy: spy, codex: snapshot, gemini: snapshot, codexInstalled: { c }, geminiInstalled: { g }))
        model.panelDidAppear()
        #expect(model.isRefreshingCodex == c)
        #expect(model.isRefreshingGemini == g)
        try #require(await eventually {
            await MainActor.run { !model.isRefreshingCodex && !model.isRefreshingGemini }
        })
        #expect(model.showsCodex == c)
        #expect(model.showsGemini == g)
        model.panelDidDisappear()
        model.panelDidAppear()
        #expect(!model.isRefreshingGemini && !model.isRefreshingCodex)
        model.refreshAITools()
        #expect(model.isRefreshingCodex == c)
        #expect(model.isRefreshingGemini == g)
        await model.shutdown()
        #expect(!model.isRefreshingGemini && !model.isRefreshingCodex)
    }

    @Test("Redetection switches between one, two and zero clients without a relaunch")
    @MainActor
    func clientChanges() async throws {
        let harness = LifecycleHarness()
        let spy = LifecycleSpy()
        let available = OSAllocatedUnfairLock(initialState: 1)
        let snapshot = AIQuotaSnapshot(windows: [
            .init(id: "week", title: "1 周", durationMinutes: 10_080, remainingPercent: 99, resetsAt: nil)
        ], updatedAt: harness.dependencies(spy: spy).now())
        let model = AppModel(dependencies: harness.dependencies(
            spy: spy, codex: snapshot, gemini: snapshot,
            codexInstalled: { available.withLock { $0 & 1 != 0 } },
            geminiInstalled: { available.withLock { $0 & 2 != 0 } }))
        model.panelDidAppear()
        for mask in [1, 3, 2, 3, 1, 0, 2] {
            available.withLock { $0 = mask }
            model.refreshAITools()
            try #require(await eventually {
                await MainActor.run { !model.isRefreshingCodex && !model.isRefreshingGemini }
            })
            #expect(model.showsCodex == (mask & 1 != 0))
            #expect(model.showsGemini == (mask & 2 != 0))
            #expect(model.codexQuota.hasValidQuota == model.showsCodex)
            #expect(model.geminiQuota.hasValidQuota == model.showsGemini)
        }
        await model.shutdown()
    }

    @Test("A pending secondary client never reserves a blank column", arguments: [true, false])
    @MainActor
    func delayedClient(geminiFirst: Bool) async throws {
        let harness = LifecycleHarness()
        let spy = LifecycleSpy()
        let valid = AIQuotaSnapshot(windows: [
            .init(id: "weekly", title: "1 周", durationMinutes: 10_080, remainingPercent: 68, resetsAt: nil)
        ], updatedAt: harness.dependencies(spy: spy).now())
        let model = AppModel(dependencies: harness.dependencies(
            spy: spy, codex: geminiFirst ? nil : valid, gemini: geminiFirst ? valid : nil))
        model.panelDidAppear()
        #expect(!model.showsCodex && !model.showsGemini)
        try #require(await eventually {
            await MainActor.run { model.showsCodex || model.showsGemini }
        })
        #expect(model.showsGemini == geminiFirst)
        #expect(model.showsCodex == !geminiFirst)
        #expect(model.isRefreshingGemini == !geminiFirst)
        #expect(model.isRefreshingCodex == geminiFirst)
        model.panelDidDisappear()
        #expect(model.showsGemini == geminiFirst)
        #expect(model.showsCodex == !geminiFirst)
        await model.shutdown()
    }

    @Test("Cached Gemini survives an outage and is hidden on sign-out")
    @MainActor
    func cachedGeminiVisibility() async throws {
        let suite = "edison.tests.quota.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let cache = QuotaCache(defaults: defaults)
        let harness = LifecycleHarness()
        let spy = LifecycleSpy()
        let valid = AIQuotaSnapshot(windows: [
            .init(id: "weekly", title: "1 周", durationMinutes: 10_080, remainingPercent: 0, resetsAt: nil)
        ], updatedAt: harness.dependencies(spy: spy).now())
        cache.save(valid, for: .gemini)
        cache.save(valid, for: .codex)
        for disconnected in [false, true] {
            let model = AppModel(dependencies: harness.dependencies(
                spy: spy, codex: valid, gemini: .init(message: "offline", disconnected: disconnected)),
                quotaCache: cache)
            #expect(model.showsCodex && model.showsGemini)
            model.refreshGemini()
            #expect(!model.isRefreshingCodex && model.isRefreshingGemini)
            try #require(await eventually { await MainActor.run { !model.isRefreshingGemini } })
            #expect(model.showsGemini == !disconnected)
            #expect(model.showsCodex)
            #expect(model.geminiQuota.message == "offline")
            #expect(cache.reading(for: .gemini) == (disconnected ? nil : valid))
            #expect(cache.reading(for: .codex) == valid)
            await model.shutdown()
        }
    }

    @Test("System sleep stops work and wake restarts it for the remaining window",
          arguments: [false, true])
    @MainActor
    func sleepStopsWorkAndWakeRestartsIt(keepSidebar: Bool) async {
        let spy = LifecycleSpy()
        let harness = LifecycleHarness()
        let model = AppModel(dependencies: harness.dependencies(spy: spy))

        model.panelDidAppear()
        if keepSidebar { model.sidebarDidAppear() }
        #expect(await eventually { await spy.allStarted(atLeast: 1) })

        harness.send(.willSleep)
        #expect(await eventually { await spy.allCancelled(atLeast: 1) })

        let startsWhileSleeping = await spy.totalStarts()
        if keepSidebar { model.panelDidDisappear() }
        await Task.yield()
        #expect(await spy.totalStarts() == startsWhileSleeping)

        harness.send(.didWake)
        #expect(await eventually { await spy.allStarted(atLeast: 2) })

        await model.shutdown()
        #expect(await eventually { await spy.allCancelled(atLeast: 2) })
    }

    @Test("Running dashboard tasks do not retain the model")
    @MainActor
    func runningTasksDoNotRetainModel() async {
        let spy = LifecycleSpy()
        let harness = LifecycleHarness()
        var model: AppModel? = AppModel(
            dependencies: harness.dependencies(spy: spy)
        )
        let weakModel = WeakModelBox(model)

        model?.panelDidAppear()
        #expect(await eventually { await spy.allStarted(atLeast: 1) })

        model = nil
        await Task.yield()
        #expect(weakModel.value == nil)
        #expect(await eventually { await spy.allCancelled(atLeast: 1) })
    }

    @Test("A failed default login registration is retried")
    @MainActor
    func failedDefaultLoginRegistrationRetries() async {
        let spy = LifecycleSpy()
        let harness = LifecycleHarness()
        harness.hasConfiguredDefault = false
        harness.canRegisterDefault = true
        harness.registrationFailuresRemaining = 1
        let model = AppModel(dependencies: harness.dependencies(spy: spy))

        model.panelDidAppear()
        #expect(harness.registrationAttemptCount == 1)
        #expect(harness.markConfiguredCount == 0)

        model.panelDidDisappear()
        model.panelDidAppear()
        #expect(harness.registrationAttemptCount == 2)
        #expect(harness.markConfiguredCount == 1)

        await model.shutdown()
    }
}

private enum DashboardWork: CaseIterable, Hashable, Sendable {
    case metrics
    case airPods
    case codexQuota
    case geminiQuota
    case youTuQuota
    case todos
}

@MainActor
private final class WeakModelBox {
    weak var value: AppModel?

    init(_ value: AppModel?) {
        self.value = value
    }
}

private actor LifecycleSpy {
    private var starts: [DashboardWork: Int] = [:]
    private var cancellations: [DashboardWork: Int] = [:]
    private var metricStops = 0
    private let metricTick: UInt64
    private(set) var metricIntervals: [UInt64] = []
    private(set) var todoReads = 0

    var activeProviders: Set<DashboardWork> {
        Set(DashboardWork.allCases.filter { $0 != .metrics && starts[$0, default: 0] > cancellations[$0, default: 0] })
    }

    func readTodoSnapshot(_ snapshot: TodoSnapshot) -> TodoSnapshot {
        todoReads += 1
        return snapshot
    }

    init(metricTick: UInt64 = 3_600_000_000_000) {
        self.metricTick = metricTick
    }

    func startMetrics() -> Bool {
        starts[.metrics, default: 0] += 1
        return true
    }

    func pauseMetrics(_ interval: UInt64) async throws {
        metricIntervals.append(interval)
        do {
            try await Task<Never, Never>.sleep(nanoseconds: metricTick)
        } catch {
            cancellations[.metrics, default: 0] += 1
            throw error
        }
    }

    func stopMetrics() {
        metricStops += 1
    }

    func block<Value: Sendable>(
        _ work: DashboardWork,
        returning value: Value
    ) async -> Value {
        starts[work, default: 0] += 1
        do {
            try await Task<Never, Never>.sleep(nanoseconds: 3_600_000_000_000)
        } catch {
            cancellations[work, default: 0] += 1
        }
        return value
    }

    func totalStarts() -> Int {
        starts.values.reduce(0, +)
    }

    func allStarted(atLeast expected: Int) -> Bool {
        DashboardWork.allCases.allSatisfy {
            starts[$0, default: 0] >= expected
        }
    }

    func allCancelled(atLeast expected: Int) -> Bool {
        DashboardWork.allCases.allSatisfy { work in
            cancellations[work, default: 0] >= expected
                && (work != .metrics || metricStops >= expected)
        }
    }

    func allPanelTasksCancelled(atLeast expected: Int) -> Bool {
        [DashboardWork.airPods, .codexQuota, .geminiQuota, .youTuQuota, .todos].allSatisfy {
            cancellations[$0, default: 0] >= expected
        }
    }
}

@MainActor
private final class LifecycleHarness {
    private(set) var workspaceInstallCount = 0
    private(set) var launchAtLoginCallCount = 0
    private(set) var registrationAttemptCount = 0
    private(set) var markConfiguredCount = 0
    var hasConfiguredDefault = true
    var canRegisterDefault = false
    var registrationFailuresRemaining = 0
    private var workspaceHandler: WorkspaceEventHandler?
    var workspaceClient: WorkspaceClient?

    func dependencies(spy: LifecycleSpy, codex: CodexQuotaSnapshot? = nil,
                      traffic: YouTuQuotaSnapshot? = nil,
                      gemini: AIQuotaSnapshot? = nil,
                      todoSnapshot: TodoSnapshot? = nil,
                      codexInstalled: @escaping @Sendable () -> Bool = { true },
                      geminiInstalled: @escaping @Sendable () -> Bool = { true }) -> AppDependencies {
        AppDependencies(
            metrics: MetricsClient(
                start: { _ in
                    await spy.startMetrics()
                },
                snapshot: { _ in
                    SystemMetricsSnapshot(
                        cpu: CPUMetrics(user: 10, system: 5, idle: 85),
                        gpu: GPUMetrics(device: 20, renderer: 20, tiler: 10, isAvailable: true),
                        memory: nil,
                        uptime: 120,
                        temperature: TemperatureMetrics(celsius: 45, status: .nominal)
                    )
                },
                stop: { _ in
                    await spy.stopMetrics()
                },
                shutdown: {}
            ),
            airPods: AirPodsClient(
                snapshot: {
                    await spy.block(
                        .airPods,
                        returning: AirPodsSnapshot(message: "test")
                    )
                }
            ),
            codexQuota: AIQuotaClient(
                isInstalled: codexInstalled,
                snapshot: {
                    if let codex { return codex }
                    return await spy.block(
                        .codexQuota,
                        returning: CodexQuotaSnapshot(message: "test")
                    )
                }
            ),
            geminiQuota: AIQuotaClient(
                isInstalled: geminiInstalled,
                snapshot: {
                    if let gemini { return gemini }
                    return await spy.block(.geminiQuota, returning: AIQuotaSnapshot(message: "test"))
                }
            ),
            youTuQuota: YouTuQuotaClient(
                snapshot: {
                    if let traffic { return traffic }
                    return await spy.block(
                        .youTuQuota,
                        returning: YouTuQuotaSnapshot(message: "test")
                    )
                }
            ),
            todos: TodoClient(
                snapshot: {
                    if let todoSnapshot { return await spy.readTodoSnapshot(todoSnapshot) }
                    return await spy.block(
                        .todos,
                        returning: TodoSnapshot(message: "test")
                    )
                },
                requestAccess: {
                    await spy.block(
                        .todos,
                        returning: TodoSnapshot(message: "test")
                    )
                },
                add: { _ in
                    await spy.block(
                        .todos,
                        returning: TodoSnapshot(message: "test")
                    )
                },
                complete: { _ in
                    await spy.block(
                        .todos,
                        returning: TodoSnapshot(message: "test")
                    )
                }
            ),
            launchAtLogin: LaunchAtLoginClient(
                status: { [weak self] in
                    self?.launchAtLoginCallCount += 1
                    return .disabled
                },
                register: { [weak self] in
                    self?.launchAtLoginCallCount += 1
                    self?.registrationAttemptCount += 1
                    if let self, self.registrationFailuresRemaining > 0 {
                        self.registrationFailuresRemaining -= 1
                        throw LifecycleHarnessError.registrationFailed
                    }
                },
                unregister: { [weak self] in
                    self?.launchAtLoginCallCount += 1
                },
                hasConfiguredDefault: { [weak self] in
                    self?.launchAtLoginCallCount += 1
                    return self?.hasConfiguredDefault ?? true
                },
                markConfigured: { [weak self] in
                    self?.launchAtLoginCallCount += 1
                    self?.markConfiguredCount += 1
                    self?.hasConfiguredDefault = true
                },
                canRegisterDefault: { [weak self] in
                    self?.launchAtLoginCallCount += 1
                    return self?.canRegisterDefault ?? false
                }
            ),
            workspace: workspaceClient ?? WorkspaceClient { [weak self] handler in
                self?.workspaceInstallCount += 1
                self?.workspaceHandler = handler
                return WorkspaceObservation()
            },
            now: { Date(timeIntervalSince1970: 2_000_000_000) },
            sleep: { interval in
                if interval == 60_000_000_000 {
                    try await Task.sleep(for: .milliseconds(5))
                } else {
                    try await spy.pauseMetrics(interval)
                }
            },
            terminateApplication: {}
        )
    }

    func send(_ event: WorkspaceEvent) {
        workspaceHandler?(event)
    }
}

private enum LifecycleHarnessError: Error {
    case registrationFailed
}

private func eventually(
    _ condition: @escaping @Sendable () async -> Bool
) async -> Bool {
    for _ in 0..<500 {
        if await condition() {
            return true
        }
        try? await Task<Never, Never>.sleep(nanoseconds: 1_000_000)
    }
    return false
}
