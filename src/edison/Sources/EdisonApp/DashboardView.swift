import SwiftUI

struct DashboardView: View {
    @ObservedObject var model: AppModel

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        VStack(spacing: 14) {
            header

            if model.showsSettings {
                SettingsView(model: model)
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
            } else {
                dashboard
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
            }
        }
        .padding(18)
        .frame(width: 700)
        .background {
            LinearGradient(
                colors: [
                    Color.indigo.opacity(0.12),
                    Color.pink.opacity(0.08),
                    Color.cyan.opacity(0.10)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        }
        .onAppear { model.panelDidAppear() }
        .onDisappear { model.panelDidDisappear() }
    }

    private var header: some View {
        DashboardHeader(
            metricsStore: model.metricsStore,
            showsSettings: model.showsSettings,
            toggleSettings: {
                withAnimation(.easeOut(duration: 0.16)) {
                    model.showsSettings.toggle()
                }
            }
        )
    }

    private var dashboard: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(spacing: 14) {
                LazyVGrid(columns: columns, spacing: 14) {
                    CPUCardContainer(store: model.metricsStore)
                    GPUCardContainer(store: model.metricsStore)
                    TodoCard(
                        snapshot: model.todos,
                        isWorking: model.isWorkingOnTodos,
                        requestAccess: model.requestTodoAccess,
                        add: model.addTodo,
                        complete: model.completeTodo
                    )
                    AirPodsCard(snapshot: model.airPods)
                }
                LazyVGrid(columns: columns, spacing: 14) {
                    CodexCard(
                        snapshot: model.codexQuota,
                        isRefreshing: model.isRefreshingCodex,
                        refresh: model.refreshCodex
                    )
                    YouTuQuotaCard(
                        snapshot: model.youTuQuota,
                        isRefreshing: model.isRefreshingYouTu,
                        refresh: model.refreshYouTu,
                        height: CodexCard.height(for: model.codexQuota.windows.count)
                    )
                }
            }
        }
    }
}

private struct DashboardHeader: View {
    @ObservedObject var metricsStore: MetricsStore
    let showsSettings: Bool
    let toggleSettings: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                EdisonMarkView(useWhite: colorScheme == .dark)
            }
            .frame(width: 30, height: 28)

            VStack(alignment: .leading, spacing: 1) {
                Text("edison")
                    .font(.title3.weight(.semibold))
                Text("已运行 \(uptimeText(metricsStore.uptime))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer()

            HeaderTemperatureView(metrics: metricsStore.temperature)

            Button(action: toggleSettings) {
                Image(systemName: showsSettings ? "chevron.backward" : "gearshape")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .help(showsSettings ? "返回状态" : "设置")
        }
        .padding(.horizontal, 4)
    }
}

private struct HeaderTemperatureView: View {
    let metrics: TemperatureMetrics

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "thermometer.medium")
            Text(valueText)
                .monospacedDigit()
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 11)
        .frame(height: 30)
        .glassEffect(.regular, in: Capsule())
        .help("芯片温度 · 系统热状态：\(metrics.status.rawValue)")
    }

    private var valueText: String {
        if let celsius = metrics.celsius {
            return "\(celsius.formatted(.number.precision(.fractionLength(1)))) °C"
        }
        return metrics.status.rawValue
    }
}

private struct SettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(spacing: 14) {
                GlassCard(height: 124) {
                    VStack(alignment: .leading, spacing: 12) {
                        CardHeader(icon: "gearshape", title: "设置")
                        Toggle(
                            "登录后自动启动",
                            isOn: Binding(
                                get: { model.launchAtLoginEnabled },
                                set: { model.setLaunchAtLogin($0) }
                            )
                        )
                        if let message = model.launchAtLoginMessage {
                            Text(message)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                GlassCard(height: 112) {
                    VStack(alignment: .leading, spacing: 12) {
                        CardHeader(icon: "sparkles", title: "Codex")
                        Button {
                            model.refreshCodex()
                        } label: {
                            Label("手动刷新剩余用量", systemImage: "arrow.clockwise")
                        }
                        .disabled(model.isRefreshingCodex)
                    }
                }

                GlassCard(height: 164) {
                    VStack(alignment: .leading, spacing: 10) {
                        CardHeader(icon: "info.circle", title: "关于 edison")
                        Text("专为这台 Mac 打造的低功耗状态面板。数据默认只在本机处理。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(AppVersion.current.displayText)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                        Spacer()
                        Button("退出 edison", role: .destructive) {
                            model.terminateApplication()
                        }
                    }
                }
            }
        }
        .frame(height: 428, alignment: .top)
    }
}

private func uptimeText(_ interval: TimeInterval) -> String {
    let totalMinutes = max(0, Int(interval / 60))
    let days = totalMinutes / (24 * 60)
    let hours = (totalMinutes / 60) % 24
    let minutes = totalMinutes % 60
    if days > 0 { return "\(days) 天 \(hours) 小时" }
    if hours > 0 { return "\(hours) 小时 \(minutes) 分钟" }
    return "\(minutes) 分钟"
}
