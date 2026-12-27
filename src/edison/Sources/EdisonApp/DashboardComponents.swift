import SwiftUI

enum DashboardLayout {
    static let gap: CGFloat = 12
    static let overviewHeight: CGFloat = 156
    static let utilitiesHeight: CGFloat = 244
    static let bodyHeight = overviewHeight + gap + utilitiesHeight
    static let corner: CGFloat = 20
}

extension Color {
    static let signalBlue = Color(red: 0.35, green: 0.79, blue: 1)
    static let signalViolet = Color(red: 0.72, green: 0.62, blue: 1)
    static let signalMint = Color(red: 0.30, green: 0.89, blue: 0.76)

    static let edisonBlue = adaptive(light: 0x265EDD, dark: 0x80AFFF)
    static let edisonViolet = adaptive(light: 0x7952DD, dark: 0xB398FF)
    static let edisonTeal = adaptive(light: 0x008479, dark: 0x4CE1BE)
    static let quotaAmber = adaptive(light: 0xB5791D, dark: 0xE5B86D)
    static let quotaCoral = adaptive(light: 0xC65348, dark: 0xEE9186)
    static let panelBase = adaptive(light: 0xEEF1F6, dark: 0x14161D)
    static let panelCard = adaptive(light: 0xFFFFFF, dark: 0x22252E)
    static let panelSecondary = adaptive(light: 0x3D485C, dark: 0xD2DBE9)

    private static func adaptive(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

struct PanelOverlayBackground<S: Shape>: View {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            shape.fill(Color.panelCard)
        } else {
            shape.fill(Color.panelCard.opacity(0.34))
                .glassEffect(.regular, in: shape)
        }
    }
}

struct PanelCard<Content: View>: View {
    var instrument = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipShape(.rect(cornerRadius: DashboardLayout.corner))
            .modifier(PanelSectionBackground(corner: DashboardLayout.corner, instrument: instrument))
    }
}

// Let the window supply the glass. Sections only add contrast over that backdrop.
struct PanelSectionBackground: ViewModifier {
    let corner: CGFloat
    var instrument = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        content
            .background {
                if instrument && scheme == .dark {
                    shape.fill(LinearGradient(
                        colors: [Color(red: 0.088, green: 0.135, blue: 0.22),
                                 Color(red: 0.083, green: 0.094, blue: 0.166),
                                 Color(red: 0.073, green: 0.151, blue: 0.186)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                    .opacity(reduceTransparency ? 1 : 0.12)
                } else if reduceTransparency {
                    shape.fill(Color.panelCard)
                } else {
                    shape.fill(.white.opacity(scheme == .dark ? 0.045 : 0.34))
                }
            }
            .overlay {
                shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.32 : 0.065), lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

struct PanelIconButton<Label: View>: View {
    let name: String
    var size: CGFloat = 28
    var filled = false
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label()
                .font(.system(size: size * 0.47, weight: .medium))
                .frame(width: size, height: size)
                .background(.primary.opacity(hovering ? 0.12 : (filled ? 0.065 : 0)), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(name)
        .help(name)
    }
}

struct PanelRule: View {
    var body: some View {
        Rectangle().fill(.primary.opacity(0.10)).frame(height: 1)
    }
}
