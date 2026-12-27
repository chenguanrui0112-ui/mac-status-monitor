// Adapted from BatteryBar, copyright (c) 2026 Isaac Olson (MIT).
import AppKit
import Combine
import IOKit.ps
import notify

@MainActor
final class BatteryMonitor: ObservableObject {
    let fullCharge = FullChargeSession()
    @Published private(set) var latestReading: BatteryReading?
    @Published private(set) var smoothedReading: BatteryReading?
    @Published private(set) var history: [BatteryReading] = []

    private let sampler: BatterySampler
    private let workspaceCenter: NotificationCenter
    private let notificationName: String
    private var subscriptions = Set<AnyCancellable>()
    private var timer: AnyCancellable?
    private var smoother = BatterySmoother()
    private var generation = 0

    init(
        supportDirectory: URL = .applicationSupportDirectory,
        workspaceCenter: NotificationCenter? = nil,
        notificationName: String = kIOPSNotifyPowerSource,
        sample: @escaping @Sendable () -> BatteryReading? = { BatteryService.sample() }
    ) {
        sampler = BatterySampler(supportDirectory: supportDirectory, sample: sample)
        self.workspaceCenter = workspaceCenter ?? NSWorkspace.shared.notificationCenter
        self.notificationName = notificationName
    }

    func start() {
        guard subscriptions.isEmpty else { return }
        workspaceCenter.publisher(for: NSWorkspace.willSleepNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.pause()
                self?.sampler.save()
            }
            .store(in: &subscriptions)
        workspaceCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.resume() }
            .store(in: &subscriptions)

        var token: Int32 = 0
        let status = notify_register_dispatch(notificationName, &token, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        if status == NOTIFY_STATUS_OK {
            AnyCancellable { [token] in notify_cancel(token) }.store(in: &subscriptions)
        }
        resume()
    }

    func prepareForTermination() {
        pause()
        subscriptions.removeAll()
        sampler.save(wait: true)
    }

    private func pause() {
        timer = nil
        generation += 1
        smoother = BatterySmoother()
    }

    private func resume() {
        guard timer == nil, !subscriptions.isEmpty else { return }
        timer = Timer.publish(every: 5, tolerance: 0.5, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.refresh() }
        refresh()
    }

    private func refresh() {
        guard timer != nil else { return }
        sampler.read { [weak self, generation] sample, readings in
            guard let self, self.generation == generation else { return }
            self.fullCharge.observe(sample)
            self.latestReading = sample
            self.smoothedReading = self.smoother.add(sample)
            self.history = readings
        }
    }
}

/// Only the serial queue may access mutable state. Neither IOKit nor JSON work runs on the main thread.
private final class BatterySampler: @unchecked Sendable {
    private let queue = DispatchQueue(label: "edison.battery", qos: .utility)
    private let supportDirectory: URL
    private let sample: @Sendable () -> BatteryReading?
    private var log: BatteryHistory?

    init(supportDirectory: URL, sample: @escaping @Sendable () -> BatteryReading?) {
        self.supportDirectory = supportDirectory
        self.sample = sample
    }

    func read(_ receive: @escaping @MainActor @Sendable (BatteryReading?, [BatteryReading]) -> Void) {
        queue.async { [self] in
            let reading = sample()
            if log == nil { log = BatteryHistory(supportDirectory: supportDirectory) }
            if let reading { log?.append(reading) }
            let readings = log?.readings ?? []
            DispatchQueue.main.async { receive(reading, readings) }
        }
    }

    func save(wait: Bool = false) {
        if wait {
            // A normal quit must drain pending reads before the process exits.
            queue.sync { log?.save() }
        } else {
            queue.async { [self] in log?.save() }
        }
    }
}

struct BatterySmoother {
    private var recent = [BatteryReading]()

    mutating func add(_ reading: BatteryReading?) -> BatteryReading? {
        guard let reading else {
            recent.removeAll()
            return nil
        }

        if !reading.externalConnected && reading.consumptionWatts == nil {
            recent.removeAll()
            return reading
        }
        if let previous = recent.last {
            let gap = reading.timestamp.timeIntervalSince(previous.timestamp)
            if previous.externalConnected != reading.externalConnected
                || previous.isCharging != reading.isCharging
                || (previous.systemPowerIn == nil) != (reading.systemPowerIn == nil)
                || (previous.systemPower == nil) != (reading.systemPower == nil)
                || gap < 0 || gap > 15 {
                recent.removeAll()
            }
        }
        recent.append(reading)
        if recent.count > 3 { recent.removeFirst() }
        return reading.smoothed(
            amperage: Self.average(recent.map(\.amperage)) ?? reading.amperage,
            powerIn: Self.average(recent.compactMap(\.systemPowerIn)),
            systemPower: Self.average(recent.compactMap(\.systemPower))
        )
    }

    // Full-width sums avoid overflow for signed IOKit values at either limit.
    private static func average(_ values: [Int]) -> Int? {
        guard !values.isEmpty else { return nil }
        return Int(values.reduce(Int128.zero) { $0 + Int128($1) } / Int128(values.count))
    }
}
