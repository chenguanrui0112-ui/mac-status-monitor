import AppKit
import SwiftUI

struct DesktopScreenTime: View {
    @ObservedObject var store: ScreenTimeStore

    var body: some View {
        VStack(spacing: 6) {
            header
            switch store.result {
            case .ready(let report):
                UsageSummary(report: report, identities: store.identities)
            case .needsAccess:
                message("lock.shield", "需要完全磁盘访问权限",
                        "请在列表中添加 edison，然后重新打开应用。记录只在本机读取。", "前往设置", ScreenTimeStore.openPrivacy)
            case .waitingForSync:
                message("icloud", "等待设备同步", "请在两端的「屏幕使用时间」中开启「在设备之间共享」。",
                        "查看系统设置", ScreenTimeStore.openScreenTime)
            case .unidentifiedPhone:
                message("iphone.gen3", "暂时无法识别 iPhone", "可以查看已同步的其他设备，不会计入这台 Mac。",
                        "查看其他设备") { store.select(.remote) }
            case .noActivity:
                message("hourglass", "今天还没有使用记录", "应用切到后台后，已结束的使用时段才会计入。",
                        "查看系统统计", ScreenTimeStore.openScreenTime)
            case .unsupported, .unavailable:
                message("exclamationmark.circle", "暂时无法读取使用时间",
                        store.result == .unsupported ? "本机记录格式可能已更改，可先查看系统统计。" : "本机记录暂不可用，请稍后刷新。",
                        "查看系统统计", ScreenTimeStore.openScreenTime)
            case nil:
                Label("正在读取本机同步记录…", systemImage: "hourglass")
                    .foregroundStyle(Color.panelSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 13)
        .font(.system(size: 13, weight: .medium))
    }

    private var header: some View {
        HStack(spacing: 7) {
            Menu {
                Picker("设备", selection: Binding(get: { store.scope }, set: store.select)) {
                    ForEach(ScreenTimeScope.allCases, id: \.self) { item in
                        Label(item.title, systemImage: item.symbol).tag(item)
                    }
                }
                .pickerStyle(.inline)
                Divider()
                Toggle("自动获取 App Store 图标", isOn: Binding(get: { store.usesAppStore }, set: store.setUsesAppStore))
                    .help("仅向 Apple 查询榜单中本机缺少图标的跨设备应用，不发送时长或排名。关闭后仅使用本机和已有缓存。")
                Button("系统屏幕使用时间…", action: ScreenTimeStore.openScreenTime)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: store.scope.symbol).foregroundStyle(Color.edisonViolet)
                    Text(store.scope.title)
                }
                .font(.system(size: 15, weight: .semibold))
                .frame(height: 23)
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.visible)
            .fixedSize()
            .help("选择统计设备。「其他设备」只统计从其他设备同步的记录。")
            Text("今日使用").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.panelSecondary)
            Spacer(minLength: 0)
            if case .ready(let report) = store.result {
                let time = report.lastActivity.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                Text(report.note ?? "记录至 \(time)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(report.note == nil ? Color.panelSecondary : .quotaAmber)
                    .minimumScaleFactor(0.8)
                    .help("最近一条使用记录结束于 \(time)。苹果同步可能延迟，同一时段多台设备的使用时间分别累计。")
            }
            PanelIconButton(name: "重新读取已同步的记录", size: 23, action: store.refresh) {
                if store.isRefreshing { ProgressView().controlSize(.mini) }
                else { Image(systemName: "arrow.clockwise") }
            }
            .disabled(store.isRefreshing)
        }
        .lineLimit(1)
    }

    private func message(_ symbol: String, _ title: String, _ detail: String,
                         _ button: String, _ action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 25, weight: .medium))
                .foregroundStyle(Color.edisonViolet).frame(width: 36)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(Color.panelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(button, action: action).controlSize(.small).buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

enum UsageDisplay {
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if minutes == 0 { return seconds > 0 ? "不足 1 分钟" : "0 分钟" }
        if minutes < 60 { return "\(minutes) 分钟" }
        let remainder = minutes % 60
        return "\(minutes / 60) 小时" + (remainder == 0 ? "" : " \(remainder) 分钟")
    }

    static func scale(_ hourly: [[TimeInterval]]) -> Int {
        let peak = hourly.map { $0.reduce(0, +) }.max() ?? 0
        // Keep short sessions legible; two or more devices can exceed 60 min/h.
        let minutes = Int(ceil(peak / 60))
        return [5, 15, 30, 60].first { $0 >= minutes } ?? ((minutes + 59) / 60 * 60)
    }

    // Readable fallbacks while a first request is in flight or offline.
    // The App Store supplies product names for all other third-party apps.
    private static let labels = [
        "com.openai.chat": "ChatGPT", "com.tencent.xin": "微信", "com.tencent.mqq": "QQ",
        "com.ss.iphone.ugc.aweme": "抖音", "com.phoenix.video": "红果短剧",
        "com.apple.mobilesafari": "Safari", "com.apple.mobilephone": "电话", "com.apple.mobileslideshow": "照片",
        "com.apple.mobilesms": "信息", "com.apple.mobilemail": "邮件", "com.apple.preferences": "设置",
        "com.apple.camera": "相机", "com.apple.mobilenotes": "备忘录", "com.apple.mobiletimer": "时钟",
        "com.google.chrome.ios": "Chrome"
    ]

    static func appLabel(_ id: String) -> String {
        let key = id.lowercased()
        if let name = labels[key] { return name }
        let short = id.split(separator: ".").last.map(String.init) ?? id
        return short.lowercased() == "video" ? "视频" : short
    }

    // Use installed counterparts before considering any online lookup.
    static let macCounterparts = [
        "com.tencent.xin": "com.tencent.xinWeChat", "com.tencent.mqq": "com.tencent.qq",
        "com.google.chrome.ios": "com.google.Chrome", "com.apple.mobilesafari": "com.apple.Safari",
        "com.apple.mobilesms": "com.apple.MobileSMS", "com.apple.mobilemail": "com.apple.mail",
        "com.apple.mobilenotes": "com.apple.Notes", "com.apple.mobileslideshow": "com.apple.Photos",
        "com.apple.preferences": "com.apple.systempreferences", "com.apple.mobiletimer": "com.apple.clock",
        "com.apple.mobilephone": "com.apple.Phone", "com.apple.mobilecal": "com.apple.iCal",
        "com.apple.mobilemusic": "com.apple.Music", "com.apple.mobileaddressbook": "com.apple.AddressBook",
        "com.apple.mobilestore": "com.apple.AppStore", "com.apple.videos": "com.apple.TV",
        "com.apple.mobilereader": "com.apple.iBooksX"
    ]
}

private struct UsageSummary: View {
    let report: ScreenTimeResult.Report
    let identities: [String: UsageAppIdentity]
    private var summary: MacUsageSnapshot { report.summary }
    private static let colors: [Color] = [.edisonBlue, .edisonTeal, .quotaAmber, .edisonViolet, .secondary]

    var body: some View {
        HStack(spacing: 11) {
            VStack(alignment: .leading, spacing: 6) {
                Text(UsageDisplay.duration(summary.totalSeconds))
                    .font(.system(size: 25, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.68)
                    .frame(maxWidth: .infinity, alignment: .leading)
                UsagePlot(hourly: summary.hourly, colors: Self.colors)
            }
            Rectangle().fill(.primary.opacity(0.12)).frame(width: 1)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(summary.topApps.prefix(4).enumerated()), id: \.element.id) { index, app in
                    UsageAppRow(app: app, accent: Self.colors[index], identity: identities[app.bundleID.lowercased()])
                }
            }
            .frame(width: 108, alignment: .leading)
        }
    }
}

private struct UsageAppRow: View {
    let app: MacUsageApp
    let accent: Color
    let identity: UsageAppIdentity?
    @State private var showProduct = false

    var body: some View {
        let title = identity?.title ?? UsageDisplay.appLabel(app.bundleID)
        let duration = UsageDisplay.duration(app.seconds)
        HStack(spacing: 6) {
            Group {
                if let identity, let url = identity.productURL {
                    Button { showProduct = true } label: {
                        artwork(identity)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看\(title) 的 App Store 页面")
                    .popover(isPresented: $showProduct) {
                        StoreProductLink(identity: identity, url: url)
                    }
                } else if let identity {
                    artwork(identity).accessibilityHidden(true)
                } else {
                    Image(systemName: title == "视频" ? "play.rectangle.fill" : "app.dashed")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(accent)
                        .frame(width: 18, height: 18)
                        .background(accent.opacity(0.16), in: .rect(cornerRadius: 4))
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 21, height: 21)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 11, weight: .semibold))
                Text(duration).font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(accent).minimumScaleFactor(0.82)
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
        }
        .frame(height: 26)
        .help("\(title) · \(duration)" + (identity?.productURL == nil ? "" : " · 点按图标查看 App Store"))
    }

    @ViewBuilder private func artwork(_ identity: UsageAppIdentity) -> some View {
        if identity.square {
            Image(nsImage: identity.image).resizable().interpolation(.high).scaledToFit()
                .frame(width: 18, height: 18)
                .background(.white)
                .clipShape(.rect(cornerRadius: 4))
        } else {
            Image(nsImage: identity.image).resizable().scaledToFit()
        }
    }
}

private struct StoreProductLink: View {
    let identity: UsageAppIdentity
    let url: URL
    // Apple's original Simplified Chinese badge, unchanged.
    // https://tools.applemediaservices.com/api/badges/download-on-the-app-store/black/zh-cn?size=250x83
    private static let badge = EdisonResources.url(forResource: "app-store-cn", withExtension: "svg")
        .flatMap(NSImage.init(contentsOf:))

    var body: some View {
        VStack(spacing: 12) {
            Text(identity.title).font(.headline).lineLimit(2)
            Link(destination: url) {
                HStack(spacing: 14) {
                    Image(nsImage: identity.image).resizable().frame(width: 40, height: 40)
                        .clipShape(.rect(cornerRadius: 9))
                    if let badge = Self.badge {
                        Image(nsImage: badge).resizable().scaledToFit().frame(height: 40)
                    } else {
                        Text("在 App Store 查看")
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("在 App Store 打开\(identity.title)")
        }
        .padding(16)
        .frame(width: 212)
    }
}

private struct UsagePlot: View {
    let hourly: [[TimeInterval]]
    let colors: [Color]

    var body: some View {
        let minutes = UsageDisplay.scale(hourly)
        let limit = Double(minutes * 60)
        let label = minutes >= 60 ? "\(minutes / 60)时" : "\(minutes)分"
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Canvas { context, size in
                    let step = size.width / 24
                    for y in [CGFloat(0), size.height / 2, size.height - 1] {
                        let line = CGRect(x: 0, y: y, width: size.width, height: 0.65)
                        context.fill(Path(line), with: .color(.primary.opacity(0.2)))
                    }
                    for hour in [0, 6, 12, 18] {
                        let x = step * CGFloat(hour)
                        var line = Path()
                        line.move(to: CGPoint(x: x, y: 0))
                        line.addLine(to: CGPoint(x: x, y: size.height))
                        context.stroke(line, with: .color(.primary.opacity(0.17)),
                                       style: StrokeStyle(lineWidth: 0.7, dash: [2, 3]))
                    }
                    for (hour, values) in hourly.enumerated() {
                        let x = CGFloat(hour) * step + 0.9
                        let total = values.reduce(0, +)
                        guard total > 0 else { continue }
                        let height = max(1.5, size.height * min(total / limit, 1))
                        let bar = CGRect(x: x, y: size.height - height, width: max(1, step - 1.8), height: height)
                        var column = context
                        column.clip(to: Path(roundedRect: bar, cornerRadius: 1.25))
                        var y = size.height
                        for (color, seconds) in zip(colors, values) where seconds > 0 {
                            let h = height * seconds / total
                            y -= h
                            column.fill(Path(CGRect(x: x, y: y, width: bar.width, height: h)), with: .color(color))
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(label)
                    Spacer(minLength: 0)
                    Text("0")
                }
                .frame(width: 24, alignment: .leading)
            }
            HStack(spacing: 0) {
                ForEach([0, 6, 12, 18], id: \.self) { hour in
                    Text("\(hour)时").frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.trailing, 28)
        }
        .font(.system(size: 10, weight: .medium).monospacedDigit())
        .foregroundStyle(Color.panelSecondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("每小时使用时间")
        .accessibilityValue(hourly.enumerated().compactMap { hour, values -> String? in
            let total = values.reduce(0, +)
            return total > 0 ? "\(hour) 时，\(UsageDisplay.duration(total))" : nil
        }.joined(separator: "，"))
    }
}
