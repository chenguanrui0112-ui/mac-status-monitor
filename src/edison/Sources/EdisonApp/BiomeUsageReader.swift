import Foundation
import zlib

/// A read-only view of one device's App.InFocus directory. Both the SEGB layout
/// and the protobuf field numbers are undocumented and can change with macOS.
/// Format notes: https://www.knowledgecparser.com/en/blog/biome-segb-file-format
/// https://github.com/tobias-x/screentime-archive#how-it-works
enum BiomeUsageReader {
    enum ReadError: Error, Equatable {
        case unsupportedFormat, corruptSegment, limitExceeded
    }

    private static let day: TimeInterval = 86_400
    private static let excluded: Set<String> = [
        "com.apple.springboard", "com.apple.springboard.stand-by", "com.apple.loginwindow",
        "com.apple.screensaver.engine", "com.apple.controlcenter", "com.apple.notificationcenterui"
    ]

    static func sessions(in directory: URL, deviceID: String, from: Date, until: Date,
                         onPartial: (() -> Void)? = nil) throws -> [UsageSession] {
        guard from < until else { return [] }
        let earliest = from.addingTimeInterval(-day)
        let window = from.timeIntervalSinceReferenceDate...until.timeIntervalSinceReferenceDate
        // Segment names are creation times in Apple microseconds, not the
        // enclosed event times. Include one preceding, possibly still open file.
        let urls = try FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: .skipsHiddenFiles)
        let files = urls.compactMap { url -> (Int64, URL)? in
            guard let value = Int64(url.lastPathComponent), value > 0 else { return nil }
            return (value, url)
        }.sorted { $0.0 > $1.0 }
        var budget = 64 * 1_024 * 1_024
        var events = Set<Event>()
        var failure: ReadError?
        var partial = false
        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            guard index < 512 else { throw ReadError.limitExceeded }
            let (name, url) = file
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true else { continue }
            guard let size = info.fileSize, size >= 0, size <= min(budget, 16 * 1_024 * 1_024)
            else { throw ReadError.limitExceeded }
            budget -= size
            // Read a bounded snapshot. Do not memory-map live, mutable segments.
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: size) ?? Data()
            let created = Double(name) / 1_000_000
            var relevant = window.contains(created)
            do {
                try data.withUnsafeBytes { bytes in
                    try decode(bytes, window: window) { event in
                        guard event.time >= earliest, event.time <= until,
                              event.kind != 3, !excluded.contains(event.app.lowercased()) else { return }
                        if event.time >= from { relevant = true }
                        guard events.count < 100_000 else { throw ReadError.limitExceeded }
                        events.insert(event)
                    }
                }
            } catch let error as ReadError where error != .limitExceeded {
                // A partially written segment should not hide valid pairs in others.
                failure = error
                // The newest file may just have been allocated. A blank or
                // incomplete header there needn't invalidate today's report.
                let allocating = index == 0 && (data.count < 32 || data.allSatisfy { $0 == 0 })
                if relevant && !allocating { partial = true }
            }
            if created < earliest.timeIntervalSinceReferenceDate { break }
        }

        try Task.checkCancellation()
        var starts: [String: Date] = [:]
        var result: [UsageSession] = []
        // A new start supersedes a missing end. Never extend an open iPhone
        // session to "now": the next sync may be hours away.
        for event in events.sorted(by: Event.ordered) {
            if event.started {
                starts[event.app] = event.time
            } else if let start = starts.removeValue(forKey: event.app),
                      event.time > from, start < event.time, event.time.timeIntervalSince(start) <= day {
                result.append(UsageSession(deviceID: deviceID, bundleID: event.app,
                                           start: max(start, from), end: event.time))
            }
        }
        if result.isEmpty, let failure { throw failure }
        if partial { onPartial?() }
        return result
    }

    private static func decode(_ bytes: UnsafeRawBufferPointer, window: ClosedRange<Double>,
                               emit: (Event) throws -> Void) throws {
        // All offsets in SEGB are little-endian. Callers check the enclosing
        // record before loading any word, including unaligned fields.
        func word(_ index: Int) -> Int {
            Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: index, as: UInt32.self)))
        }
        func time(_ index: Int) -> Double {
            Double(bitPattern: UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: index, as: UInt64.self)))
        }
        var issue: ReadError?
        func record(_ range: Range<Int>, checksum: Int, recorded: Double) throws {
            // The trailer time is a write time, not the event's foreground
            // time. Only use it to suppress errors from unrelated older data.
            let relevant = !recorded.isFinite || recorded <= 0 || window.contains(recorded)
            let payload = UnsafeRawBufferPointer(rebasing: bytes[range])
            guard crc32(0, payload.bindMemory(to: Bytef.self).baseAddress, uInt(range.count)) == checksum
            else {
                if relevant { issue = .corruptSegment }
                return
            }
            guard let event = Event.read(payload) else {
                if relevant { issue = .unsupportedFormat }
                return
            }
            try emit(event)
        }

        let magic = 0x42474553 // SEGB
        guard bytes.count >= 32 else { throw ReadError.corruptSegment }
        if word(0) == magic {
            let count = word(4)
            guard count <= (bytes.count - 32) / 16 else { throw ReadError.corruptSegment }
            guard count <= 250_000 else { throw ReadError.limitExceeded }
            let table = bytes.count - count * 16
            // The v2 trailer grows backwards. A deletion can refer to the same
            // payload as an earlier write. It wins regardless of trailer order.
            var entries: [Int: (live: Bool, recorded: Double)] = [:]
            for index in stride(from: table, to: bytes.count, by: 16) {
                let state = word(index + 4)
                guard state == 1 || state == 3 else {
                    if state != 0 && state != 4 { issue = .unsupportedFormat }
                    continue
                }
                let end = 32 + word(index)
                guard end > 32, end <= table else { issue = .corruptSegment; continue }
                entries[end] = (state == 1 && entries[end]?.live != false, time(index + 8))
            }
            var start = 32
            for end in entries.keys.sorted() {
                guard end >= start + 8 else { issue = .corruptSegment; continue }
                if let entry = entries[end], entry.live {
                    try record((start + 8)..<end, checksum: word(start), recorded: entry.recorded)
                }
                start = (end + 3) & ~3
            }
        } else if bytes.count >= 56, word(52) == magic {
            // Older peers can still have v1 segments: a length and CRC in each
            // record header, no trailer and eight-byte alignment.
            let limit = word(0)
            guard limit >= 56, limit <= bytes.count else { throw ReadError.corruptSegment }
            var start = 56
            while start < limit {
                guard start + 32 <= limit else { throw ReadError.corruptSegment }
                let end = start + 32 + word(start)
                guard end <= limit else { throw ReadError.corruptSegment }
                switch word(start + 4) {
                case 1: try record((start + 32)..<end, checksum: word(start + 24), recorded: time(start + 8))
                case 0, 3, 4: break
                default: issue = .unsupportedFormat
                }
                start = (end + 7) & ~7
            }
        } else {
            throw ReadError.unsupportedFormat
        }
        if let issue { throw issue }
    }

    private struct Event: Hashable {
        let app: String
        let time: Date
        let started: Bool
        let kind: UInt64?

        static func ordered(_ a: Self, _ b: Self) -> Bool {
            if a.time != b.time { return a.time < b.time }
            if a.started != b.started { return !a.started }
            return a.app < b.app
        }

        static func read(_ payload: UnsafeRawBufferPointer) -> Self? {
            var cursor = 0
            func varint() -> UInt64? {
                var result: UInt64 = 0
                for shift in stride(from: 0, through: 63, by: 7) {
                    guard cursor < payload.count else { return nil }
                    let byte = payload[cursor]
                    cursor += 1
                    if shift == 63, byte > 1 { return nil }
                    result |= UInt64(byte & 0x7f) << shift
                    if byte < 128 { return result }
                }
                return nil
            }
            var kind: UInt64?, status: UInt64?, timestamp: Double?, app: String?
            while cursor < payload.count {
                guard let key = varint(), key >= 8, key <= UInt32.max else { return nil }
                let field = key >> 3
                switch key & 7 {
                case 0:
                    guard let value = varint() else { return nil }
                    if field == 2 { kind = value }
                    if field == 3 { status = value }
                case 1:
                    guard cursor + 8 <= payload.count else { return nil }
                    if field == 4 {
                        let bits = payload.loadUnaligned(fromByteOffset: cursor, as: UInt64.self)
                        timestamp = Double(bitPattern: UInt64(littleEndian: bits))
                    }
                    cursor += 8
                case 2:
                    guard let length = varint(), length <= UInt64(payload.count - cursor) else { return nil }
                    let end = cursor + Int(length)
                    if field == 6 {
                        guard (1...512).contains(length) else { return nil }
                        app = String(bytes: payload[cursor..<end], encoding: .utf8)
                    }
                    cursor = end
                case 5:
                    guard cursor + 4 <= payload.count else { return nil }
                    cursor += 4
                default: return nil
                }
            }
            guard let app, app.rangeOfCharacter(from: .controlCharacters) == nil,
                  let status, status <= 1, let timestamp, timestamp.isFinite, timestamp > 0 else { return nil }
            return Event(app: app, time: Date(timeIntervalSinceReferenceDate: timestamp),
                         started: status == 1, kind: kind)
        }
    }
}
