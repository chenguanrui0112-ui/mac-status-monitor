import Foundation
import notify

/// Reads the currently published accessory power sources without retaining prior readings.
struct AirPodsProvider: Sendable {
    private let commandTimeout: TimeInterval

    init(commandTimeout: TimeInterval = 2.0) {
        self.commandTimeout = min(max(commandTimeout, 0.25), 10.0)
    }

    /// A notification is only a signal to re-read the current power sources.
    /// Coalesce bursts during a read; the periodic check also covers missed events.
    static func refreshTriggers() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let queue = DispatchQueue(label: "edison.airpods.power-events", qos: .utility)
            let tokens = ["source", "attach", "timeremaining"].compactMap { suffix -> Int32? in
                var token: Int32 = 0
                let status = notify_register_dispatch("com.apple.system.accpowersources.\(suffix)", &token, queue) { _ in
                    continuation.yield(())
                }
                return status == NOTIFY_STATUS_OK ? token : nil
            }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 30, repeating: 30, leeway: .seconds(1))
            timer.setEventHandler { continuation.yield(()) }
            continuation.onTermination = { _ in
                timer.cancel()
                for token in tokens { notify_cancel(token) }
            }
            timer.resume()
            continuation.yield(())
        }
    }

    func snapshot() async -> AirPodsSnapshot {
        await Self.makeSnapshot(commandTimeout: commandTimeout)
    }
}

private extension AirPodsProvider {
    static let pmsetPath = "/usr/bin/pmset"
    static let systemProfilerPath = "/usr/sbin/system_profiler"
    static let maximumOutputSize = 1_048_576

    static func makeSnapshot(commandTimeout: TimeInterval) async -> AirPodsSnapshot {
        let bluetooth = await readBluetoothInventory(timeout: commandTimeout)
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
