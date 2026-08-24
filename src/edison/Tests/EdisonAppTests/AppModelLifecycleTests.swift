import Foundation
import Testing

@testable import EdisonApp

@Suite("App model lifecycle", .serialized)
struct AppModelLifecycleTests {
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
        #expect(harness.workspaceInstallCount == 0)
        #expect(harness.launchAtLoginCallCount == 0)

        model = nil
        await Task.yield()
        #expect(weakModel.value == nil)
    }

    @Test("Settings pause work while hidden panels retain metric history")
    @MainActor
    func settingsAndHiddenPanelsStopWork() async {
        let spy = LifecycleSpy()
        let harness = LifecycleHarness()
        let model = AppModel(dependencies: harness.dependencies(spy: spy))

        model.showsSettings = true
        model.panelDidAppear()
        await Task.yield()

        #expect(harness.workspaceInstallCount == 1)

        model.showsSettings = false
        #expect(await eventually { await spy.allStarted(atLeast: 1) })

        model.showsSettings = true
        #expect(await eventually { await spy.allCancelled(atLeast: 1) })

        model.showsSettings = false
        #expect(await eventually { await spy.allStarted(atLeast: 2) })

        model.panelDidDisappear()
        #expect(await eventually { await spy.allPanelTasksCancelled(atLeast: 2) })

        await model.shutdown()
        #expect(await eventually { await spy.allCancelled(atLeast: 2) })
    }

    @Test("System sleep stops work and wake restarts it")
    @MainActor
    func sleepStopsWorkAndWakeRestartsIt() async {
        let spy = LifecycleSpy()
        let harness = LifecycleHarness()
        let model = AppModel(dependencies: harness.dependencies(spy: spy))

        model.panelDidAppear()
        #expect(await eventually { await spy.allStarted(atLeast: 1) })

        harness.send(.willSleep)
        #expect(await eventually { await spy.allCancelled(atLeast: 1) })

        let startsWhileSleeping = await spy.totalStarts()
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

    func startMetrics() -> Bool {
        starts[.metrics, default: 0] += 1
        return true
    }

    func pauseMetrics() async throws {
        do {
            try await Task<Never, Never>.sleep(nanoseconds: 3_600_000_000_000)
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
        [DashboardWork.airPods, .codexQuota, .youTuQuota, .todos].allSatisfy {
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

    func dependencies(spy: LifecycleSpy) -> AppDependencies {
        AppDependencies(
            metrics: MetricsClient(
                start: { _ in
                    await spy.startMetrics()
                },
                snapshot: { _ in
                    SystemMetricsSnapshot(
                        cpu: CPUMetrics(user: 10, system: 5, idle: 85),
                        gpu: GPUMetrics(device: 20, renderer: 20, tiler: 10, isAvailable: true),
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
            codexQuota: CodexQuotaClient(
                snapshot: {
                    await spy.block(
                        .codexQuota,
                        returning: CodexQuotaSnapshot(message: "test")
                    )
                }
            ),
            youTuQuota: YouTuQuotaClient(
                snapshot: {
                    await spy.block(
                        .youTuQuota,
                        returning: YouTuQuotaSnapshot(message: "test")
                    )
                }
            ),
            todos: TodoClient(
                snapshot: {
                    await spy.block(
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
            workspace: WorkspaceClient { [weak self] handler in
                self?.workspaceInstallCount += 1
                self?.workspaceHandler = handler
                return WorkspaceObservation()
            },
            now: { Date(timeIntervalSince1970: 2_000_000_000) },
            sleep: { _ in
                try await spy.pauseMetrics()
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
