import EventKit
import Foundation

actor TodoProvider {
    private let storeBox = EventStoreBox()
    private var lastSuccessfulSnapshot: TodoSnapshot?

    private var store: EKEventStore { storeBox.value }

    func snapshot() async -> TodoSnapshot {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .notDetermined:
            return TodoSnapshot(access: .notDetermined, message: "连接提醒事项后显示待办")
        case .restricted:
            return TodoSnapshot(access: .restricted, message: "系统限制了提醒事项访问")
        case .denied, .writeOnly:
            return TodoSnapshot(access: .denied, message: "请在系统设置中允许提醒事项访问")
        case .fullAccess:
            return await loadSnapshot()
        @unknown default:
            return TodoSnapshot(access: .unavailable, message: "提醒事项暂不可用")
        }
    }

    func requestAccess() async -> TodoSnapshot {
        do {
            let granted = try await store.requestFullAccessToReminders()
            guard granted else {
                return TodoSnapshot(access: .denied, message: "未允许访问提醒事项")
            }
            return await loadSnapshot()
        } catch {
            return TodoSnapshot(access: .unavailable, message: friendlyMessage(for: error))
        }
    }

    func add(title: String) async -> TodoSnapshot {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            return await snapshot()
        }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return await loadSnapshot() }

        guard let calendar = store.defaultCalendarForNewReminders() else {
            return mutationFailure(message: "没有可用的默认提醒事项列表")
        }

        do {
            let reminder = EKReminder(eventStore: store)
            reminder.title = trimmedTitle
            reminder.calendar = calendar
            try store.save(reminder, commit: true)
            return await loadSnapshot()
        } catch {
            return mutationFailure(message: friendlyMessage(for: error))
        }
    }

    func complete(id: String) async -> TodoSnapshot {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            return await snapshot()
        }

        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else {
            return await loadSnapshot(message: "这条待办已不存在")
        }

        do {
            reminder.isCompleted = true
            reminder.completionDate = Date()
            try store.save(reminder, commit: true)
            return await loadSnapshot()
        } catch {
            return mutationFailure(message: friendlyMessage(for: error))
        }
    }

    private func loadSnapshot(message: String? = nil) async -> TodoSnapshot {
        let predicate = store.predicateForIncompleteReminders(
            withDueDateStarting: nil,
            ending: nil,
            calendars: nil
        )

        do {
            let bridge = ReminderFetchBridge(storeBox: storeBox)
            let fetchedItems = try await withTaskCancellationHandler(operation: {
                try Task.checkCancellation()
                return try await withCheckedThrowingContinuation { continuation in
                    guard bridge.install(continuation) else { return }

                    let identifier = store.fetchReminders(matching: predicate) { reminders in
                        let items = (reminders ?? []).map(Self.todoItem)
                        bridge.complete(with: items)
                    }
                    bridge.register(fetchIdentifier: identifier)
                }
            }, onCancel: {
                bridge.cancel()
            })
            try Task.checkCancellation()
            let items = fetchedItems.sorted(by: comesBefore)

            let snapshot = TodoSnapshot(
                items: Array(items.prefix(3)),
                totalIncomplete: items.count,
                access: .authorized,
                updatedAt: Date(),
                message: message
            )
            lastSuccessfulSnapshot = snapshot
            return snapshot
        } catch is CancellationError {
            return mutationFailure(message: "刷新已取消")
        } catch {
            return mutationFailure(message: friendlyMessage(for: error))
        }
    }

    private static func todoItem(from reminder: EKReminder) -> TodoItem {
        let components = reminder.dueDateComponents
        var normalizedComponents = components
        if normalizedComponents?.calendar == nil {
            normalizedComponents?.calendar = .current
        }
        let includesTime = components?.hour != nil || components?.minute != nil
        return TodoItem(
            id: reminder.calendarItemIdentifier,
            title: reminder.title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "未命名待办",
            dueDate: normalizedComponents?.date,
            dueIncludesTime: includesTime
        )
    }

    private func comesBefore(_ lhs: TodoItem, _ rhs: TodoItem) -> Bool {
        let now = Date()
        let lhsRank = sortRank(for: lhs, at: now)
        let rhsRank = sortRank(for: rhs, at: now)
        if lhsRank != rhsRank { return lhsRank < rhsRank }

        switch (lhs.dueDate, rhs.dueDate) {
        case let (left?, right?) where left != right:
            return left < right
        case (.some, .none):
            return true
        case (.none, .some):
            return false
        default:
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }

    private func sortRank(for item: TodoItem, at date: Date) -> Int {
        if item.isOverdue(at: date) { return 0 }
        if item.dueDate != nil { return 1 }
        return 2
    }

    private func friendlyMessage(for error: Error) -> String {
        let description = (error as NSError).localizedDescription
        return description.isEmpty ? "提醒事项操作失败" : description
    }

    private func mutationFailure(message: String) -> TodoSnapshot {
        guard let snapshot = lastSuccessfulSnapshot else {
            return TodoSnapshot(access: .authorized, message: message)
        }
        return snapshot.preservingData(withMessage: message)
    }
}

private final class EventStoreBox: @unchecked Sendable {
    let value = EKEventStore()
}

private final class ReminderFetchBridge: @unchecked Sendable {
    typealias Continuation = CheckedContinuation<[TodoItem], any Error>

    private let storeBox: EventStoreBox
    private let lock = NSLock()
    private var continuation: Continuation?
    private var fetchIdentifier: Any?
    private var isFinished = false
    private var wasCancelled = false

    init(storeBox: EventStoreBox) {
        self.storeBox = storeBox
    }

    /// Returns false when cancellation won before the continuation was
    /// installed. In that case this method resumes it immediately.
    func install(_ continuation: Continuation) -> Bool {
        lock.lock()
        guard !isFinished else {
            lock.unlock()
            continuation.resume(throwing: CancellationError())
            return false
        }
        self.continuation = continuation
        lock.unlock()
        return true
    }

    func register(fetchIdentifier: Any) {
        let shouldCancel: Bool

        lock.lock()
        if isFinished {
            shouldCancel = wasCancelled
        } else {
            self.fetchIdentifier = fetchIdentifier
            shouldCancel = false
        }
        lock.unlock()

        if shouldCancel {
            storeBox.value.cancelFetchRequest(fetchIdentifier)
        }
    }

    func complete(with items: [TodoItem]) {
        let continuation: Continuation?

        lock.lock()
        guard !isFinished else {
            lock.unlock()
            return
        }
        isFinished = true
        continuation = self.continuation
        self.continuation = nil
        fetchIdentifier = nil
        lock.unlock()

        continuation?.resume(returning: items)
    }

    func cancel() {
        let continuation: Continuation?
        let fetchIdentifier: Any?

        lock.lock()
        guard !isFinished else {
            lock.unlock()
            return
        }
        isFinished = true
        wasCancelled = true
        continuation = self.continuation
        fetchIdentifier = self.fetchIdentifier
        self.continuation = nil
        self.fetchIdentifier = nil
        lock.unlock()

        if let fetchIdentifier {
            storeBox.value.cancelFetchRequest(fetchIdentifier)
        }
        continuation?.resume(throwing: CancellationError())
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
