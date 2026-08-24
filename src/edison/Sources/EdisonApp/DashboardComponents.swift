import SwiftUI

struct GlassCard<Content: View>: View {
    let height: CGFloat
    let content: Content

    init(height: CGFloat, @ViewBuilder content: () -> Content) {
        self.height = height
        self.content = content()
    }

    var body: some View {
        content
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .topLeading)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

struct CardHeader: View {
    let icon: String
    let title: String
    var trailing: String?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.title3.weight(.medium))
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }
}

extension Color {
    static let metricBlue = Color(red: 0.25, green: 0.64, blue: 0.92)
    static let metricRed = Color(red: 0.94, green: 0.29, blue: 0.36)
    static let metricTeal = Color(red: 0.20, green: 0.76, blue: 0.73)
}

