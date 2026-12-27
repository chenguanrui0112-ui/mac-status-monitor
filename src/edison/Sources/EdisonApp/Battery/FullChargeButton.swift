import SwiftUI

struct FullChargeButton: View {
    let reading: BatteryReading
    @ObservedObject var session: FullChargeSession
    @State private var hovering = false

    var enabled: Bool {
        FullChargeAction.eligible(reading) && session.canRequest
    }

    var presentation: (title: String, icon: String, hint: String, tint: Color) {
        if reading.socPercent >= 100, session.phase != .active {
            return ("立即充满电", "bolt.fill", "电量已达 100%，无需再次请求", .panelSecondary)
        }
        guard reading.externalConnected else {
            return ("立即充满电", "bolt.fill", "接入电源后，可临时充至 100%", .panelSecondary)
        }
        switch session.phase {
        case .idle:
            return ("立即充满电", "bolt.fill", "临时允许充至 100%，保留平时的充电上限", .edisonTeal)
        case .requesting:
            return ("正在请求…", "clock", "正在向 macOS 请求临时充满", .panelSecondary)
        case .active:
            let title = reading.socPercent >= 100 ? "临时上限 100%" : "临时充至 100%"
            return (title, "checkmark", "macOS 已临时放行，原上限由系统自动恢复", .edisonTeal)
        case .submitted:
            return ("已请求充满", "clock", "已提交临时充满请求，充电进度由 macOS 管理", .edisonTeal)
        case .failed:
            return ("请求失败，重试", "arrow.clockwise", "macOS 未接受临时充电请求，点按重试", .orange)
        case .unavailable:
            return ("暂不可用", "exclamationmark.triangle", "系统充电接口不可用，可在电池菜单选择“立即充满电”", .panelSecondary)
        }
    }

    var body: some View {
        let label = presentation
        let capsule = HStack(spacing: 5) {
            Image(systemName: label.icon).font(.system(size: 10, weight: .bold))
            Text(label.title).font(.system(size: 12, weight: .semibold))
        }
        .padding(.horizontal, 11)
        .frame(height: 26)
        .foregroundStyle(label.tint)
        .background(label.tint.opacity(enabled && hovering ? 0.23 : 0.12), in: Capsule())
        .contentShape(Capsule())

        Group {
            if session.canRequest {
                Button {
                    guard enabled else { return }
                    Task { await session.submit(for: reading) }
                } label: {
                    capsule
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                .onHover { hovering = $0 }
            } else {
                capsule.accessibilityElement(children: .combine)
            }
        }
        .help(label.hint)
        .accessibilityLabel(label.title)
        .accessibilityHint(label.hint)
    }
}
