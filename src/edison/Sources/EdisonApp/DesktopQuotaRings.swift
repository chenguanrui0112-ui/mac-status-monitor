import SwiftUI

/// One stable place per reported window. Additional model pools must not
/// silently fill gaps in the primary plan (for example, a Spark-only 5h limit).
struct DesktopQuotaReading: Identifiable {
    enum ID: Hashable {
        case ai(AIQuotaTool, Int)
        case youTu
    }

    let id: ID
    let caption: String
    let remainingPercent: Double
    let value: String
    let unit: String
    let detail: String
    let stale: Bool

    static func readings(items: [AIQuotaItem], traffic: YouTuQuotaSnapshot, now: Date = Date()) -> [Self] {
        var readings: [Self] = []
        for item in items where !item.snapshot.disconnected {
            let windows = item.snapshot.windows
            let pool = windows.contains { $0.pool == nil } ? nil : windows.first?.pool
            for minutes in [300, 10_080] {
                guard let window = windows.first(where: {
                    $0.pool == pool && $0.durationMinutes == minutes && (0...100).contains($0.remainingPercent)
                }) else { continue }
                let caption = minutes == 300 ? "5 小时" : "一周"
                var detail = "\(item.id.name) · \(window.detailTitle) · 剩余 \(window.remaining)%"
                if let reset = window.resetsAt {
                    detail += "\n\(quotaResetCountdown(reset, at: now, compact: false)) · \(resetDateText(reset, compact: false))"
                }
                readings.append(Self(id: .ai(item.id, minutes), caption: caption,
                                     remainingPercent: window.remainingPercent, value: String(window.remaining),
                                     unit: "%", detail: detail, stale: item.snapshot.message != nil))
            }
        }
        if let total = traffic.totalBytes, total > 0, let used = traffic.usedBytes, used >= 0,
           let bytes = traffic.remainingBytes, let percentLeft = traffic.remainingPercent {
            let amount = quotaAmount(bytes)
            let detail = "YouTu · 剩余 \(quotaText(bytes))（\(percent(percentLeft))%）\n总流量 \(quotaText(total))"
            readings.append(Self(id: .youTu, caption: "YouTu", remainingPercent: percentLeft,
                                 value: amount.value, unit: amount.unit, detail: detail, stale: traffic.message != nil))
        }
        return readings
    }
}

struct DesktopQuotaRings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        // Tick only the local reset descriptions. No provider is queried by the timer.
        TimelineView(.everyMinute) { context in
            content(at: context.date)
        }
    }

    @ViewBuilder private func content(at now: Date) -> some View {
        let items = model.quotaItems
        let readings = DesktopQuotaReading.readings(items: items, traffic: model.youTuQuota, now: now)
        if readings.isEmpty {
            VStack(spacing: 10) {
                if model.isRefreshingCodex || model.isRefreshingGemini || model.isRefreshingYouTu {
                    ProgressView().controlSize(.small)
                    Text("正在读取额度…")
                } else {
                    Text("暂时没有可显示的额度")
                    Button("重新读取", systemImage: "arrow.clockwise") {
                        model.refreshAITools()
                        model.refreshYouTu()
                    }.controlSize(.small)
                }
            }
            .foregroundStyle(Color.panelSecondary)
        } else {
            HStack(spacing: 0) {
                ForEach(readings) { reading in
                    switch reading.id {
                    case .ai(let tool, _):
                        if let item = items.first(where: { $0.id == tool }) {
                            DesktopQuotaRing(reading: reading, count: readings.count,
                                             refreshing: item.refreshing, refresh: item.refresh)
                        }
                    case .youTu:
                        DesktopQuotaRing(reading: reading, count: readings.count,
                                         refreshing: model.isRefreshingYouTu, refresh: model.refreshYouTu)
                    }
                }
            }
            .frame(maxWidth: readings.count == 2 ? 246 : .infinity)
        }
    }
}

private struct DesktopQuotaRing: View {
    let reading: DesktopQuotaReading
    let count: Int
    let refreshing: Bool
    let refresh: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // A 344 pt Batteries widget has four 80.75 pt columns and 63.5 pt rings.
    // Keep the same proportion when a fifth reading is available.
    private var diameter: CGFloat { count == 5 ? 51 : 63.5 }
    private var tint: Color {
        if reading.remainingPercent <= 30 { return .quotaCoral }
        if reading.remainingPercent <= 50 { return .quotaAmber }
        return .green
    }

    var body: some View {
        let warning = reading.stale ? "\n上次数据" : ""
        Button(action: refresh) {
            VStack(spacing: 0) {
                ring
                amount.padding(.top, 13.5)
                HStack(spacing: 3) {
                    if refreshing {
                        ProgressView().controlSize(.mini)
                    } else if reading.stale {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10)).foregroundStyle(Color.quotaAmber)
                    }
                    Text(reading.caption)
                }
                .font(.system(size: 11))
                .foregroundStyle(.primary.opacity(0.76))
                .frame(height: 16)
            }
            .lineLimit(1)
            // Keep the ring and value aligned with Batteries. The smaller
            // period label fits in the space below its percentage.
            .padding(.top, 20)
            .frame(minWidth: 0, maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(refreshing)
        .help(reading.detail + warning + (refreshing ? "\n正在刷新…" : "\n点按刷新"))
        .accessibilityLabel(reading.detail + warning)
        .accessibilityHint("刷新额度")
    }

    private var ring: some View {
        let width: CGFloat = count == 5 ? 5 : 6
        let progress = reading.remainingPercent / 100
        return ZStack {
            Circle().stroke(.primary.opacity(0.17), lineWidth: width)
            if progress > 0 {
                Circle().trim(from: 0, to: progress)
                    .stroke(tint, style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.26), value: progress)
            }
            switch reading.id {
            case .ai(let tool, _):
                QuotaMark(tool: tool, size: diameter * 0.47)
            case .youTu:
                Image(systemName: "bolt.fill").font(.system(size: diameter * 0.42, weight: .semibold))
            }
        }
        .padding(width / 2)
        .frame(width: diameter, height: diameter)
    }

    private var amount: some View {
        Group {
            if reading.id == .youTu {
                let unit = Text(verbatim: reading.unit).font(.system(size: 12))
                Text("\(reading.value) \(unit)")
                    .fontWidth(reading.value.count >= 8 ? .condensed : .standard)
                    .allowsTightening(true)
                    .minimumScaleFactor(0.5)
            } else {
                Text(verbatim: reading.value + reading.unit)
            }
        }
        .font(.system(size: 17))
        .foregroundStyle(reading.remainingPercent == 0 ? Color.quotaCoral : .primary)
        .frame(height: 21)
    }
}
