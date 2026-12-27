import Foundation
import Testing

@testable import EdisonApp

@Suite("Metrics store")
struct MetricsStoreTests {
    @Test("A sample updates one bounded view state")
    @MainActor
    func keepsOnlyTheLatestSixtySamples() {
        let store = MetricsStore()

        for index in 0..<65 {
            store.apply(
                SystemMetricsSnapshot(
                    cpu: CPUMetrics(user: Double(index), system: 1, idle: 99),
                    gpu: GPUMetrics(
                        device: Double(index),
                        renderer: 2,
                        tiler: 3,
                        isAvailable: true
                    ),
                    memory: MemoryMetrics(used: UInt64(index), total: 100),
                    uptime: Double(index),
                    temperature: TemperatureMetrics(celsius: 42, status: .nominal)
                ),
                at: Date(timeIntervalSince1970: Double(index))
            )
        }

        #expect(store.cpu.user == 64)
        #expect(store.gpu.device == 64)
        #expect(store.state.memoryHistory.count == 60)
        #expect(store.state.memoryHistory.first?.primary == 5)
        #expect(store.state.memory?.usedPercent == 64)
        #expect(store.uptime == 64)
        #expect(store.cpuHistory.count == 60)
        #expect(store.gpuHistory.count == 60)
        #expect(store.cpuHistory.first?.date == Date(timeIntervalSince1970: 5))
    }
}
