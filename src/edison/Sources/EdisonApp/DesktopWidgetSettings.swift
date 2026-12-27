import SwiftUI

private extension DesktopWidgetKind {
    var detail: String {
        switch self {
        case .resources: "CPU、GPU、内存曲线与温度"
        case .power: "Mac 电量、功耗和 AirPods"
        case .quota: "Codex、Gemini 和 YouTu"
        case .todos: "提醒事项和久坐计时"
        case .weather: "自动定位或手选城市"
        case .usage: "iPhone 或全部设备的今日时长"
        }
    }

    var accent: Color {
        switch self {
        case .resources: .edisonBlue
        case .power: .edisonTeal
        case .quota: .edisonViolet
        case .todos: .quotaAmber
        case .weather: .edisonBlue
        case .usage: .edisonViolet
        }
    }
}

struct DesktopWidgetSettings: View {
    @EnvironmentObject private var widgets: DesktopWidgetController

    var body: some View {
        let prefs = widgets.preferences
        VStack(alignment: .leading, spacing: 9) {
            Toggle(isOn: Binding(get: { !prefs.displayed.isEmpty }, set: widgets.setVisible)) {
                Label("桌面小组件", systemImage: "rectangle.grid.2x2")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            PanelRule()
            HStack {
                Text("组件外观")
                Spacer()
                Picker("组件外观", selection: Binding(get: { widgets.appearance }, set: widgets.setAppearance)) {
                    ForEach(DesktopWidgetAppearance.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 190)
                .help("自动模式下，显示桌面时为彩色，使用其他窗口时淡化为单色")
            }
            ForEach(DesktopWidgetKind.allCases) { kind in
                HStack(spacing: 10) {
                    Image(systemName: kind.symbol)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(kind.accent)
                        .frame(width: 32, height: 32)
                        .background(kind.accent.opacity(0.12), in: .rect(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.title).fontWeight(.semibold)
                        Text(kind.detail).font(.system(size: 11)).foregroundStyle(Color.panelSecondary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 0)
                    if kind == .weather { WeatherLocationButton(store: widgets.weather) }
                    Toggle(kind.title, isOn: Binding(
                        get: { prefs.selected.contains(kind) },
                        set: { widgets.setDisplayed(kind, $0) }
                    ))
                    .labelsHidden()
                    .disabled(prefs.hidden)
                }
            }
            Spacer(minLength: 0)
            PanelRule()
            HStack {
                Toggle("锁定位置", isOn: Binding(get: { prefs.locked }, set: widgets.setLocked))
                    .toggleStyle(.checkbox)
                Spacer()
                Button("对齐系统组件", systemImage: "square.grid.2x2", action: widgets.resetPositions)
                    .help("在主屏按系统小组件的位置重新排列，没有系统组件时从左上角开始")
                    .disabled(prefs.locked || prefs.displayed.isEmpty)
            }
            Text(positionHint(prefs))
                .font(.system(size: 12))
                .foregroundStyle(Color.panelSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 13, weight: .medium))
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    private func positionHint(_ prefs: DesktopWidgetPreferences) -> String {
        if prefs.hidden { return "已隐藏全部组件，再次开启会恢复原来的选择。" }
        if prefs.waitingForFirstRow == true { return "移除上方两个系统组件后，新卡片会自动补位。" }
        return prefs.locked ? "位置已锁定。右键点击组件可移除或解锁。" : "拖动组件上沿调整位置，右键点击可移除。"
    }
}

private struct WeatherLocationButton: View {
    @ObservedObject var store: WeatherStore
    @State private var choosingLocation = false

    var body: some View {
        Button { choosingLocation = true } label: {
            HStack(spacing: 3) {
                Text(store.location.name).lineLimit(1).frame(maxWidth: 66, alignment: .trailing)
                Image(systemName: store.usesCurrentLocation && !store.locationDenied ? "location.fill" : "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.edisonBlue)
        }
        .buttonStyle(.plain)
        .help("更换天气地点")
        .popover(isPresented: $choosingLocation) { WeatherLocationPicker(store: store) }
    }
}

struct DesktopWidgetMenuButton: View {
    @ObservedObject var widgets: DesktopWidgetController
    let kind: DesktopWidgetKind

    var body: some View {
        let present = widgets.preferences.displayed.contains(kind)
        Button(present ? "从桌面移除“\(kind.title)”" : "将“\(kind.title)”添加到桌面",
               systemImage: present ? "minus.circle" : "plus.rectangle.on.rectangle") {
            widgets.setDisplayed(kind, !present)
        }
    }
}
