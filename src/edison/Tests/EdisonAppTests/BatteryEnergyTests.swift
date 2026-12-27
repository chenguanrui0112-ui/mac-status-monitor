import Foundation
import Testing
@testable import EdisonApp

@Suite("Battery energy estimates")
struct BatteryEnergyTests {
    @Test("Parse headerless ps output without losing spaces or accepting invalid values")
    func parseProcesses() {
        let samples = EnergyHogMonitor.parse("""
            123  1  125.5 /Applications/Example  App.app/Contents/MacOS/Example  App
            124  1    nan /bad
            125  1    inf /bad
             -1  1     20 /bad
            126  1     -4 /bad
            127  0    0.0 /idle
            invalid line
            """)
        #expect(samples == [
            EnergyProcessSample(pid: 123, parent: 1, cpu: 125.5,
                                comm: "/Applications/Example  App.app/Contents/MacOS/Example  App"),
            EnergyProcessSample(pid: 127, parent: 0, cpu: 0, comm: "/idle")
        ])
    }

    @Test("Combine helpers by app and parent before applying the threshold and top-three limit")
    func rankProcesses() {
        let samples = EnergyHogMonitor.parse("""
            11  1  2 /A.app/Contents/MacOS/A
            12  1  3 /A.app/Contents/Helpers/Helper.app/Contents/MacOS/Helper
            13 12  4 /bin/helper
            14  1  8 /B.app/Contents/MacOS/B
            15  1  5 /C.app/Contents/MacOS/C
            16  1  5 /D.app/Contents/MacOS/D
            17  1 99 /A2.app/Contents/MacOS/A
            18 19 99 /cycle
            19 18 99 /cycle
            """)
        let apps: [pid_t: String] = [11: "/A.app", 14: "/B.app", 15: "/C.app", 16: "/D.app"]
        let ranked = EnergyHogMonitor.ranked(samples, apps: apps)
        #expect(ranked.map(\.pid) == [11, 14, 15])
        #expect(ranked.map(\.cpu) == [9, 8, 5])
        #expect(EnergyHogMonitor.ranked([samples[0]], apps: apps).isEmpty)
    }

    @Test("Distinguish idle, loading and unavailable results")
    @MainActor
    func states() async {
        let idle = EnergyHogMonitor(query: { [] })
        #expect(idle.state == .loading)
        await idle.refresh()
        #expect(idle.state == .ready)
        #expect(idle.hogs.isEmpty)
        let failed = EnergyHogMonitor(query: { nil })
        await failed.refresh()
        #expect(failed.state == .unavailable)
        #expect(failed.hogs.isEmpty)
    }

    @Test("Do not overlap queries or repeat a recent sample")
    @MainActor
    func throttleQueries() async {
        let query = PendingQuery()
        let monitor = EnergyHogMonitor(query: { await query.run() })
        let first = Task { await monitor.refresh() }
        while await query.count == 0 { await Task.yield() }
        await monitor.refresh()
        #expect(await query.count == 1)
        await query.finish()
        await first.value
        await monitor.refresh()
        #expect(await query.count == 1)
    }

    @Test("Discard a late result when the detail page closes")
    @MainActor
    func cancelPoll() async {
        let query = PendingQuery()
        let monitor = EnergyHogMonitor(query: { await query.run() })
        let task = Task { await monitor.poll() }
        while await query.count == 0 { await Task.yield() }
        task.cancel()
        await query.finish()
        await task.value
        #expect(monitor.state == .loading)
        #expect(monitor.hogs.isEmpty)
    }

    private actor PendingQuery {
        private(set) var count = 0
        private var continuation: CheckedContinuation<Void, Never>?

        func run() async -> [EnergyProcessSample] {
            count += 1
            if count == 1 { await withCheckedContinuation { continuation = $0 } }
            return []
        }

        func finish() {
            continuation?.resume()
            continuation = nil
        }
    }
}
