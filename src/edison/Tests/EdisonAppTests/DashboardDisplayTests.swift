import Foundation
import Testing
@testable import EdisonApp

struct DashboardDisplayTests {
    @Test func updateTimePadsMinutes() {
        let morning = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 10, minute: 3))!
        #expect(quotaUpdateTime(morning) == "10:03")
        #expect(quotaDisplayTime(morning, relativeTo: morning) == "10:03")
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: morning)!
        let previousDay = quotaDisplayTime(morning, relativeTo: tomorrow)
        #expect(previousDay.contains("10:03") && previousDay.contains("12"))
    }

    @Test func remainingTimeDoesNotClaimAnExpiredWindowIsStillActive() {
        let now = Date(timeIntervalSinceReferenceDate: 0)
        func label(_ seconds: Double, compact: Bool = false) -> String {
            quotaResetCountdown(now.addingTimeInterval(seconds), at: now, compact: compact)
        }
        #expect(label(-1) == "等待刷新")
        #expect(label(0) == "等待刷新")
        #expect(label(10) == "1 分钟后重置")
        #expect(label(3600) == "1 小时后重置")
        #expect(label(3660) == "1 小时 1 分钟后重置")
        #expect(label(90000) == "1 天 1 小时后重置")
        #expect(label(6 * 86400 - 60, compact: true) == "约 6 天后重置")
        #expect(label(5 * 3600 - 60, compact: true) == "约 5 小时后重置")
        #expect(label(90000, compact: true) == "约 1 天后重置")
    }

    @Test func trendUsesTotalCPUAndDeviceGPU() {
        let point = MetricPoint(date: Date(), primary: 18, secondary: 5, tertiary: 4)
        #expect(MetricChartStyle.cpu.value(point) == 23)
        #expect(MetricChartStyle.gpu.value(point) == 18)
        #expect(MetricChartStyle.memory.value(point) == 18)
    }
}
