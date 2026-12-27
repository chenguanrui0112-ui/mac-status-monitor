import SwiftUI

struct AIActivitySource: Sendable {
    let read: @Sendable (AIQuotaTool) async -> AIActivity?
}

// Standalone Command Line Tools may ship SwiftUI without its macro plugin.
private struct AIActivitySourceKey: EnvironmentKey {
    static let defaultValue = AIActivitySource { await AIActivity.read($0) }
}

extension EnvironmentValues {
    var aiActivitySource: AIActivitySource {
        get { self[AIActivitySourceKey.self] }
        set { self[AIActivitySourceKey.self] = newValue }
    }
}

/// Account statistics and machine-local history are loaded only on click. The
/// small in-memory cache lives as long as this detail view, not the app.
struct AIActivityPanel: View {
    let item: AIQuotaItem
    let items: [AIQuotaItem]
    let select: (AIQuotaTool) -> Void
    let dismiss: () -> Void
    @Environment(\.aiActivitySource) private var source
    @State private var readings: [AIQuotaTool: AIActivity] = [:]
    @State private var failed: Set<AIQuotaTool> = []
    @State private var loading: AIQuotaTool?
    @State private var revisions: [AIQuotaTool: Int] = [:]
    @State private var completed: [AIQuotaTool: Int] = [:]
    @State private var range = 30

    private var tool: AIQuotaTool { item.id }

    var body: some View {
        PanelCard {
            VStack(spacing: 12) {
                header
                quotas
                PanelRule()
                Group {
                    if let activity = readings[tool] {
                        TokenHistory(activity: activity, tool: tool, range: $range,
                                     stale: failed.contains(tool))
                            .id(tool)
                    } else if failed.contains(tool) {
                        VStack(spacing: 9) {
                            Text(tool == .codex ? "暂时无法读取账号用量" : "未找到本机 Gemini 用量记录")
                                .font(.system(size: 14, weight: .semibold))
                            Text(tool == .codex ? "当前客户端可能不支持用量统计，或账号数据还未同步。"
                                 : "这里仅统计本机 Antigravity CLI 中可读取的 Gemini 模型调用。")
                                .foregroundStyle(Color.panelSecondary)
                            Button("重新读取") { revisions[tool, default: 0] += 1 }
                        }
                    } else {
                        ProgressView("正在读取用量…").controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 15)
        }
        .font(.system(size: 12))
        .task(id: LoadKey(tool: tool, refresh: revisions[tool, default: 0])) {
            let selected = tool
            let revision = revisions[selected, default: 0]
            guard completed[selected] != revision else {
                loading = nil
                return
            }
            failed.remove(selected)
            loading = selected
            let result = await source.read(selected)
            guard !Task.isCancelled else { return }
            loading = nil
            if let result {
                readings[selected] = result
                completed[selected] = revision
            } else {
                failed.insert(selected)
            }
        }
    }

    private struct LoadKey: Equatable {
        let tool: AIQuotaTool
        let refresh: Int
    }

    private var header: some View {
        HStack(spacing: 7) {
            ForEach(items) { provider in
                let selected = provider.id == tool
                Button {
                    if !selected { select(provider.id) }
                } label: {
                    HStack(spacing: 7) {
                        QuotaMark(tool: provider.id)
                        Text(provider.id.name).font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(selected ? provider.id.accent : Color.panelSecondary)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(provider.id.accent.opacity(selected ? 0.12 : 0), in: .capsule)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 4)
            if let message = item.snapshot.message, !item.snapshot.windows.isEmpty {
                Label("上次额度", systemImage: "exclamationmark.triangle").foregroundStyle(Color.quotaAmber)
                    .help(message)
            }
            if let time = item.snapshot.updatedAt {
                Text("额度 \(quotaDisplayTime(time, relativeTo: Date())) 更新")
                    .foregroundStyle(Color.panelSecondary)
            }
            PanelIconButton(name: "刷新 \(tool.name) 额度和用量", action: {
                item.refresh()
                revisions[tool, default: 0] += 1
            }) {
                if loading == tool || item.refreshing {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise").foregroundStyle(Color.panelSecondary)
                }
            }
            .disabled(loading == tool || item.refreshing)
            PanelIconButton(name: "关闭用量详情", size: 28, filled: true, action: dismiss) {
                Image(systemName: "xmark")
            }
        }
        .lineLimit(1)
    }

    @ViewBuilder private var quotas: some View {
        let snapshot = item.snapshot
        if snapshot.windows.isEmpty {
            Text(item.refreshing ? "正在读取额度…" : snapshot.message ?? "额度暂不可用")
                .foregroundStyle(Color.panelSecondary)
        } else {
            TimelineView(.everyMinute) { context in
                if snapshot.windows.count <= 2 {
                    HStack(spacing: 25) {
                        ForEach(snapshot.windows) { window in
                            QuotaPeriod(window: window, now: context.date)
                        }
                    }
                } else if snapshot.windows.count <= 4 {
                    quotaGrid(snapshot.windows, at: context.date)
                } else {
                    ScrollView(.vertical) {
                        quotaGrid(snapshot.windows, at: context.date).padding(.trailing, 9)
                    }
                    .frame(height: 104)
                    .scrollIndicatorsFlash(onAppear: true)
                }
            }
        }
    }

    private func quotaGrid(_ windows: [AIQuotaWindow], at date: Date) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 25), GridItem(.flexible())], spacing: 10) {
            ForEach(windows) { window in
                QuotaPeriod(window: window, now: date)
            }
        }
    }
}

private struct TokenHistory: View {
    let activity: AIActivity
    let tool: AIQuotaTool
    @Binding var range: Int
    let stale: Bool
    @State private var focus: AIActivity.Day?

    var body: some View {
        let days = activity.days(range)
        let counts = days.compactMap(\.tokens)
        let summary = activity.summary
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Text("Token 用量").font(.system(size: 16, weight: .semibold))
                Text(tool == .codex ? "Codex 账号" : "本机 Antigravity CLI · 含缓存")
                    .foregroundStyle(Color.panelSecondary)
                    .help(tool == .codex ? "来源为 Codex 账号的按日统计" :
                        "仅统计本机 Antigravity CLI 的 Gemini 模型，可能包含多个账号，不含 IDE 和网页。")
                if stale { Text("上次数据").foregroundStyle(Color.quotaAmber) }
                Spacer()
                Picker("统计周期", selection: $range) {
                    ForEach([7, 30, 90], id: \.self) { Text("\($0) 天").tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 172)
                .onChange(of: range) { _, _ in focus = nil }
            }
            HStack(spacing: 12) {
                stat("近 \(range) 天", count: AIActivity.sum(counts))
                stat("活跃天数", days: counts.isEmpty ? nil : counts.filter { $0 > 0 }.count)
                    .help("所选时间段内，有 Token 用量记录的自然日数")
                stat("连续活跃", days: summary.currentStreakDays)
                    .help(tool == .codex ? "账号报告的当前连续活跃天数，不受上方时间范围限制" : "本机记录中截至今天连续使用的天数")
                stat("最长连续", days: summary.longestStreakDays)
                    .help("全部可用历史中的最长连续活跃天数")
            }
            HStack {
                if let focus {
                    Text("\(dateText(focus.date))  ·  \(focus.tokens.map { $0.formatted() + " Token" } ?? "无记录")")
                        .monospacedDigit().foregroundStyle(tool.accent)
                } else if let today = days.last?.tokens {
                    Text("今日 \(today.formatted()) Token").monospacedDigit()
                } else if let latest = activity.latest {
                    Text((tool == .codex ? "今日待同步" : "今日无记录") + "  ·  最近记录 \(dateText(latest))")
                } else {
                    Text("尚无每日明细")
                }
                Spacer()
                if let max = counts.max() {
                    Text("区间峰值 \(compactTokens(max))").help("\(max.formatted()) Token")
                }
            }
            .foregroundStyle(Color.panelSecondary)
            .font(.system(size: 11))
            Group {
                if counts.isEmpty {
                    Text("所选时段暂无用量记录")
                        .foregroundStyle(Color.panelSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.primary.opacity(0.025), in: .rect(cornerRadius: 10))
                } else {
                    TokenBars(days: days, color: tool.accent, focus: $focus)
                }
            }
            .frame(minHeight: 58, maxHeight: .infinity)
            PanelRule()
            HStack(spacing: 18) {
                total(tool == .codex ? "累计" : "本机累计", summary.lifetimeTokens)
                total("单日峰值", summary.peakDailyTokens)
                Spacer(minLength: 0)
                if let seconds = summary.longestRunningTurnSec {
                    Text("最长单轮 \(duration(seconds))")
                        .help("\(seconds.formatted()) 秒")
                }
            }
            .foregroundStyle(Color.panelSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        }
        .lineLimit(1)
    }

    private func stat(_ title: String, days: Int?) -> some View {
        stat(title, value: days.map { "\($0) 天" } ?? "—")
    }

    private func stat(_ title: String, count: Int64?) -> some View {
        stat(title, value: count.map(compactTokens) ?? "—")
            .help(count.map { "\($0.formatted()) Token" } ?? "该时间段没有用量记录")
    }

    private func stat(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).foregroundStyle(Color.panelSecondary)
            Text(value).font(.system(size: 21, weight: .semibold, design: .rounded))
                .monospacedDigit().minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func total(_ title: String, _ count: Int64?) -> some View {
        Text("\(title) \(count.map(compactTokens) ?? "—")")
            .help(count.map { "\($0.formatted()) Token" } ?? "暂无数据")
    }

    private func duration(_ seconds: Int64) -> String {
        if seconds < 60 { return "\(seconds) 秒" }
        if seconds < 3600 { return "\(seconds / 60) 分钟" }
        return "\(seconds / 3600) 小时 \(seconds / 60 % 60) 分"
    }
}

private struct TokenBars: View {
    let days: [AIActivity.Day]
    let color: Color
    @Binding var focus: AIActivity.Day?

    var body: some View {
        let peak = max(1, days.compactMap(\.tokens).max() ?? 0)
        VStack(spacing: 5) {
            GeometryReader { bounds in
                let width = bounds.size.width / CGFloat(max(1, days.count))
                let height = max(0, bounds.size.height)
                ZStack(alignment: .bottom) {
                    VStack(spacing: 0) {
                        ForEach(0..<3) { _ in
                            Rectangle().fill(.primary.opacity(0.065)).frame(height: 1)
                            Spacer(minLength: 0)
                        }
                        PanelRule()
                    }
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(days) { day in
                            let value = day.tokens ?? 0
                            let fraction = CGFloat(value) / CGFloat(peak)
                            RoundedRectangle(cornerRadius: min(4, width * 0.2))
                                .fill(value == 0 ? Color.panelSecondary.opacity(day.tokens == nil ? 0.15 : 0.4)
                                      : color.opacity(focus == nil || focus?.date == day.date ? 0.86 : 0.4))
                                .frame(width: min(36, width * 0.72), height: max(value == 0 ? 1 : 3, height * fraction))
                                .frame(width: width, height: height, alignment: .bottom)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(dateText(day.date))
                                .accessibilityValue(day.tokens.map { "\($0.formatted()) Token" } ?? "无记录")
                        }
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case let .active(point) = phase, width > 0, !days.isEmpty {
                        let day = days[min(days.count - 1, max(0, Int(point.x / width)))]
                        if focus != day { focus = day }
                    } else {
                        focus = nil
                    }
                }
            }
            GeometryReader { area in
                let ticks = days.count <= 7 ? days.count : 5
                let slot = area.size.width / CGFloat(max(1, days.count))
                ForEach(0..<ticks, id: \.self) { tick in
                    let index = Int((Double(tick * (days.count - 1)) / Double(max(1, ticks - 1))).rounded())
                    let center = (CGFloat(index) + 0.5) * slot
                    Text(dateText(days[index].date))
                        .position(x: min(area.size.width - 15, max(15, center)), y: 6)
                }
            }
            .frame(height: 12)
            .monospacedDigit().font(.system(size: 10)).foregroundStyle(Color.panelSecondary)
        }
    }
}

private func dateText(_ date: Date) -> String {
    date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).locale(Locale(identifier: "zh_CN")))
}

func compactTokens(_ count: Int64) -> String {
    if count < 10_000 { return count.formatted() }
    let divisor: Double = count >= 100_000_000 ? 100_000_000 : 10_000
    return (Double(count) / divisor).formatted(.number.precision(.fractionLength(0...2))) +
        (count >= 100_000_000 ? " 亿" : " 万")
}
