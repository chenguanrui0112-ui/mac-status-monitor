import Foundation

struct CPUMetrics: Equatable, Sendable {
    var user: Double = 0
    var system: Double = 0
    var idle: Double = 100

    var total: Double { user + system }
}

struct GPUMetrics: Equatable, Sendable {
    var device: Double = 0
    var renderer: Double = 0
    var tiler: Double = 0
    var isAvailable = false
}

struct MemoryMetrics: Equatable, Sendable {
    let used: UInt64
    let total: UInt64

    var usedPercent: Double { Double(used) / Double(total) * 100 }
}

enum ThermalStatus: String, Equatable, Sendable {
    case nominal = "正常"
    case fair = "轻微"
    case serious = "严重"
    case critical = "危急"
    case unknown = "未知"
}

struct TemperatureMetrics: Equatable, Sendable {
    var celsius: Double?
    var status: ThermalStatus = .unknown
}

struct MetricPoint: Identifiable, Equatable, Sendable {
    let id = UUID()
    let date: Date
    let primary: Double
    let secondary: Double
    let tertiary: Double
}

struct AirPodsPart: Equatable, Sendable {
    var level: Int?
    var isCharging: Bool?

    var hasReading: Bool { level != nil || isCharging == true }
}

struct AirPodsSnapshot: Equatable, Sendable {
    var name: String = "AirPods Pro"
    var isConnected = false
    var left = AirPodsPart()
    var right = AirPodsPart()
    var combined = AirPodsPart()
    var caseBattery = AirPodsPart()

    var hasBatteryReport: Bool {
        [left, right, combined, caseBattery].contains { $0.hasReading }
    }

    var updatedAt: Date?
    var message: String?
}

enum AIQuotaTool: String, CaseIterable, Sendable {
    case codex, gemini
}

typealias CodexQuotaWindow = AIQuotaWindow
typealias CodexQuotaSnapshot = AIQuotaSnapshot

struct AIQuotaWindow: Identifiable, Equatable, Sendable, Codable {
    let id: String
    let title: String
    let durationMinutes: Int
    let remainingPercent: Double
    let resetsAt: Date?
    // Separate model limits can share the same duration as the standard plan.
    var pool: String?
}

struct AIQuotaSnapshot: Equatable, Sendable, Codable {
    private enum CodingKeys: String, CodingKey { case windows, updatedAt }

    var windows: [AIQuotaWindow] = []
    var updatedAt: Date?
    var message: String?

    // A confirmed logout or missing client invalidates old readings. Network failures do not.
    var disconnected = false

    var hasValidQuota: Bool {
        !disconnected && updatedAt != nil && !windows.isEmpty && windows.allSatisfy {
            (0...100).contains($0.remainingPercent)
        }
    }
}

struct YouTuQuotaSnapshot: Equatable, Sendable, Codable {
    private enum CodingKeys: String, CodingKey {
        case usedBytes, totalBytes, expiresAt, cacheUpdatedAt, readAt
    }

    var usedBytes: Int64?
    var totalBytes: Int64?
    var expiresAt: Date?
    var cacheUpdatedAt: Date?
    var readAt: Date?
    var message: String?

    var hasValidQuota: Bool {
        guard let usedBytes, let totalBytes else { return false }
        return readAt != nil && usedBytes >= 0 && totalBytes > 0
    }

    var averageDailyUsedBytes: Int64? {
        guard let usedBytes, let readAt else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        var components = calendar.dateComponents([.year, .month], from: readAt)
        components.day = 4
        guard var cycleStart = calendar.date(from: components) else { return nil }
        if readAt < cycleStart {
            guard let previousStart = calendar.date(byAdding: .month, value: -1, to: cycleStart) else {
                return nil
            }
            cycleStart = previousStart
        }
        // Use the traffic snapshot's date so failed refreshes keep a matching average.
        let days = calendar.dateComponents([.day], from: cycleStart, to: calendar.startOfDay(for: readAt)).day ?? 0
        return usedBytes / Int64(days + 1)
    }

    var remainingBytes: Int64? {
        guard let usedBytes, let totalBytes else { return nil }
        return max(0, totalBytes - usedBytes)
    }

    var remainingPercent: Double? {
        guard let remainingBytes, let totalBytes, totalBytes > 0 else { return nil }
        return min(100, max(0, Double(remainingBytes) / Double(totalBytes) * 100))
    }
}

enum TodoAccessState: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
    case restricted
    case unavailable
}

struct TodoItem: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let dueDate: Date?
    let dueIncludesTime: Bool

    func isOverdue(at date: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let dueDate else { return false }
        if dueIncludesTime {
            return dueDate < date
        }
        return calendar.startOfDay(for: dueDate) < calendar.startOfDay(for: date)
    }
}

struct TodoSnapshot: Equatable, Sendable {
    var items: [TodoItem] = []
    var totalIncomplete = 0
    var access: TodoAccessState = .notDetermined
    var updatedAt: Date?
    var message: String?

    func preservingData(withMessage message: String) -> TodoSnapshot {
        var snapshot = self
        snapshot.message = message
        return snapshot
    }
}
