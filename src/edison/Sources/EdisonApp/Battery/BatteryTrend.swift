import Charts
import SwiftUI

enum BatteryMeasure: String, CaseIterable {
    case watts = "系统功耗"
    case charge = "电池电量"

    var color: Color { self == .watts ? .edisonBlue : .edisonTeal }
    var unit: String { self == .watts ? " W" : "%" }
}

struct BatterySeries {
    struct Point: Identifiable {
        let id: UUID
        let date: Date
        let value: Double
        let section: Int
    }

    let points: [Point]
    let domain: ClosedRange<Date>
    let upperBound: Double
    let measure: BatteryMeasure

    init(history: [BatteryReading], measure: BatteryMeasure, minutes: Int, end: Date) {
        self.measure = measure
        let start = end.addingTimeInterval(-Double(minutes) * 60)
        domain = start...end
        var output = [Point]()
        var smoother = BatterySmoother()
        var section = 0
        for reading in history where reading.timestamp >= start && reading.timestamp <= end {
            let watts = smoother.add(reading)?.consumptionWatts
            guard let value = measure == .charge ? Double(reading.socPercent) : watts else {
                section += 1
                continue
            }
            if let last = output.last {
                // Older readings are saved at one-minute intervals. Do not bridge a sleep gap.
                let limit: TimeInterval = end.timeIntervalSince(last.date) >= 3600 ? 125 : 16
                if reading.timestamp.timeIntervalSince(last.date) > limit { section += 1 }
            }
            output.append(Point(id: reading.id, date: reading.timestamp, value: value, section: section))
        }
        points = output
        let peak = points.map(\.value).max() ?? 0
        upperBound = measure == .charge ? 100 : max(5, (peak / 5).rounded(.up) * 5)
    }

    func nearest(to date: Date) -> Point? {
        guard let point = points.min(by: {
            abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
        }) else { return nil }
        let tolerance: TimeInterval = domain.upperBound.timeIntervalSince(point.date) >= 3600 ? 65 : 15
        return abs(point.date.timeIntervalSince(date)) <= tolerance ? point : nil
    }
}

struct BatteryTrend: View {
    let history: [BatteryReading]
    @State private var measure = BatteryMeasure.watts
    @State private var minutes = 15

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Menu {
                    Picker("趋势", selection: $measure) {
                        ForEach(BatteryMeasure.allCases, id: \.self) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }.pickerStyle(.inline)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chart.xyaxis.line").foregroundStyle(measure.color)
                        Text(measure == .watts ? "功耗趋势" : "电量趋势")
                            .font(.system(size: 14, weight: .semibold))
                    }.contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
                .help("切换系统功耗与电池电量")
                Spacer()
                Picker("时间范围", selection: $minutes) {
                    Text("15 分钟").tag(15)
                    Text("1 小时").tag(60)
                    Text("3 小时").tag(180)
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).frame(width: 185)
            }
            let series = BatterySeries(history: history, measure: measure, minutes: minutes, end: Date())
            BatteryChart(series: series).id("\(measure)-\(minutes)")
        }
    }
}

private struct BatteryChart: View {
    let series: BatterySeries
    @State private var hoveredDate: Date?

    var body: some View {
        let tint = series.measure.color
        let hover = hoveredDate.flatMap(series.nearest)
        let end = series.domain.upperBound
        let start = series.domain.lowerBound
        let midpoint = start.addingTimeInterval(end.timeIntervalSince(start) / 2)
        VStack(spacing: 2) {
            Chart {
                ForEach(series.points) { point in
                    AreaMark(x: .value("时间", point.date), y: .value("读数", point.value),
                             series: .value("连续采样", point.section), stacking: .unstacked)
                        .interpolationMethod(.monotone)
                        .foregroundStyle(LinearGradient(colors: [tint.opacity(0.34), tint.opacity(0.025)],
                                                        startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("时间", point.date), y: .value("读数", point.value),
                             series: .value("连续采样", point.section))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round))
                        .foregroundStyle(tint)
                }
                if let hover {
                    RuleMark(x: .value("时间", hover.date))
                        .foregroundStyle(tint.opacity(0.5))
                }
                if let focus = hover ?? series.points.last {
                    PointMark(x: .value("时间", focus.date), y: .value("读数", focus.value))
                        .symbolSize(34).foregroundStyle(tint)
                }
            }
            .chartLegend(.hidden)
            .chartXScale(domain: series.domain, range: .plotDimension(startPadding: 4, endPadding: 4))
            .chartYScale(domain: 0...series.upperBound, range: .plotDimension(startPadding: 5, endPadding: 6))
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, series.upperBound / 2, series.upperBound]) { mark in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                        .foregroundStyle(Color.panelSecondary.opacity(0.23))
                    if let n = mark.as(Double.self) {
                        AxisValueLabel(anchor: .trailing) {
                            Text(n.formatted(.number.precision(.fractionLength(0...1))) + series.measure.unit)
                                .foregroundStyle(Color.panelSecondary)
                                .font(.system(size: 10).monospacedDigit())
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    if let anchor = proxy.plotFrame {
                        let plot = geo[anchor]
                        Color.clear.contentShape(Rectangle())
                            .onContinuousHover { phase in
                                if case .active(let point) = phase, plot.contains(point) {
                                    hoveredDate = proxy.value(atX: point.x - plot.minX)
                                } else {
                                    hoveredDate = nil
                                }
                            }
                    }
                }
            }
            .overlay(alignment: (hover?.date ?? end) < midpoint ? .topTrailing : .topLeading) {
                if let hover {
                    let value = series.measure == .charge ? String(format: "%.0f", hover.value) : powerNumber(hover.value)
                    Text(hover.date.formatted(date: .omitted, time: .standard) + "  ·  " + value + series.measure.unit)
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .foregroundStyle(.white)
                        .background(.black.opacity(0.8), in: Capsule())
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if series.points.isEmpty {
                    Text("此时段暂无读数").font(.caption).foregroundStyle(Color.panelSecondary)
                }
            }
            HStack {
                Text(quotaUpdateTime(start))
                Spacer()
                Text(quotaUpdateTime(midpoint))
                Spacer()
                Text(quotaUpdateTime(end))
            }
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(Color.panelSecondary)
            .padding(.leading, 33)
        }
    }
}
