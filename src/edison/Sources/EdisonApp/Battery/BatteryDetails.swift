import SwiftUI

extension BatteryReading {
    var powerSummary: String {
        let watts = consumptionWatts.map { " · 系统功耗 \(powerNumber($0)) W" } ?? ""
        return "\(socPercent)% · \(sourceLabel)" + (watts.isEmpty && !externalConnected ? " · 功耗测量中" : watts)
    }

    var sourceLabel: String {
        if !externalConnected { return "电池供电" }
        if isCharging { return socPercent >= 100 ? "即将充满" : "正在充电" }
        return socPercent >= 100 ? "电池已充满" : "已接通电源"
    }

    var estimate: String? {
        guard let minutes = timeRemainingMinutes, minutes > 0 else { return nil }
        let hours = minutes / 60
        let remaining = minutes % 60
        let duration = (hours > 0 ? "\(hours) 小时" : "") + (remaining > 0 ? " \(remaining) 分钟" : "")
        return (isCharging ? "充满还需 " : "预计可用 ") + duration.trimmingCharacters(in: .whitespaces)
    }

    var chargeDetail: String {
        switch chargingBottleneck {
        case .limitedByCharger: "可能受适配器功率限制"
        case .limitedByChargerOrCable: "输入偏低，可检查线缆"
        case .limitedByLaptop: "系统限速，可检查温度"
        case .slowingNearFull: "接近充满，充电减速"
        case .finishingCharge: "正在完成最后充电"
        case .chargingNormally: "充电正常"
        case .notCharging: "电池未在充电"
        case .detecting: "正在检测充电功率"
        case .none: externalConnected ? "由适配器供电" :
                (socPercent <= 20 ? "低电量，请及时充电" : "未连接电源适配器")
        }
    }

    var accent: Color {
        if !externalConnected && socPercent <= 20 { return socPercent <= 10 ? .red : .orange }
        return .edisonTeal
    }
}

func powerNumber(_ watts: Double) -> String {
    String(format: "%.1f", watts)
}

struct BatteryShortcut: View {
    @ObservedObject var battery: BatteryMonitor
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        let reading = battery.smoothedReading
        let color = reading?.accent ?? .panelSecondary
        Button(action: open) {
            HStack(spacing: 5) {
                if let reading {
                    Image(nsImage: BatteryMenuIcon.image(for: reading, showPercentage: false))
                        .renderingMode(.template).resizable().frame(width: 22, height: 15)
                    Text("\(reading.socPercent)%")
                    Divider().frame(height: 11).padding(.horizontal, 1)
                    Text(reading.consumptionWatts.map { powerNumber($0) + " W" }
                         ?? (reading.externalConnected ? "— W" : "测量中")).frame(minWidth: 44)
                } else {
                    Image(systemName: "battery.0percent")
                    Text("电池")
                }
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
            }
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .padding(.horizontal, 10)
            .frame(height: 27)
            .foregroundStyle(color)
            .background(color.opacity(hovering ? 0.20 : 0.105), in: Capsule())
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hovering = $0 }
        .accessibilityLabel("查看电池与电源")
        .accessibilityValue(reading?.powerSummary ?? "电池数据暂不可用")
        .help(reading?.powerSummary ?? "查看电池与电源")
    }
}

struct BatteryDetails: View {
    @ObservedObject var battery: BatteryMonitor

    var body: some View {
        VStack(spacing: DashboardLayout.gap) {
            PanelCard(instrument: true) {
                if let reading = battery.smoothedReading {
                    PowerOverview(reading: reading, fullCharge: battery.fullCharge)
                } else {
                    Label("暂时无法读取电池数据", systemImage: "battery.0percent")
                        .foregroundStyle(Color.panelSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(height: 122)
            HStack(spacing: DashboardLayout.gap) {
                PanelCard {
                    VStack(spacing: 10) {
                        BatteryTrend(history: battery.history)
                        PanelRule()
                        EnergyList().frame(height: 105, alignment: .top)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                }
                PanelCard {
                    BatteryCondition(reading: battery.smoothedReading)
                        .padding(19)
                }
                .frame(width: 252)
            }
        }
    }
}

private struct PowerOverview: View {
    let reading: BatteryReading
    @ObservedObject var fullCharge: FullChargeSession
    @Environment(\.colorScheme) private var scheme

    private var detail: String {
        if reading.externalConnected {
            if reading.isCharging, reading.batteryChargeWatts > 0, reading.slowChargingReason == 0 {
                return "充电功率 \(powerNumber(reading.batteryChargeWatts)) W"
            }
            if !reading.isCharging, reading.socPercent < 100,
               case let .limited(limit) = fullCharge.policy, fullCharge.phase == .idle {
                return "充电上限 \(limit)%"
            }
        }
        return reading.chargeDetail
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 17) {
                gauge
                VStack(alignment: .leading, spacing: 5) {
                    Text(reading.sourceLabel)
                        .font(.system(size: 18, weight: .semibold))
                    Text(detail)
                        .foregroundStyle(Color.panelSecondary)
                    if reading.isCharging, let estimate = reading.estimate {
                        Text(estimate).foregroundStyle(Color.panelSecondary)
                    }
                    FullChargeButton(reading: reading, session: fullCharge)
                        .padding(.top, 2)
                }
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
            }
            .padding(.leading, 22)
            .frame(width: 284)
            Divider().frame(height: 62)
            if reading.externalConnected {
                let input = reading.adapterWatts.map { "输入 · \($0) W 适配器" } ?? "适配器输入"
                metric(input, symbol: "powerplug.fill", color: .edisonTeal, value: reading.deliveringWatts)
                    .help("适配器实际输入功率，标题中的瓦数为额定功率")
            } else {
                remainingTime
            }
            Divider().frame(height: 62)
            metric("系统功耗", symbol: "waveform.path.ecg",
                   color: scheme == .dark ? .signalBlue : .edisonBlue, value: reading.consumptionWatts,
                   measuring: !reading.externalConnected && reading.consumptionWatts == nil)
                .help("电池供电时优先读取整机功耗，传感器不可用时根据放电数据估算。接电时为适配器输入减去电池净充电功率")
        }
        .frame(maxHeight: .infinity)
        .task(id: reading.id) {
            guard reading.externalConnected else { return }
            await fullCharge.refreshPolicy()
        }
        .background {
            RadialGradient(colors: [reading.accent.opacity(scheme == .dark ? 0.14 : 0.10), .clear],
                           center: UnitPoint(x: 0.10, y: 0.5), startRadius: 5, endRadius: 225)
        }
    }

    private var gauge: some View {
        let tint = reading.accent
        return ZStack {
            Circle().stroke(tint.opacity(0.15), lineWidth: 8)
            if reading.socPercent > 0 {
                Circle().trim(from: 0, to: Double(reading.socPercent) / 100)
                    .stroke(LinearGradient(colors: [tint.opacity(0.72), tint],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text("\(reading.socPercent)").font(.system(size: 25, weight: .bold, design: .rounded))
                Text("%").font(.system(size: 13, weight: .semibold, design: .rounded))
            }
            .monospacedDigit()
        }
        .frame(width: 78, height: 78)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("电池电量 \(reading.socPercent)%")
    }

    private var remainingTime: some View {
        VStack(spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "clock").foregroundStyle(reading.accent)
                Text("预计可用").foregroundStyle(Color.panelSecondary)
            }.font(.system(size: 13, weight: .semibold))
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if let minutes = reading.timeRemainingMinutes, minutes > 0 {
                    if minutes >= 60 {
                        Text("\(minutes / 60)")
                        Text("时").font(.system(size: 15)).foregroundStyle(Color.panelSecondary)
                    }
                    Text("\(minutes % 60)")
                    Text("分").font(.system(size: 15)).foregroundStyle(Color.panelSecondary)
                } else {
                    Text("—").help("系统暂未提供续航估计")
                }
            }
            .font(.system(size: 32, weight: .semibold, design: .rounded).monospacedDigit())
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func metric(_ title: String, symbol: String, color: Color, value: Double?,
                        measuring: Bool = false) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(color)
                Text(title).foregroundStyle(Color.panelSecondary)
            }
            .font(.system(size: 13, weight: .semibold))
            if measuring {
                Text("测量中").font(.system(size: 20, weight: .semibold)).frame(height: 38)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value.map(powerNumber) ?? "—")
                        .font(.system(size: 32, weight: .semibold, design: .rounded).monospacedDigit())
                    Text("W").font(.system(size: 16, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.panelSecondary)
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

private struct BatteryCondition: View {
    let reading: BatteryReading?

    var body: some View {
        let health = reading?.batteryHealth
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: "heart.fill").foregroundStyle(Color.edisonTeal)
                Text("电池健康").font(.system(size: 14, weight: .semibold))
                Spacer()
                Text(health.map { String(format: "%.0f%%", $0) } ?? "—")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
            .help("满充容量与设计容量的比值，可能高于 100%，与系统设置的口径可能不同")
            GeometryReader { frame in
                Capsule().fill(Color.edisonTeal.opacity(0.14))
                    .overlay(alignment: .leading) {
                        Capsule().fill(Color.edisonTeal)
                            .frame(width: frame.size.width * min(1, (health ?? 0) / 100))
                    }
            }
            .frame(height: 6)
            .padding(.top, 11).padding(.bottom, 8)
            HStack {
                Text("满充 / 设计")
                Spacer()
                Text("\(capacity(reading?.nominalChargeCapacity)) / \(capacity(reading?.designCapacity)) mAh")
                    .monospacedDigit()
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color.panelSecondary)
            PanelRule().padding(.vertical, 15)
            row("arrow.triangle.2.circlepath", "循环次数", reading.map { "\($0.cycleCount) 次" })
            row("thermometer.medium", "电池温度", reading?.temperatureCelsius.map { String(format: "%.1f °C", $0) })
            row("bolt.circle", "电压", reading.map { String(format: "%.2f V", $0.voltageVolts) })
            row("waveform", "净电流", reading.map { String(format: "%.2f A", $0.amperageAmps) })
                .help("流入电池为正，放电为负。接通电源且电量保持不变时可能为 0 A")
        }
    }

    private func capacity(_ value: Int?) -> String {
        guard let value, value > 0 else { return "—" }
        return String(value)
    }

    private func row(_ symbol: String, _ label: String, _ value: String?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 16)
            Text(label)
            Spacer()
            Text(value ?? "—").foregroundStyle(Color.primary).fontWeight(.semibold).monospacedDigit()
        }
        .font(.system(size: 13))
        .foregroundStyle(Color.panelSecondary)
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

private struct EnergyList: View {
    @StateObject private var monitor = EnergyHogMonitor()

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Image(systemName: "bolt.fill").foregroundStyle(Color.edisonViolet)
                Text("高耗能应用").font(.system(size: 14, weight: .semibold))
                Spacer()
                Text("按 CPU 占用估算").font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.panelSecondary)
            }
            .help("列出 CPU 占用至少 5% 的前三个应用。多核合计可能超过 100%")
            .padding(.bottom, 3)
            if monitor.hogs.isEmpty {
                Text(monitor.state == .loading ? "正在读取…" :
                     (monitor.state == .ready ? "当前没有高占用应用" : "暂时无法读取应用占用"))
                    .foregroundStyle(Color.panelSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForEach(monitor.hogs) { app in
                    HStack(spacing: 8) {
                        Group {
                            if let icon = app.icon { Image(nsImage: icon).resizable() }
                            else { Image(systemName: "app") }
                        }.frame(width: 20, height: 20)
                        Text(app.name).lineLimit(1).truncationMode(.middle).help(app.name)
                        Spacer()
                        Text(String(format: "%.1f%%", app.cpu)).monospacedDigit().fontWeight(.medium)
                    }
                    .frame(height: 23)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .font(.system(size: 13))
        .task { await monitor.poll() }
    }
}
