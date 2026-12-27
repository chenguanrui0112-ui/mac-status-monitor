import SwiftUI

struct SidebarView: View {
    @ObservedObject var model: AppModel
    let battery: BatteryMonitor
    @ObservedObject var controller: SidebarController
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(spacing: 10) {
            header
            GeometryReader { proxy in
                let compact = proxy.size.height < 594
                ScrollView {
                    VStack(spacing: 10) {
                        SidebarMetrics(store: model.metricsStore, airPods: model.airPods, compact: compact)
                            .sidebarSection(.resources, widgets: controller.widgets)
                        CompactQuotas(model: model)
                            .sidebarSection(.quota, widgets: controller.widgets)
                        VStack(spacing: 0) {
                            TodoCard(snapshot: model.todos, isWorking: model.isWorkingOnTodos,
                                     requestAccess: model.requestTodoAccess, add: model.addTodo,
                                     complete: model.completeTodo, editingChanged: controller.setEditing)
                                .frame(minHeight: compact ? 116 : 150, maxHeight: .infinity)
                            PanelRule()
                            StretchRow(clock: model.sedentaryClock, record: model.recordStretch)
                        }
                        .sidebarSection(.todos, widgets: controller.widgets)
                    }
                    .frame(height: max(508, proxy.size.height), alignment: .top)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
                .clipShape(.rect(cornerRadius: 20))
            }
        }
        .padding(12)
        .background { EdisonGlass(corner: 30) }
        .environment(\.colorScheme, reduceTransparency ? scheme : .dark)
    }

    private var header: some View {
        HStack(spacing: 6) {
            EdisonMarkView(useWhite: !reduceTransparency || scheme == .dark)
                .frame(width: 25, height: 25)
                .accessibilityHidden(true)
            Text("edison").font(.system(size: 21, weight: .bold, design: .rounded)).tracking(-0.5)
            Spacer(minLength: 0)
            SidebarPower(battery: battery)
                .contextMenu { DesktopWidgetMenuButton(widgets: controller.widgets, kind: .power) }
            Spacer(minLength: 0)
            PanelIconButton(name: controller.pinned ? "取消固定" : "固定侧边栏", size: 30,
                            filled: controller.pinned, action: controller.togglePin) {
                Image(systemName: controller.pinned ? "pin.fill" : "pin")
                    .foregroundStyle(controller.pinned ? Color.edisonBlue : .primary)
            }
            PanelIconButton(name: "收起侧边栏", size: 30, filled: true, action: { controller.hide() }) {
                Image(systemName: "xmark")
            }
        }
        .lineLimit(1)
        .frame(height: 38)
        .padding(.leading, 7)
        .padding(.trailing, 3)
    }
}

private extension View {
    func sidebarSection(_ kind: DesktopWidgetKind, widgets: DesktopWidgetController) -> some View {
        padding(.horizontal, 15)
            .frame(maxWidth: .infinity)
            .modifier(PanelSectionBackground(corner: 19))
            .contextMenu { DesktopWidgetMenuButton(widgets: widgets, kind: kind) }
    }
}

private struct SidebarPower: View {
    @ObservedObject var battery: BatteryMonitor

    var body: some View {
        if let reading = battery.smoothedReading {
            HStack(spacing: 5) {
                Image(nsImage: BatteryMenuIcon.image(for: reading, showPercentage: false))
                    .renderingMode(.template).resizable().frame(width: 23, height: 15)
                    .foregroundStyle(reading.accent)
                Text("\(reading.socPercent)%")
                if let watts = reading.consumptionWatts {
                    Divider().frame(height: 12)
                    Text("\(powerNumber(watts)) W").foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .minimumScaleFactor(0.85)
            .help(reading.powerSummary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(reading.powerSummary)
        }
    }
}

private struct SidebarMetrics: View {
    @ObservedObject var store: MetricsStore
    let airPods: AirPodsSnapshot
    let compact: Bool

    var body: some View {
        VStack(spacing: 5) {
            HStack {
                Image(systemName: "waveform.path.ecg").foregroundStyle(Color.edisonBlue)
                Text("系统资源")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                HeaderTemperatureView(metrics: store.temperature)
                    .font(.system(size: 12, weight: .medium))
            }
            .padding(.bottom, 3)
            row(.cpu, store.cpuHistory, store.cpuHistory.isEmpty ? nil : store.cpu.total)
            row(.gpu, store.gpuHistory, store.gpu.isAvailable ? store.gpu.device : nil)
            row(.memory, store.state.memoryHistory, store.state.memory?.usedPercent)
            PanelRule().padding(.vertical, 4)
            HStack(spacing: 4) {
                if airPods.hasBatteryReport { AirPodsBatteryStrip(snapshot: airPods) }
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    Text("已运行 \(uptimeText(store.uptime))").fixedSize()
                    Label(uptimeText(store.uptime), systemImage: "clock").fixedSize()
                    Image(systemName: "clock").help("已运行 \(uptimeText(store.uptime))")
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            }
            .frame(height: 18)
        }
        .padding(.vertical, compact ? 10 : 14)
    }

    private func row(_ style: MetricChartStyle, _ points: [MetricPoint], _ value: Double?) -> some View {
        HStack(spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: style.symbol).frame(width: 18)
                    .foregroundStyle(style.color(onPanel: true))
                Text(style.title)
            }
            .font(.system(size: 13, weight: .semibold))
            .frame(width: 62, alignment: .leading)
            if value != nil {
                MetricChart(points: points, style: style, onPanel: true)
            } else {
                Text("暂不可用").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
            Text(value.map { "\(percent($0))%" } ?? "—")
                .font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit())
                .frame(width: 61, alignment: .trailing)
        }
        .frame(height: compact ? 24 : 35)
        .accessibilityElement(children: .combine)
    }
}

struct CompactQuotas: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 9) {
            let items = model.quotaItems
            if items.isEmpty {
                HStack {
                    Text(model.isRefreshingCodex || model.isRefreshingGemini ? "正在读取 AI 额度…" : "未检测到 AI 工具")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("重新检测", action: model.refreshAITools).controlSize(.small)
                }.frame(height: 35)
            } else {
                TimelineView(.everyMinute) { context in
                    VStack(spacing: 10) {
                        ForEach(items) { item in
                            SidebarAIQuota(item: item, now: context.date)
                        }
                    }
                }
            }
            PanelRule()
            traffic
        }
        .padding(.vertical, 13)
        .font(.system(size: 13, weight: .medium))
        .lineLimit(1)
    }

    private var traffic: some View {
        let snapshot = model.youTuQuota
        return HStack(spacing: 8) {
            Image(systemName: "bolt.fill").foregroundStyle(Color.edisonViolet).frame(width: 21)
            Text("YouTu").fontWeight(.semibold)
            Spacer(minLength: 2)
            if let remaining = snapshot.remainingBytes {
                if snapshot.message != nil {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.quotaAmber).help("上次数据")
                }
                Text("剩余 \(quotaText(remaining))")
                    .monospacedDigit()
                    .help(snapshot.totalBytes.map { "总流量 \(quotaText($0))" } ?? "")
            } else {
                Text(model.isRefreshingYouTu ? "正在读取…" : "暂不可用").foregroundStyle(.secondary)
                    .help(snapshot.message ?? "")
            }
            PanelIconButton(name: "联网刷新 YouTu 额度", action: model.refreshYouTu) {
                if model.isRefreshingYouTu { ProgressView().controlSize(.mini) }
                else { Image(systemName: "arrow.clockwise").foregroundStyle(Color.panelSecondary) }
            }
            .disabled(model.isRefreshingYouTu)
        }
    }
}

private struct SidebarAIQuota: View {
    let item: AIQuotaItem
    let now: Date
    @State private var selectedID: String?

    var body: some View {
        let windows = item.snapshot.windows
        let window = windows.first { $0.id == selectedID } ?? item.snapshot.summaryWindow
        HStack(spacing: 8) {
            QuotaMark(tool: item.id).frame(width: 21)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Text(item.id.name).fontWeight(.semibold)
                    if item.snapshot.message != nil && window != nil {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color.quotaAmber).help("上次数据")
                    }
                    if let window {
                        Button {
                            guard let index = windows.firstIndex(where: { $0.id == window.id }) else { return }
                            selectedID = windows[(index + 1) % windows.count].id
                        } label: {
                            HStack(spacing: 3) {
                                Text(window.detailTitle)
                                if windows.count > 1 { Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)) }
                            }
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 6).frame(height: 19)
                            .background(.primary.opacity(0.06), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(windows.count < 2)
                        .help(windows.count > 1 ? "点按切换额度周期" : window.detailTitle)
                    }
                    Spacer(minLength: 2)
                    Text(window.map { "剩余 \($0.remaining)%" } ?? (item.refreshing ? "读取中…" : "暂不可用"))
                        .monospacedDigit().fixedSize()
                        .foregroundStyle(window?.remainingPercent == 0 ? Color.quotaCoral : .primary)
                }
                if let window {
                    GeometryReader { bar in
                        Capsule().fill(window.signal.opacity(0.15))
                            .overlay(alignment: .leading) {
                                Capsule().fill(window.signal)
                                    .frame(width: bar.size.width * window.remainingPercent / 100)
                            }
                    }
                    .frame(height: 5)
                    .accessibilityHidden(true)
                }
            }
            .help(window?.resetsAt.map { quotaResetCountdown($0, at: now, compact: false) }
                  ?? item.snapshot.message ?? "重置时间未知")
            QuotaRefreshButton(item: item)
        }
        .frame(height: 38)
    }
}
