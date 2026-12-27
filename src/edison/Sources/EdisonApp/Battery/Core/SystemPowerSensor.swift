import IOKit

/// AppleSmartBattery can retain the previous adapter sample after unplugging.
/// Read the Mac's live system load from AppleSMC when that sensor is available.
enum SystemPowerSensor {
    static func readMilliwatts() -> Int? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }

        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
        defer { IOServiceClose(connection) }

        return read { request in
            var output = [UInt32](repeating: 0, count: request.count)
            let size = request.count * MemoryLayout<UInt32>.stride
            var count = size
            let status = request.withUnsafeBytes { input in
                IOConnectCallStructMethod(connection, 2, input.baseAddress, size, &output, &count)
            }
            guard status == KERN_SUCCESS, count == size else { return nil }
            return output
        }
    }

    // The 80-byte SMCParamStruct uses native little-endian words on Apple silicon.
    // Only issue read-key-info (9) and read-bytes (5) for the fixed PSTR key.
    static func read(using transfer: ([UInt32]) -> [UInt32]?) -> Int? {
        var request = [UInt32](repeating: 0, count: 20)
        request[0] = 0x5053_5452 // PSTR
        request[10] = 9 << 16   // command byte at offset 42, after result and status
        guard let info = transfer(request), info.count == request.count,
              info[10] & 0xffff == 0, info[7] == 4, info[8] == 0x666c_7420 else { return nil } // "flt "

        request[7] = 4
        request[10] = 5 << 16
        guard let response = transfer(request), response.count == request.count,
              response[10] & 0xffff == 0 else { return nil }

        let watts = Double(Float(bitPattern: response[12])) // payload at offset 48
        // Reject invalid/sentinel values before converting to a whole number of mW.
        guard watts.isFinite, watts >= 0.001, watts <= 500 else { return nil }
        return Int((watts * 1000).rounded())
    }
}
