import Foundation

/// Reads an AirPods battery snapshot on demand. The provider has no timers and
/// never retains identifiers returned by the power-source service.
struct AirPodsProvider: Sendable {
    private let commandTimeout: TimeInterval
    private let bluetoothCache: BluetoothInventoryCache

    init(commandTimeout: TimeInterval = 2.0) {
        self.commandTimeout = min(max(commandTimeout, 0.25), 10.0)
        self.bluetoothCache = BluetoothInventoryCache(timeToLive: 4 * 60)
    }

    func snapshot() async -> AirPodsSnapshot {
        await Self.makeSnapshot(
            commandTimeout: commandTimeout,
            bluetoothCache: bluetoothCache
        )
    }
}

private extension AirPodsProvider {
    static let pmsetPath = "/usr/bin/pmset"
    static let systemProfilerPath = "/usr/sbin/system_profiler"
    static let maximumOutputSize = 1_048_576

    actor BluetoothInventoryCache {
        private let timeToLive: TimeInterval
        private var cachedInventory: AirPodsBluetoothInventory?
        private var cachedAtUptime: TimeInterval?

        init(timeToLive: TimeInterval) {
            self.timeToLive = min(max(timeToLive, 3 * 60), 5 * 60)
        }

        func inventory(commandTimeout: TimeInterval) async -> AirPodsBluetoothInventory {
            let now = ProcessInfo.processInfo.systemUptime
            if let cachedInventory,
               let cachedAtUptime,
               now - cachedAtUptime < timeToLive {
                return cachedInventory
            }

            let inventory = await AirPodsProvider.readBluetoothInventory(
                timeout: commandTimeout
            )
            if inventory.isAvailable {
                cachedInventory = inventory
                cachedAtUptime = ProcessInfo.processInfo.systemUptime
            }
            return inventory
        }
    }

    static func makeSnapshot(
        commandTimeout: TimeInterval,
        bluetoothCache: BluetoothInventoryCache
    ) async -> AirPodsSnapshot {
        let bluetooth = await bluetoothCache.inventory(commandTimeout: commandTimeout)
        guard !Task.isCancelled else { return AirPodsSnapshot() }

        do {
            let result = try await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: pmsetPath),
                arguments: ["-g", "accps", "-xml"],
                timeout: commandTimeout,
                outputLimit: maximumOutputSize
            )
            guard result.exitedNormally, result.terminationStatus == 0 else {
                return AirPodsPMSetParser.unavailableSnapshot(bluetooth: bluetooth)
            }

            let snapshot = try AirPodsPMSetParser.snapshot(
                from: result.standardOutput,
                bluetooth: bluetooth,
                queriedAt: Date()
            )
            guard !Task.isCancelled else { return AirPodsSnapshot() }
            return snapshot
        } catch is CancellationError {
            return AirPodsSnapshot()
        } catch {
            return AirPodsPMSetParser.unavailableSnapshot(bluetooth: bluetooth)
        }
    }

    static func readBluetoothInventory(
        timeout: TimeInterval
    ) async -> AirPodsBluetoothInventory {
        do {
            let result = try await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: systemProfilerPath),
                arguments: ["SPBluetoothDataType", "-json"],
                timeout: timeout,
                outputLimit: maximumOutputSize
            )
            guard result.exitedNormally, result.terminationStatus == 0 else {
                return .unavailable
            }
            return try AirPodsBluetoothInventoryParser.parse(result.standardOutput)
        } catch {
            return .unavailable
        }
    }
}
