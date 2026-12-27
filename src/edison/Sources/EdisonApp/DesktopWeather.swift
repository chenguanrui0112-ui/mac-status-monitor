import SwiftUI

struct DesktopWeather: View {
    @ObservedObject var store: WeatherStore
    @Binding var choosingLocation: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            header
            if let forecast = store.snapshot {
                current(forecast)
                    .frame(height: 50)
                    .padding(.bottom, 4)
                PanelRule()
                HStack(spacing: 0) {
                    ForEach(forecast.hourly) { reading in
                        if reading.id != forecast.hourly.first?.id { Spacer(minLength: 0) }
                        hour(reading)
                    }
                }
                .padding(.top, 7)
            } else {
                placeholder
            }
        }
        .lineLimit(1)
        .padding(.top, 12)
        .padding(.bottom, 12)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button { choosingLocation = true } label: {
                HStack(spacing: 5) {
                    Text(store.location.name)
                        .font(.system(size: 15, weight: .semibold))
                        .minimumScaleFactor(0.82)
                    Image(systemName: store.usesCurrentLocation && !store.locationDenied ? "location.fill" : "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.panelSecondary)
                }
                .frame(height: 23)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(store.location.name) · \(store.location.detail) · 更换地点")
            .accessibilityLabel("更换天气地点，当前为\(store.location.name)")
            .popover(isPresented: $choosingLocation) { WeatherLocationPicker(store: store) }

            Spacer(minLength: 0)
            HStack(spacing: 7) {
                if let forecast = store.snapshot {
                    let time = forecast.updatedAt.formatted(
                        Date.FormatStyle(timeZone: forecast.timeZone)
                            .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
                    )
                    if store.errorMessage != nil {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color.quotaAmber)
                            .help("刷新失败，正显示缓存的天气")
                    }
                    Link(destination: URL(string: "https://open-meteo.com/")!) {
                        Text(time).monospacedDigit()
                    }
                    .buttonStyle(.plain)
                    .help("当地时间 \(time) 更新 · Open-Meteo")
                    .accessibilityLabel("当地时间 \(time) 更新，查看天气数据来源")
                }
                PanelIconButton(name: "刷新天气", size: 23, action: store.refresh) {
                    if store.isRefreshing || store.isLocating {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(store.isRefreshing || store.isLocating)
            }
            .fixedSize()
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color.panelSecondary)
        }
    }

    private func current(_ forecast: WeatherSnapshot) -> some View {
        let reading = forecast.current
        return HStack(spacing: 12) {
            Text("\(reading.temperature)°")
                .font(.system(size: 40, weight: .medium, design: .rounded).monospacedDigit())
                .minimumScaleFactor(0.78)
            symbol(reading, size: 28)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 3) {
                Text(reading.condition).font(.system(size: 14, weight: .semibold))
                Text("最高 \(forecast.high)°   最低 \(forecast.low)°")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color.panelSecondary)
                    .minimumScaleFactor(0.85)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func hour(_ reading: WeatherReading) -> some View {
        VStack(spacing: 3) {
            Text("\(reading.hour)时")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(Color.panelSecondary)
            symbol(reading, size: 15).frame(height: 18)
            Text("\(reading.temperature)°")
                .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                .minimumScaleFactor(0.8)
        }
        .frame(width: 36)
        .help(reading.condition)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(reading.hour)时，\(reading.condition)，\(reading.temperature) 摄氏度")
    }

    private func symbol(_ reading: WeatherReading, size: CGFloat) -> some View {
        // Multicolor cloud and moon glyphs stay white on a light, opaque background.
        Image(systemName: reading.symbol)
            .symbolRenderingMode(scheme == .light ? .monochrome : .multicolor)
            .foregroundStyle(scheme == .light ? Color.edisonBlue : .primary)
            .font(.system(size: size, weight: .medium))
            .accessibilityHidden(true)
    }

    @ViewBuilder private var placeholder: some View {
        VStack(spacing: 8) {
            if store.isLocating {
                Label("正在定位…", systemImage: "location.fill")
            } else if let message = store.errorMessage, !store.isRefreshing {
                Label(message, systemImage: "exclamationmark.triangle")
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.85)
                HStack(spacing: 10) {
                    if store.locationDenied {
                        Button("打开定位设置", action: openLocationSettings)
                    } else {
                        Button("重新加载", action: store.refresh)
                    }
                    Button("选择城市") { choosingLocation = true }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Label("正在获取天气…", systemImage: "cloud")
            }
        }
        .foregroundStyle(Color.panelSecondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private func openLocationSettings() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
        NSWorkspace.shared.open(url)
    }
}

struct WeatherLocationPicker: View {
    @ObservedObject var store: WeatherStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var submitted: String?
    @State private var matches = [WeatherLocation]()
    @State private var message: String?

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSearch: Bool { (2...100).contains(term.count) && submitted == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("天气地点").font(.headline)
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Button {
                store.useCurrentLocation()
                dismiss()
                if store.locationDenied { openLocationSettings() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "location.fill").foregroundStyle(Color.edisonBlue)
                    Text("使用当前位置")
                    Spacer(minLength: 5)
                    if store.usesCurrentLocation {
                        if store.locationDenied {
                            Text("打开定位设置").foregroundStyle(.secondary)
                        } else {
                            Text(store.isLocating ? "正在定位…" : store.location.name)
                                .foregroundStyle(.secondary).lineLimit(1)
                            Image(systemName: "checkmark").foregroundStyle(Color.edisonBlue)
                        }
                    }
                }
                .frame(height: 25)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Divider()
            HStack {
                TextField("搜索城市或区县", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onSubmit { if canSearch { submitted = term } }
                    .onChange(of: query) {
                        submitted = nil
                        matches = []
                        message = nil
                    }
                Button("搜索") { submitted = term }
                    .disabled(!canSearch)
            }
            if submitted != nil {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("正在搜索…")
                }
            } else if let message {
                Text(message).foregroundStyle(.secondary)
            } else if !matches.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(matches) { location in row(location) }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: CGFloat(min(4, matches.count)) * 42)
            } else if !store.usesCurrentLocation {
                row(store.location)
            }
        }
        .controlSize(.regular)
        .font(.body)
        .lineLimit(nil)
        .padding(16)
        .frame(width: 308)
        .onAppear { focused = true }
        .task(id: submitted) {
            guard let search = submitted else { return }
            do {
                let places = try await store.search(search)
                guard !Task.isCancelled else { return }
                matches = places
                message = places.isEmpty ? "没有找到该地点，试试附近的城市。" : nil
            } catch {
                guard !Task.isCancelled else { return }
                message = "搜索失败，请检查网络后重试。"
            }
            submitted = nil
        }
    }

    private func select(_ location: WeatherLocation) {
        store.select(location)
        dismiss()
    }

    private func row(_ location: WeatherLocation) -> some View {
        Button { select(location) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(location.name).fontWeight(.medium)
                    Text(location.detail).font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 5)
                if !store.usesCurrentLocation && location.id == store.location.id {
                    Image(systemName: "checkmark").foregroundStyle(Color.edisonBlue)
                }
            }
            .frame(height: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(location.name) · \(location.detail)")
    }
}
