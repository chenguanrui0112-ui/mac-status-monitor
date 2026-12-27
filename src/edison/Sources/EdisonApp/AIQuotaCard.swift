import SwiftUI

extension AIQuotaTool {
    var name: String { self == .codex ? "Codex" : "Gemini" }
    var accent: Color { self == .codex ? .edisonBlue : .edisonViolet }
}

extension AIQuotaSnapshot {
    // The short session leads when available. Some plans only report a weekly limit.
    var summaryWindow: AIQuotaWindow? {
        let standard = windows.filter { $0.pool == nil }
        let candidates = standard.isEmpty ? windows : standard
        return candidates.first { $0.durationMinutes == 300 } ?? candidates.first
    }
}

extension AIQuotaWindow {
    var period: String { durationMinutes == 10_080 ? "周额度" : title }
    var detailTitle: String { pool.map { "\($0) · \(period)" } ?? period }

    var remaining: Int { percent(remainingPercent) }
    var used: Int { 100 - remaining }

    var signal: Color {
        if remainingPercent <= 30 { return .quotaCoral }
        if remainingPercent <= 50 { return .quotaAmber }
        return .edisonTeal
    }
}

struct QuotaSelection: Equatable {
    private(set) var preview: AIQuotaTool?
    private(set) var pinned: AIQuotaTool?
    var visible: AIQuotaTool? { pinned ?? preview }

    mutating func hover(_ tool: AIQuotaTool, inside: Bool) {
        guard pinned == nil else { return }
        if inside {
            preview = tool
        } else if preview == tool {
            preview = nil
        }
    }

    mutating func toggle(_ tool: AIQuotaTool) {
        preview = nil
        pinned = pinned == tool ? nil : tool
    }

    mutating func dismiss() { self = QuotaSelection() }
}

struct AIQuotaItem: Identifiable {
    let id: AIQuotaTool
    let snapshot: AIQuotaSnapshot
    let refreshing: Bool
    let refresh: () -> Void
}

extension AppModel {
    var quotaItems: [AIQuotaItem] {
        var items: [AIQuotaItem] = []
        if showsCodex {
            items.append(AIQuotaItem(id: .codex, snapshot: codexQuota,
                                     refreshing: isRefreshingCodex, refresh: refreshCodex))
        }
        if showsGemini {
            items.append(AIQuotaItem(id: .gemini, snapshot: geminiQuota,
                                     refreshing: isRefreshingGemini, refresh: refreshGemini))
        }
        return items
    }
}

struct AIQuotaCard: View {
    let items: [AIQuotaItem]
    let detecting: Bool
    let refreshAITools: () -> Void
    @Binding var selection: QuotaSelection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if items.isEmpty {
                VStack(spacing: 7) {
                    if detecting {
                        ProgressView().controlSize(.small)
                        Text("正在读取 AI 额度…")
                    } else {
                        Text("未检测到 AI 工具")
                        Button("重新检测", action: refreshAITools).controlSize(.small)
                    }
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.panelSecondary)
                .frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 0) {
                    ForEach(items) { item in
                        QuotaButton(item: item, selection: $selection)
                    }
                }
                .overlay {
                    if items.count > 1 {
                        Rectangle().fill(.primary.opacity(0.09))
                            .frame(width: 1, height: 76)
                            .allowsHitTesting(false)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: items.map(\.id))
                .anchorPreference(key: QuotaPreviewAnchor.self, value: .bounds) { bounds in
                    guard let index = items.firstIndex(where: { $0.id == selection.preview }) else { return nil }
                    return QuotaPreviewAnchor.Presentation(
                        bounds: bounds, item: items[index],
                        pointer: (CGFloat(index) + 0.5) / CGFloat(items.count),
                        dismiss: { selection.dismiss() }
                    )
                }
            }
        }
        .frame(height: (DashboardLayout.utilitiesHeight - 1) / 2)
        .contentShape(Rectangle())
        .contextMenu { Button("重新检测 AI 工具", action: refreshAITools) }
        .onChange(of: items.map(\.id)) { _, ids in
            if let current = selection.visible, !ids.contains(current) { selection.dismiss() }
        }
    }
}

private struct QuotaButton: View {
    let item: AIQuotaItem
    @Binding var selection: QuotaSelection
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var window: AIQuotaWindow? { item.snapshot.summaryWindow }

    private var description: String {
        var text = item.id.name
        if let window {
            text += "，\(window.period)剩余 \(window.remaining)%"
            if item.snapshot.message != nil { text += "，上次数据" }
        } else {
            text += "，" + (item.refreshing ? "读取中" : item.snapshot.message ?? "暂不可用")
        }
        return text
    }

    var body: some View {
        Button {
            hover = false
            selection.toggle(item.id)
        } label: {
            VStack(spacing: 3) {
                ZStack {
                    Circle().stroke((window?.signal ?? .secondary).opacity(0.15), lineWidth: 4)
                    if let window {
                        Circle()
                            .trim(from: 0, to: window.remainingPercent / 100)
                            .stroke(window.signal, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.26), value: window.remainingPercent)
                    }
                    QuotaMark(tool: item.id)
                }
                .padding(3)
                .frame(width: 46, height: 46)
                Text(window.map { "\($0.remaining)%" } ?? "—")
                    .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(window?.remainingPercent == 0 ? Color.quotaCoral : .primary)
                Text(item.id.name + " · " + (window.map { "\($0.period)剩余" } ?? (item.refreshing ? "读取中" : "暂不可用")))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.panelSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 100)
            .background(item.id.accent.opacity(hover ? 0.065 : 0), in: .rect(cornerRadius: 14))
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .accessibilityLabel(description)
        .accessibilityHint("查看额度、Token 用量和活跃天数")
        .onHover { hover = $0 }
        .task(id: hover) {
            if hover {
                do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
            }
            selection.hover(item.id, inside: hover)
        }
        .overlay(alignment: .topTrailing) {
            QuotaRefreshButton(item: item)
        }
        .overlay(alignment: .topLeading) {
            if item.snapshot.message != nil && window != nil {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.quotaAmber)
                    .frame(width: 28, height: 28)
                    .help("上次数据")
            }
        }
    }
}

struct QuotaRefreshButton: View {
    let item: AIQuotaItem

    var body: some View {
        PanelIconButton(name: "刷新 \(item.id.name) 额度", action: item.refresh) {
            if item.refreshing {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: "arrow.clockwise").foregroundStyle(Color.panelSecondary)
            }
        }
        .disabled(item.refreshing)
    }
}

struct QuotaMark: View {
    let tool: AIQuotaTool
    var size: CGFloat = 19
    private static let openAI = load("quota-openai")
    private static let gemini = load("quota-gemini")

    private static func load(_ name: String) -> NSImage? {
        guard let url = EdisonResources.url(forResource: name, withExtension: "svg") else { return nil }
        return NSImage(contentsOf: url)
    }

    var body: some View {
        Group {
            if let image = tool == .codex ? Self.openAI : Self.gemini {
                Image(nsImage: image).renderingMode(.template).resizable().scaledToFit()
            } else {
                Image(systemName: tool == .codex ? "terminal" : "sparkle").resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
