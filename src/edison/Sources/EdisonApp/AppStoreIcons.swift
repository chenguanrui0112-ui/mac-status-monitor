import Foundation
import ImageIO
import OSLog

/// Only the identifiers of visible, unresolved apps enter this actor. It never
/// receives usage intervals, device names, account details or ranking values.
actor AppStoreIcons {
    typealias Fetch = @Sendable (URL) async throws -> Data
    static let shared = AppStoreIcons()

    private var cache: StoreIconCache
    private let fetch: Fetch
    private let clock: @Sendable () -> Date
    private let countries: [String]
    private var retryAfter: [String: Date] = [:]
    private var lookups: [Date] = []
    private static let log = Logger(subsystem: "com.edison.macstatus.monitor", category: "StoreIcons")
    private var reported: String?

    init(cache: StoreIconCache = StoreIconCache(), region: String? = Locale.current.region?.identifier,
         clock: @escaping @Sendable () -> Date = { Date() },
         fetch: @escaping Fetch = { try await AppleIconTransport.data(for: $0) }) {
        self.cache = cache
        self.clock = clock
        self.fetch = fetch
        let local = region?.lowercased() ?? ""
        countries = [local, "cn", "us"].reduce(into: []) { result, code in
            if code.utf8.count == 2, code.utf8.allSatisfy({ (97...122).contains($0) }), !result.contains(code) {
                result.append(code)
            }
        }
    }

    static func validID(_ id: String) -> Bool {
        let key = id.lowercased()
        guard id.utf8.count <= 255, !key.hasPrefix("com.apple."), !key.hasPrefix("com.edison."),
              id.contains("."), !id.contains(".."), !id.hasPrefix("."), !id.hasSuffix(".") else { return false }
        return id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 46
        }
    }

    static func title(_ name: String) -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Chinese listings often append a seasonal tagline. Preserve hyphens
        // in names such as "Wi-Fi" and "1-2-3".
        let separators = [" - ", " – ", " — ", "｜", " | ", "：", " -"]
        var end = separators.compactMap { clean.range(of: $0)?.lowerBound }.min() ?? clean.endIndex
        if let dash = clean.firstIndex(of: "-"),
           clean[..<dash].unicodeScalars.contains(where: { (0x3400...0x9fff).contains($0.value) }) {
            end = min(end, dash)
        }
        let short = clean[..<end].trimmingCharacters(in: .whitespaces)
        return short.isEmpty ? clean : short
    }

    private func report(_ status: String) {
        guard reported != status else { return }
        reported = status
        Self.log.notice("App Store icons: \(status, privacy: .public)")
    }

    /// Publish local results before waiting for a network refresh.
    func cached(_ identifiers: Set<String>) -> [String: StoreAppIcon] {
        let now = clock()
        var values: [String: StoreAppIcon] = [:]
        for id in identifiers where Self.validID(id) {
            if let icon = cache.read(id, now: now), Self.validImage(icon.artwork) { values[id.lowercased()] = icon }
        }
        if !values.isEmpty { report("cache ready") }
        return values
    }

    private struct Catalog: Decodable {
        struct Item: Decodable, Sendable {
            let bundleId: String?
            let trackName: String?
            let trackId: Int?
            let artworkUrl100: String?
            let artworkUrl60: String?
        }
        let results: [Item]
    }

    private struct Listing: Sendable {
        let id: String
        let name: String
        let url: URL
        let trackID: Int
        let country: String
    }

    private func lookup(_ pending: Set<String>, country: String) async throws -> [Listing] {
        let now = clock()
        lookups.removeAll { !((0..<60).contains(now.timeIntervalSince($0))) }
        guard lookups.count < 18 else { throw URLError(.resourceUnavailable) }
        var query = URLComponents()
        query.scheme = "https"
        query.host = "itunes.apple.com"
        query.path = "/lookup"
        query.queryItems = [
            URLQueryItem(name: "bundleId", value: pending.sorted().joined(separator: ",")),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "entity", value: "software")
        ]
        guard let url = query.url else { throw URLError(.badURL) }
        try Task.checkCancellation()
        lookups.append(now)
        let data = try await fetch(url)
        try Task.checkCancellation()
        let catalog = try JSONDecoder().decode(Catalog.self, from: data)
        return catalog.results.compactMap { item in
            guard let key = item.bundleId?.lowercased(), pending.contains(key),
                  let rawName = item.trackName, (1...300).contains(rawName.count),
                  let trackID = item.trackId, trackID > 0,
                  let url = [item.artworkUrl100, item.artworkUrl60].compactMap({ $0.flatMap(URL.init(string:)) })
                    .first(where: AppleIconTransport.isArtwork) else { return nil }
            let name = Self.title(rawName)
            guard !name.isEmpty, name.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            return Listing(id: key, name: name, url: url, trackID: trackID, country: country)
        }
    }

    /// Resolve at most the four visible rows. Sort before batching to avoid
    /// transmitting their order. Missing storefront results get a second chance.
    func refresh(_ identifiers: Set<String>, forceRetry: Bool = false) async -> [String: StoreAppIcon] {
        let now = clock()
        retryAfter = retryAfter.filter { $0.value > now }
        var pending = Set(identifiers.filter(Self.validID).map { $0.lowercased() })
        pending = pending.filter { key in
            guard forceRetry || retryAfter[key] == nil else { return false }
            guard cache.isFresh(key, now: now), let entry = cache.read(key, now: now) else { return true }
            return !Self.validImage(entry.artwork)
        }
        guard (1...4).contains(pending.count), !Task.isCancelled else { return [:] }
        var listings: [String: Listing] = [:]
        var connectionFailed = false
        for country in countries where !pending.isEmpty {
            do {
                for item in try await lookup(pending, country: country) where pending.remove(item.id) != nil {
                    listings[item.id] = item
                }
            } catch {
                if Task.isCancelled { return [:] }
                connectionFailed = true
                break
            }
        }
        guard !Task.isCancelled else { return [:] }
        for id in pending { retryAfter[id] = now + (connectionFailed ? 300 : 21_600) }

        let loaded = await withTaskGroup(of: (String, StoreAppIcon?).self) { group in
            for entry in listings.values {
                group.addTask { [fetch] in
                    guard !Task.isCancelled, let bytes = try? await fetch(entry.url), !Task.isCancelled,
                          Self.validImage(bytes) else { return (entry.id, nil) }
                    return (entry.id, StoreAppIcon(title: entry.name, artwork: bytes,
                                                  trackID: entry.trackID, country: entry.country))
                }
            }
            var icons: [String: StoreAppIcon] = [:]
            for await (id, icon) in group { icons[id] = icon }
            return icons
        }
        guard !Task.isCancelled else { return [:] }
        for id in listings.keys { retryAfter[id] = loaded[id] == nil ? now + 300 : nil }
        if !loaded.isEmpty { cache.save(loaded, now: now) }
        report(loaded.isEmpty ? "no new artwork" : "download ready")
        return loaded
    }

    nonisolated static func validImage(_ data: Data) -> Bool {
        guard (1...262_144).contains(data.count),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?, ["public.png","public.jpeg"].contains(type),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, (24...512).contains(width),
              properties[kCGImagePropertyPixelHeight] as? Int == width,
              CGImageSourceGetStatus(source) == .statusComplete else { return false }
        return CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
    }
}

private final class AppleIconTransport: NSObject, URLSessionTaskDelegate {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        return URLSession(configuration: config, delegate: AppleIconTransport(), delegateQueue: nil)
    }()

    static func isArtwork(_ url: URL) -> Bool {
        url.scheme == "https" && url.host?.lowercased().hasSuffix(".mzstatic.com") == true
            && url.user == nil && url.password == nil && url.port == nil
    }

    static func data(for url: URL) async throws -> Data {
        let lookup = url.host == "itunes.apple.com" && url.path == "/lookup"
        guard lookup || isArtwork(url) else { throw URLError(.badURL) }
        let limit = lookup ? 1_048_576 : 262_144
        let (stream, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.expectedContentLength <= limit else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in stream {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            if data.count % 4096 == 0 { try Task.checkCancellation() }
            data.append(byte)
        }
        return data
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        // Never redirect a catalog query (including its identifiers).
        guard let initial = task.originalRequest?.url, Self.isArtwork(initial), let next = request.url,
              Self.isArtwork(next) else { completionHandler(nil); return }
        completionHandler(request)
    }
}
