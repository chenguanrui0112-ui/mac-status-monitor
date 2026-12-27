import SwiftUI

/// A single backdrop behind each surface. Keep the controls at full resolution
/// and vary the blur only when the desktop loses focus.
struct EdisonGlass: View, Animatable {
    let corner: CGFloat
    var dimming: CGFloat = 0
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var animatableData: CGFloat {
        get { dimming }
        set { dimming = newValue }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        if reduceTransparency {
            shape.fill(Color.panelBase)
        } else {
            // Scale only the backdrop to soften the wallpaper over a shorter distance.
            // Compensate its bounds and radius together so the edge stays fixed.
            let scale = 0.44 + 0.16 * dimming
            let shade = (contrast == .increased ? 0.23 : 0) + 0.085 * dimming
            GeometryReader { proxy in
                Color.clear
                    .frame(width: proxy.size.width / scale, height: proxy.size.height / scale)
                    .glassEffect(.regular, in: .rect(cornerRadius: corner / scale))
                    .scaleEffect(scale, anchor: .topLeading)
            }
            .clipShape(shape)
            .overlay { shape.fill(.black.opacity(shade)) }
            .overlay {
                let glint = contrast == .increased ? 0.58 : 0.32
                shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(glint), .white.opacity(0.09), .white.opacity(glint)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.8
                )
            }
            .allowsHitTesting(false)
        }
    }
}
