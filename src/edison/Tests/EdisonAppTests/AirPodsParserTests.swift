import Foundation
import Testing

@testable import EdisonApp

@Suite("AirPods parsers")
struct AirPodsParserTests {
    @Test("Adjacent pmset plists are grouped and normalized")
    func groupsAdjacentDocuments() throws {
        let queriedAt = Date(timeIntervalSince1970: 2_000_000_000)
        let bluetooth = AirPodsBluetoothInventory(
            isAvailable: true,
            devices: [
                AirPodsBluetoothDeviceState(
                    name: "QA AirPods Pro",
                    isConnected: true
                )
            ]
        )

        let snapshot = try AirPodsPMSetParser.snapshot(
            from: Data(Self.adjacentPMSetDocuments.utf8),
            bluetooth: bluetooth,
            queriedAt: queriedAt
        )

        #expect(snapshot.name == "AirPods Pro")
        #expect(snapshot.isConnected)
        #expect(snapshot.left == AirPodsPart(level: 81, isCharging: true))
        #expect(snapshot.right == AirPodsPart(level: 64, isCharging: false))
        #expect(snapshot.caseBattery == AirPodsPart(level: 42, isCharging: false))
        #expect(snapshot.updatedAt == queriedAt)
        #expect(snapshot.message == nil)
    }

    @Test("Internal power sources are ignored and Bluetooth supplies fallback state")
    func ignoresInternalBattery() throws {
        let queriedAt = Date(timeIntervalSince1970: 2_000_000_100)
        let bluetooth = AirPodsBluetoothInventory(
            isAvailable: true,
            devices: [
                AirPodsBluetoothDeviceState(name: "QA AirPods", isConnected: true)
            ]
        )

        let snapshot = try AirPodsPMSetParser.snapshot(
            from: Data(Self.internalBatteryDocument.utf8),
            bluetooth: bluetooth,
            queriedAt: queriedAt
        )

        #expect(snapshot.name == "AirPods")
        #expect(snapshot.isConnected)
        #expect(snapshot.left.level == nil)
        #expect(snapshot.right.level == nil)
        #expect(snapshot.caseBattery.level == nil)
        #expect(snapshot.updatedAt == queriedAt)
        #expect(snapshot.message == "电量暂不可用")
    }

    @Test("Bluetooth inventory keeps only redacted AirPods records")
    func parsesBluetoothInventory() throws {
        let inventory = try AirPodsBluetoothInventoryParser.parse(
            Data(Self.bluetoothJSON.utf8)
        )

        #expect(inventory.isAvailable)
        #expect(
            inventory.devices == [
                AirPodsBluetoothDeviceState(name: "QA AirPods Pro", isConnected: true),
                AirPodsBluetoothDeviceState(name: "Spare AirPods", isConnected: false),
            ]
        )
    }

    @Test("Disconnected AirPods display the current accessory power report")
    func disconnectedWithBatteryReport() throws {
        let inventory = AirPodsBluetoothInventory(isAvailable: true, devices: [
            AirPodsBluetoothDeviceState(name: "QA AirPods Pro", isConnected: false)
        ])
        let snapshot = try AirPodsPMSetParser.snapshot(
            from: Data(Self.adjacentPMSetDocuments.utf8), bluetooth: inventory, queriedAt: Date()
        )
        #expect(snapshot.hasBatteryReport)
        #expect(snapshot.left.level == 81)
        #expect(!snapshot.isConnected)
    }

    @Test("Case charging, unplugging and removal follow each new system report")
    func casePowerChangesWhileDisconnected() throws {
        let inventory = AirPodsBluetoothInventory(isAvailable: true, devices: [
            AirPodsBluetoothDeviceState(name: "QA AirPods Pro", isConnected: false)
        ])
        func snapshot(charging: Bool, present: Bool) throws -> AirPodsSnapshot {
            let record: [String: Any] = [
                "Name": "QA AirPods Pro", "Accessory Category": "Audio Battery Case",
                "Transport Type": "Bluetooth LE", "Part Identifier": "Case",
                "Current Capacity": 64, "Is Present": present, "Is Charging": charging
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: record, format: .xml, options: 0)
            return try AirPodsPMSetParser.snapshot(from: data, bluetooth: inventory, queriedAt: Date())
        }
        let pluggedIn = try snapshot(charging: true, present: true)
        #expect(!pluggedIn.isConnected && pluggedIn.hasBatteryReport)
        #expect(pluggedIn.caseBattery == AirPodsPart(level: 64, isCharging: true))
        let unplugged = try snapshot(charging: false, present: true)
        #expect(unplugged.caseBattery == AirPodsPart(level: 64, isCharging: false))
        let removed = try snapshot(charging: false, present: false)
        #expect(!removed.hasBatteryReport)
        #expect(!AirPodsPMSetParser.unavailableSnapshot(bluetooth: inventory).hasBatteryReport)
    }

    @Test("Combined earbud report keeps the system percentage and separate part details")
    func combinedEarbuds() throws {
        let record: [String: Any] = [
            "Name": "QA AirPods Pro", "Group Identifier": "pair", "Part Identifier": "Combined",
            "Current Capacity": 77, "Is Charging": true, "Combined Parts": [
                ["Part Identifier": "Left", "Current Capacity": 77, "Is Charging": true],
                ["Part Identifier": "Right", "Current Capacity": 80, "Is Charging": false]
            ]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: record, format: .xml, options: 0)
        let snapshot = try AirPodsPMSetParser.snapshot(from: data, bluetooth: .unavailable, queriedAt: Date())
        #expect(snapshot.combined == AirPodsPart(level: 77, isCharging: true))
        #expect(snapshot.right == AirPodsPart(level: 80, isCharging: false))
        #expect(!snapshot.caseBattery.hasReading)
    }

    @Test("Malformed pmset output is rejected")
    func rejectsMalformedPropertyList() {
        let error = parsingError(for: Data("<?xml><plist><dict>".utf8))
        #expect(error == .invalidPropertyList)
    }

    private func parsingError(for data: Data) -> AirPodsParsingError? {
        do {
            _ = try AirPodsPMSetParser.snapshot(
                from: data,
                bluetooth: .unavailable,
                queriedAt: Date(timeIntervalSince1970: 0)
            )
            return nil
        } catch let error as AirPodsParsingError {
            return error
        } catch {
            return nil
        }
    }

    private static let adjacentPMSetDocuments = """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
          <key>Name</key><string>QA AirPods Pro</string>
          <key>Accessory Identifier</key><string>redacted-device</string>
          <key>Transport Type</key><string>Bluetooth</string>
          <key>Part Identifier</key><string>Left</string>
          <key>Current Capacity</key><integer>81</integer>
          <key>Max Capacity</key><integer>100</integer>
          <key>Is Charging</key><true/>
        </dict></plist>
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
          <key>Name</key><string>QA AirPods Pro</string>
          <key>Accessory Identifier</key><string>redacted-device</string>
          <key>Transport Type</key><string>Bluetooth</string>
          <key>Part Identifier</key><string>Right</string>
          <key>Current Capacity</key><integer>64</integer>
          <key>Max Capacity</key><integer>100</integer>
          <key>Is Charging</key><false/>
        </dict></plist>
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
          <key>Name</key><string>QA AirPods Pro</string>
          <key>Accessory Identifier</key><string>redacted-device</string>
          <key>Transport Type</key><string>Bluetooth</string>
          <key>Part Identifier</key><string>Charging Case</string>
          <key>Current Capacity</key><integer>42</integer>
          <key>Max Capacity</key><integer>100</integer>
          <key>Is Charging</key><false/>
        </dict></plist>
        """

    private static let internalBatteryDocument = """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
          <key>Name</key><string>InternalBattery-0</string>
          <key>Transport Type</key><string>Internal</string>
          <key>Part Identifier</key><string>Left</string>
          <key>Current Capacity</key><integer>99</integer>
        </dict></plist>
        """

    private static let bluetoothJSON = """
        {
          "SPBluetoothDataType": [
            {
              "device_connected": [
                {"QA AirPods Pro": {"device_address": "REDACTED"}},
                {"QA Keyboard": {"device_address": "REDACTED"}}
              ],
              "device_not_connected": [
                {"Spare AirPods": {"device_address": "REDACTED"}}
              ]
            }
          ]
        }
        """
}
