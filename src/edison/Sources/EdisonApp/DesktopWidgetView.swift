import SwiftUI

struct DesktopWidgetView: View {
    private static let corner: CGFloat = 28
    let kind: DesktopWidgetKind
    @ObservedObject var model: AppModel
    let battery: BatteryMonitor
    @ObservedObject var controller: DesktopWidgetController
    @State private var hovering = false
    @State private var choosingLocation = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let dimmed = controller.dimmed
        Group {
            switch kind {
            case .resources:
                DesktopResources(store: model.metricsStore)
            case .power:
                DesktopPower(battery: battery, airPods: model.airPods)
            case .quota:
                DesktopQuotaRings(model: model)
            case .weather:
                DesktopWeather(store: controller.weather, choosingLocation: $choosingLocation)
            case .usage:
                DesktopScreenTime(store: controller.usage)
            case .todos:
                VStack(spacing: 0) {
                    TodoCard(snapshot: model.todos, isWorking: model.isWorkingOnTodos,
                             requestAccess: model.requestTodoAccess, add: model.addTodo, complete: model.completeTodo,
                             rowHeight: 22)
                    PanelRule()
                    StretchRow(clock: model.sedentaryClock, record: model.recordStretch, height: 39)
                }
            }
        }
        .padding(.horizontal, kind == .quota ? 10.5 : 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Tint just the content. Keeping glass outside the compositing group
        // lets the wallpaper retain its color, even in monochrome mode.
        .compositingGroup()
        .grayscale(dimmed ? 1 : 0)
        .brightness(dimmed ? 0.14 : 0)
        .opacity(dimmed && contrast != .increased ? 0.66 : 1)
        .shadow(color: .black.opacity(reduceTransparency ? 0 : 0.18), radius: 1.2, y: 0.5)
        .background { EdisonGlass(corner: Self.corner, dimming: dimmed ? 1 : 0) }
        .overlay(alignment: .top) {
            if hovering && !controller.preferences.locked {
                Capsule().fill(.secondary.opacity(0.45)).frame(width: 36, height: 4)
                    .padding(.top, 6).allowsHitTesting(false)
            }
        }
        // The wallpaper stays behind dark glass in both states, including in Light Mode.
        .environment(\.colorScheme, dimmed || !reduceTransparency ? .dark : scheme)
        .animation(.easeInOut(duration: reduceMotion ? 0.15 : 0.30), value: dimmed)
        .contentShape(.rect(cornerRadius: Self.corner))
        .onHover { hovering = $0 }
        .contextMenu {
            if kind == .weather {
                Button("更换地点…", systemImage: "mappin.and.ellipse") { choosingLocation = true }
                Button("刷新天气", systemImage: "arrow.clockwise", action: controller.weather.refresh)
                Divider()
            } else if kind == .usage {
                Button("刷新使用时间", systemImage: "arrow.clockwise", action: controller.usage.refresh)
                Button("打开系统屏幕使用时间", systemImage: "hourglass", action: ScreenTimeStore.openScreenTime)
                Divider()
            } else if kind == .quota {
                Button("重新检测并刷新 AI 额度", systemImage: "arrow.clockwise", action: model.refreshAITools)
                    .disabled(model.isRefreshingCodex || model.isRefreshingGemini)
                Button("刷新 YouTu 流量", systemImage: "bolt.fill", action: model.refreshYouTu)
                    .disabled(model.isRefreshingYouTu)
                Divider()
            }
            Menu("添加小组件") {
                ForEach(DesktopWidgetKind.allCases) { choice in
                    Button(choice.title, systemImage: choice.symbol) { controller.setDisplayed(choice, true) }
                        .disabled(controller.preferences.displayed.contains(choice))
                }
            }
            .disabled(controller.preferences.displayed.count == DesktopWidgetKind.allCases.count)
            Menu("组件外观") {
                Picker("组件外观", selection: Binding(get: { controller.appearance }, set: controller.setAppearance)) {
                    ForEach(DesktopWidgetAppearance.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
                }
                .pickerStyle(.inline)
            }
            Button(controller.preferences.locked ? "解锁所有位置" : "锁定所有位置",
                   systemImage: controller.preferences.locked ? "lock.open" : "lock") {
                controller.setLocked(!controller.preferences.locked)
            }
            Button("对齐系统组件", systemImage: "square.grid.2x2", action: controller.resetPositions)
                .disabled(controller.preferences.locked)
            Divider()
            Button("从桌面移除", systemImage: "minus.circle") { controller.setDisplayed(kind, false) }
        }
    }
}

private struct DesktopResources: View {
    @ObservedObject var store: MetricsStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 11) {
            HStack(spacing: 7) {
                EdisonMarkView(useWhite: scheme == .dark).frame(width: 20, height: 20)
                    .accessibilityHidden(true)
                Text("edison").font(.system(size: 17, weight: .bold, design: .rounded))
                Spacer(minLength: 4)
                Image(systemName: "clock").foregroundStyle(Color.panelSecondary)
                Text(uptimeText(store.uptime)).foregroundStyle(Color.panelSecondary)
                    .help("已运行 \(uptimeText(store.uptime))")
                    .lineLimit(1).minimumScaleFactor(0.8)
                Divider().frame(height: 13)
                HeaderTemperatureView(metrics: store.temperature)
            }
            .font(.system(size: 12, weight: .medium).monospacedDigit())
            HStack(spacing: 10) {
                plot(.cpu, store.cpuHistory, store.cpuHistory.isEmpty ? nil : store.cpu.total)
                plot(.gpu, store.gpuHistory, store.gpu.isAvailable ? store.gpu.device : nil)
                plot(.memory, store.state.memoryHistory, store.state.memory?.usedPercent)
            }
        }
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private func plot(_ style: MetricChartStyle, _ points: [MetricPoint], _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: style.symbol).foregroundStyle(style.color(onPanel: true))
                Text(style.title)
            }
            .font(.system(size: 13, weight: .semibold))
            .padding(.leading, 3)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(value.map { "\(percent($0))" } ?? "—")
                    .font(.system(size: 31, weight: .semibold, design: .rounded).monospacedDigit())
                if value != nil {
                    Text("%").font(.system(size: 16, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.panelSecondary)
                }
            }
            .lineLimit(1)
            .padding(.leading, 2)
            if value != nil {
                MetricChart(points: points, style: style, onPanel: true)
            } else {
                Text("暂不可用").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct DesktopPower: View {
    @ObservedObject var battery: BatteryMonitor
    let airPods: AirPodsSnapshot

    var body: some View {
        VStack(spacing: 10) {
            if let reading = battery.smoothedReading {
                HStack(spacing: 19) {
                    ZStack {
                        Circle().stroke(reading.accent.opacity(0.18), lineWidth: 7)
                        Circle().trim(from: 0, to: Double(reading.socPercent) / 100)
                            .stroke(reading.accent.gradient, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        VStack(spacing: 1) {
                            Image(systemName: reading.isCharging ? "bolt.fill" : "laptopcomputer")
                                .font(.system(size: 17, weight: .medium)).foregroundStyle(reading.accent)
                            Text("\(reading.socPercent)%")
                                .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                        }
                    }
                    .frame(width: 83, height: 83).padding(.leading, 5)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(reading.sourceLabel).font(.system(size: 14, weight: .semibold))
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(reading.consumptionWatts.map(powerNumber) ?? "—")
                                .font(.system(size: 30, weight: .semibold, design: .rounded).monospacedDigit())
                            Text("W").font(.system(size: 16, weight: .medium)).foregroundStyle(.secondary)
                        }.help("系统功耗")
                        Text(reading.estimate ?? reading.chargeDetail)
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.panelSecondary)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .accessibilityElement(children: .combine)
            } else {
                Label("暂时无法读取电池数据", systemImage: "battery.0percent")
                    .foregroundStyle(.secondary).frame(maxHeight: .infinity)
            }
            PanelRule()
            HStack(spacing: 6) {
                Text("AirPods").font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 2)
                if airPods.hasBatteryReport {
                    AirPodsBatteryStrip(snapshot: airPods)
                } else {
                    Text(airPods.isConnected ? "电量暂不可用" : "未连接")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.panelSecondary)
                }
            }
            .frame(height: 20)
        }
        .padding(.vertical, 14)
    }
}
