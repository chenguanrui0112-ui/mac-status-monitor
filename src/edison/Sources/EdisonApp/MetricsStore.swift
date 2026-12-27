import Foundation
import SwiftUI

struct MetricsViewState: Sendable {
    var cpu = CPUMetrics()
    var gpu = GPUMetrics()
    var memory: MemoryMetrics?
    var memoryHistory: [MetricPoint] = []
    var temperature = TemperatureMetrics(celsius: nil)
    var uptime: TimeInterval = 0
    var cpuHistory: [MetricPoint] = []
    var gpuHistory: [MetricPoint] = []
}

/// Isolates the metrics invalidation boundary from the rest of the dashboard.
/// Quota, Todo, AirPods, and settings views no longer refresh just because a
/// new CPU sample arrived.
@MainActor
final class MetricsStore: ObservableObject {
    @Published private(set) var state = MetricsViewState()

    var cpu: CPUMetrics { state.cpu }
    var gpu: GPUMetrics { state.gpu }
    var temperature: TemperatureMetrics { state.temperature }
    var uptime: TimeInterval { state.uptime }
    var cpuHistory: [MetricPoint] { state.cpuHistory }
    var gpuHistory: [MetricPoint] { state.gpuHistory }

    func apply(_ snapshot: SystemMetricsSnapshot, at date: Date) {
        var next = state
        next.cpu = snapshot.cpu
        next.gpu = snapshot.gpu
        next.memory = snapshot.memory
        if let memory = snapshot.memory {
            next.memoryHistory.append(MetricPoint(date: date, primary: memory.usedPercent, secondary: 0, tertiary: 0))
            if next.memoryHistory.count > 60 {
                next.memoryHistory.removeFirst()
            }
        }
        next.temperature = snapshot.temperature
        next.uptime = snapshot.uptime
        next.cpuHistory.append(
            MetricPoint(
                date: date,
                primary: snapshot.cpu.user,
                secondary: snapshot.cpu.system,
                tertiary: 0
            )
        )
        next.gpuHistory.append(
            MetricPoint(
                date: date,
                primary: snapshot.gpu.device,
                secondary: snapshot.gpu.renderer,
                tertiary: snapshot.gpu.tiler
            )
        )
        if next.cpuHistory.count > 60 {
            next.cpuHistory.removeFirst(next.cpuHistory.count - 60)
        }
        if next.gpuHistory.count > 60 {
            next.gpuHistory.removeFirst(next.gpuHistory.count - 60)
        }
        state = next
    }
}
