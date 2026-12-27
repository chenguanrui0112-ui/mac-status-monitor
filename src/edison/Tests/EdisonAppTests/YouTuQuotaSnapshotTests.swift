import Foundation
import Testing

@testable import EdisonApp

@Suite("YouTu daily usage")
struct YouTuQuotaSnapshotTests {
    @Test("Daily usage follows the fourth-of-month cycle in Beijing time", arguments: [
        ("2026-11-04T00:00:00+08:00", 1),
        ("2026-11-04T23:59:59+08:00", 1),
        ("2026-11-11T18:53:00+08:00", 8),
        ("2026-12-03T23:59:59+08:00", 30),
        ("2026-12-04T00:00:00+08:00", 1),
        ("2027-01-01T00:00:00+08:00", 29),
        ("2027-03-03T12:00:00+08:00", 28),
        ("2028-03-03T12:00:00+08:00", 29)
    ])
    func averageUsage(example: (String, Int)) throws {
        let date = try #require(ISO8601DateFormatter().date(from: example.0))
        let snapshot = YouTuQuotaSnapshot(usedBytes: Int64(example.1) * 1_073_741_824, readAt: date)
        #expect(snapshot.averageDailyUsedBytes == 1_073_741_824)
    }

    @Test("Missing data stays unavailable and unused traffic averages zero")
    func missingAndZeroUsage() {
        #expect(YouTuQuotaSnapshot(usedBytes: 100).averageDailyUsedBytes == nil)
        #expect(YouTuQuotaSnapshot(readAt: Date()).averageDailyUsedBytes == nil)
        #expect(YouTuQuotaSnapshot(usedBytes: 0, readAt: Date()).averageDailyUsedBytes == 0)
    }
}
