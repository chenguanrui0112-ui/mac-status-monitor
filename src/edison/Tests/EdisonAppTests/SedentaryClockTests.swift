import Foundation
import Testing
@testable import EdisonApp

struct SedentaryClockTests {
    @Test func stretchRestartsFullReminderIntervalAndPreservesPause() {
        let start = Date(timeIntervalSince1970: 0)
        var clock = SedentaryClock(now: start)
        let firstReminder = clock.shouldRemind(now: start.addingTimeInterval(2700))
        #expect(firstReminder)

        let stretch = start.addingTimeInterval(3000)
        clock.reset(now: stretch)
        #expect(clock.startedAt == stretch)
        let tooEarly = clock.shouldRemind(now: stretch.addingTimeInterval(2699))
        let nextReminder = clock.shouldRemind(now: stretch.addingTimeInterval(2700))
        #expect(!tooEarly)
        #expect(nextReminder)

        clock.handle(.screenDidLock, now: stretch)
        clock.reset(now: stretch.addingTimeInterval(10))
        #expect(clock.isPaused)
        let whileLocked = clock.shouldRemind(now: stretch.addingTimeInterval(5000))
        #expect(!whileLocked)
    }

    @Test(arguments: [
        [WorkspaceEvent.screenSaverDidStart, .screenSaverDidStop],
        [WorkspaceEvent.screenDidLock, .screenDidUnlock]
    ])
    func sessionBreakResetsReminderWithoutSleep(events: [WorkspaceEvent]) {
        let start = Date(timeIntervalSince1970: 0)
        var clock = SedentaryClock(now: start)
        let firstReminder = clock.shouldRemind(now: start.addingTimeInterval(2700))
        #expect(firstReminder)

        clock.handle(events[0], now: start.addingTimeInterval(3000))
        #expect(clock.isPaused)
        #expect(clock.startedAt == start.addingTimeInterval(3000))
        let whileAway = clock.shouldRemind(now: start.addingTimeInterval(9000))
        #expect(!whileAway)

        clock.handle(events[1], now: start.addingTimeInterval(10000))
        #expect(!clock.isPaused)
        #expect(clock.startedAt == start.addingTimeInterval(10000))
        let tooEarly = clock.shouldRemind(now: start.addingTimeInterval(12699))
        let afterFullInterval = clock.shouldRemind(now: start.addingTimeInterval(12700))
        #expect(!tooEarly)
        #expect(afterFullInterval)
    }

    @Test(arguments: [
        [WorkspaceEvent.didWake, .screensDidWake, .screenSaverDidStop, .screenDidUnlock],
        [WorkspaceEvent.screenDidUnlock, .screenSaverDidStop, .screensDidWake, .didWake]
    ])
    func overlappingBreaksWaitForEveryStateToEnd(resumeEvents: [WorkspaceEvent]) {
        let start = Date(timeIntervalSince1970: 0)
        var clock = SedentaryClock(now: start)
        for event in [WorkspaceEvent.screenSaverDidStart, .screenDidLock, .screensDidSleep, .willSleep] {
            clock.handle(event, now: start)
        }
        for event in resumeEvents.dropLast() {
            clock.handle(event, now: start.addingTimeInterval(10000))
            #expect(clock.isPaused)
            let reminder = clock.shouldRemind(now: start.addingTimeInterval(20000))
            #expect(!reminder)
        }
        clock.handle(resumeEvents.last!, now: start.addingTimeInterval(20000))
        #expect(!clock.isPaused)
        let tooEarly = clock.shouldRemind(now: start.addingTimeInterval(22699))
        let reminder = clock.shouldRemind(now: start.addingTimeInterval(22700))
        #expect(!tooEarly)
        #expect(reminder)
    }

    @Test func remindersRepeatAndResetOnSleep() {
        let start = Date(timeIntervalSince1970: 0)
        var clock = SedentaryClock(now: start)
        let result1 = clock.shouldRemind(now: start.addingTimeInterval(2699))
        #expect(!result1)
        let result2 = clock.shouldRemind(now: start.addingTimeInterval(2700))
        #expect(result2)
        let result3 = clock.shouldRemind(now: start.addingTimeInterval(2701))
        #expect(!result3)
        let result4 = clock.shouldRemind(now: start.addingTimeInterval(5400))
        #expect(result4)

        clock.handle(.screensDidSleep, now: start.addingTimeInterval(5500))
        let result5 = clock.shouldRemind(now: start.addingTimeInterval(9000))
        #expect(!result5)
        clock.handle(.willSleep, now: start.addingTimeInterval(9000))
        clock.handle(.didWake, now: start.addingTimeInterval(10000))
        #expect(clock.isPaused)
        clock.handle(.screensDidWake, now: start.addingTimeInterval(10100))
        let result6 = clock.shouldRemind(now: start.addingTimeInterval(12799))
        #expect(!result6)
        let result7 = clock.shouldRemind(now: start.addingTimeInterval(12800))
        #expect(result7)
    }
}
