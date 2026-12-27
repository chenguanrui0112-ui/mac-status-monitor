import SwiftUI

enum MetricChartStyle {
    case cpu, gpu, memory

    var title: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "内存"
        }
    }

    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .gpu: "square.stack.3d.up"
        case .memory: "memorychip"
        }
    }

    func color(onPanel: Bool) -> Color {
        switch self {
        case .cpu: onPanel ? .edisonBlue : .signalBlue
        case .gpu: onPanel ? .edisonViolet : .signalViolet
        case .memory: onPanel ? .edisonTeal : .signalMint
        }
    }

    func value(_ point: MetricPoint) -> Double {
        self == .cpu ? point.primary + point.secondary : point.primary
    }
}

struct MetricChart: View {
    let points: [MetricPoint]
    let style: MetricChartStyle
    let onPanel: Bool
    @Environment(\.colorScheme) private var scheme
    @State private var pointerX: CGFloat?
    private let inset: CGFloat = 5

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let color = style.color(onPanel: onPanel)
            let index = selection(width: size.width)
            Canvas { context, size in
                drawGrid(in: &context, size: size)
                guard !points.isEmpty else { return }
                let positions = points.indices.map { i in
                    let fraction = points.count == 1 ? 1 : CGFloat(i) / CGFloat(points.count - 1)
                    let value = CGFloat(min(100, max(0, style.value(points[i])))) / 100
                    return CGPoint(x: inset + fraction * (size.width - 2 * inset),
                                   y: inset + (1 - value) * (size.height - 2 * inset))
                }
                drawSeries(positions, color: color, in: &context, size: size)
                let focus = positions[index ?? (positions.count - 1)]
                if index != nil {
                    var marker = Path()
                    marker.move(to: CGPoint(x: focus.x, y: 0))
                    marker.addLine(to: CGPoint(x: focus.x, y: size.height))
                    context.stroke(marker, with: .color(color.opacity(0.6)), lineWidth: 1)
                }
                let dot = CGRect(x: focus.x - 2.6, y: focus.y - 2.6, width: 5.2, height: 5.2)
                context.fill(Path(ellipseIn: dot.insetBy(dx: -2.4, dy: -2.4)), with: .color(color.opacity(0.23)))
                context.fill(Path(ellipseIn: dot), with: .color(color))
            }
            .overlay(alignment: (pointerX ?? 0) < size.width / 2 ? .topTrailing : .topLeading) {
                if let index {
                    let point = points[index]
                    Text("\(point.date.formatted(date: .omitted, time: .standard))  ·  \(percent(style.value(point)))%")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.78)
                        .padding(.horizontal, size.width < 115 ? 3 : 7)
                        .padding(.vertical, 3)
                        .foregroundStyle(.white)
                        .background(.black.opacity(0.82), in: Capsule())
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location): pointerX = location.x
                case .ended: pointerX = nil
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func selection(width: CGFloat) -> Int? {
        guard let pointerX, !points.isEmpty, width > 2 * inset else { return nil }
        let fraction = min(1, max(0, (pointerX - inset) / (width - 2 * inset)))
        return Int((fraction * CGFloat(points.count - 1)).rounded())
    }

    private func drawGrid(in context: inout GraphicsContext, size: CGSize) {
        var grid = Path()
        for i in 0...2 {
            let y = inset + CGFloat(i) * (size.height - 2 * inset) / 2
            grid.move(to: CGPoint(x: inset, y: y))
            grid.addLine(to: CGPoint(x: size.width - inset, y: y))
        }
        let ink = onPanel ? Color.panelSecondary : Color.white
        context.stroke(grid, with: .color(ink.opacity(0.15)), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
    }

    private func drawSeries(_ positions: [CGPoint], color: Color, in context: inout GraphicsContext, size: CGSize) {
        guard let first = positions.first, let last = positions.last, positions.count > 1 else { return }
        var line = Path()
        line.move(to: first)
        // Keep the curve inside each sample interval, including at sharp peaks.
        for (a, b) in zip(positions, positions.dropFirst()) {
            let dx = (b.x - a.x) * 0.36
            line.addCurve(to: b, control1: CGPoint(x: a.x + dx, y: a.y),
                          control2: CGPoint(x: b.x - dx, y: b.y))
        }
        var fill = line
        fill.addLine(to: CGPoint(x: last.x, y: size.height))
        fill.addLine(to: CGPoint(x: first.x, y: size.height))
        fill.closeSubpath()
        context.fill(fill, with: .linearGradient(
            Gradient(colors: [color.opacity(scheme == .light ? 0.24 : 0.40), color.opacity(0.015)]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)
        ))
        context.stroke(line, with: .color(color),
                       style: StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round))
    }
}
