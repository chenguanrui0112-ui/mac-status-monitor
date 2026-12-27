// Adapted from BatteryBar, copyright (c) 2026 Isaac Olson (MIT).
import Foundation
import IOKit

enum BatteryService {
    static func sample() -> BatteryReading? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        guard let battery = properties(of: service) else { return nil }

        // macOS 27 can expose temperature only on a child battery pack.
        var packs: [[String: Any]] = []
        var iterator: io_iterator_t = 0
        if IORegistryEntryGetChildIterator(service, kIOServicePlane, &iterator) == KERN_SUCCESS {
            defer { IOObjectRelease(iterator) }
            while case let child = IOIteratorNext(iterator), child != IO_OBJECT_NULL {
                defer { IOObjectRelease(child) }
                if IOObjectConformsTo(child, "AppleSmartBatteryPack") != 0,
                   let pack = properties(of: child) {
                    packs.append(pack)
                }
            }
        }
        let livePower = battery["ExternalConnected"] as? Bool == false
            ? SystemPowerSensor.readMilliwatts() : nil
        return reading(from: battery, packs: packs, livePower: livePower)
    }

    private static func properties(of entry: io_registry_entry_t) -> [String: Any]? {
        var propsUnmanaged: Unmanaged<CFMutableDictionary>?
        let result = IORegistryEntryCreateCFProperties(entry, &propsUnmanaged, kCFAllocatorDefault, 0)
        let properties = propsUnmanaged?.takeRetainedValue()
        guard result == KERN_SUCCESS else { return nil }
        return properties as? [String: Any]
    }

    static func reading(
        from props: [String: Any], packs: [[String: Any]] = [], at timestamp: Date = Date(),
        livePower: Int? = nil
    ) -> BatteryReading? {
        // A missing reading must not masquerade as 0 W, 0 cycles or a change of power source.
        guard props["BatteryInstalled"] as? Bool != false,
              let isCharging = props["IsCharging"] as? Bool,
              let externalConnected = props["ExternalConnected"] as? Bool,
              let voltage = props["Voltage"] as? Int, voltage > 0,
              let amperage = signedCurrent("Amperage"),
              let cycleCount = props["CycleCount"] as? Int, cycleCount >= 0,
              let currentCapacity = props["CurrentCapacity"] as? Int,
              (0...100).contains(currentCapacity) else { return nil }

        func measurement(_ key: String, in source: [String: Any]) -> Int? {
            if let value = source[key] as? Int, value > 0 { return value }
            let batteryData = source["BatteryData"] as? [String: Any]
            if let value = batteryData?[key] as? Int, value > 0 { return value }
            return nil
        }

        // Use the aggregate reading when supplied; otherwise use the hottest pack.
        let temperature = measurement("Temperature", in: props)
            ?? packs.compactMap { measurement("Temperature", in: $0) }.max()

        let telemetry = props["PowerTelemetryData"] as? [String: Any]
        let chargerData = props["ChargerData"] as? [String: Any]

        // IOKit bridges both signed values and two's-complement UInt64 values as NSNumber.
        let signedBatteryPower = (telemetry?["BatteryPower"] as? NSNumber)?.int64Value ?? 0

        func signedCurrent(_ key: String) -> Int? {
            if let value = props[key] as? Int { return value }
            // IOKit can expose a negative signed value as its unsigned bit pattern.
            return (props[key] as? UInt64).map { Int(truncatingIfNeeded: $0) }
        }

        let powerIn = (telemetry?["SystemPowerIn"] as? Int).flatMap { $0 >= 0 ? $0 : nil }
        // Immediately after unplugging, SystemLoad can still equal the last AC input.
        // Only use that fallback once input has explicitly fallen to zero.
        let load = (telemetry?["SystemLoad"] as? Int).flatMap { $0 > 0 && powerIn == 0 ? $0 : nil }
        let measured = livePower.flatMap { $0 > 0 ? $0 : nil } ?? load

        // Adapter details: array of dicts, take first entry
        var adapterWatts: Int? = nil
        var adapterName: String? = nil
        if let adapterDetails = props["AppleRawAdapterDetails"] as? [[String: Any]],
           let first = adapterDetails.first {
            adapterWatts = (first["Watts"] as? Int).flatMap { $0 > 0 ? $0 : nil }
            adapterName = first["Description"] as? String ?? first["Name"] as? String
        }

        return BatteryReading(
            id: UUID(),
            timestamp: timestamp,
            currentCapacity: currentCapacity,
            maxCapacity: props["MaxCapacity"] as? Int ?? 100,
            voltage: voltage,
            amperage: amperage,
            instantAmperage: signedCurrent("InstantAmperage") ?? amperage,
            isCharging: isCharging,
            externalConnected: externalConnected,
            cycleCount: cycleCount,
            temperature: temperature,
            avgTimeToFull: props["AvgTimeToFull"] as? Int ?? 65535,
            avgTimeToEmpty: props["AvgTimeToEmpty"] as? Int ?? 65535,
            designCapacity: measurement("DesignCapacity", in: props),
            nominalChargeCapacity: measurement("NominalChargeCapacity", in: props),
            systemPowerIn: powerIn,
            systemEnergyConsumed: telemetry?["SystemEnergyConsumed"] as? Int ?? 0,
            batteryPower: signedBatteryPower,
            adapterWatts: adapterWatts,
            adapterName: adapterName,
            chargingCurrent: chargerData?["ChargingCurrent"] as? Int ?? 0,
            slowChargingReason: chargerData?["SlowChargingReason"] as? Int ?? 0,
            notChargingReason: chargerData?["NotChargingReason"] as? Int ?? 0,
            thermallyLimited: chargerData?["TimeChargingThermallyLimited"] as? Int ?? 0,
            adapterEfficiencyLoss: telemetry?["AdapterEfficiencyLoss"] as? Int ?? 0,
            systemPower: externalConnected ? nil : measured
        )
    }
}
