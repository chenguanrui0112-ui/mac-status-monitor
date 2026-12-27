import Foundation
import SwiftUI

struct YouTuQuotaCard: View {
    let snapshot: YouTuQuotaSnapshot
    let isRefreshing: Bool
    let refresh: () -> Void

    var body: some View {
        QuotaSection(updated: snapshot.cacheUpdatedAt ?? snapshot.readAt, message: snapshot.message,
                     available: snapshot.remainingPercent != nil, isRefreshing: isRefreshing,
                     action: refresh, refreshLabel: "联网刷新 YouTu 额度") {
            if let used = snapshot.usedBytes, let total = snapshot.totalBytes,
               let remaining = snapshot.remainingBytes, let ratio = snapshot.remainingPercent {
                HStack(spacing: 15) {
                    QuotaRing(remaining: ratio)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("剩余 \(quotaText(remaining)) / \(quotaText(total))")
                            .font(.system(size: 13, weight: .semibold))
                        Text("已用 \(quotaText(used))" + (snapshot.averageDailyUsedBytes.map {
                            " · 日均 \(quotaText($0))"
                        } ?? ""))
                        .foregroundStyle(Color.panelSecondary)
                        .help("本周期已用流量 ÷ 已过自然天数（含当天），北京时间每月 4 号重置")
                        if let date = snapshot.expiresAt {
                            Text("到期 \(date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).locale(Locale(identifier: "zh_CN"))))")
                                .foregroundStyle(Color.panelSecondary)
                        }
                    }
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

private struct QuotaSection<Content: View>: View {
    let updated: Date?
    let message: String?
    let available: Bool
    let isRefreshing: Bool
    let action: () -> Void
    let refreshLabel: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 7) {
                Image(systemName: "bolt.fill")
                    .foregroundStyle(Color.edisonViolet)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text("YouTu")
                    .font(.system(size: 15, weight: .semibold))
                    .help([message, updated.map { "上次更新 \($0.formatted(date: .abbreviated, time: .standard))" }].compactMap { $0 }.joined(separator: "\n"))
                Spacer(minLength: 3)
                if available, !isRefreshing, let message {
                    Label("上次数据", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .help(message).accessibilityHint(message)
                }
                if let updated {
                    let time = quotaDisplayTime(updated, relativeTo: Date())
                    Text(isRefreshing ? "上次 \(time)" : (message == nil ? "\(time) 更新" : time))
                        .foregroundStyle(Color.panelSecondary)
                        .monospacedDigit()
                        .help(updated.formatted(date: .abbreviated, time: .standard))
                }
                PanelIconButton(name: refreshLabel, action: action) {
                    if isRefreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise").foregroundStyle(Color.panelSecondary)
                    }
                }
                .disabled(isRefreshing)
            }
            .font(.system(size: 11))
            .lineLimit(1)
            .padding(.trailing, -6)

            Group {
                if available {
                    content()
                } else {
                    Text(isRefreshing ? "正在读取…" : message ?? "暂不可用")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.panelSecondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 64, maxHeight: 64, alignment: .leading)
        }
        .padding(.bottom, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct QuotaRing: View {
    let remaining: Double
    private let size: CGFloat = 62
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let width: CGFloat = 5.5
        ZStack {
            Circle().stroke(Color.edisonViolet.opacity(0.14), lineWidth: width)
            Circle()
                .trim(from: 0, to: min(1, max(0, remaining / 100)))
                .stroke(Color.edisonViolet.gradient, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: remaining)
            Text("\(percent(remaining))%")
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.8).lineLimit(1)
        }
        .padding(width / 2)
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("剩余 \(percent(remaining))%")
    }
}

func quotaResetCountdown(_ date: Date, at now: Date, compact: Bool) -> String {
    let minutes = Int(ceil(date.timeIntervalSince(now) / 60))
    if minutes <= 0 { return "等待刷新" }
    let hours = minutes / 60
    if hours >= 24 {
        let remainder = hours % 24
        if compact { return "约 \((minutes + 720) / 1440) 天后重置" }
        let extra = remainder == 0 ? "" : " \(remainder) 小时"
        return "\(hours / 24) 天\(extra)后重置"
    }
    if hours > 0 {
        if compact { return "约 \((minutes + 30) / 60) 小时后重置" }
        let extra = minutes % 60 == 0 ? "" : " \(minutes % 60) 分钟"
        return "\(hours) 小时\(extra)后重置"
    }
    return "\(minutes) 分钟后重置"
}

func quotaUpdateTime(_ date: Date) -> String {
    date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        .locale(Locale(identifier: "zh_CN")))
}

func quotaDisplayTime(_ date: Date, relativeTo now: Date) -> String {
    if Calendar.current.isDate(date, inSameDayAs: now) { return quotaUpdateTime(date) }
    return resetDateText(date, compact: true)
}

func resetDateText(_ date: Date, compact: Bool) -> String {
    date.formatted(.dateTime.month(compact ? .twoDigits : .abbreviated).day()
        .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Locale(identifier: "zh_CN")))
}

func quotaText(_ bytes: Int64) -> String {
    let (value, unit) = quotaAmount(bytes)
    return "\(value) \(unit)"
}

func quotaAmount(_ bytes: Int64) -> (value: String, unit: String) {
    let gb = Double(bytes) / 1_073_741_824
    let amount = gb >= 1_024 ? gb / 1_024 : gb
    return (amount.formatted(.number.precision(.fractionLength(2))), gb >= 1_024 ? "TB" : "GB")
}
