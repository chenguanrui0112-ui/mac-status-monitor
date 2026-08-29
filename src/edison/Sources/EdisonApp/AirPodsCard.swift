import AppKit
import SwiftUI

struct AirPodsCard: View {
    let snapshot: AirPodsSnapshot

    var body: some View {
        GlassCard(height: 172) {
            VStack(alignment: .leading, spacing: 11) {
                CardHeader(
                    icon: "airpodspro",
                    title: "AirPods",
                    trailing: snapshot.isConnected ? "已连接" : "未连接"
                )
                Text(snapshot.name)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if snapshot.isConnected {
                    HStack(spacing: 12) {
                        AirPodsPartView(kind: .left, part: snapshot.left)
                        AirPodsPartView(kind: .right, part: snapshot.right)
                        AirPodsPartView(kind: .case, part: snapshot.caseBattery)
                    }
                    .padding(.top, 16)
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "airpodspro")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text("未连接")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

private struct AirPodsPartView: View {
    enum Kind: Equatable {
        case left, right, `case`
    }

    let kind: Kind
    let part: AirPodsPart

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 3) {
                AirPodsOfficialIcon(kind: kind)
                    .frame(width: 24, height: 24)
                if part.isCharging == true {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(.green)
                }
                Spacer(minLength: 2)
                Text(part.level.map { "\($0)%" } ?? "—")
                    .font(.caption.monospacedDigit())
            }
            AirPodsBatteryBar(level: part.level)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct AirPodsBatteryBar: View {
    let level: Int?

    var body: some View {
        GeometryReader { proxy in
            let fraction = CGFloat(min(max(level ?? 0, 0), 100)) / 100
            Capsule()
                .fill(.primary.opacity(0.10))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(.green)
                        .frame(width: proxy.size.width * fraction)
                }
        }
        .frame(height: 10)
        .opacity(level == nil ? 0.28 : 1)
    }
}

private struct AirPodsOfficialIcon: View {
    let kind: AirPodsPartView.Kind

    var body: some View {
        switch kind {
        case .left, .right:
            AirPodsAssetIcon(
                resourceName: kind == .left ? "airpodspro-left" : "airpodspro-right"
            )
        case .case:
            AirPodsAssetIcon(resourceName: "airpodspro-case")
        }
    }
}

private struct AirPodsAssetIcon: View {
    let resourceName: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let image = bundledImage {
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(iconColor)
        } else {
            Image(systemName: "questionmark.app")
                .resizable()
                .scaledToFit()
                .foregroundStyle(.secondary)
        }
    }

    private var bundledImage: NSImage? {
        guard let url = Bundle.main.resourceURL?
            .appendingPathComponent("edison_EdisonApp.bundle", isDirectory: true)
            .appendingPathComponent(resourceName)
            .appendingPathExtension("svg"),
            let image = NSImage(contentsOf: url) else {
            return nil
        }
        image.isTemplate = true
        return image
    }

    private var iconColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.72) : Color.black.opacity(0.58)
    }
}
