import Foundation
import SQLite3

enum ScreenTimeScope: String, CaseIterable, Sendable {
    case iPhone, all, remote, mac

    var title: String {
        switch self {
        case .iPhone: "iPhone"
        case .all: "全部设备"
        case .remote: "其他设备"
        case .mac: "这台 Mac"
        }
    }

    var symbol: String {
        switch self {
        case .iPhone: "iphone"
        case .all: "laptopcomputer.and.iphone"
        case .remote: "ipad.and.iphone"
        case .mac: "laptopcomputer"
        }
    }
}

enum ScreenTimeResult: Equatable, Sendable {
    struct Report: Equatable, Sendable {
        let summary: MacUsageSnapshot
        let lastActivity: Date
        let note: String?
    }

    case ready(Report)
    case needsAccess, waitingForSync, unidentifiedPhone, noActivity, unsupported, unavailable
}

/// Aggregate synchronized foreground intervals entirely on this Mac. The
/// optional App Store resolver receives only unresolved public app identifiers.
struct ScreenTimeProvider: Sendable {
    let biome: URL
    init(biome: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Biome")) {
        self.biome = biome
    }

    private struct Device {
        let url: URL
        let id: String
        let platform: Int?
        var isLocal: Bool { id == "local" }
    }

    func read(_ scope: ScreenTimeScope, now: Date, calendar: Calendar = .current) throws -> ScreenTimeResult {
        do {
            let devices = try devices(for: scope)
            let selected = devices.filter { device in
                switch scope {
                case .mac: device.isLocal
                case .iPhone: !device.isLocal && device.platform == 2
                case .remote: !device.isLocal
                case .all: true
                }
            }
            if selected.isEmpty {
                if scope == .iPhone, devices.contains(where: { $0.platform == nil }) { return .unidentifiedPhone }
                return scope == .mac ? .noActivity : .waitingForSync
            }

            let start = calendar.startOfDay(for: now)
            var sessions = [UsageSession]()
            var incomplete = false
            for device in selected {
                try Task.checkCancellation()
                do {
                    let rows = try BiomeUsageReader.sessions(in: device.url, deviceID: device.id,
                                                            from: start, until: now) { incomplete = true }
                    sessions.append(contentsOf: rows)
                } catch is BiomeUsageReader.ReadError {
                    incomplete = true
                } catch where Self.missing(error) {
                    // An iCloud refresh can remove an old segment while we're enumerating it.
                    incomplete = true
                }
            }
            try Task.checkCancellation()
            guard let latest = sessions.lazy.map(\.end).max() else {
                if incomplete { return .unsupported }
                return scope == .mac ? .noActivity : .waitingForSync
            }
            let note: String?
            if incomplete {
                note = "部分记录不可用"
            } else if scope == .all && sessions.allSatisfy({ $0.deviceID == "local" }) {
                note = "仅本机有记录"
            } else if scope == .all && !sessions.contains(where: { $0.deviceID == "local" }) {
                note = "仅其他设备有记录"
            } else {
                note = nil
            }
            let summary = MacUsageSnapshot.aggregate(sessions, now: now, calendar: calendar)
            return .ready(.init(summary: summary, lastActivity: latest, note: note))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Self.denied(error) { return .needsAccess }
            if Self.missing(error) { return scope == .mac ? .noActivity : .waitingForSync }
            return .unavailable
        }
    }

    private func devices(for scope: ScreenTimeScope) throws -> [Device] {
        let root = biome.appendingPathComponent("streams/restricted/App.InFocus")
        let manager = FileManager.default
        let properties: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        func folders(_ url: URL) throws -> [URL] {
            try manager.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(properties),
                                            options: .skipsHiddenFiles).filter {
                let info = try $0.resourceValues(forKeys: properties)
                return info.isDirectory == true && info.isSymbolicLink != true
            }
        }
        // fileExists conflates EPERM and missing folders. Listing the parent
        // preserves the difference between missing access and no sync yet.
        let entries = try folders(root)
        var result: [Device] = []
        if scope == .mac || scope == .all, let local = entries.first(where: { $0.lastPathComponent == "local" }) {
            result.append(Device(url: local, id: "local", platform: nil))
        }
        guard scope != .mac, let remote = entries.first(where: { $0.lastPathComponent == "remote" }) else {
            return result
        }
        let peers = scope == .iPhone ? phonePlatforms() : [:]
        for url in try folders(remote) where url.lastPathComponent != "tombstone" {
            let id = url.lastPathComponent.lowercased()
            result.append(Device(url: url, id: "remote/" + id, platform: peers[id]))
        }
        return result
    }

    // Biome's DevicePeer platform 2 is iPhone. Other devices, especially iPads,
    // must not be treated as phones just because they are in the remote folder.
    // https://github.com/abrignoni/iLEAPP/blob/main/scripts/artifacts/biomeSync.py
    private func phonePlatforms() -> [String: Int] {
        let file = biome.appendingPathComponent("sync/sync.db")
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK
        else { return [:] }
        sqlite3_busy_timeout(db, 300)
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        let sql = "SELECT device_identifier, platform FROM DevicePeer WHERE me = 0"
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK else { return [:] }
        var peers: [String: Int] = [:]
        while sqlite3_step(query) == SQLITE_ROW {
            guard let rawID = sqlite3_column_text(query, 0) else { continue }
            let platform = Int(sqlite3_column_int(query, 1))
            if platform > 0 { peers[String(cString: rawID).lowercased()] = platform }
        }
        return peers
    }

    private static func missing(_ error: Error) -> Bool {
        let e = error as NSError
        return (e.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(e.code))
            || (e.domain == NSPOSIXErrorDomain && e.code == ENOENT)
    }

    static func denied(_ error: Error) -> Bool {
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain && e.code == NSFileReadNoPermissionError { return true }
        if e.domain == NSPOSIXErrorDomain && (e.code == EPERM || e.code == EACCES) { return true }
        return (e.userInfo[NSUnderlyingErrorKey] as? NSError).map(denied) ?? false
    }
}
