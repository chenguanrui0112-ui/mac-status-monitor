import Foundation
import SQLite3

/// This Mac's Antigravity CLI generations only. The quota service doesn't return token history.
/// Read metadata only. Do not use conversation titles, step payloads, prompts, or credentials.
struct GeminiActivityReader: Sendable {
    var directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".gemini/antigravity-cli/conversations", isDirectory: true)
    var timeZone = TimeZone.current

    func read() async -> [String: Int64] {
        let worker = Task.detached(priority: .utility) { scan() }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private func scan() -> [String: Int64] {
        let deadline = ContinuousClock.now + .seconds(10)
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys,
                    options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]) else { return [:] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var days: [String: Int64] = [:]
        var seen = Set<Data>()
        var budget = 1_024 * 1_024 * 1_024
        for case let file as URL in files {
            guard !Task.isCancelled, ContinuousClock.now < deadline else { return [:] }
            guard file.pathExtension == "db",
                  let info = try? file.resourceValues(forKeys: Set(keys)),
                  info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? 0) > 0 else { continue }
            // Never publish a partial scan as this machine's total when the budget is exhausted.
            let rows = generations(file, budget: &budget, deadline: deadline)
            guard budget >= 0, !Task.isCancelled, ContinuousClock.now < deadline else { return [:] }
            for (response, row) in rows where seen.insert(response).inserted {
                let parts = calendar.dateComponents([.year, .month, .day], from: row.date)
                guard let year = parts.year, let month = parts.month, let day = parts.day else { continue }
                let key = String(format: "%04d-%02d-%02d", year, month, day)
                days[key, default: 0] += row.tokens
            }
        }
        return days
    }

    private typealias Generation = (date: Date, tokens: Int64)

    private func generations(_ url: URL, budget: inout Int, deadline: ContinuousClock.Instant) -> [Data: Generation] {
        // Immutable reads never create auxiliary files or checkpoint the CLI's database.
        // A live WAL can contain newer generations; wait for a checkpoint rather than mixing versions.
        let path = url.absoluteString + "?mode=ro&immutable=1"
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_URI
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK, let db else { return [:] }
        sqlite3_limit(db, SQLITE_LIMIT_LENGTH, 16 * 1_024 * 1_024)
        sqlite3_exec(db, "PRAGMA trusted_schema=OFF", nil, nil, nil)
        let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate

        func each(_ query: String, _ process: (WireMessage) -> Void) -> Bool {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { return false }
            while !Task.isCancelled, ContinuousClock.now < deadline {
                let status = sqlite3_step(statement)
                if status == SQLITE_DONE { return true }
                guard status == SQLITE_ROW else { return false }
                let count = Int(sqlite3_column_bytes(statement, 0))
                budget -= count + 64
                guard budget >= 0 else { return false }
                guard let blob = sqlite3_column_blob(statement, 0),
                      let message = WireMessage(UnsafeRawBufferPointer(start: blob, count: count)) else { continue }
                process(message)
            }
            return false
        }

        // The step index embedded in a generation can refer to its predecessor. Match the
        // actual model step's response ID instead of assigning a whole chat to its file date.
        var dates = [Data: Date]()
        let latest = Int64(Date().timeIntervalSince1970) + 300
        guard each("SELECT metadata FROM steps", { step in
            guard let response = step.child(9)?.responseID,
                  let seconds = step.child(1)?.numbers[1],
                  seconds >= 1_577_836_800, seconds <= latest else { return }
            dates[response] = Date(timeIntervalSince1970: Double(seconds))
        }), !dates.isEmpty else { return [:] }

        var results: [Data: Generation] = [:]
        guard each("SELECT data FROM gen_metadata", { record in
            guard let generation = record.child(1), let name = generation.bytes[19], name.count <= 128,
                  String(decoding: name, as: UTF8.self).lowercased().hasPrefix("gemini-"),
                  let usage = generation.child(4), let response = usage.responseID,
                  let date = dates[response], let total = usage.tokens else { return }
            results[response] = (date, total)
        }), modified == (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        else { return [:] }
        return results
    }
}

/// Minimal reader for the CLI's unversioned protobuf metadata. Slices are valid only
/// while sqlite3_step is on this row. Unknown length-delimited fields are never decoded.
private struct WireMessage {
    private(set) var numbers = [Int: Int64]()
    private(set) var bytes = [Int: UnsafeRawBufferPointer]()

    init?(_ buffer: UnsafeRawBufferPointer) {
        var cursor = 0
        func varint() -> Int? {
            var value = 0
            for shift in stride(from: 0, through: 56, by: 7) {
                guard cursor < buffer.count else { return nil }
                let byte = buffer[cursor]
                cursor += 1
                value |= Int(byte & 0x7f) << shift
                if byte < 0x80 { return value }
            }
            return nil
        }
        var count = 0
        while cursor < buffer.count {
            count += 1
            guard count <= 4096, let tag = varint(), tag >= 8 else { return nil }
            let number = tag >> 3
            switch tag & 7 {
            case 0:
                guard let value = varint() else { return nil }
                numbers[number] = Int64(value)
            case 1: cursor += 8
            case 2:
                guard let length = varint(), length <= buffer.count - cursor else { return nil }
                bytes[number] = UnsafeRawBufferPointer(rebasing: buffer[cursor..<(cursor + length)])
                cursor += length
            case 5: cursor += 4
            default: return nil
            }
        }
        guard cursor == buffer.count else { return nil }
    }

    func child(_ field: Int) -> WireMessage? {
        bytes[field].flatMap(WireMessage.init)
    }

    var responseID: Data? {
        guard let id = bytes[11], (1...512).contains(id.count) else { return nil }
        return Data(id)
    }

    var tokens: Int64? {
        // #1 is a model enum. #2 excludes cache reads/writes. #3 includes both
        // thinking (#9) and response text (#10); reject incompatible layouts.
        let fields = [2, 3, 4, 5, 9, 10]
        guard fields.allSatisfy({ bytes[$0] == nil && numbers[$0, default: 0] <= 100_000_000 }),
              let output = numbers[3], output > 0,
              output == numbers[9, default: 0] + numbers[10, default: 0] else { return nil }
        return numbers[2, default: 0] + output + numbers[4, default: 0] + numbers[5, default: 0]
    }
}
