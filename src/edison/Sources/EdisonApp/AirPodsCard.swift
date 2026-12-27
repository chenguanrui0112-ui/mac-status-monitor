import AppKit
import SwiftUI

struct AirPodsBatteryStrip: View {
    let snapshot: AirPodsSnapshot

    var body: some View {
        HStack(spacing: 8) {
            if snapshot.combined.hasReading {
                AirPodsPartView(label: "AirPods", part: snapshot.combined)
                    .help(earbudDetails)
            } else {
                if snapshot.left.hasReading {
                    AirPodsPartView(resource: "airpodspro-left", label: "左耳", part: snapshot.left)
                }
                if snapshot.right.hasReading {
                    AirPodsPartView(resource: "airpodspro-right", label: "右耳", part: snapshot.right)
                }
            }
            if snapshot.caseBattery.hasReading {
                AirPodsPartView(resource: "airpodspro-case", label: "充电盒", part: snapshot.caseBattery)
                    .help("充电盒")
            }
        }
        .fixedSize()
    }

    private var earbudDetails: String {
        let details = [("左耳", snapshot.left), ("右耳", snapshot.right)].compactMap { label, part in
            part.level.map { "\(label) \($0)%" + (part.isCharging == true ? " 充电中" : "") }
        }
        return details.isEmpty ? snapshot.name : details.joined(separator: " · ")
    }
}

private struct AirPodsPartView: View {
    var resource: String? = nil
    let label: String
    let part: AirPodsPart

    var body: some View {
        HStack(spacing: 2) {
            Group {
                if let resource {
                    AirPodsAssetIcon(resourceName: resource)
                } else {
                    Image(systemName: "airpodspro")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(Color.panelSecondary)
                }
            }
            .frame(width: 17, height: 17)
            Text(part.level.map { "\($0)%" } ?? "—")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
            if part.isCharging == true {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(.green)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue((part.level.map { "\($0)%" } ?? "电量未知") + (part.isCharging == true ? "，充电中" : ""))
    }
}

private struct AirPodsAssetIcon: View {
    let resourceName: String

    var body: some View {
        if let image = bundledImage {
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(Color.panelSecondary)
        } else {
            Image(systemName: "questionmark.app")
                .resizable()
                .scaledToFit()
                .foregroundStyle(Color.panelSecondary)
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
}
