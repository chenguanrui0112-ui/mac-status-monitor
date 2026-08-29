import Foundation
import SwiftUI

struct CodexCard: View {
    let snapshot: CodexQuotaSnapshot
    let isRefreshing: Bool
    let refresh: () -> Void

    var body: some View {
        GlassCard(height: 166) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(.secondary)
                    Text("Codex")
                        .font(.title3.weight(.medium))
                    Spacer()
                    Button(action: refresh) {
                        Group {
                            if isRefreshing {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                        .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .disabled(isRefreshing)
                    .help("刷新 Codex 剩余用量")
                }

                if snapshot.windows.isEmpty {
                    HStack {
                        Text(snapshot.message ?? "暂不可用")
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12)
                        ],
                        alignment: .leading,
                        spacing: 8
                    ) {
                        ForEach(snapshot.windows) { window in
                            QuotaWindowView(window: window)
                        }
                    }
                }

                if let updatedAt = snapshot.updatedAt {
                    HStack {
                        Spacer(minLength: 0)
                        Text(codexStatusText(updatedAt: updatedAt, message: snapshot.message))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
    }
}

private struct QuotaWindowView: View {
    let window: CodexQuotaWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(window.title)
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text("\(percent(window.remainingPercent))%")
                    .font(.title3.weight(.semibold).monospacedDigit())
            }
            ProgressView(value: window.remainingPercent, total: 100)
                .tint(.accentColor)
            if let resetsAt = window.resetsAt {
                VStack(alignment: .leading, spacing: 1) {
                    Text("重置：\(resetRelativeText(resetsAt))重置")
                    Text("重置时间：\(resetDateText(resetsAt))")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

struct YouTuQuotaCard: View {
    let snapshot: YouTuQuotaSnapshot
    let isRefreshing: Bool
    let refresh: () -> Void

    var body: some View {
        GlassCard(height: 166) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    Image(systemName: "bolt.fill")
                        .foregroundStyle(.purple)
                    Text("YouTu")
                        .font(.title3.weight(.medium))
                    Spacer()
                    Button(action: refresh) {
                        Group {
                            if isRefreshing {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                        .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .disabled(isRefreshing)
                    .help("刷新 YouTu 本地额度")
                }

                if let usedBytes = snapshot.usedBytes,
                   let totalBytes = snapshot.totalBytes,
                   let remainingBytes = snapshot.remainingBytes,
                   let remainingPercent = snapshot.remainingPercent {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("剩余 \(quotaText(remainingBytes)) / \(quotaText(totalBytes))")
                                .font(.subheadline.weight(.medium))
                                .monospacedDigit()
                            Spacer()
                            Text("\(percent(remainingPercent))%")
                                .font(.title3.weight(.semibold).monospacedDigit())
                        }
                        ProgressView(value: remainingPercent, total: 100)
                            .tint(.purple)
                        HStack(spacing: 10) {
                            Text("已用 \(quotaText(usedBytes))")
                            Spacer()
                            if let expiresAt = snapshot.expiresAt {
                                Text("到期 \(quotaDateText(expiresAt))")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    }
                } else {
                    Text(snapshot.message ?? "暂不可用")
                        .foregroundStyle(.secondary)
                        .frame(maxHeight: .infinity, alignment: .center)
                }

                if let cacheUpdatedAt = snapshot.cacheUpdatedAt {
                    HStack {
                        Spacer(minLength: 0)
                        Text(youTuStatusText(updatedAt: cacheUpdatedAt, message: snapshot.message))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
    }
}

private func resetRelativeText(_ date: Date) -> String {
    let remaining = max(0, date.timeIntervalSinceNow)
    let totalMinutes = Int(ceil(remaining / 60))
    if totalMinutes >= 24 * 60 {
        return "约\(totalMinutes / (24 * 60))天后"
    }
    if totalMinutes >= 60 {
        return "约\(totalMinutes / 60)小时后"
    }
    return "约\(max(1, totalMinutes))分钟后"
}

private func resetDateText(_ date: Date) -> String {
    date.formatted(
        Date.FormatStyle()
            .month(.abbreviated)
            .day()
            .hour(.twoDigits(amPM: .omitted))
            .minute(.twoDigits)
            .locale(Locale(identifier: "zh_CN"))
    )
}

private func quotaText(_ bytes: Int64) -> String {
    let gibibytes = Double(bytes) / 1_073_741_824
    return "\(gibibytes.formatted(.number.precision(.fractionLength(2)))) GB"
}

private func quotaDateText(_ date: Date) -> String {
    date.formatted(
        Date.FormatStyle()
            .year()
            .month(.twoDigits)
            .day(.twoDigits)
            .locale(Locale(identifier: "zh_CN"))
    )
}

private func youTuStatusText(updatedAt: Date, message: String?) -> String {
    let date = updatedAt.formatted(
        Date.FormatStyle()
            .hour(.twoDigits(amPM: .omitted))
            .minute(.twoDigits)
            .locale(Locale(identifier: "zh_CN"))
    )
    if let message, !message.isEmpty {
        return "本地缓存 \(date) · \(message)"
    }
    return "本地缓存更新于 \(date)"
}

private func codexStatusText(updatedAt: Date, message: String?) -> String {
    let time = updatedAt.formatted(
        Date.FormatStyle()
            .hour(.twoDigits(amPM: .omitted))
            .minute(.twoDigits)
            .locale(Locale(identifier: "zh_CN"))
    )
    if let message, !message.isEmpty {
        return "更新于 \(time) · \(message)"
    }
    return "更新于 \(time)"
}
