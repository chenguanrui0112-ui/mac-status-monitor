import Foundation
import SQLite3
import Testing
@testable import EdisonApp

struct GeminiActivityReaderTests {
    // Synthetic metadata only. No prompt or response text is needed to attribute each call.
    private func varint(_ input: Int) -> [UInt8] {
        var value = input
        var result: [UInt8] = []
        while value >= 128 {
            result.append(UInt8(value & 127) | 128)
            value >>= 7
        }
        return result + [UInt8(value)]
    }

    private func field(_ id: Int, _ value: [UInt8]) -> [UInt8] {
        varint(id * 8 + 2) + varint(value.count) + value
    }

    private func step(_ id: UInt8, at seconds: Int = 1_704_067_200) -> [UInt8] {
        field(1, [8] + varint(seconds)) + field(9, field(11, [id]))
    }

    private func generation(_ id: UInt8, model: String = "gemini-flash", output: UInt8 = 7) -> [UInt8] {
        // Model enum 35, uncached input 9, output 7 (2 thinking + 5 response), cache write 3, read 50.
        let usage: [UInt8] = [8, 35, 16, 9, 24, output, 32, 3, 40, 50, 72, 2, 80, 5]
        return field(1, field(4, usage + field(11, [id])) + field(19, Array(model.utf8)))
    }

    private func database(_ file: URL, steps: [[UInt8]], generations: [[UInt8]]) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        try #require(sqlite3_open(file.path, &db) == SQLITE_OK)
        try #require(sqlite3_exec(db, "CREATE TABLE steps(metadata BLOB); CREATE TABLE gen_metadata(data BLOB)",
                                  nil, nil, nil) == SQLITE_OK)
        for (table, rows) in [("steps", steps), ("gen_metadata", generations)] {
            for row in rows {
                let bytes = row.map { String(format: "%02x", $0) }.joined()
                let sql = "INSERT INTO \(table) VALUES (X'\(bytes)')"
                try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
            }
        }
    }

    @Test func matchesResponseIDsAndCountsCacheAndReasoningOnce() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("one.db")
        try database(file, steps: [step(2, at: 1_704_153_600), step(1), step(3)],
                     generations: [generation(1), generation(2), generation(3, model: "another-model")])
        try database(dir.appendingPathComponent("copy.db"), steps: [step(1)], generations: [generation(1)])
        let before = try Data(contentsOf: file)
        let reader = GeminiActivityReader(directory: dir, timeZone: try #require(TimeZone(secondsFromGMT: -3600)))
        let result = await reader.read()
        #expect(result == ["2023-12-31": 69, "2024-01-01": 69])
        #expect(try Data(contentsOf: file) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).count == 2)
    }

    @Test func rejectsInvalidUsageUnmatchedRowsAndBrokenDatabases() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try database(dir.appendingPathComponent("bad.db"), steps: [step(1), step(2, at: 0)],
                     generations: [generation(1, output: 8), generation(2), generation(3),
                                   [10, 100, 8], [10, 1, 0xff], Array(repeating: 0xff, count: 23)])
        try Data("invalid".utf8).write(to: dir.appendingPathComponent("broken.db"))
        let result = await GeminiActivityReader(directory: dir).read()
        #expect(result.isEmpty)
    }
}
