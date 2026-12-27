import Foundation
import UserNotifications

struct SedentaryClock {
    private(set) var startedAt: Date
    private var nextReminder = 45 * 60
    private var screenIsAsleep = false
    private var systemIsAsleep = false
    private var screenSaverIsRunning = false
    private var screenIsLocked = false

    init(now: Date) { startedAt = now }

    var isPaused: Bool { screenIsAsleep || systemIsAsleep || screenSaverIsRunning || screenIsLocked }

    mutating func handle(_ event: WorkspaceEvent, now: Date) {
        switch event {
        case .willSleep: systemIsAsleep = true
        case .didWake: systemIsAsleep = false
        case .screensDidSleep: screenIsAsleep = true
        case .screensDidWake: screenIsAsleep = false
        case .screenSaverDidStart: screenSaverIsRunning = true
        case .screenSaverDidStop: screenSaverIsRunning = false
        case .screenDidLock: screenIsLocked = true
        case .screenDidUnlock: screenIsLocked = false
        }
        reset(now: now)
    }

    mutating func reset(now: Date) {
        startedAt = now
        nextReminder = 45 * 60
    }

    mutating func shouldRemind(now: Date) -> Bool {
        guard !isPaused else { return false }
        let elapsed = max(0, now.timeIntervalSince(startedAt))
        guard elapsed >= Double(nextReminder) else { return false }
        nextReminder = (Int(elapsed) / (45 * 60) + 1) * (45 * 60)
        return true
    }
}

final class SedentaryNotifications: NSObject, UNUserNotificationCenterDelegate {
    private lazy var center = UNUserNotificationCenter.current()

    func start() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func remind() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let content = UNMutableNotificationContent()
        content.title = "久坐提醒"
        content.body = "已经坐了 45 分钟，起来活动一下吧。"
        content.sound = .default
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
