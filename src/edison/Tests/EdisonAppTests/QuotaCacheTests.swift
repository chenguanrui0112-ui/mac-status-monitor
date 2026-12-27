import Foundation
import Testing
@testable import EdisonApp

struct QuotaCacheTests {
    @Test func invalidOrFailedReadingsDoNotOverwriteSuccessfulData() throws {
        let suite = "edison.tests.quotas.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let cache = QuotaCache(defaults: defaults)
        let now = Date(timeIntervalSinceReferenceDate: 1000)
        let codex = CodexQuotaSnapshot(windows: [
            .init(id: "weekly", title: "1 周", durationMinutes: 10080, remainingPercent: 35, resetsAt: nil)
        ], updatedAt: now)
        let traffic = YouTuQuotaSnapshot(usedBytes: 0, totalBytes: 100, readAt: now)
        cache.save(codex, for: .codex)
        cache.save(traffic)
        cache.save(CodexQuotaSnapshot(updatedAt: now), for: .codex)
        cache.save(YouTuQuotaSnapshot(usedBytes: -1, totalBytes: 100, readAt: now))
        cache.save(YouTuQuotaSnapshot(usedBytes: 20, totalBytes: 100, readAt: now, message: "offline"))
        #expect(cache.reading(for: .codex) == codex)
        #expect(cache.youTu == traffic)

        // A damaged preference should only affect its own card.
        defaults.set(Data([0xff]), forKey: "quota.codex.v1")
        #expect(cache.reading(for: .codex) == nil)
        #expect(cache.youTu == traffic)
    }
}
