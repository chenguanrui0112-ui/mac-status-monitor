import Foundation
import Testing
@testable import EdisonApp

@Suite("Gemini quota")
struct GeminiQuotaTests {
    private let now = Date(timeIntervalSince1970: 1_798_243_200)

    private func reading(_ buckets: String, name: String = "Gemini Models") -> AIQuotaSnapshot {
        let report = """
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
            {"name":"Claude and GPT models","buckets":[{"window":"weekly","remaining_fraction":0.2}]},
            {"name":"\(name)","buckets":\(buckets)}
        ]}}}
        """
        return GeminiQuotaParser.parse(Data(report.utf8), at: now)
    }

    @Test func actualSchemaOrdersGeminiWindowsAndConvertsRemainingFraction() throws {
        let snapshot = reading("""
            [{"name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.98597,
              "reset_time":"2027-01-01T00:44:33Z"},
             {"window":"5h","remaining_fraction":1,"reset_time":"2026-12-26T06:04:54.120Z"}]
            """)
        #expect(snapshot.hasValidQuota)
        #expect(snapshot.updatedAt == now)
        #expect(snapshot.windows.map(\.durationMinutes) == [300, 10_080])
        #expect(snapshot.windows.map { percent($0.remainingPercent) } == [100, 99])
        #expect(snapshot.windows.first?.resetsAt != nil)
        let date = try Date("2027-01-01T00:44:33Z", strategy: .iso8601)
        #expect(snapshot.windows.last?.resetsAt == date)
    }

    @Test func noSubstitutionOfUnrelatedPools() {
        let snapshot = reading(#"[{"window":"weekly","remaining_fraction":0.9}]"#, name: "Gemini credits")
        #expect(snapshot.disconnected)
        #expect(snapshot.windows.isEmpty)
    }

    @Test func exhaustedIsValidAndMissingDoesNotMeanZero() {
        let snapshot = reading("""
            [{"window":"weekly","remaining_fraction":0,"reset_time":"bad"},
             {"window":"weekly","remaining_fraction":1},
             {"window":"5h","remaining_amount":10}]
            """)
        #expect(snapshot.hasValidQuota)
        #expect(snapshot.windows.map(\.remainingPercent) == [0])
        #expect(snapshot.windows.first?.resetsAt == nil)
    }

    @Test(arguments: ["[]", #"[{"window":"5h","remaining_fraction":false}]"#,
                      #"[{"window":"5h","remaining_fraction":1.2}]"#,
                      #"[{"window":"weekly","remaining_fraction":-1}]"#,
                      #"[{"window":"other","remaining_fraction":1}]"#, "null", "bad"])
    func invalidReadingsDoNotReplaceCache(_ value: String) {
        let snapshot = reading(value)
        #expect(!snapshot.hasValidQuota)
        #expect(snapshot.message != nil)
        #expect(!snapshot.disconnected)
    }

    @Test func isolatedCachesAndExplicitDisconnect() throws {
        let suite = "edison.tests.quota.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let cache = QuotaCache(defaults: defaults)
        let codex = reading(#"[{"window":"weekly","remaining_fraction":0.12}]"#)
        let gemini = reading(#"[{"window":"5h","remaining_fraction":0.34}]"#)
        cache.save(codex, for: .codex)
        cache.save(gemini, for: .gemini)
        cache.save(reading("[]"), for: .gemini)
        #expect(cache.reading(for: .gemini) == gemini)
        #expect(cache.reading(for: .codex) == codex)
        cache.clear(.gemini)
        #expect(cache.reading(for: .gemini) == nil)
        #expect(cache.reading(for: .codex) == codex)
    }
}
