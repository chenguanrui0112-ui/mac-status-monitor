import SwiftUI

struct CPUCardContainer: View {
    @ObservedObject var store: MetricsStore

    var body: some View {
        CPUCard(metrics: store.cpu, history: store.cpuHistory)
    }
}

struct GPUCardContainer: View {
    @ObservedObject var store: MetricsStore

    var body: some View {
        GPUCard(metrics: store.gpu, history: store.gpuHistory)
    }
}

private struct CPUCard: View {
    let metrics: CPUMetrics
    let history: [MetricPoint]

    var body: some View {
        GlassCard(height: 246) {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader(icon: "cpu", title: "CPU", trailing: "\(percent(metrics.total))%")
                Text("Apple M5 · 10 核")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                MetricChart(points: history, style: .cpu)
                VStack(spacing: 5) {
                    LegendValue(color: .metricBlue, title: "用户", value: metrics.user)
                    LegendValue(color: .metricRed, title: "系统", value: metrics.system)
                    LegendValue(color: .primary.opacity(0.10), title: "闲置", value: metrics.idle)
                }
            }
        }
    }
}

private struct GPUCard: View {
    let metrics: GPUMetrics
    let history: [MetricPoint]

    var body: some View {
        GlassCard(height: 246) {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader(
                    icon: "square.stack.3d.up",
                    title: "GPU",
                    trailing: metrics.isAvailable ? "\(percent(metrics.device))%" : "暂不可用"
                )
                Text("Apple M5 · 8 核")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                MetricChart(points: history, style: .gpu)
                VStack(spacing: 5) {
                    LegendValue(color: .metricBlue, title: "利用率", value: metrics.device)
                    LegendValue(color: .metricRed, title: "渲染", value: metrics.renderer)
                    LegendValue(color: .metricTeal, title: "Tiler", value: metrics.tiler)
                }
                .opacity(metrics.isAvailable ? 1 : 0.45)
            }
        }
    }
}

private struct LegendValue: View {
    let color: Color
    let title: String
    let value: Double

    var body: some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 2.5)
                .fill(color)
                .frame(width: 11, height: 11)
            Text(title)
                .font(.caption)
            Spacer()
            Text("\(percent(value))%")
                .font(.caption.monospacedDigit())
        }
    }
}

func percent(_ value: Double) -> Int {
    Int(min(100, max(0, value)).rounded())
}
