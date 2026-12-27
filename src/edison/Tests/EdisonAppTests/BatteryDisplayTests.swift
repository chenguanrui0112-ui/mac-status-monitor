import Foundation
import Testing
@testable import EdisonApp

struct BatteryDisplayTests {
    private let end = Date(timeIntervalSinceReferenceDate: 200_000)

    private func reading(age: Double = 0, input: Int? = 8000, charging: Bool = false,
                         plugged: Bool = true, percent: Int = 80) throws -> BatteryReading {
        var props: [String: Any] = [
            "CurrentCapacity": percent, "ExternalConnected": plugged, "IsCharging": charging,
            "Voltage": 12_000, "Amperage": plugged ? 0 : -500, "CycleCount": 39,
            "AvgTimeToFull": 65, "AvgTimeToEmpty": 28
        ]
        if let input { props["PowerTelemetryData"] = ["SystemPowerIn": input] }
        return try #require(BatteryService.reading(from: props, at: end.addingTimeInterval(-age)))
    }

    @Test func pluggedInIsDistinctFromActivelyCharging() throws {
        let paused = try reading()
        #expect(paused.sourceLabel == "已接通电源")
        #expect(paused.chargeDetail == "电池未在充电")
        #expect(paused.powerSummary.contains("8.0 W"))
        #expect(paused.estimate == nil)
        #expect(try reading(input: nil).powerSummary == "80% · 已接通电源")
        #expect(try reading(charging: true).estimate == "充满还需 1 小时 5 分钟")
        #expect(try reading(plugged: false).estimate == "预计可用 28 分钟")
        #expect(try reading(percent: 100).sourceLabel == "电池已充满")
    }

    @Test func gapsAndMissingInputNeverBecomeFakeZeroPower() throws {
        let history = try [reading(age: 960), reading(age: 600), reading(age: 15),
                           reading(age: 10, input: nil), reading(age: 5, input: 4000), reading(input: 6000)]
        let power = BatterySeries(history: history, measure: .watts, minutes: 15, end: end)
        #expect(power.points.map(\.section) == [0, 1, 2, 2])
        #expect(power.points.map(\.value) == [8, 8, 4, 5])
        #expect(power.nearest(to: end.addingTimeInterval(-300)) == nil)
        #expect(power.nearest(to: end.addingTimeInterval(-4))?.value == 4)
        let charge = BatterySeries(history: history, measure: .charge, minutes: 15, end: end)
        #expect(charge.points.map(\.section) == [0, 1, 1, 1, 1])
        #expect(charge.upperBound == 100)
    }

    @Test func longerRangeAcceptsDownsampledHistoryAndEmptyData() throws {
        let records = try [reading(age: 7200), reading(age: 7140), reading()]
        let history = BatterySeries(history: records, measure: .watts, minutes: 180, end: end)
        #expect(history.points.map(\.section) == [0, 0, 1])
        #expect(history.nearest(to: end.addingTimeInterval(-7150))?.date == records[1].timestamp)
        let empty = BatterySeries(history: [], measure: .watts, minutes: 60, end: end)
        #expect(empty.upperBound > 0)
        #expect(empty.nearest(to: end) == nil)
    }
}
