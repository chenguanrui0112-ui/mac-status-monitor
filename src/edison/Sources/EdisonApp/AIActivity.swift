import Foundation

/// A date bucket is a calendar day, not a timestamp. Preserve the provider's
/// YYYY-MM-DD label in the local calendar, including across DST changes.
struct AIActivity: Sendable {
    struct Summary: Decodable, Sendable {
        var lifetimeTokens: Int64?
        var peakDailyTokens: Int64?
        var currentStreakDays: Int?
        var longestStreakDays: Int?
        var longestRunningTurnSec: Int64?
    }

    struct Day: Identifiable, Equatable, Sendable {
        let date: Date
        let tokens: Int64?
        var id: Date { date }
    }

    private let daily: [Date: Int64]
    let summary: Summary
    let calendar: Calendar
    var latest: Date? { daily.keys.max() }

    static func read(_ tool: AIQuotaTool) async -> AIActivity? {
        switch tool {
        case .codex:
            guard let data = await CodexQuotaProvider.tokenUsage() else { return nil }
            return account(data)
        case .gemini:
            let counts = await GeminiActivityReader().read()
            return local(counts)
        }
    }

    static func account(_ data: Data, now: Date = Date()) -> Self? {
        // The server may update summary and daily data independently. Keep usable
        // days when one row is malformed, and preserve totals if history is absent.
        struct Partial<Value: Decodable>: Decodable {
            let value: Value?
            init(from decoder: Decoder) { value = try? Value(from: decoder) }
        }
        struct Bucket: Decodable {
            let startDate: String
            let tokens: Int64
        }
        struct Report: Decodable {
            let summary: Partial<Summary>?
            let dailyUsageBuckets: Partial<[Partial<Bucket>]>?
        }
        guard let report = try? JSONDecoder().decode(Report.self, from: data) else { return nil }
        var counts: [String: Int64] = [:]
        for row in report.dailyUsageBuckets?.value ?? [] {
            if let bucket = row.value, bucket.tokens >= 0 {
                counts[bucket.startDate] = bucket.tokens
            }
        }
        return AIActivity(counts, account: report.summary?.value ?? Summary(), now: now)
    }

    static func local(_ counts: [String: Int64], now: Date = Date()) -> Self? {
        AIActivity(counts, account: nil, now: now)
    }

    private init?(_ counts: [String: Int64], account: Summary?, now: Date) {
        let calendar = Calendar(identifier: .gregorian)
        self.calendar = calendar
        let today = calendar.startOfDay(for: now)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        var byDate: [Date: Int64] = [:]
        for (key, value) in counts where key.utf8.count == 10 && value >= 0 {
            guard let day = formatter.date(from: key), day <= today, formatter.string(from: day) == key else { continue }
            byDate[day] = value
        }
        daily = byDate
        if var stats = account {
            if let total = stats.lifetimeTokens, total < 0 { stats.lifetimeTokens = nil }
            if let peak = stats.peakDailyTokens, peak < 0 { stats.peakDailyTokens = nil }
            if let days = stats.currentStreakDays, days < 0 { stats.currentStreakDays = nil }
            if let days = stats.longestStreakDays, days < 0 { stats.longestStreakDays = nil }
            if let seconds = stats.longestRunningTurnSec, seconds < 0 { stats.longestRunningTurnSec = nil }
            guard !daily.isEmpty || stats.lifetimeTokens != nil || stats.peakDailyTokens != nil ||
                    stats.currentStreakDays != nil || stats.longestStreakDays != nil ||
                    stats.longestRunningTurnSec != nil else { return nil }
            summary = stats
        } else {
            guard !daily.isEmpty else { return nil }
            var previous: Date?
            var streak = 0
            var longest = 0
            for day in byDate.keys.sorted() where byDate[day, default: 0] > 0 {
                let consecutive = previous.flatMap { calendar.date(byAdding: .day, value: 1, to: $0) } == day
                streak = consecutive ? streak + 1 : 1
                longest = max(longest, streak)
                previous = day
            }
            summary = Summary(lifetimeTokens: Self.sum(byDate.values), peakDailyTokens: byDate.values.max(),
                              currentStreakDays: previous == today ? streak : 0, longestStreakDays: longest)
        }
    }

    func days(_ count: Int, through now: Date = Date()) -> [Day] {
        let today = calendar.startOfDay(for: now)
        return (0..<max(0, count)).reversed().compactMap { delta in
            guard let date = calendar.date(byAdding: .day, value: -delta, to: today) else { return nil }
            return Day(date: date, tokens: daily[date])
        }
    }

    static func sum(_ values: some Sequence<Int64>) -> Int64? {
        var result: Int64?
        for value in values {
            let (total, overflow) = (result ?? 0).addingReportingOverflow(value)
            if overflow { return nil }
            result = total
        }
        return result
    }
}
