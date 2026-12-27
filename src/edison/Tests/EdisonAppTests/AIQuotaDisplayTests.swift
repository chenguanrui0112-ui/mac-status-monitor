import Foundation
import Testing
@testable import EdisonApp

struct AIQuotaDisplayTests {
    private func window(_ minutes: Int, _ remaining: Double) -> AIQuotaWindow {
        AIQuotaWindow(id: "\(minutes)", title: minutes == 300 ? "5 小时" : "1 周",
                      durationMinutes: minutes, remainingPercent: remaining, resetsAt: nil)
    }

    @Test func shortSessionOrWeeklyOnly() {
        let weekly = window(10_080, 96)
        let session = window(300, 0)
        #expect(AIQuotaSnapshot().summaryWindow == nil)
        #expect(AIQuotaSnapshot(windows: [weekly]).summaryWindow?.period == "周额度")
        #expect(AIQuotaSnapshot(windows: [weekly, session]).summaryWindow == session)
        #expect(session.used == 100)
    }

    @Test func additionalCodexLimitsKeepTheirNamesAndDoNotReplaceTheStandardPlan() {
        let response: [String: Any] = [
            "result": ["rateLimitsByLimitId": [
                "codex": ["primary": ["usedPercent": 4, "windowDurationMins": 10_080]],
                "codex-spark": ["limitName": "Spark",
                                "primary": ["usedPercent": 20, "windowDurationMins": 300],
                                "secondary": ["usedPercent": 70, "windowDurationMins": 10_080]]
            ]]
        ]
        let snapshot = AIQuotaSnapshot(windows: CodexRateLimitParser().parse(response))
        #expect(snapshot.summaryWindow?.remaining == 96)
        #expect(Set(snapshot.windows.map(\.detailTitle)) == ["周额度", "Spark · 5 小时", "Spark · 周额度"])
    }

    @Test func remainingAndUsedAreComplementaryAfterRounding() {
        for value in [0, 0.5, 49.5, 74.5, 99.99, 100] {
            let reading = window(300, value)
            #expect(reading.remaining == percent(value))
            #expect(reading.remaining + reading.used == 100)
        }
    }

    @Test func colorThresholdsUseConsumptionWhileTheRingShowsRemaining() {
        #expect(window(300, 100).signal == window(300, 51).signal)
        #expect(window(300, 51).signal != window(300, 50).signal)
        #expect(window(300, 50).signal == window(300, 31).signal)
        #expect(window(300, 31).signal != window(300, 30).signal)
        #expect(window(300, 30).signal == window(300, 0).signal)
    }

    @Test func hoverPreviewDoesNotOverrideAPinnedTool() {
        var selection = QuotaSelection()
        selection.hover(.codex, inside: true)
        #expect(selection.visible == .codex)
        selection.hover(.gemini, inside: true)
        selection.hover(.codex, inside: false)
        #expect(selection.visible == .gemini)
        selection.toggle(.gemini)
        selection.hover(.gemini, inside: false)
        selection.hover(.codex, inside: true)
        #expect(selection.pinned == .gemini)
        #expect(selection.visible == .gemini)
        selection.toggle(.codex)
        #expect(selection.visible == .codex)
        selection.toggle(.codex)
        #expect(selection.visible == nil)
    }

    @Test func dismissalClearsPreviewAndPin() {
        var selection = QuotaSelection()
        selection.hover(.gemini, inside: true)
        selection.hover(.gemini, inside: false)
        #expect(selection.visible == nil)
        selection.toggle(.codex)
        selection.dismiss()
        #expect(selection == QuotaSelection())
    }
}
