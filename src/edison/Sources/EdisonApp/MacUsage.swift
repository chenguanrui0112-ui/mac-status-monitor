import Foundation

struct UsageSession: Hashable, Sendable {
    let deviceID: String
    let bundleID: String
    let start: Date
    let end: Date

    // Pop from the end in activation order. If two starts tie, the shorter
    // entry takes priority until it ends. Break exact ties by bundle ID.
    fileprivate static func newestFirst(_ a: Self, _ b: Self) -> Bool {
        if a.start != b.start { return a.start > b.start }
        if a.end != b.end { return a.end < b.end }
        return a.bundleID < b.bundleID
    }
}

struct MacUsageApp: Identifiable, Equatable, Sendable {
    let name: String
    let bundleID: String
    let seconds: TimeInterval
    let hasRemoteUsage: Bool
    var id: String { bundleID }

    init(name: String, bundleID: String, seconds: TimeInterval, hasRemoteUsage: Bool = false) {
        self.name = name
        self.bundleID = bundleID
        self.seconds = seconds
        self.hasRemoteUsage = hasRemoteUsage
    }
}

struct MacUsageSnapshot: Equatable, Sendable {
    let totalSeconds: TimeInterval
    let topApps: [MacUsageApp]
    /// Local hour × daily rank. Index 4 combines all remaining apps.
    let hourly: [[TimeInterval]]

    private static let topCount = 4
    static let empty = MacUsageSnapshot(totalSeconds: 0, topApps: [], hourly:
        Array(repeating: Array(repeating: 0, count: topCount + 1), count: 24))

    static func aggregate(_ sessions: [UsageSession], now: Date, calendar: Calendar = .current,
                          name: (String) -> String = { $0 }) -> Self {
        guard now.timeIntervalSinceReferenceDate.isFinite,
              let day = calendar.dateInterval(of: .day, for: now),
              day.start < now, now < day.end else { return .empty }
        let midnight = day.start
        let valid = sessions.filter {
            $0.start.timeIntervalSinceReferenceDate.isFinite && $0.end.timeIntervalSinceReferenceDate.isFinite
                && $0.start < $0.end && $0.start < now && $0.end > midnight
                && !$0.bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !$0.deviceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !valid.isEmpty else { return .empty }

        // Calendar hours may be skipped, shorter or repeated on a DST transition.
        var hours: [(hour: Int, end: Date)] = []
        var start = midnight
        while start < now {
            guard let end = calendar.dateInterval(of: .hour, for: start)?.end, end > start else { return .empty }
            hours.append((calendar.component(.hour, from: start), min(end, now)))
            start = end
        }

        // Each device contributes at most once per instant. The most recently
        // activated app wins overlaps, including duplicate synchronized rows.
        // An earlier session can resume when a nested session finishes.
        let devices = Dictionary(grouping: valid, by: \.deviceID)
        var totals: [String: [TimeInterval]] = [:]
        var remoteApps = Set<String>()
        for device in devices.keys.sorted() {
            var upcoming = (devices[device] ?? []).sorted(by: UsageSession.newestFirst)
            var active: [UsageSession] = []
            var cursor = midnight
            for (hour, limit) in hours {
                while cursor < limit {
                    while let next = upcoming.last, next.start <= cursor { active.append(upcoming.removeLast()) }
                    while let last = active.last, last.end <= cursor { active.removeLast() }
                    let boundary = min(upcoming.last?.start ?? limit, limit)
                    guard let app = active.last else { cursor = boundary; continue }
                    let end = min(app.end, boundary)
                    totals[app.bundleID, default: Array(repeating: 0, count: 24)][hour] += end.timeIntervalSince(cursor)
                    // Only credited time qualifies. Synced rows can be fully obscured by another app.
                    if device != "local", end > cursor { remoteApps.insert(app.bundleID) }
                    cursor = end
                }
            }
        }

        var ranked: [(id: String, seconds: TimeInterval)] = totals.map { ($0.key, $0.value.reduce(0, +)) }
        ranked.sort { $0.seconds == $1.seconds ? $0.id < $1.id : $0.seconds > $1.seconds }
        let topApps = ranked.prefix(topCount).map { app in
            let label = name(app.id).trimmingCharacters(in: .whitespacesAndNewlines)
            return MacUsageApp(name: label.isEmpty ? app.id : label, bundleID: app.id, seconds: app.seconds,
                               hasRemoteUsage: remoteApps.contains(app.id))
        }
        var hourly = empty.hourly
        for (rank, app) in ranked.enumerated() {
            guard let bins = totals[app.id] else { continue }
            for hour in bins.indices { hourly[hour][min(rank, topCount)] += bins[hour] }
        }
        return Self(totalSeconds: ranked.reduce(0) { $0 + $1.seconds }, topApps: topApps, hourly: hourly)
    }
}
