import Foundation

struct StoreAppIcon: Equatable, Codable, Sendable {
    let title: String
    let artwork: Data
    let trackID: Int
    let country: String

    var productURL: URL? {
        guard trackID > 0, country.utf8.count == 2,
              country.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) }) else { return nil }
        return URL(string: "https://apps.apple.com/\(country.lowercased())/app/id\(trackID)")
    }

    fileprivate var isValid: Bool {
        !artwork.isEmpty && artwork.count <= 256 * 1_024 && productURL != nil
            && title.utf8.count <= 1_024 && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Owned by AppStoreIcons. Records contain only public store metadata and the fetch date.
struct StoreIconCache: Sendable {
    private struct Entry: Codable, Sendable {
        let icon: StoreAppIcon
        let fetched: Date

        func valid(at now: Date, days: Int) -> Bool {
            (0..<(Double(days) * 86_400)).contains(now.timeIntervalSince(fetched))
        }
    }

    private static let maxCount = 64
    private static let maxBytes = 17 * 1_024 * 1_024
    private let file: URL?
    private var entries: [String: Entry] = [:]
    private var loaded = false

    init(file: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
        .first?.appendingPathComponent("com.edison.macstatus.monitor/StoreIcons.v1.plist")) {
        self.file = file
    }

    mutating func read(_ id: String, now: Date) -> StoreAppIcon? {
        load()
        guard let entry = entries[id.lowercased()], entry.valid(at: now, days: 30) else { return nil }
        return entry.icon
    }

    mutating func isFresh(_ id: String, now: Date) -> Bool {
        load()
        return entries[id.lowercased()]?.valid(at: now, days: 7) == true
    }

    mutating func save(_ icons: [String: StoreAppIcon], now: Date) {
        guard !icons.isEmpty, now.timeIntervalSinceReferenceDate.isFinite else { return }
        load()
        entries = entries.filter { $0.value.valid(at: now, days: 30) }
        for (id, icon) in icons where Self.validID(id) && icon.isValid {
            entries[id.lowercased()] = Entry(icon: icon, fetched: now)
        }
        if entries.count > Self.maxCount {
            let newest = entries.sorted {
                $0.value.fetched == $1.value.fetched ? $0.key < $1.key : $0.value.fetched > $1.value.fetched
            }
            for item in newest.dropFirst(Self.maxCount) { entries.removeValue(forKey: item.key) }
        }
        guard let file, file.isFileURL, let data = try? PropertyListEncoder().encode(entries),
              data.count <= Self.maxBytes else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch { /* Continue using the in-memory entries if the cache directory is unavailable. */ }
    }

    private static func validID(_ id: String) -> Bool {
        id.utf8.count <= 512 && !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private mutating func load() {
        guard !loaded else { return }
        loaded = true
        // Atomic replacement can leave a cached URL resource value pointing at the old file size.
        guard let file, file.isFileURL,
              let info = try? FileManager.default.attributesOfItem(atPath: file.path),
              info[.type] as? FileAttributeType == .typeRegular,
              let size = info[.size] as? Int, (1...Self.maxBytes).contains(size),
              let handle = try? FileHandle(forReadingFrom: file) else { return }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: size), data.count == size,
              let saved = try? PropertyListDecoder().decode([String: Entry].self, from: data),
              saved.count <= Self.maxCount else { return }
        for (id, entry) in saved where Self.validID(id) && entry.icon.isValid {
            entries[id.lowercased()] = entry
        }
    }
}
