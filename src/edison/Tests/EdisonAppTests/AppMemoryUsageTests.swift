import AppKit
import Testing
@testable import EdisonApp

@Test("Aggregate helpers and rank every user app, including entries below fifth place")
func appMemoryRanking() {
    typealias Sample = AppMemoryUsage.ProcessSample
    var samples = (1...6).map { n in
        Sample(pid: Int32(n), parent: 0, app: "app\(n)", bytes: UInt64(n) * 100)
    }
    samples += [
        Sample(pid: 7, parent: 1, app: nil, bytes: 200),
        Sample(pid: 8, parent: 7, app: nil, bytes: 450),
        Sample(pid: 9, parent: 1, app: "app2", bytes: 101),
        Sample(pid: 10, parent: 0, app: nil, bytes: 9999)
    ]
    let apps = Dictionary(uniqueKeysWithValues: (1...6).map {
        ("app\($0)", AppMemoryUsage(id: "app\($0)", name: "App \($0)"))
    })
    let result = AppMemoryUsage.ranked(samples, apps: apps)
    #expect(result.map(\.id) == ["app1", "app6", "app5", "app4", "app2", "app3"])
    #expect(result.map(\.bytes) == [750, 600, 500, 400, 301, 300])
}

@Test("Keep unreadable instances, break ties by bundle path and ignore unrelated or cyclic processes")
func memoryRankingWithMissingSamples() {
    let apps = ["c", "a", "b"].map { AppMemoryUsage(id: $0, name: "Same name") }
    let result = AppMemoryUsage.ranked([
        .init(pid: 1, parent: 0, app: "b", bytes: 50),
        .init(pid: 2, parent: 0, app: "a", bytes: 50),
        .init(pid: 3, parent: 0, app: "c", bytes: 0),
        .init(pid: 4, parent: 5, app: nil, bytes: 100),
        .init(pid: 5, parent: 4, app: nil, bytes: 100),
        .init(pid: 6, parent: 0, app: "other", bytes: 100)
    ], apps: Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0) }))
    #expect(result.map(\.id) == ["a", "b", "c"])
    #expect(result.map(\.bytes) == [50, 50, 0])
}

@Test("Include user-facing apps and standalone menu extras while excluding services and helpers")
func memoryAppCandidates() {
    func listed(_ path: String, _ policy: NSApplication.ActivationPolicy) -> Bool {
        AppMemoryUsage.isUserApp(URL(fileURLWithPath: path), policy: policy)
    }
    #expect(listed("/System/Applications/Notes.app", .regular))
    #expect(listed("/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app", .regular))
    #expect(listed("/Users/test/Applications/Menu.app", .accessory))
    #expect(!listed("/Applications/Browser.app/Contents/Frameworks/Helper.app", .accessory))
    #expect(!listed("/System/Library/CoreServices/loginwindow.app", .accessory))
    #expect(!listed("/System/Library/CoreServices/Finder.app", .regular))
    #expect(!listed("/Applications/Daemon.app", .prohibited))
    #expect(!listed("/Applications/Helper.xpc", .accessory))
}

@Test("Force quit is unavailable for the monitor itself or an app without a sampled instance")
func forceQuitGuard() {
    let missing = AppMemoryUsage(id: "missing", name: "No target")
    #expect(!missing.canForceQuit)
    #expect(!missing.requestForceQuit())
    let monitor = AppMemoryUsage(id: "monitor", name: "Self", instances: [.current])
    #expect(!monitor.canForceQuit)
    #expect(!monitor.requestForceQuit())
}
