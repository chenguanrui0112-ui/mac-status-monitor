import AppKit

/// The iPhone notification / mirroring cache isn't a LaunchServices registry.
/// Look only for AppPlaceholderSync's app stubs. Validate the ID inside the
/// bundle as well as the containing directory. No network access here.
actor MirroredAppIcons {
    struct App: Sendable {
        let url: URL
        let title: String
        let artwork: URL?
    }

    static let shared = MirroredAppIcons()
    private let containers: URL
    private var roots: [URL] = []
    private var checkedAt = Date.distantPast

    init(containers: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Daemon Containers", isDirectory: true)) {
        self.containers = containers
    }

    private func folders(_ parent: URL) -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        let urls = try? FileManager.default.contentsOfDirectory(
            at: parent, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        return (urls ?? []).filter { url in
            guard let info = try? url.resourceValues(forKeys: keys) else { return false }
            return info.isDirectory == true && info.isSymbolicLink != true
        }
    }

    func find(_ bundleID: String) -> App? {
        let id = bundleID.lowercased()
        guard !id.isEmpty, !id.hasPrefix("."), !id.contains("/"), !Task.isCancelled else { return nil }
        // Cache only the root folders. Avoid retaining an inventory of apps.
        if Date().timeIntervalSince(checkedAt) > 600 {
            roots = folders(containers).compactMap { container -> URL? in
                let url = container.appendingPathComponent("Data/Library/Caches/Placeholders-v2.noindex")
                guard FileManager.default.fileExists(atPath: url.path),
                      url.resolvingSymlinksInPath().path == url.path else { return nil }
                return url
            }
            checkedAt = Date()
        }
        for root in roots {
            let matches = folders(root).filter {
                let key = $0.lastPathComponent.lowercased()
                return key == id || key.hasPrefix(id + "-") || key == id + ".app"
            }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending }
            for match in matches {
                let bundles = match.pathExtension == "app" ? [match] : folders(match)
                for url in bundles where url.pathExtension == "app" {
                    if Task.isCancelled { return nil }
                    if let app = Self.stub(url, matching: id) { return app }
                }
            }
        }
        return nil
    }

    private static func stub(_ url: URL, matching id: String) -> App? {
        func usable(_ file: URL, limit: Int) -> Bool {
            guard file.resolvingSymlinksInPath().path == file.path,
                  let metadata = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  metadata.isRegularFile == true, let size = metadata.fileSize else { return false }
            return (1...limit).contains(size)
        }
        for prefix in ["Contents/", ""] {
            let plist = url.appendingPathComponent(prefix + "Info.plist")
            guard usable(plist, limit: 512_000), let data = try? Data(contentsOf: plist),
                  let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  (info["CFBundleIdentifier"] as? String)?.lowercased() == id else { continue }
            let title = [info["CFBundleDisplayName"] as? String, info["CFBundleName"] as? String]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty } ?? url.deletingPathExtension().lastPathComponent
            let folder = prefix.isEmpty ? url : url.appendingPathComponent("Contents/Resources")
            let icons = info["CFBundleIcons"] as? [String: Any]
            let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
            var names = [info["CFBundleIconFile"] as? String, info["CFBundleIconName"] as? String].compactMap { $0 }
            names += (primary?["CFBundleIconFiles"] as? [String] ?? []).reversed()
            names += info["CFBundleIconFiles"] as? [String] ?? []
            names += ["AppIcon", "Icon"]
            for name in names.prefix(16) where !name.isEmpty && !name.contains("/") && !name.hasPrefix(".") {
                let file = name as NSString
                let base = folder.appendingPathComponent(file.deletingPathExtension)
                for suffix in [".icns", "@3x.png", "@2x.png", ".png"] {
                    let icon = folder.appendingPathComponent(base.lastPathComponent + suffix)
                    if usable(icon, limit: 4_000_000) {
                        return App(url: url, title: title, artwork: icon)
                    }
                }
            }
            return App(url: url, title: title, artwork: nil)
        }
        return nil
    }
}

/// Local identities take priority. Only an unresolved app that actually
/// contributed time from a different device may reach the App Store.
@MainActor
struct UsageAppIdentity {
    let title: String
    let image: NSImage
    let square: Bool
    let productURL: URL?

    init(title: String, image: NSImage, square: Bool = false, productURL: URL? = nil) {
        self.title = title
        self.image = image
        self.square = square
        self.productURL = productURL
    }

    init?(store icon: StoreAppIcon) {
        guard let url = icon.productURL, let image = NSImage(data: icon.artwork) else { return nil }
        self.init(title: icon.title, image: image, square: true, productURL: url)
    }

    static func local(_ id: String) async -> UsageAppIdentity? {
        let workspace = NSWorkspace.shared
        if let url = workspace.urlForApplication(withBundleIdentifier: id) {
            let title = FileManager.default.displayName(atPath: url.path)
                .replacingOccurrences(of: ".app", with: "", options: [.anchored, .backwards])
            return .init(title: title, image: workspace.icon(forFile: url.path))
        }
        if let counterpart = UsageDisplay.macCounterparts[id.lowercased()],
           let url = workspace.urlForApplication(withBundleIdentifier: counterpart) {
            return .init(title: UsageDisplay.appLabel(id), image: workspace.icon(forFile: url.path))
        }
        if let stub = await MirroredAppIcons.shared.find(id),
           let artwork = stub.artwork, let image = NSImage(contentsOf: artwork) {
            return .init(title: stub.title, image: image, square: artwork.pathExtension == "png")
        }
        return nil
    }
}
