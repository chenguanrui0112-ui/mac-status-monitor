import Foundation
import Testing
@testable import EdisonApp

struct AIActivityTests {
    private let calendar = Calendar(identifier: .gregorian)
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 9))!
    }

    @Test func accountPreservesServerTotalsAndUnreportedToday() throws {
        let input = Data("""
            {"summary":{"lifetimeTokens":12345678900,"peakDailyTokens":1357902468,
             "currentStreakDays":16,"longestStreakDays":90,"longestRunningTurnSec":101234},
             "dailyUsageBuckets":[{"startDate":"2026-12-25","tokens":9500},
                                   {"startDate":"2026-12-23","tokens":0},
                                   {"startDate":"2026-12-20","tokens":200}]}
            """.utf8)
        let activity = try #require(AIActivity.account(input, now: now))
        let days = activity.days(7, through: now)
        #expect(days.map(\.tokens) == [200, nil, nil, 0, nil, 9500, nil])
        #expect(AIActivity.sum(days.compactMap(\.tokens)) == 9700)
        #expect(activity.summary.currentStreakDays == 16)
        #expect(activity.summary.longestStreakDays == 90)
        #expect(activity.summary.longestRunningTurnSec == 101234)
        #expect(activity.summary.lifetimeTokens == 12_345_678_900)
        #expect(activity.summary.peakDailyTokens == 1_357_902_468)
        #expect(activity.latest == days[5].date)
    }

    @Test func missingDailyHistoryDoesNotDiscardAccountSummaryOrInventDailyTotals() throws {
        let data = Data(#"{"summary":{"lifetimeTokens":15000000001},"dailyUsageBuckets":null}"#.utf8)
        let result = try #require(AIActivity.account(data, now: now))
        #expect(result.summary.lifetimeTokens == 15_000_000_001)
        #expect(result.summary.peakDailyTokens == nil)
        #expect(result.latest == nil)
        #expect(AIActivity.sum(result.days(30, through: now).compactMap(\.tokens)) == nil)
        #expect(AIActivity.sum([0]) == 0)
        #expect(AIActivity.sum([Int64.max, 1]) == nil)
    }

    @Test func accountKeepsValidDatesAcrossMalformedOrDuplicateRows() throws {
        let input = Data("""
            {"summary":{"currentStreakDays":14},"dailyUsageBuckets":[
                {"startDate":"2026-12-21","tokens":40}, null,
                {"startDate":"2026-12-22","tokens":"bad"},
                {"startDate":"2026-12-23","tokens":true},
                {"startDate":"2026-12-21","tokens":40},
                {"startDate":"2026-12-26","tokens":10}]}
            """.utf8)
        let result = try #require(AIActivity.account(input, now: now))
        #expect(result.days(7, through: now).map(\.tokens) == [nil, 40, nil, nil, nil, nil, 10])
        #expect(result.summary.currentStreakDays == 14)
        let summaryOnly = Data(#"{"summary":{"lifetimeTokens":100},"dailyUsageBuckets":"unavailable"}"#.utf8)
        #expect(AIActivity.account(summaryOnly, now: now)?.summary.lifetimeTokens == 100)
    }

    @Test func rejectsUnusableHistory() {
        for text in ["bad", "{}", #"{"summary":{"lifetimeTokens":-2}}"#,
                     #"{"dailyUsageBuckets":[{"startDate":"2026-12-27","tokens":1}]}"#] {
            #expect(AIActivity.account(Data(text.utf8), now: now) == nil)
        }
        #expect(AIActivity.local(["2026-02-30": 99, "2026-12-25": -1, "invalid": 10], now: now) == nil)
    }

    @Test func localStreaksAndTotalsIncludeOnlyValidDays() throws {
        let activity = try #require(AIActivity.local([
            "2026-12-15": 10, "2026-12-16": 11, "2026-12-17": 12,
            "2026-12-18": 0, "2026-12-25": 13, "2026-12-26": 14,
            "2026-12-27": 400, "bad": 500
        ], now: now))
        #expect(activity.summary.lifetimeTokens == 60)
        #expect(activity.summary.peakDailyTokens == 14)
        #expect(activity.summary.currentStreakDays == 2)
        #expect(activity.summary.longestStreakDays == 3)
        #expect(AIActivity.sum(activity.days(7, through: now).compactMap(\.tokens)) == 27)
        #expect(activity.days(90, through: now).count == 90)
        #expect(activity.days(0, through: now).isEmpty)
        #expect(AIActivity.local(["2026-12-25": 4], now: now)?.summary.currentStreakDays == 0)
    }

    @Test func daysAreLocalCalendarDaysEvenAcrossLeapDays() throws {
        let end = try #require(calendar.date(from: DateComponents(year: 2024, month: 3, day: 1, hour: 19)))
        let activity = try #require(AIActivity.local(["2024-02-28": 1, "2024-02-29": 2, "2024-03-01": 3], now: end))
        #expect(activity.days(3, through: end).map(\.tokens) == [1, 2, 3])
        #expect(activity.summary.longestStreakDays == 3)
    }
}
