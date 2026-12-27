import Foundation
import Testing
@testable import EdisonApp

@Suite("Device usage aggregation")
struct MacUsageTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()

    private var midnight: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 26))! }

    private func session(_ id: String, _ start: TimeInterval, _ end: TimeInterval,
                         device: String = "phone") -> UsageSession {
        UsageSession(deviceID: device, bundleID: id, start: midnight.addingTimeInterval(start),
                     end: midnight.addingTimeInterval(end))
    }

    private func report(_ rows: [UsageSession], now: TimeInterval = 7_200) -> MacUsageSnapshot {
        .aggregate(rows, now: midnight.addingTimeInterval(now), calendar: calendar)
    }

    @Test func clipsToLocalTodayAndSplitsAtHourBoundaries() {
        let rows = [
            session("old", -90, 0), session("one", -40, 15),
            session("two", 3_590.25, 3_620), session("future", 3_630, 3_700)
        ]
        let result = report(rows, now: 3_610.5)
        #expect(result.totalSeconds == 35.25)
        #expect(result.topApps.map(\.id) == ["two", "one"])
        #expect(result.hourly[0] == [9.75, 15, 0, 0, 0])
        #expect(result.hourly[1] == [10.5, 0, 0, 0, 0])
        #expect(report(rows, now: 0) == .empty)
    }

    @Test func duplicatesAndNestedOrCrossingSessionsDoNotInflateTotals() {
        let rows = [
            session("one", 10, 100), session("two", 20, 40),
            session("three", 25, 60), session("three", 45, 55)
        ]
        let result = report(rows)
        #expect(result.totalSeconds == 90)
        #expect(result.topApps.map(\.id) == ["one", "three", "two"])
        #expect(result.hourly[0] == [50, 35, 5, 0, 0])
        #expect(report((rows + rows).reversed()) == result)
    }

    @Test func tiesAreStableAndUseActualStartsEvenBeforeMidnight() {
        let rows = [
            session("outer", -50, 120), session("newer", -10, 60),
            session("b", 20, 45), session("a", 20, 45), session("c", 20, 50)
        ]
        let result = report(rows)
        #expect(result.topApps.map(\.id) == ["outer", "newer", "a", "c"])
        #expect(result.hourly[0] == [60, 30, 25, 5, 0])
        #expect(report(rows.reversed()) == result)
    }

    @Test func simultaneousDevicesContributeIndependentlyAndMergeMatchingApps() {
        let result = report([
            session("one", 0, 100), session("one", 25, 50, device: "tablet"),
            session("two", 0, 55, device: "desktop")
        ])
        #expect(result.totalSeconds == 180)
        #expect(result.topApps.map(\.seconds) == [125, 55])
        #expect(result.hourly[0] == [125, 55, 0, 0, 0])
    }

    @Test func localUsageIsPrivateUnlessTheSameBundleAlsoContributesRemotely() {
        let localOnly = MacUsageApp(name: "mac", bundleID: "mac", seconds: 90)
        #expect(!localOnly.hasRemoteUsage)
        #expect(report([session("mac", 0, 90, device: "local")]).topApps == [localOnly])
        let rows = [
            session("mac", 0, 90, device: "local"), session("both", 90, 180, device: "local"),
            session("both", 120, 150), session("phone", 0, 80), session("MAC", 5, 25, device: "tablet")
        ]
        let result = report(rows)
        #expect(result.topApps.map(\.id) == ["both", "mac", "phone", "MAC"])
        #expect(result.topApps.map(\.hasRemoteUsage) == [true, false, true, true])
        #expect(result.hourly[0] == [120, 90, 80, 20, 0])
        #expect(result.totalSeconds == 310)
        #expect(report((rows + rows).reversed()) == result)
    }

    @Test func overlappingRemoteRowsOnlyQualifyIfTheyWinTime() {
        let result = report([
            session("hidden", 0, 80, device: "local"), session("partial", 80, 120, device: "local"),
            session("hidden", 10, 30), session("active", 10, 30),
            session("partial", 30, 60), session("active", 40, 60)
        ])
        #expect(result.topApps.map(\.id) == ["hidden", "partial", "active"])
        #expect(result.topApps.map(\.hasRemoteUsage) == [false, true, true])
        #expect(result.hourly[0] == [80, 50, 40, 0, 0])
        #expect(result.totalSeconds == 170)
    }

    @Test func yesterdayAndFutureRemoteActivityDoNotExposeLocalApps() {
        let result = report([
            session("past", 0, 90, device: "local"), session("past", -30, 0),
            session("future", 90, 150, device: "local"), session("future", 180, 200),
            session("crossing", -30, 10), session("current", 160, 200)
        ], now: 180)
        #expect(result.topApps.map(\.id) == ["past", "future", "current", "crossing"])
        #expect(result.topApps.map(\.hasRemoteUsage) == [false, false, true, true])
        #expect(result.totalSeconds == 180)
    }

    @Test func concurrentDevicesCanExceedOneHourPerHour() {
        let result = report([
            session("a", -1_000, 18_000), session("b", 0, 9_000, device: "tablet")
        ])
        #expect(result.totalSeconds == 14_400)
        #expect(result.hourly[0] == [3_600, 3_600, 0, 0, 0])
        #expect(result.hourly[1] == result.hourly[0])
    }

    @Test func ranksAcrossTheWholeDayAndGroupsOthersByHour() {
        let rows = [
            session("a", 0, 45), session("b", 45, 85), session("c", 85, 125),
            session("d", 125, 135), session("e", 3_600, 3_615),
            session("f", 3_615, 3_675)
        ]
        let result = MacUsageSnapshot.aggregate(rows, now: midnight.addingTimeInterval(7_200),
                                                calendar: calendar) { $0 == "a" ? "甲" : "" }
        #expect(result.topApps.map(\.name) == ["f", "甲", "b", "c"])
        #expect(result.hourly.count == 24)
        #expect(result.hourly.allSatisfy { $0.count == 5 })
        #expect(result.hourly[0] == [0, 45, 40, 40, 10])
        #expect(result.hourly[1] == [60, 0, 0, 0, 15])
        #expect(result.totalSeconds == 210)
        #expect(result.hourly.flatMap { $0 }.reduce(0, +) == result.totalSeconds)
    }

    @Test func ignoresInvalidDatesAndIdentifiersWithoutMaskingValidRows() {
        let invalid = [
            session("bad", 10, 9), session("bad", 10, 10), session("bad", .nan, 60),
            session("bad", 0, .infinity), session("bad", -.infinity, 70),
            session(" ", 10, 50), session("bad", 20, 30, device: "")
        ]
        #expect(report(invalid) == .empty)
        #expect(report(invalid + [session("good", 0, 80)]).totalSeconds == 80)
        #expect(report([session("good", 0, 80)], now: .nan) == .empty)
        #expect(report([session("good", 0, 80)], now: .infinity) == .empty)
    }

    @Test func repeatedAndSkippedLocalHoursUseTheirRealDuration() throws {
        var local = calendar
        local.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        for (month, day, bins) in [(3, 8, [3_600, 3_600, 0, 3_600]), (11, 1, [3_600, 7_200, 3_600, 3_600])] {
            let start = try #require(local.date(from: DateComponents(year: 2026, month: month, day: day)))
            let now = try #require(local.date(bySettingHour: 4, minute: 0, second: 0, of: start))
            let row = UsageSession(deviceID: "phone", bundleID: "one", start: start, end: now)
            let result = MacUsageSnapshot.aggregate([row], now: now, calendar: local)
            #expect(result.hourly.prefix(4).map { Int($0[0]) } == bins)
            #expect(result.totalSeconds == now.timeIntervalSince(start))
        }
    }
}
