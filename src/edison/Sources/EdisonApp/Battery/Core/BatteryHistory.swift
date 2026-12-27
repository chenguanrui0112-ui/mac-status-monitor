// Adapted from BatteryBar, copyright (c) 2026 Isaac Olson (MIT).
import Foundation

/// Owned by the sampler's serial queue. The original BatteryBar file is never a write target.
struct BatteryHistory {
    private(set) var readings: [BatteryReading] = []
    private let url: URL
    private var canSave = true
    private var dirty = false
    private var lastSave = Date.distantPast
    private var lastPrune = Date.distantPast
    private static let maxCount = 10_000
    private static let maxBytes = 16 * 1024 * 1024

    init(supportDirectory: URL, now: Date = Date()) {
        url = supportDirectory.appendingPathComponent("edison/Battery/history.json")
        let legacy = supportDirectory.appendingPathComponent("BatteryBar/history.json")
        let files = FileManager.default
        let importing = !files.fileExists(atPath: url.path)
        let input = importing ? legacy : url
        guard files.fileExists(atPath: input.path) else { return }

        do {
            let attributes = try files.attributesOfItem(atPath: input.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = attributes[.size] as? UInt64, size <= Self.maxBytes else {
                // An oversized legacy file should not prevent a fresh history in edison.
                canSave = importing
                return
            }
            let data = try Data(contentsOf: input)
            let entries = try JSONDecoder().decode([Entry].self, from: data)
            let valid = entries.compactMap(\.reading).filter { Self.valid($0, now: now) }
            if !importing && entries.count != valid.count { preserveOriginal() }
            readings = valid.sorted { $0.timestamp < $1.timestamp }
            prune(now: now)
            dirty = importing || entries.count != readings.count
            if importing { save(now: now) }
        } catch {
            if !importing { preserveOriginal() }
            NSLog("edison: Unable to read battery history (%@)", error.localizedDescription)
        }
    }

    mutating func append(_ reading: BatteryReading, now: Date = Date()) {
        guard Self.valid(reading, now: now) else { return }
        let reordered = readings.last.map { $0.timestamp > reading.timestamp } ?? false
        readings.append(reading)
        if reordered { readings.sort { $0.timestamp < $1.timestamp } }
        if reordered || now.timeIntervalSince(lastPrune) >= 60 || readings.count > Self.maxCount {
            prune(now: now)
        }
        dirty = true
        if abs(now.timeIntervalSince(lastSave)) >= 300 { save(now: now) }
    }

    mutating func save(now: Date = Date()) {
        guard canSave, dirty else { return }
        lastSave = now
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try JSONEncoder().encode(readings).write(to: url, options: .atomic)
            dirty = false
        } catch {
            NSLog("edison: Unable to write battery history (%@)", error.localizedDescription)
        }
    }

    private struct Entry: Decodable {
        let reading: BatteryReading?

        init(from decoder: Decoder) throws {
            reading = try? BatteryReading(from: decoder)
        }
    }

    private static func valid(_ reading: BatteryReading, now: Date) -> Bool {
        reading.timestamp.timeIntervalSinceReferenceDate.isFinite
            && reading.timestamp <= now.addingTimeInterval(60)
            && (0...100).contains(reading.socPercent)
    }

    private mutating func preserveOriginal() {
        let backup = url.deletingPathExtension()
            .appendingPathExtension("unreadable-\(UUID().uuidString).json")
        do {
            try FileManager.default.copyItem(at: url, to: backup)
        } catch {
            canSave = false
            NSLog("edison: Cannot back up battery history. Existing file left untouched.")
        }
    }

    // Raw for an hour, one sample/minute for a day, one sample/5 min for the rest of the week.
    private mutating func prune(now: Date) {
        lastPrune = now
        var kept = [BatteryReading]()
        var index = readings.startIndex
        while index < readings.endIndex {
            let start = readings[index].timestamp
            let age = now.timeIntervalSince(start)
            if age > 7 * 86_400 || age < -60 {
                index += 1
                continue
            }
            let interval: TimeInterval = age > 86_400 ? 300 : (age > 3600 ? 60 : 0)
            if interval == 0 {
                kept.append(contentsOf: readings[index...].filter { Self.valid($0, now: now) })
                break
            }
            let boundary = now.addingTimeInterval(age > 86_400 ? -86_400 : -3600)
            // Fixed clock buckets prevent a second load from grouping previously retained
            // midpoints together and dropping more samples before their age tier changes.
            let bucket = (start.timeIntervalSinceReferenceDate / interval).rounded(.down)
            let end = min(Date(timeIntervalSinceReferenceDate: (bucket + 1) * interval), boundary)
            var next = index + 1
            while next < readings.endIndex && readings[next].timestamp < end { next += 1 }
            kept.append(readings[index + (next - index) / 2])
            index = next
        }
        readings = Array(kept.suffix(Self.maxCount))
    }
}
