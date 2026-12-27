import Foundation
import Testing
import zlib
@testable import EdisonApp

/// Synthetic, single-device App.InFocus segments. Tests never inspect the
/// machine's real usage history or depend on its privacy permissions.
enum BiomeFixture {
    static func write(_ sessions: [UsageSession], in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let first = sessions.map(\.start).min() ?? Date()
        let name = String(Int64(first.timeIntervalSinceReferenceDate * 1_000_000))
        let records = sessions.flatMap { session in
            [event(session.bundleID, true, session.start), event(session.bundleID, false, session.end)]
        }
        try segment(records).write(to: directory.appendingPathComponent(name))
    }

    fileprivate static func encoded<T: FixedWidthInteger>(_ number: T) -> Data {
        withUnsafeBytes(of: number.littleEndian) { Data($0) }
    }

    fileprivate static func event(_ id: String, _ start: Bool, _ time: Date, kind: UInt8? = 1) -> Data {
        var data = Data([0x08, 0x80, 0x01])
        if let kind { data.append(contentsOf: [0x10, kind]) }
        data.append(contentsOf: [0x18, start ? 1 : 0, 0x21])
        data.append(encoded(time.timeIntervalSinceReferenceDate.bitPattern))
        data.append(contentsOf: [0x32, UInt8(id.utf8.count)])
        data.append(contentsOf: id.utf8)
        data.append(contentsOf: [0x4a, 0x03, 0x31, 0x2e, 0x30, 0x5d, 0, 0, 0, 0])
        return data
    }

    fileprivate static func segment(_ payloads: [Data], v1: Bool = false, deleted: Set<Int> = []) -> Data {
        var result = Data(repeating: 0, count: v1 ? 56 : 32)
        let offset = v1 ? 52 : 0
        result.replaceSubrange(offset..<(offset + 4), with: "SEGB".utf8)
        var entries = [Data]()
        for (index, payload) in payloads.enumerated() {
            if v1 {
                result.append(encoded(UInt32(payload.count)))
                result.append(encoded(UInt32(deleted.contains(index) ? 3 : 1)))
                result.append(Data(count: 16))
            }
            let checksum = payload.withUnsafeBytes {
                crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt(payload.count))
            }
            result.append(encoded(UInt32(checksum)))
            result.append(Data(count: 4))
            result.append(payload)
            if !v1 {
                var entry = encoded(UInt32(result.count - 32)) + encoded(UInt32(1)) + Data(count: 8)
                entries.append(entry)
                if deleted.contains(index) {
                    entry[4] = 3
                    entries.append(entry)
                }
            }
            while !result.count.isMultiple(of: v1 ? 8 : 4) { result.append(0) }
        }
        if v1 {
            result.replaceSubrange(0..<4, with: encoded(UInt32(result.count)))
        } else {
            entries += [Data(count: 16), Data([0, 0, 0, 0, 4]) + Data(count: 11)]
            result.append(Data(count: 64))
            for entry in entries.reversed() { result.append(entry) }
            result.replaceSubrange(4..<8, with: encoded(UInt32(entries.count)))
        }
        return result
    }
}

@Suite("Synced App.InFocus segments")
struct BiomeUsageReaderTests {
    private typealias Fixture = BiomeFixture
    private typealias ReadError = BiomeUsageReader.ReadError
    private let start = Date(timeIntervalSinceReferenceDate: 818_000_000)
    private let device = "phone"
    private let app = "com.example.focus"

    private var fixtureDirectory: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/biome-" + UUID().uuidString)
    }

    private func time(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
    private func session(_ from: Double, _ to: Double) -> UsageSession {
        UsageSession(deviceID: device, bundleID: app, start: time(from), end: time(to))
    }

    private func read(_ files: [Data], onPartial: (() -> Void)? = nil) throws -> [UsageSession] {
        let dir = fixtureDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for (index, data) in files.enumerated() {
            let name = String(Int64(time(Double(index)).timeIntervalSinceReferenceDate * 1_000_000))
            try data.write(to: dir.appendingPathComponent(name))
        }
        return try BiomeUsageReader.sessions(in: dir, deviceID: device, from: start, until: time(3600),
                                             onPartial: onPartial)
    }

    @Test(arguments: [false, true])
    func readsOnlyLiveRecordsAndAppPairs(v1: Bool) throws {
        let records = [
            Fixture.event(app, true, time(200), kind: nil), Fixture.event(app, false, time(221), kind: nil),
            Fixture.event(app, true, time(310)), Fixture.event(app, false, time(361)),
            Fixture.event(app, true, time(640)), Fixture.event(app, false, time(670)),
            Fixture.event(app, true, time(690), kind: 3), Fixture.event(app, false, time(700), kind: 3),
            Fixture.event("com.apple.springboard.stand-by", true, time(800)),
            Fixture.event("com.apple.springboard.stand-by", false, time(900))
        ]
        let data = Fixture.segment(records, v1: v1, deleted: [2, 3])
        #expect(try read([data]) == [session(200, 221), session(640, 670)])
    }

    @Test func pairsAcrossSegmentsInTimestampOrderAndSkipsUnclosedSessions() throws {
        let first = Fixture.segment([
            Fixture.event(app, true, time(-90)), Fixture.event(app, true, time(240)),
            Fixture.event(app, false, time(480)), Fixture.event("another", true, time(600))
        ])
        let second = Fixture.segment([
            Fixture.event(app, false, time(60)), Fixture.event(app, true, time(241)),
            Fixture.event(app, true, time(500)), Fixture.event(app, false, time(3700))
        ])
        #expect(try read([first, second, first]) == [session(0, 60), session(241, 480)])
    }

    @Test func checksCRCAndKeepsOtherValidSessions() throws {
        var damaged = Fixture.segment([Fixture.event(app, true, start), Fixture.event(app, false, time(60))])
        damaged[32] ^= 1
        let valid = Fixture.segment([Fixture.event(app, true, time(100)), Fixture.event(app, false, time(160))])
        var partial = 0
        let warning = { partial += 1 }
        #expect(throws: ReadError.corruptSegment) { try read([damaged], onPartial: warning) }
        #expect(partial == 0)
        #expect(try read([damaged, valid, damaged], onPartial: warning) == [session(100, 160)])
        #expect(partial == 1)
    }

    @Test func ignoresStaleDamageAndUnwrittenTailWhenReportingPartialResults() throws {
        var segment = Fixture.segment([
            Fixture.event(app, true, time(-200)), Fixture.event(app, false, time(-150)),
            Fixture.event(app, true, time(60)), Fixture.event(app, false, time(120))
        ])
        segment[32] ^= 1
        segment.replaceSubrange((segment.count - 8)..<segment.count,
                                with: Fixture.encoded(time(-200).timeIntervalSinceReferenceDate.bitPattern))
        var partial = 0
        for tail in [Data(), Data("SEGB".utf8), Data(count: 128), Fixture.segment([])] {
            let result = try read([segment, tail]) { partial += 1 }
            #expect(result == [session(60, 120)])
            #expect(partial == 0)
        }
    }

    @Test func malformedRecordsCannotOverflowAndUnknownFormatIsNotZeroUsage() throws {
        #expect(try read([]).isEmpty)
        #expect(try read([Fixture.segment([])]).isEmpty)
        #expect(throws: ReadError.unsupportedFormat) { try read([Data(count: 64)]) }
        #expect(throws: ReadError.corruptSegment) { try read([Data(count: 2)]) }
        var broken = Fixture.segment([])
        broken.replaceSubrange(4..<8, with: Fixture.encoded(UInt32.max))
        #expect(throws: ReadError.corruptSegment) { try read([broken]) }
        for malformed in [Data([0x32] + Array(repeating: 0xff, count: 9) + [1]),
                          Data(repeating: 0xff, count: 11), Data([0x21, 1]), Data([0x32, 1, 0xff]),
                          Fixture.event(app, true, Date(timeIntervalSinceReferenceDate: .nan))] {
            #expect(throws: ReadError.unsupportedFormat) { try read([Fixture.segment([malformed])]) }
        }
    }

    @Test func skipsTombstonesOldFilesAndUnrelatedNames() throws {
        let dir = fixtureDirectory
        defer { try? FileManager.default.removeItem(at: dir) }
        try Fixture.write([session(3, 81)], in: dir)
        try Fixture.write([session(110, 160)], in: dir.appendingPathComponent("tombstone"))
        try Fixture.write([session(-400_000, -399_999)], in: dir)
        let ignored = Fixture.segment([Fixture.event(app, true, time(150)), Fixture.event(app, false, time(190))])
        for name in ["metadata.plist", "10000000"] { try ignored.write(to: dir.appendingPathComponent(name)) }
        let result = try BiomeUsageReader.sessions(in: dir, deviceID: device, from: start, until: time(300))
        #expect(result == [session(3, 81)])
    }

    @Test func preservesIOErrorsSkipsSymbolicLinksAndBoundsReads() throws {
        let dir = fixtureDirectory
        defer { try? FileManager.default.removeItem(at: dir) }
        func load() throws -> [UsageSession] {
            try BiomeUsageReader.sessions(in: dir, deviceID: device, from: start, until: time(300))
        }
        #expect(throws: CocoaError.self) { try load() }
        let target = dir.appendingPathComponent("tombstone")
        try Fixture.write([session(0, 60)], in: target)
        let name = String(Int64(start.timeIntervalSinceReferenceDate * 1_000_000))
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent(name),
            withDestinationURL: target.appendingPathComponent(name))
        #expect(try load().isEmpty)
        let oversized = dir.appendingPathComponent("818000001000000")
        try Data().write(to: oversized)
        let file = try FileHandle(forWritingTo: oversized)
        try file.truncate(atOffset: 17 * 1_024 * 1_024)
        try file.close()
        #expect(throws: ReadError.limitExceeded) { try load() }
    }
}
