import SwiftUI

struct DashboardView: View {
    @ObservedObject var model: AppModel
    let battery: BatteryMonitor
    @State private var quotaSelection = QuotaSelection()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: DashboardLayout.gap) {
            DashboardHeader(
                metricsStore: model.metricsStore,
                airPods: model.airPods,
                battery: battery,
                openBattery: { navigate(.battery) },
                page: model.page,
                navigate: { navigate(model.page == .home ? .settings : .home) }
            )
            .frame(height: 36)

            Group {
                if model.page == .resources {
                    ResourceDetails(store: model.metricsStore) { navigate(.home) }
                } else if model.page == .battery {
                    BatteryDetails(battery: battery)
                        .background(PanelEscapeHandler { navigate(.home) })
                } else {
                    let selected = model.quotaItems.first { $0.id == quotaSelection.pinned }
                    let covered = model.page == .settings || selected != nil
                    dashboard
                        .disabled(covered)
                        .allowsHitTesting(!covered)
                        .accessibilityHidden(covered)
                        .opacity(covered ? 0 : 1)
                        .overlay(alignment: .topTrailing) {
                            if model.page == .settings {
                                settings
                            } else if let selected {
                                AIActivityPanel(item: selected, items: model.quotaItems,
                                                select: { quotaSelection.toggle($0) },
                                                dismiss: { quotaSelection.dismiss() })
                                    .background(PanelEscapeHandler { quotaSelection.dismiss() })
                                    .transition(.opacity)
                            }
                        }
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: selected != nil)
                }
            }
            .frame(height: DashboardLayout.bodyHeight)
        }
        .padding(16)
        .frame(width: 700)
        .background { EdisonGlass(corner: 26) }
        .modifier(QuotaPreviewOverlay())
        .environment(\.colorScheme, reduceTransparency ? scheme : .dark)
        .onAppear { model.panelDidAppear() }
        .onDisappear {
            quotaSelection.dismiss()
            model.panelDidDisappear()
        }
    }

    private func navigate(_ page: DashboardPage) {
        quotaSelection.dismiss()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { model.page = page }
    }

    private var settings: some View {
        ZStack(alignment: .topTrailing) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { navigate(.home) }
                .accessibilityHidden(true)

            HStack(alignment: .top, spacing: DashboardLayout.gap) {
                DesktopWidgetSettings().settingsSurface()
                SettingsView(model: model).settingsSurface()
            }
                .transition(.scale(scale: 0.96, anchor: .topTrailing).combined(with: .opacity))
                .background(PanelEscapeHandler { navigate(.home) })
        }
    }

    private var dashboard: some View {
        VStack(spacing: DashboardLayout.gap) {
            ResourceSummaryCard(store: model.metricsStore) { navigate(.resources) }
                .frame(height: DashboardLayout.overviewHeight)
            HStack(spacing: DashboardLayout.gap) {
                PanelCard {
                    VStack(spacing: 0) {
                        TodoCard(
                            snapshot: model.todos, isWorking: model.isWorkingOnTodos,
                            requestAccess: model.requestTodoAccess, add: model.addTodo,
                            complete: model.completeTodo
                        )
                        PanelRule()
                        StretchRow(clock: model.sedentaryClock, record: model.recordStretch)
                    }
                    .padding(.horizontal, 18)
                }
                PanelCard {
                    VStack(spacing: 0) {
                        AIQuotaCard(
                            items: model.quotaItems,
                            detecting: model.isRefreshingCodex || model.isRefreshingGemini,
                            refreshAITools: model.refreshAITools,
                            selection: $quotaSelection
                        )
                        PanelRule()
                        YouTuQuotaCard(snapshot: model.youTuQuota, isRefreshing: model.isRefreshingYouTu,
                                       refresh: model.refreshYouTu)
                    }
                    .padding(.horizontal, 18)
                }
            }
            .frame(height: DashboardLayout.utilitiesHeight)
        }
    }
}

// Give a detail page first chance to handle Escape before the panel dismisses.
struct PanelEscapeHandler: NSViewRepresentable {
    let goBack: () -> Void

    final class Anchor: NSView {
        var monitor: Any?
    }

    func makeNSView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak anchor] event in
            guard event.keyCode == 53, let window = anchor?.window,
                  window.isVisible, event.window === window else { return event }
            goBack()
            return nil
        }
        return anchor
    }

    func updateNSView(_ view: Anchor, context: Context) {}

    static func dismantleNSView(_ view: Anchor, coordinator: ()) {
        if let monitor = view.monitor { NSEvent.removeMonitor(monitor) }
    }
}

private struct DashboardHeader: View {
    @ObservedObject var metricsStore: MetricsStore
    let airPods: AirPodsSnapshot
    let battery: BatteryMonitor
    let openBattery: () -> Void
    let page: DashboardPage
    let navigate: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var title: String {
        switch page {
        case .home, .settings: "edison"
        case .resources: "系统资源"
        case .battery: "电池与电源"
        }
    }

    private var navigationTitle: String {
        switch page {
        case .home: "设置"
        case .settings: "关闭设置"
        case .resources, .battery: "返回状态总览"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 9) {
                EdisonMarkView(useWhite: colorScheme == .dark)
                    .frame(width: 29, height: 27)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: page == .resources || page == .battery ? 18 : 22, weight: .bold, design: .rounded))
                    .tracking(-0.5)
            }
            .fixedSize()
            .help("已运行 \(uptimeText(metricsStore.uptime))")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    Divider().frame(height: 15)
                    Text("已运行 \(uptimeText(metricsStore.uptime))")
                        .foregroundStyle(Color.panelSecondary)
                        .monospacedDigit()
                }.fixedSize()
                Label(uptimeText(metricsStore.uptime), systemImage: "clock")
                    .labelStyle(.titleAndIcon)
                    .monospacedDigit()
                    .foregroundStyle(Color.panelSecondary)
                    .fixedSize()
                Color.clear.frame(width: 0, height: 1)
            }
            Spacer(minLength: 0)
            if airPods.hasBatteryReport {
                AirPodsBatteryStrip(snapshot: airPods)
                Divider().frame(height: 15)
            }
            HeaderTemperatureView(metrics: metricsStore.temperature)
            if page == .home || page == .settings {
                BatteryShortcut(battery: battery, open: openBattery)
                    .disabled(page == .settings)
            }
            PanelIconButton(name: navigationTitle, size: 32, filled: true, action: navigate) {
                Image(systemName: page == .resources || page == .battery ? "chevron.backward" :
                        (page == .settings ? "xmark" : "gearshape"))
            }
        }
        .lineLimit(1)
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 5)
    }
}

struct HeaderTemperatureView: View {
    let metrics: TemperatureMetrics

    var body: some View {
        let hot = metrics.status == .serious || metrics.status == .critical
        HStack(spacing: 4) {
            Image(systemName: "thermometer.medium")
                .foregroundStyle(hot ? Color.red : Color.panelSecondary)
            Text(metrics.celsius.map { "\($0.formatted(.number.precision(.fractionLength(1)))) °C" }
                 ?? metrics.status.rawValue)
                .monospacedDigit()
        }
        .fixedSize()
        .help("芯片温度 · 系统热状态：\(metrics.status.rawValue)")
    }
}

struct StretchRow: View {
    let clock: SedentaryClock
    let record: () -> Void
    var height: CGFloat = 55
    @State private var hovering = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            let elapsed = clock.isPaused ? 0 : max(0, context.date.timeIntervalSince(clock.startedAt))
            HStack(spacing: 9) {
                Image(systemName: "figure.seated.side")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.panelSecondary)
                    .accessibilityHidden(true)
                Text("久坐").foregroundStyle(Color.panelSecondary)
                Text(clock.isPaused ? "已暂停" : uptimeText(elapsed))
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .lineLimit(1)
                Spacer(minLength: 2)
                Button(action: record) {
                    Label("拉伸", systemImage: "figure.cooldown")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.edisonBlue)
                        .padding(.horizontal, 12)
                        .frame(height: 29)
                        .background(Color.edisonBlue.opacity(hovering ? 0.20 : 0.11), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .help("已拉伸，重置久坐时间")
            }
            .font(.system(size: 13))
        }
        .frame(height: height)
    }
}

private extension View {
    func settingsSurface() -> some View {
        ScrollView {
            self.frame(minHeight: DashboardLayout.bodyHeight - 36, alignment: .top)
        }
        .scrollBounceBehavior(.basedOnSize)
        .padding(18)
        .frame(width: 328, height: DashboardLayout.bodyHeight)
        .modifier(PanelSectionBackground(corner: DashboardLayout.corner))
    }
}

private struct SettingsView: View {
    @EnvironmentObject private var displays: DisplayController
    @AppStorage("showBatteryInMenuBar") private var showBattery = true
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("常规设置", systemImage: "gearshape")
                .font(.system(size: 15, weight: .semibold))
                .frame(minHeight: 22)
            PanelRule()
            displaySettings
            PanelRule()
            SidebarSettings()
            PanelRule()
            Toggle(isOn: $showBattery) {
                Label("菜单栏显示电量", systemImage: "battery.75percent")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .help("关闭后恢复 edison 图标，仍可在首页查看电池")

            Toggle(isOn: Binding(
                get: { model.launchAtLoginEnabled },
                set: model.setLaunchAtLogin
            )) {
                Label("登录后自动启动", systemImage: "power")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            if let message = model.launchAtLoginMessage {
                Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(2).help(message)
            }
            Spacer(minLength: 0)
            PanelRule()
            Button(role: .destructive, action: model.terminateApplication) {
                Label("退出 edison", systemImage: "rectangle.portrait.and.arrow.right")
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .font(.system(size: 13, weight: .medium))
        .controlSize(.small)
        .onAppear { displays.refresh() }
    }

    private var displaySettings: some View {
        let screens = displays.screens
        let active = Set(screens.filter(\.online).map(\.id))
        let rows = VStack(spacing: 0) {
            ForEach(screens.sorted { !$0.builtIn && $1.builtIn }) { screen in
                Toggle(isOn: Binding(get: { screen.online }, set: { on in
                    let next = on ? active.union([screen.id]) : active.subtracting([screen.id])
                    Task { await displays.select(next) }
                })) {
                    HStack(spacing: 8) {
                        Image(systemName: screen.builtIn ? "laptopcomputer" : "display")
                            .frame(width: 19)
                        Text(screen.name).lineLimit(1)
                        if screen.id == displays.mainDisplayID {
                            Text("主屏")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.primary.opacity(0.06), in: Capsule())
                        }
                        Spacer(minLength: 4)
                    }
                }
                .toggleStyle(.switch)
                .accessibilityLabel(screen.id == displays.mainDisplayID ? screen.name + "，主屏" : screen.name)
                .disabled(active == [screen.id])
                .frame(height: 36)
                .contextMenu {
                    Button("仅用此屏") { Task { await displays.select([screen.id]) } }
                        .disabled(active == [screen.id])
                }
            }
        }
        return VStack(alignment: .leading, spacing: 5) {
            Text("显示器")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.panelSecondary)
            if screens.count > 2 {
                ScrollView { rows }.frame(height: 76)
            } else {
                rows
            }
            if let message = displays.message {
                Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(3).help(message)
            } else if !displays.available || screens.isEmpty {
                Text("暂无可控制的显示器").font(.caption).foregroundStyle(.secondary)
            }
        }
        .disabled(!displays.available || displays.switching)
    }

}

func uptimeText(_ interval: TimeInterval) -> String {
    let totalMinutes = max(0, Int(interval / 60))
    let days = totalMinutes / (24 * 60)
    let hours = (totalMinutes / 60) % 24
    let minutes = totalMinutes % 60
    if days > 0 { return "\(days) 天 \(hours) 小时" }
    if hours > 0 { return "\(hours) 小时 \(minutes) 分钟" }
    return "\(minutes) 分钟"
}
