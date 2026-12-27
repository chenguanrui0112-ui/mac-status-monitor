import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import EdisonApp

@Suite("App Store artwork lookup")
struct AppStoreIconsTests {
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var now: Date { lock.withLock { date } }
        func advance(_ seconds: TimeInterval) { lock.withLock { date += seconds } }
    }

    private actor Stub {
        private(set) var requests: [URL] = []
        let replies: [String: Data]
        init(_ replies: [String: Data]) { self.replies = replies }

        func fetch(_ url: URL) throws -> Data {
            requests.append(url)
            let key = url.host == "itunes.apple.com" ? query(url, "country") : url.absoluteString
            guard let bytes = replies[key] else { throw URLError(.notConnectedToInternet) }
            return bytes
        }

        nonisolated func client(clock: Clock = Clock(), cache: StoreIconCache = StoreIconCache(file: nil),
                                region: String? = "CN") -> AppStoreIcons {
            AppStoreIcons(cache: cache, region: region, clock: { clock.now }, fetch: { try await self.fetch($0) })
        }
    }

    private let video = "com.phoenix.video"
    private let douyin = "com.ss.iphone.ugc.Aweme"
    private let art = "https://is1-ssl.mzstatic.com/image/thumb/"
    private let empty = Data(#"{"resultCount":0,"results":[]}"#.utf8)

    private func listing(_ id: String, _ name: String, _ number: Int, _ url: String) -> [String: Any] {
        ["bundleId": id, "trackName": name, "trackId": number, "artworkUrl100": url]
    }

    private func catalog(_ results: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["resultCount": results.count, "results": results])
    }

    private func image(_ type: String = "public.png", width: Int = 32, height: Int = 32) throws -> Data {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 4 * width, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0.15, green: 0.35, blue: 0.95, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = NSMutableData()
        let output = try #require(CGImageDestinationCreateWithData(bytes, type as CFString, 1, nil))
        CGImageDestinationAddImage(output, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(output))
        return bytes as Data
    }

    @Test func exactBundleMatchesAndUnrankedBatchOnlyRetriesMissingIDs() async throws {
        let png = try image(), jpg = try image("public.jpeg")
        let other = "com.example.video"
        let cn = try catalog([
            listing("com.wrong.video", "其他视频", 91, art + "wrong"),
            listing(douyin, "抖音-记录美好生活", 11, art + "douyin"),
            listing("com.PHOENIX.video", "红果短剧 - 热门短剧", 12, art + "hongguo")
        ])
        let us = try catalog([
            listing(video, "Wrong market", 92, art + "wrong"),
            listing(other, "Wi-Fi Video – Movies", 13, art + "other")
        ])
        let stub = Stub(["cn": cn, "us": us, art + "douyin": png, art + "hongguo": jpg, art + "other": png])
        let client = stub.client()
        let ids: Set<String> = [douyin, video, other, douyin.lowercased(), "com.apple.mobilesafari", "not an id"]
        let loaded = await client.refresh(ids)
        #expect(loaded.count == 3)
        #expect(loaded[douyin.lowercased()] == StoreAppIcon(title: "抖音", artwork: png, trackID: 11, country: "cn"))
        #expect(loaded[video] == StoreAppIcon(title: "红果短剧", artwork: jpg, trackID: 12, country: "cn"))
        #expect(loaded[other] == StoreAppIcon(title: "Wi-Fi Video", artwork: png, trackID: 13, country: "us"))
        let requests = await stub.requests
        let lookups = requests.filter { $0.host == "itunes.apple.com" }
        #expect(lookups.map { query($0, "country") } == ["cn", "us"])
        #expect(lookups.map { query($0, "bundleId") } == ["com.example.video,com.phoenix.video,com.ss.iphone.ugc.aweme", other])
        for url in lookups {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(url.scheme == "https" && url.path == "/lookup" && query(url, "entity") == "software")
            #expect(items.map(\.name).sorted() == ["bundleId", "country", "entity"])
        }
        #expect(Set(requests.filter { $0.host != "itunes.apple.com" }.map(\.absoluteString))
                == [art + "douyin", art + "hongguo", art + "other"])
        #expect(await client.cached([douyin, video.uppercased(), other]) == loaded)
        #expect(await client.refresh(ids, forceRetry: true).isEmpty)
        #expect(await stub.requests == requests)
    }

    @Test func malformedOrPrivateIdentifiersAndOversizeBatchesNeverReachTransport() async {
        let stub = Stub([:])
        let client = stub.client()
        let invalid: Set<String> = ["", "bad", ".a", "a.", "a..b", "com.字", "com.app?\n", "com.a/b",
            "com.app,com.other", "com.foo_bar", "COM.APPLE.Settings", "com.EDISON.monitor", "a." + String(repeating: "b", count: 254)]
        #expect(await client.refresh(invalid).isEmpty)
        #expect(await client.refresh(Set((1...5).map { "com.example.app-\($0)" })).isEmpty)
        #expect(await stub.requests.isEmpty)
    }

    @Test func forcedRefreshStillRespectsTheRollingCatalogLimitAcrossMarkets() async {
        let clock = Clock()
        let stub = Stub(["hk": empty, "cn": empty, "us": empty])
        let client = stub.client(clock: clock, region: "HK")
        for _ in 0..<7 { _ = await client.refresh([video], forceRetry: true) }
        let requests = await stub.requests
        #expect(requests.count == 18)
        #expect(requests.prefix(3).map { query($0, "country") } == ["hk", "cn", "us"])
        clock.advance(59)
        _ = await client.refresh([video], forceRetry: true)
        #expect(await stub.requests.count == 18)
        clock.advance(1)
        _ = await client.refresh([video], forceRetry: true)
        #expect(await stub.requests.count == 21)
    }

    @Test func rejectsUntrustedArtworkAndInvalidListingsButAcceptsSafeSmallerArt() async throws {
        let bad = ["http://is1.mzstatic.com/x", "https://evil.test/x", "https://is1.mzstatic.com.evil.test/x",
                   "https://notmzstatic.com/x", "https://name@is1.mzstatic.com/x", "https://is1.mzstatic.com:443/x"]
        var rows = bad.map { listing(video, "错误", 1, $0) }
        rows.append(listing(video, "错误", 0, art + "zero"))
        rows.append(listing(video, "带\n换行", 1, art + "invalid"))
        var fallback = listing(video, "红果短剧｜热门", 2, "https://other.example/icon.png")
        fallback["artworkUrl60"] = art + "valid"
        rows.append(fallback)
        let stub = Stub(["cn": try catalog(rows), art + "valid": try image()])
        let icons = await stub.client().refresh([video])
        #expect(icons[video]?.title == "红果短剧")
        let requests = await stub.requests
        #expect(requests.count == 2)
        #expect(requests.last?.absoluteString == art + "valid")
    }

    @Test func rejectsBadImagePayloadsAndRecoversFromCorruptCache() async throws {
        let png = try image()
        for bytes in [Data(), Data("bad".utf8), Data(png.prefix(18)), Data(repeating: 7, count: 262_145),
                      try image(width: 23, height: 23), try image(width: 64), try image(width: 513, height: 513)] {
            #expect(!AppStoreIcons.validImage(bytes))
        }
        let clock = Clock()
        var cache = StoreIconCache(file: nil)
        cache.save([video: .init(title: "旧图", artwork: Data([1]), trackID: 1, country: "cn")], now: clock.now)
        let stub = Stub(["cn": try catalog([listing(video, "红果短剧", 2, art)]), art: png])
        let client = stub.client(clock: clock, cache: cache)
        #expect(await client.cached([video]).isEmpty)
        #expect(await client.refresh([video])[video]?.artwork == png)
        #expect(await client.cached([video])[video]?.trackID == 2)
    }

    @Test func failedRefreshKeepsUsableStaleIconWithoutExtendingItsLifetime() async throws {
        let clock = Clock()
        var cache = StoreIconCache(file: nil)
        let prior = StoreAppIcon(title: "红果短剧", artwork: try image(), trackID: 4, country: "cn")
        cache.save([video: prior], now: clock.now)
        let stub = Stub(["cn": try catalog([listing(video, "新版", 5, art)]), art: Data("not image".utf8)])
        let client = stub.client(clock: clock, cache: cache)
        clock.advance(7 * 86_400)
        #expect(await client.cached([video])[video] == prior)
        #expect(await client.refresh([video]).isEmpty)
        #expect(await client.cached([video])[video] == prior)
        clock.advance(299)
        #expect(await client.refresh([video]).isEmpty)
        #expect(await stub.requests.count == 2)
        clock.advance(1)
        #expect(await client.refresh([video]).isEmpty)
        #expect(await stub.requests.count == 4)
        clock.advance(23 * 86_400 - 300)
        #expect(await client.cached([video]).isEmpty)
    }

    @Test(arguments: [true, false])
    func offlineAndMissingListingsHaveDifferentBackoff(offline: Bool) async {
        let clock = Clock()
        let stub = Stub(offline ? [:] : ["cn": empty, "us": empty])
        let client = stub.client(clock: clock, region: nil)
        let attempts = offline ? 1 : 2
        #expect(await client.refresh([video]).isEmpty)
        clock.advance(offline ? 299 : 21_599)
        #expect(await client.refresh([video]).isEmpty)
        #expect(await stub.requests.count == attempts)
        clock.advance(1)
        #expect(await client.refresh([video]).isEmpty)
        #expect(await stub.requests.count == attempts * 2)
        #expect(await client.refresh([video], forceRetry: true).isEmpty)
        #expect(await stub.requests.count == attempts * 3)
    }

    @Test(arguments: [true, false])
    func cancellationDiscardsLateResponsesAndAllowsImmediateRetry(duringLookup: Bool) async throws {
        let clock = Clock()
        let catalog = try catalog([listing(video, "红果短剧", 1, art)])
        let png = try image()
        let (started, signal) = AsyncStream<Void>.makeStream()
        let (wait, release) = AsyncStream<Void>.makeStream()
        let client = AppStoreIcons(cache: StoreIconCache(file: nil), region: "CN", clock: { clock.now }) { url in
            let lookup = url.host == "itunes.apple.com"
            if lookup == duringLookup {
                signal.yield()
                for await _ in wait { break }
            }
            return lookup ? catalog : png
        }
        let task = Task {
            defer { signal.finish() }
            return await client.refresh([video])
        }
        for await _ in started { break }
        task.cancel()
        release.finish()
        #expect(await task.value.isEmpty)
        #expect(await client.cached([video]).isEmpty)
        #expect(await client.refresh([video])[video]?.artwork == png)
    }
}

private func query(_ url: URL, _ name: String) -> String {
    URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value ?? ""
}
