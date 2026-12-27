import AppKit
import Foundation
import Testing
import notify

@testable import EdisonApp

@Suite("Mac battery")
struct BatteryCoreTests {
    private static var properties: [String: Any] {
        [
            "CurrentCapacity": 72, "Voltage": 12_000, "Amperage": 1000, "CycleCount": 42,
            "ExternalConnected": true, "IsCharging": true, "AvgTimeToFull": 24,
            "PowerTelemetryData": ["SystemPowerIn": 30_000],
            "AppleRawAdapterDetails": [["Watts": 50, "Name": "USB-C"]]
        ]
    }

    @Test("Read pack and aggregate sensors separately and distinguish missing values from zero")
    func sensors() throws {
        var props = Self.properties
        let unavailable = try #require(BatteryService.reading(from: props))
        #expect(unavailable.temperatureCelsius == nil)
        #expect(unavailable.batteryHealth == nil)
        #expect(unavailable.voltageVolts == 12)
        #expect(unavailable.amperageAmps == 1)
        #expect(unavailable.consumptionWatts == 18)
        #expect(unavailable.timeRemainingMinutes == 24)
        #expect(unavailable.chargingBottleneck == .chargingNormally(adapterW: 50))

        props["BatteryData"] = ["DesignCapacity": 6000, "NominalChargeCapacity": 5400]
        let packs = [["BatteryData": ["Temperature": 2609]], ["BatteryData": ["Temperature": 2500]]]
        let nested = try #require(BatteryService.reading(from: props, packs: packs))
        #expect(nested.temperatureCelsius == 26.09)
        #expect(nested.batteryHealth == 90)
        props["Temperature"] = 3100
        #expect(BatteryService.reading(from: props, packs: packs)?.temperatureCelsius == 31)

        props.removeValue(forKey: "PowerTelemetryData")
        props["Amperage"] = 0
        let missing = try #require(BatteryService.reading(from: props))
        #expect(missing.consumptionWatts == nil)
        #expect(missing.deliveringWatts == nil)
        props["PowerTelemetryData"] = ["SystemPowerIn": 0]
        props["CurrentCapacity"] = 0
        #expect(BatteryService.reading(from: props)?.consumptionWatts == 0)
        for key in ["Amperage", "Voltage", "CurrentCapacity", "IsCharging", "ExternalConnected", "CycleCount"] {
            #expect(BatteryService.reading(from: props.filter { $0.key != key }) == nil)
        }
    }

    @Test("Reset the rolling power average across unplugging, sleep and failed samples")
    func transitions() throws {
        var props = Self.properties
        var smoother = BatterySmoother()
        let now = Date()
        _ = smoother.add(BatteryService.reading(from: props, at: now))
        props["PowerTelemetryData"] = ["SystemPowerIn": 60_000]
        let next = smoother.add(BatteryService.reading(from: props, at: now.addingTimeInterval(5)))
        #expect(next?.deliveringWatts == 45)
        let afterGap = smoother.add(BatteryService.reading(from: props, at: now.addingTimeInterval(30)))
        #expect(afterGap?.deliveringWatts == 60)
        props["IsCharging"] = false
        props["ExternalConnected"] = false
        props["Amperage"] = NSNumber(value: UInt64(bitPattern: -1000))
        props["AvgTimeToEmpty"] = 200
        let unplugged = smoother.add(BatteryService.reading(from: props, at: now.addingTimeInterval(35)))
        let discharging = try #require(unplugged)
        #expect(discharging.amperageAmps == -1)
        #expect(discharging.consumptionWatts == 12)
        #expect(discharging.timeRemainingMinutes == 200)
        #expect(smoother.add(nil) == nil)
        props["Amperage"] = Int.min
        for _ in 0..<3 {
            #expect(smoother.add(BatteryService.reading(from: props))?.amperage == Int.min)
        }
    }

    @Test("Charging estimates stop at full capacity and when paused")
    func charging() throws {
        var props = Self.properties
        props["CurrentCapacity"] = 100
        let finishing = try #require(BatteryService.reading(from: props))
        #expect(finishing.timeRemainingMinutes == nil)
        #expect(finishing.chargingBottleneck == .finishingCharge)
        props["CurrentCapacity"] = 80
        props["IsCharging"] = false
        props["AvgTimeToEmpty"] = 179
        let paused = try #require(BatteryService.reading(from: props))
        #expect(paused.timeRemainingMinutes == nil)
        #expect(paused.chargingBottleneck == .notCharging)
    }

    @Test("Import BatteryBar once without touching its file and apply the seven-day retention policy")
    func migration() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appendingPathComponent("BatteryBar/history.json")
        try FileManager.default.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
        let now = Date(timeIntervalSinceReferenceDate: 864_000)
        let ages: [TimeInterval] = [8 * 86_400, 90_030, 90_010, 5035, 5005, 4975, 20, 15]
        let records = ages.compactMap { BatteryService.reading(from: Self.properties, at: now.addingTimeInterval(-$0)) }
        let original = try JSONEncoder().encode(records)
        try original.write(to: legacy)
        var log = BatteryHistory(supportDirectory: root, now: now)
        #expect(log.readings.count == 5)
        let sample = try #require(BatteryService.reading(from: Self.properties, at: now))
        log.append(sample, now: now)
        log.save(now: now)
        #expect(try Data(contentsOf: legacy) == original)
        let reloaded = BatteryHistory(supportDirectory: root, now: now)
        #expect(reloaded.readings.map(\.id) == log.readings.map(\.id))
        #expect(reloaded.readings.last?.id == sample.id)
    }

    @Test("Back up damaged edison history before saving recovered entries")
    func backup() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("edison/Battery")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("history.json")
        let sample = try #require(BatteryService.reading(from: Self.properties))
        let original = Data("[{},\(String(decoding: try JSONEncoder().encode(sample), as: UTF8.self))]".utf8)
        try original.write(to: url)
        var log = BatteryHistory(supportDirectory: root)
        log.save()
        let items = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let backup = try #require(items.first { $0.lastPathComponent.contains("unreadable-") })
        #expect(try Data(contentsOf: backup) == original)
        #expect(try JSONDecoder().decode([BatteryReading].self, from: Data(contentsOf: url)).map(\.id) == [sample.id])
    }

    @Test("Private power notifications refresh immediately and pause during sleep")
    @MainActor
    func lifecycle() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let center = NotificationCenter()
        let channel = "edison.tests.power.\(UUID())"
        let monitor = BatteryMonitor(supportDirectory: root, workspaceCenter: center, notificationName: channel) {
            BatteryService.reading(from: Self.properties)
        }
        defer { monitor.prepareForTermination() }

        func waitForSamples(_ count: Int) async throws {
            for _ in 0..<150 where monitor.history.count < count {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(monitor.history.count == count)
        }

        monitor.start()
        monitor.start()
        try await waitForSamples(1)
        try #require(notify_post(channel) == NOTIFY_STATUS_OK)
        try await waitForSamples(2)
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        try await Task.sleep(for: .milliseconds(50))
        notify_post(channel)
        try await Task.sleep(for: .milliseconds(100))
        #expect(monitor.history.count == 2)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        try await waitForSamples(3)
        monitor.prepareForTermination()
        notify_post(channel)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        try await Task.sleep(for: .milliseconds(100))
        #expect(monitor.history.count == 3)
        #expect(BatteryHistory(supportDirectory: root).readings.count == 3)
    }

    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("edison-battery-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}
