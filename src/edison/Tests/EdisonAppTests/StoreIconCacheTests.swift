import Foundation
import Testing
@testable import EdisonApp

@Suite("App Store icon cache")
struct StoreIconCacheTests {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let day: TimeInterval = 86_400

    private func icon(_ title: String = "示例", bytes: Int = 8, trackID: Int = 123,
                      country: String = "CN") -> StoreAppIcon {
        .init(title: title, artwork: Data(repeating: 0x42, count: bytes), trackID: trackID, country: country)
    }

    private func withFile(_ run: (URL) throws -> Void) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/icon-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try run(root.appendingPathComponent("StoreIcons.v1.plist"))
    }

    @Test func productURLRequiresASafeMarketAndPositiveID() {
        #expect(icon().productURL?.absoluteString == "https://apps.apple.com/cn/app/id123")
        #expect(icon(trackID: 77, country: "uS").productURL?.absoluteString == "https://apps.apple.com/us/app/id77")
        for country in ["", "c", "chn", "C/", "a9", "ä", "中", "ＣＮ", "cn?"] {
            #expect(icon(country: country).productURL == nil)
        }
        #expect(icon(trackID: 0).productURL == nil)
        #expect(icon(trackID: -1).productURL == nil)
    }

    @Test func memoryCacheHonorsFreshStaleAndExpiryBoundaries() {
        var cache = StoreIconCache(file: nil)
        cache.save(["Com.Example": icon()], now: now)
        #expect(cache.read("com.example", now: now - 1) == nil)
        #expect(cache.isFresh("COM.EXAMPLE", now: now + day * 7 - 1) == true)
        #expect(cache.isFresh("com.example", now: now + day * 7) == false)
        #expect(cache.read("com.example", now: now + day * 30 - 1) == icon())
        #expect(cache.read("com.example", now: now + day * 30) == nil)
        cache.save(["com.example": icon("新版")], now: now + day * 8)
        #expect(cache.read("Com.Example", now: now + day * 9) == icon("新版"))
        #expect(cache.isFresh("com.example", now: now + day * 9) == true)
    }

    @Test func invalidValuesCannotReplaceUsableArtwork() {
        var cache = StoreIconCache(file: nil)
        let limit = 256 * 1_024
        cache.save(["a": icon(bytes: limit)], now: now)
        for invalid in [icon(" "), icon(""), icon(bytes: 0), icon(bytes: limit + 1), icon(trackID: 0), icon(country: "?")] {
            cache.save(["a": invalid], now: now + day)
        }
        #expect(cache.read("a", now: now + day) == icon(bytes: limit))
        #expect(cache.isFresh("a", now: now + day * 7) == false)
    }

    @Test func lazyLoadingMergesWritesAndKeepsFilesPrivate() throws {
        try withFile { file in
            var reader = StoreIconCache(file: file)
            var writer = StoreIconCache(file: file)
            writer.save(["A": icon()], now: now)
            #expect(reader.isFresh("a", now: now) == true)
            var next = StoreIconCache(file: file)
            next.save(["B": icon("第二个")], now: now + day * 8)
            var restored = StoreIconCache(file: file)
            #expect(restored.read("a", now: now + day * 8) == icon())
            #expect(restored.isFresh("a", now: now + day * 8) == false)
            #expect(restored.read("b", now: now + day * 8) == icon("第二个"))
            let fm = FileManager.default
            let fileAttributes = try fm.attributesOfItem(atPath: file.path)
            let folderAttributes = try fm.attributesOfItem(atPath: file.deletingLastPathComponent().path)
            #expect(fileAttributes[.posixPermissions] as? Int == 0o600)
            #expect(folderAttributes[.posixPermissions] as? Int == 0o700)
        }
    }

    @Test func onlyTheNewest64EntriesSurvive() throws {
        try withFile { file in
            var cache = StoreIconCache(file: file)
            cache.save(["old": icon()], now: now)
            let batch = Dictionary(uniqueKeysWithValues: (0..<64).map { ("item-\($0)", icon()) })
            cache.save(batch, now: now + 1)
            var reloaded = StoreIconCache(file: file)
            #expect(cache.read("old", now: now + 2) == nil)
            #expect(reloaded.read("old", now: now + 2) == nil)
            for key in batch.keys { #expect(reloaded.read(key, now: now + 2) == icon()) }
        }
    }

    @Test func recordsContainOnlyStoreFieldsAndFetchDate() throws {
        try withFile { file in
            var cache = StoreIconCache(file: file)
            cache.save(["Example": icon()], now: now)
            let object = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
            let records = try #require(object as? [String: [String: Any]])
            let entry = try #require(records["example"])
            let metadata = try #require(entry["icon"] as? [String: Any])
            #expect(Set(entry.keys) == ["icon", "fetched"])
            #expect(Set(metadata.keys) == ["title", "artwork", "trackID", "country"])
        }
    }

    @Test func unavailableDiskCacheStillWorksInMemory() throws {
        try withFile { file in
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let existing = Data("not a directory".utf8)
            try existing.write(to: file)
            var memory = StoreIconCache(file: file.appendingPathComponent("StoreIcons.v1.plist"))
            memory.save(["a": icon()], now: now)
            #expect(memory.read("A", now: now) == icon())
            #expect(try Data(contentsOf: file) == existing)
        }
    }

    @Test func skipsBrokenAndOversizedFilesAndRecoversOnSave() throws {
        try withFile { file in
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("not a plist".utf8).write(to: file)
            var damaged = StoreIconCache(file: file)
            #expect(damaged.read("a", now: now) == nil)
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: 20 * 1_024 * 1_024)
            try handle.close()
            var oversized = StoreIconCache(file: file)
            #expect(oversized.read("a", now: now) == nil)
            oversized.save(["a": icon()], now: now)
            var restored = StoreIconCache(file: file)
            #expect(restored.read("A", now: now) == icon())
        }
    }
}
