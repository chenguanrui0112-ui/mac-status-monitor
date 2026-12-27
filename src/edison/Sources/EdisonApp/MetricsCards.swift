import SwiftUI

struct ResourceSummaryCard: View {
    @ObservedObject var store: MetricsStore
    let open: () -> Void
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme

    private var accent: Color { scheme == .dark ? .white : .edisonBlue }

    var body: some View {
        PanelCard(instrument: true) {
            VStack(spacing: 2) {
                HStack(spacing: 9) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(accent)
                    Text("系统资源").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Button(action: open) {
                        HStack(spacing: 5) {
                            Text("详情").font(.system(size: 12, weight: .medium))
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                        }
                        .padding(.horizontal, 11)
                        .frame(height: 25)
                        .foregroundStyle(accent)
                        .background(accent.opacity(hovering ? 0.20 : 0.10), in: Capsule())
                        .frame(height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering = $0 }
                    .accessibilityLabel("查看系统资源详情")
                    .help("查看系统资源详情")
                }
                .padding(.leading, 21)
                .padding(.trailing, 16)
                HStack(spacing: 0) {
                    ResourcePlot(style: .cpu, points: store.cpuHistory,
                                 value: store.cpuHistory.isEmpty ? nil : store.cpu.total)
                    separator
                    ResourcePlot(style: .gpu, points: store.gpuHistory,
                                 value: store.gpu.isAvailable ? store.gpu.device : nil)
                    separator
                    ResourcePlot(style: .memory, points: store.state.memoryHistory,
                                 value: store.state.memory?.usedPercent)
                }
            }
            .padding(.top, 3)
            .padding(.bottom, 14)
            .foregroundStyle(scheme == .dark ? Color.white : Color.primary)
        }
    }

    private var separator: some View {
        Rectangle().fill((scheme == .dark ? Color.white : Color.panelSecondary).opacity(0.12))
            .frame(width: 1).padding(.vertical, 5)
    }
}

private struct ResourcePlot: View {
    let style: MetricChartStyle
    let points: [MetricPoint]
    let value: Double?
    var subtitle: String? = nil
    var instrument = true
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let onPanel = !instrument || scheme == .light
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Image(systemName: style.symbol)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(style.color(onPanel: onPanel))
                        Text(style.title)
                            .font(.system(size: 14, weight: .semibold))
                    }
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(onPanel ? Color.panelSecondary : Color.white.opacity(0.72))
                    }
                }
                Spacer(minLength: 2)
                if let value {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(percent(value))")
                            .font(.system(size: 32, weight: .semibold, design: .rounded).monospacedDigit())
                        Text("%").font(.system(size: 16, weight: .medium, design: .rounded)).opacity(0.75)
                    }
                } else {
                    Text("—").font(.title2)
                }
            }
            .padding(.horizontal, 4)
            if value == nil {
                Text("暂不可用")
                    .font(.caption).opacity(0.75)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                MetricChart(points: points, style: style, onPanel: onPanel)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }
}

struct ResourceDetails: View {
    @ObservedObject var store: MetricsStore
    let goBack: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: DashboardLayout.gap) {
            HStack(spacing: DashboardLayout.gap) {
                let cpu = store.cpu
                let gpu = store.gpu
                detailPlot(style: .cpu, points: store.cpuHistory, value: store.cpuHistory.isEmpty ? nil : cpu.total,
                           subtitle: "Apple M5 · 10 核") {
                    reading("用户", cpu.user)
                    reading("系统", cpu.system)
                    reading("闲置", cpu.idle)
                }
                detailPlot(style: .gpu, points: store.gpuHistory, value: gpu.isAvailable ? gpu.device : nil,
                           subtitle: "Apple M5 · 8 核") {
                    reading("利用率", gpu.device)
                    reading("渲染", gpu.renderer)
                    reading("Tiler", gpu.tiler)
                }
            }
            MemoryCard(store: store, goBack: goBack)
                .frame(height: 208)
        }
    }

    private func detailPlot(style: MetricChartStyle, points: [MetricPoint], value: Double?, subtitle: String,
                            @ViewBuilder readings: @escaping () -> some View) -> some View {
        PanelCard(instrument: true) {
            VStack(spacing: 12) {
                ResourcePlot(style: style, points: points, value: value, subtitle: subtitle)
                if value != nil {
                    HStack(spacing: 0) { readings() }
                        .padding(.horizontal, 18)
                }
            }
            .foregroundStyle(scheme == .dark ? Color.white : Color.primary)
            .padding(.vertical, 17)
        }
    }

    private func reading(_ label: String, _ value: Double) -> some View {
        HStack(spacing: 5) {
            Text(label).foregroundStyle(scheme == .dark ? Color.white.opacity(0.72) : Color.panelSecondary)
            Text("\(percent(value))%").fontWeight(.semibold).monospacedDigit()
        }
        .font(.system(size: 12))
        .fixedSize()
        .frame(maxWidth: .infinity)
    }
}

private struct MemoryCard: View {
    @ObservedObject var store: MetricsStore
    let goBack: () -> Void

    var body: some View {
        let memory = store.state.memory
        PanelCard {
            HStack(spacing: 0) {
                VStack(spacing: 10) {
                    ResourcePlot(style: .memory, points: store.state.memoryHistory, value: memory?.usedPercent,
                                 subtitle: memory.map { "\(capacity($0.total)) 统一内存" }, instrument: false)
                    if let memory {
                        HStack {
                            Text("已用 \(capacity(memory.used))")
                            Spacer()
                            Text("可用 \(capacity(memory.total - memory.used))")
                        }
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(Color.panelSecondary)
                        .padding(.horizontal, 20)
                    }
                }
                Divider()
                AppMemoryList(goBack: goBack)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(.vertical, 18)
        }
    }
}

private struct AppMemoryList: View {
    private enum Action: Equatable {
        case browsing
        case confirming(AppMemoryUsage)
        case quitting(AppMemoryUsage)
        case failed(String)
    }

    let goBack: () -> Void
    @State private var apps: [AppMemoryUsage]?
    @State private var action = Action.browsing

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text("App 内存占用").font(.system(size: 14, weight: .semibold))
                if let apps {
                    Text("\(apps.count)")
                        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Color.panelSecondary)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 20, minHeight: 20)
                        .background(.primary.opacity(0.065), in: Capsule())
                        .accessibilityLabel("\(apps.count) 个运行中的 App")
                }
            }
            .frame(height: 20)
            if let apps, !apps.isEmpty {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(apps) { app in
                            row(app)
                        }
                    }
                    .padding(.trailing, 12)
                }
                .scrollBounceBehavior(.basedOnSize)
                .opacity(action == .browsing ? 1 : 0)
                .allowsHitTesting(action == .browsing)
                .accessibilityHidden(action != .browsing)
                .overlay { prompt.padding(.trailing, 12) }
            } else {
                Text(apps == nil ? "正在读取…" : "暂无可读取的 App 用量")
                    .foregroundStyle(Color.panelSecondary)
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 6)
        .background(PanelEscapeHandler {
            switch action {
            case .confirming, .failed: action = .browsing
            case .browsing, .quitting: goBack()
            }
        })
        .task(id: action) {
            switch action {
            case .browsing:
                while !Task.isCancelled {
                    let readings = await AppMemoryUsage.snapshot()
                    guard !Task.isCancelled else { return }
                    apps = readings
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                }
            case .quitting(let app):
                // AppKit acknowledges the request before the process has necessarily exited.
                for _ in 0..<20 {
                    if app.instances.allSatisfy(\.isTerminated) { break }
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                }
                guard !Task.isCancelled else { return }
                action = app.instances.allSatisfy(\.isTerminated) ? .browsing : .failed(app.name)
            case .confirming, .failed: break
            }
        }
    }

    private func row(_ app: AppMemoryUsage) -> some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.id))
                .resizable().scaledToFit().frame(width: 20, height: 20)
                .accessibilityHidden(true)
            Text(app.name).lineLimit(1).truncationMode(.middle).help(app.name)
            Spacer(minLength: 2)
            Text(app.bytes > 0 ? capacity(app.bytes) : "—")
                .fontWeight(.medium).monospacedDigit().fixedSize()
            if app.canForceQuit {
                PanelIconButton(name: "强制退出「\(app.name)」", size: 24, action: {
                    action = .confirming(app)
                }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.panelSecondary)
                }
            } else {
                Image(systemName: "lock").foregroundStyle(Color.panelSecondary)
                    .frame(width: 24, height: 24)
                    .accessibilityLabel("当前应用").help("请在设置中退出 edison")
            }
        }
        .font(.system(size: 13))
        .frame(height: 29)
    }

    @ViewBuilder private var prompt: some View {
        switch action {
        case .browsing:
            EmptyView()
        case .confirming(let app):
            VStack(spacing: 9) {
                Text("强制退出「\(app.name)」？")
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2).multilineTextAlignment(.center).help(app.id)
                Text(app.instances.count > 1
                     ? "将退出这 \(app.instances.count) 个实例，未保存的更改可能会丢失。"
                     : "未保存的更改可能会丢失。")
                    .font(.system(size: 12)).foregroundStyle(Color.panelSecondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button("取消") { action = .browsing }
                        .buttonStyle(.bordered)
                    Button("强制退出", role: .destructive) {
                        action = app.requestForceQuit() ? .quitting(app) : .failed(app.name)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }
                .padding(.top, 4)
            }
        case .quitting(let app):
            HStack {
                ProgressView().controlSize(.small)
                Text("正在退出「\(app.name)」…").lineLimit(2)
            }
        case .failed(let name):
            VStack(spacing: 12) {
                Text("未能确认「\(name)」已退出。")
                    .lineLimit(2).multilineTextAlignment(.center)
                Button("刷新列表") { action = .browsing }
            }
        }
    }
}

private func capacity(_ bytes: UInt64) -> String {
    let mib = Double(bytes) / 1_048_576
    if mib < 1024 { return "\(mib.formatted(.number.precision(.fractionLength(0)))) MB" }
    return "\((mib / 1024).formatted(.number.precision(.fractionLength(0...1)))) GB"
}

func percent(_ value: Double) -> Int {
    Int(min(100, max(0, value)).rounded())
}
