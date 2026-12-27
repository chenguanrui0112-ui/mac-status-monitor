import SwiftUI

// Resolve the card's bounds above PanelCard's clipping layer, inside the dashboard.
// A second popover window would take focus away from the transient menu.
enum QuotaPreviewAnchor: PreferenceKey {
    struct Presentation {
        let bounds: Anchor<CGRect>
        let item: AIQuotaItem
        let pointer: CGFloat
        let dismiss: () -> Void
    }

    static var defaultValue: Presentation? { nil }
    static func reduce(value: inout Presentation?, nextValue: () -> Presentation?) {
        value = nextValue() ?? value
    }
}

struct QuotaPreviewOverlay: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(QuotaPreviewAnchor.self) { detail in
            GeometryReader { bounds in
                if let detail {
                    let card = bounds[detail.bounds]
                    let height = DashboardLayout.overviewHeight + DashboardLayout.gap + 6
                    QuotaPreview(item: detail.item, pointer: detail.pointer)
                        .frame(width: card.width, height: height, alignment: .bottom)
                        .offset(x: card.minX, y: card.minY - height - 4)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                    PanelEscapeHandler(goBack: detail.dismiss).allowsHitTesting(false)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: detail?.item.id)
        }
    }
}

struct QuotaPeriod: View {
    let window: AIQuotaWindow
    let now: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 5) {
            HStack {
                Text(window.detailTitle).fontWeight(.semibold).help(window.detailTitle)
                Spacer(minLength: 4)
                Text(window.resetsAt.map { quotaResetCountdown($0, at: now, compact: false) } ?? "重置时间未知")
                    .foregroundStyle(Color.panelSecondary)
                    .fixedSize()
            }
            GeometryReader { track in
                Capsule().fill(window.signal.opacity(0.15))
                    .overlay(alignment: .leading) {
                        Capsule().fill(window.signal)
                            .frame(width: track.size.width * window.remainingPercent / 100)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.26), value: window.remainingPercent)
                    }
            }
            .frame(height: 6)
            HStack(spacing: 4) {
                Text("剩余 \(window.remaining)%").fontWeight(.medium)
                Text("· 已用 \(window.used)%").foregroundStyle(Color.panelSecondary)
                Spacer(minLength: 0)
                if let reset = window.resetsAt {
                    Text(resetDateText(reset, compact: false)).foregroundStyle(Color.panelSecondary)
                }
            }
            .monospacedDigit()
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .minimumScaleFactor(0.83)
        .accessibilityElement(children: .combine)
    }
}

private struct QuotaPreview: View {
    let item: AIQuotaItem
    let pointer: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let snapshot = item.snapshot
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                QuotaMark(tool: item.id)
                Text(item.id.name).font(.system(size: 15, weight: .semibold))
                if snapshot.message != nil && !snapshot.windows.isEmpty {
                    Text("上次数据").foregroundStyle(Color.quotaAmber)
                }
                Spacer()
                Text("点击查看用量").foregroundStyle(Color.panelSecondary)
                Image(systemName: "chevron.right").foregroundStyle(Color.panelSecondary)
            }
            if snapshot.windows.isEmpty {
                Text(item.refreshing ? "正在读取额度…" : snapshot.message ?? "额度暂不可用")
            } else {
                TimelineView(.everyMinute) { context in
                    VStack(spacing: 10) {
                        ForEach(snapshot.windows.prefix(2)) { window in
                            QuotaPeriod(window: window, now: context.date)
                        }
                    }
                }
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 15)
        .padding(.vertical, 11)
        .padding(.bottom, QuotaBubble.tailHeight)
        .background {
            PanelOverlayBackground(shape: QuotaBubble(position: pointer))
                .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.16), radius: 12, y: 4)
        }
    }
}

private struct QuotaBubble: Shape {
    static let tailHeight: CGFloat = 9
    var position: CGFloat
    var animatableData: CGFloat {
        get { position }
        set { position = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - Self.tailHeight)
        let x = rect.minX + rect.width * position
        let y = body.maxY - 1
        var tail = Path()
        tail.move(to: CGPoint(x: x - 15, y: y))
        tail.addCurve(to: CGPoint(x: x, y: rect.maxY),
                      control1: CGPoint(x: x - 7, y: y), control2: CGPoint(x: x - 5, y: rect.maxY))
        tail.addCurve(to: CGPoint(x: x + 15, y: y),
                      control1: CGPoint(x: x + 5, y: rect.maxY), control2: CGPoint(x: x + 7, y: y))
        tail.closeSubpath()
        return RoundedRectangle(cornerRadius: 18).path(in: body).union(tail)
    }
}
