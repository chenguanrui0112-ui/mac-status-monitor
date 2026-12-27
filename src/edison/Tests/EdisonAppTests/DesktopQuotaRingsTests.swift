import Foundation
import Testing
@testable import EdisonApp

@Suite("Desktop quota rings")
struct DesktopQuotaRingsTests {
    private typealias Ring = DesktopQuotaReading
    private let gib: Int64 = 1_073_741_824

    private func window(_ minutes: Int, _ remaining: Double, pool: String? = nil) -> AIQuotaWindow {
        .init(id: "\(minutes)", title: "period", durationMinutes: minutes,
              remainingPercent: remaining, resetsAt: nil, pool: pool)
    }

    private func item(_ tool: AIQuotaTool, _ windows: [AIQuotaWindow], stale: Bool = false,
                      disconnected: Bool = false) -> AIQuotaItem {
        let snapshot = AIQuotaSnapshot(windows: windows, updatedAt: Date(),
                                       message: stale ? "offline" : nil, disconnected: disconnected)
        return AIQuotaItem(id: tool, snapshot: snapshot, refreshing: false, refresh: {})
    }

    @Test func actualPeriodsOnlyAndStableOrder() {
        let five = window(300, 99), week = window(10_080, 32)
        let both = item(.gemini, [week, five])
        let traffic = YouTuQuotaSnapshot(usedBytes: 3 * gib, totalBytes: 4 * gib)
        let four = Ring.readings(items: [item(.codex, [week]), both], traffic: traffic)
        #expect(four.map(\.id) == [.ai(.codex, 10_080), .ai(.gemini, 300), .ai(.gemini, 10_080), .youTu])
        #expect(four.map(\.caption) == ["一周", "5 小时", "一周", "YouTu"])
        #expect(four.map(\.remainingPercent) == [32, 99, 32, 25])
        #expect(four.map(\.unit) == ["%", "%", "%", "GB"])
        #expect(four.last?.value == quotaAmount(gib).value)

        let all = Ring.readings(items: [item(.codex, [week, five]), both], traffic: traffic)
        #expect(all.map(\.id) == [.ai(.codex, 300)] + four.map(\.id))
        #expect(Set(all.map(\.id)).count == 5)
        let short = Ring.readings(items: [item(.codex, [five])], traffic: .init())
        #expect(short.map(\.id) == [.ai(.codex, 300)])
        #expect(Ring.readings(items: [], traffic: .init()).isEmpty)
    }

    @Test func missingDoesNotMeanZero() {
        let windows = [window(300, 0), window(300, 70), window(10_080, .nan), window(1440, 99), window(0, 45)]
        let rings = Ring.readings(items: [item(.codex, windows, stale: true),
                                         item(.gemini, [window(300, 100)], disconnected: true)],
                                  traffic: .init(usedBytes: gib + 1, totalBytes: gib))
        #expect(rings.map(\.id) == [.ai(.codex, 300), .youTu])
        #expect(rings.map(\.remainingPercent) == [0, 0])
        #expect(rings.first?.value == "0")
        #expect(rings.map(\.stale) == [true, false])
        #expect(rings.last?.value == quotaAmount(0).value)
    }

    @Test func ignoresAdditionalModelPoolsInsteadOfSubstitutingForMissingPeriods() {
        let windows = [window(300, 44, pool: "Spark"), window(10_080, 19, pool: "Spark"), window(10_080, 87)]
        let rings = Ring.readings(items: [item(.codex, windows)], traffic: .init())
        #expect(rings.map(\.id) == [.ai(.codex, 10_080)])
        #expect(rings.first?.remainingPercent == 87)
    }

    @Test func trafficRequiresAValidDenominatorAndKeepsItsUnit() {
        for invalid in [YouTuQuotaSnapshot(usedBytes: 1), .init(totalBytes: 1),
                        .init(usedBytes: .min, totalBytes: .max), .init(usedBytes: 0, totalBytes: 0)] {
            #expect(Ring.readings(items: [], traffic: invalid).isEmpty)
        }
        let traffic = YouTuQuotaSnapshot(usedBytes: 0, totalBytes: 1_024 * gib, message: "offline")
        let rings = Ring.readings(items: [], traffic: traffic)
        #expect(rings.map(\.id) == [.youTu])
        #expect(rings.first?.remainingPercent == 100)
        #expect(rings.first?.unit == "TB")
        #expect(rings.first?.stale == true)
    }
}
