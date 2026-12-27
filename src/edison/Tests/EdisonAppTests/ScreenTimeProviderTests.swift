import AppKit
import Foundation
import SQLite3
import Testing
@testable import EdisonApp

@Suite("Desktop Screen Time data sources")
struct ScreenTimeProviderTests {
    private let now = Date(timeIntervalSince1970: 1_800_014_400)
    private let zone = TimeZone(secondsFromGMT: 0)!
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    private func session(_ id: String, _ seconds: Double) -> UsageSession {
        .init(deviceID: "fixture", bundleID: id, start: now - 600 - seconds, end: now - 600)
    }

    private func withStore(_ body: (ScreenTimeProvider, URL) throws -> Void) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/sync-test-" + UUID().uuidString)
        let path = root.appendingPathComponent("streams/restricted/App.InFocus")
        defer { try? FileManager.default.removeItem(at: root) }
        try body(ScreenTimeProvider(biome: root), path)
    }

    private func makePeers(in root: URL) throws {
        let folder = root.appendingPathComponent("sync")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        try #require(sqlite3_open(folder.appendingPathComponent("sync.db").path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE DevicePeer (device_identifier TEXT, platform INTEGER, me INTEGER);
            INSERT INTO DevicePeer VALUES ('PHONE', 2, 0), ('Pad', 1, 0), ('laptop', 4, 0);
            """
        try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
    }

    @Test func isolatesPhonesFromTabletsAndLocalMac() throws {
        try withStore { provider, base in
            try makePeers(in: provider.biome)
            let metadata = provider.biome.appendingPathComponent("sync/sync.db")
            let original = try Data(contentsOf: metadata)
            for (folder, app, seconds) in [("remote/phone","phone.app", 450), ("remote/pad","ipad.app", 200),
                                           ("remote/laptop","work.app", 650), ("local","mac.app", 540)] {
                try BiomeFixture.write([session(app, Double(seconds))], in: base.appendingPathComponent(folder))
            }
            try BiomeFixture.write([session("deleted", 30)], in: base.appendingPathComponent("remote/tombstone"))
            for (scope, seconds) in [(ScreenTimeScope.iPhone,450), (.remote,1300), (.mac,540), (.all,1840)] {
                let value = try provider.read(scope, now: now, calendar: utc)
                guard case .ready(let report) = value else { Issue.record("No data for \(scope): \(value)"); continue }
                #expect(report.summary.totalSeconds == Double(seconds))
                #expect(report.lastActivity == now - 600)
                #expect(report.note == nil)
                if scope == .iPhone { #expect(report.summary.topApps.map(\.bundleID) == ["phone.app"]) }
            }
            #expect(try Data(contentsOf: metadata) == original)
        }
    }

    @Test func unknownAndMissingPeersNeverMasqueradeAsAnIPhone() throws {
        try withStore { provider, root in
            #expect(try provider.read(.iPhone, now: now, calendar: utc) == .waitingForSync)
            try BiomeFixture.write([session("desktop", 180)], in: root.appendingPathComponent("local"))
            #expect(try provider.read(.iPhone, now: now, calendar: utc) == .waitingForSync)
            let all = try provider.read(.all, now: now, calendar: utc)
            guard case .ready(let mac) = all else { Issue.record("Expected a Mac-only summary"); return }
            #expect(mac.note == "仅本机有记录")
            try BiomeFixture.write([session("unknown", 42)], in: root.appendingPathComponent("remote/other"))
            #expect(try provider.read(.iPhone, now: now, calendar: utc) == .unidentifiedPhone)
            guard case .ready(let other) = try provider.read(.remote, now: now, calendar: utc) else {
                Issue.record("Expected a remote-only summary"); return
            }
            #expect(other.summary.totalSeconds == 42)
            #expect(!FileManager.default.fileExists(atPath: provider.biome.appendingPathComponent("sync/sync.db").path))
        }
    }

    @Test func corruptDevicesAreDistinguishedFromEmptyOrMissingOnes() throws {
        try withStore { provider, path in
            try makePeers(in: provider.biome)
            let phone = path.appendingPathComponent("remote/phone")
            try FileManager.default.createDirectory(at: phone, withIntermediateDirectories: true)
            #expect(try provider.read(.iPhone, now: now, calendar: utc) == .waitingForSync)
            try Data(repeating: 42, count: 100).write(to: phone.appendingPathComponent("1"))
            #expect(try provider.read(.iPhone, now: now, calendar: utc) == .unsupported)
            try BiomeFixture.write([session("other", 120)], in: path.appendingPathComponent("remote/pad"))
            guard case .ready(let report) = try provider.read(.all, now: now, calendar: utc) else {
                Issue.record("The readable device was lost"); return
            }
            #expect(report.note == "部分记录不可用")
            #expect(report.summary.totalSeconds == 120)
        }
    }

    @Test func permissionsAreDistinguishedFromSyncDelay() {
        #expect(ScreenTimeProvider.denied(CocoaError(.fileReadNoPermission)))
        #expect(ScreenTimeProvider.denied(POSIXError(.EPERM)))
        #expect(ScreenTimeProvider.denied(NSError(domain: "wrapper", code: 0,
            userInfo: [NSUnderlyingErrorKey: POSIXError(.EACCES)])))
        #expect(!ScreenTimeProvider.denied(CocoaError(.fileReadNoSuchFile)))
    }

    @Test func shortAndOverlappingDeviceHoursHaveUsefulAxes() {
        #expect(UsageDisplay.duration(0) == "0 分钟")
        #expect(UsageDisplay.duration(59) == "不足 1 分钟")
        #expect(UsageDisplay.duration(626 * 60) == "10 小时 26 分钟")
        #expect(UsageDisplay.duration(3601) == "1 小时")
        #expect(UsageDisplay.scale([[300]]) == 5)
        #expect(UsageDisplay.scale([[601, 1]]) == 15)
        #expect(UsageDisplay.scale([[1800, 1800]]) == 60)
        #expect(UsageDisplay.scale([[1800, 1801]]) == 120)
        #expect(UsageDisplay.scale([[3600, 3600, 2400]]) == 180)
        #expect(UsageDisplay.appLabel("com.ss.iphone.ugc.Aweme") == "抖音")
        #expect(UsageDisplay.appLabel("com.tencent.xin") == "微信")
        #expect(UsageDisplay.appLabel("com.example.UnknownName") == "UnknownName")
    }
}

private actor ScopeReads {
    private(set) var recorded: [ScreenTimeScope] = []
    private var pending: CheckedContinuation<ScreenTimeResult, Never>?
    func read(_ scope: ScreenTimeScope) async -> ScreenTimeResult {
        recorded.append(scope)
        if scope == .iPhone { return await withCheckedContinuation { pending = $0 } }
        return .waitingForSync
    }
    func release() { pending?.resume(returning: .needsAccess); pending = nil }
}

@Suite("Desktop Screen Time lifecycle")
struct ScreenTimeStoreTests {
    @MainActor
    private func waitFor(_ predicate: () async -> Bool) async throws {
        for _ in 0..<200 {
            if await predicate() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("Screen Time state did not settle")
    }

    @MainActor @Test func visibilityScopeAndCancelledResults() async throws {
        let suite = "edison-screen-time-test-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let reads = ScopeReads()
        let store = ScreenTimeStore(defaults: defaults, load: { scope, _ in await reads.read(scope) })
        #expect(store.scope == .iPhone)
        store.refresh()
        #expect(await reads.recorded.isEmpty)
        store.setActive(true)
        store.setActive(true)
        try await waitFor { await reads.recorded == [.iPhone] }
        store.select(.all)
        try await waitFor { store.result == .waitingForSync }
        await reads.release()
        for _ in 0..<5 { await Task.yield() }
        #expect(store.scope == .all && store.result == .waitingForSync)
        store.setActive(false)
        store.refresh()
        store.setActive(true)
        store.setActive(false)
        #expect(await reads.recorded == [.iPhone, .all])
        #expect(ScreenTimeStore(defaults: defaults).scope == .all)
        // No activity summary is written when the device filter changes.
        #expect(defaults.persistentDomain(forName: suite)?.count == 1)
    }

    private actor IconRequests {
        private(set) var queried: [String] = []
        func fetch(_ url: URL) -> Data {
            let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first { $0.name == "bundleId" }?.value
            queried.append(value ?? "invalid")
            return Data(#"{"results":[]}"#.utf8)
        }
    }

    @MainActor @Test func onlyUnresolvedVisibleRemoteAppsUseTheStoreWhenEnabled() async throws {
        let suite = "edison-screen-time-icons-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let requests = IconRequests()
        let client = AppStoreIcons(cache: .init(file: nil), region: "CN", fetch: { await requests.fetch($0) })
        let apps = ["com.Example.Phone", "com.example.mac", "com.apple.camera", "com.installed.app", "com.other.hidden"]
            .map { MacUsageApp(name: $0, bundleID: $0, seconds: 10, hasRemoteUsage: $0 != "com.example.mac") }
        let summary = MacUsageSnapshot(totalSeconds: 50, topApps: apps, hourly: MacUsageSnapshot.empty.hourly)
        let store = ScreenTimeStore(defaults: defaults, appStore: client, localIcon: { id in
            guard id == "com.installed.app" else { return nil }
            return .init(title: "Local", image: NSImage(size: .init(width: 18, height: 18)))
        }, load: { _, date in .ready(.init(summary: summary, lastActivity: date, note: nil)) })
        defer { store.setActive(false) }
        #expect(store.usesAppStore)
        store.select(.mac)
        store.setActive(true)
        try await waitFor { store.identities["com.installed.app"]?.title == "Local" }
        #expect(await requests.queried.isEmpty)

        store.setUsesAppStore(false)
        store.select(.all)
        try await waitFor { store.identities.count == 1 }
        #expect(!ScreenTimeStore(defaults: defaults).usesAppStore)
        #expect(await requests.queried.isEmpty)

        store.setUsesAppStore(true)
        try await waitFor { await requests.queried.count == 2 }
        #expect(await requests.queried == ["com.example.phone", "com.example.phone"])
        #expect(store.identities["com.installed.app"]?.title == "Local")
        #expect(Set(defaults.persistentDomain(forName: suite)?.keys.map { $0 } ?? []) ==
                ["desktopScreenTime.scope", "desktopScreenTime.appStoreIcons"])
        #expect(UsageDisplay.appLabel("com.phoenix.video") == "红果短剧")
        #expect(UsageDisplay.appLabel("com.other.video") == "视频")
    }
}
