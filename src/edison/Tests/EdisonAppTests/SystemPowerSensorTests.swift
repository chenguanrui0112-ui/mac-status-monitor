import Testing
@testable import EdisonApp

struct SystemPowerSensorTests {
    private static var info: [UInt32] {
        var reply = [UInt32](repeating: 0, count: 20)
        reply[7] = 4
        reply[8] = 0x666c_7420
        return reply
    }

    @Test func decodesMeasuredPSTRBytesAndOnlyUsesReadCommands() {
        var commands = [UInt32]()
        let value = SystemPowerSensor.read { request in
            commands.append(request[10] >> 16)
            #expect(request[0] == 0x5053_5452)
            #expect(request.count == 20)
            if request[10] >> 16 == 9 { return Self.info }
            #expect(request[7] == 4)
            var reply = [UInt32](repeating: 0, count: 20)
            reply[12] = 0x413d_1180 // bytes 80 11 3d 41 from battery-powered M5
            return reply
        }
        #expect(commands == [9, 5])
        #expect(value == 11_817)
    }

    @Test func unavailableOrUnrecognizedReadingsAreNotZero() {
        #expect(SystemPowerSensor.read { _ in nil } == nil)
        #expect(SystemPowerSensor.read { _ in [] } == nil)
        for (field, invalid): (Int, UInt32) in [(7, 2), (8, 0), (10, 1)] {
            var info = Self.info
            info[field] = invalid
            info[12] = Float(12).bitPattern
            #expect(SystemPowerSensor.read { _ in info } == nil)
        }
        for watts: Float in [0, -2, .nan, .infinity, 65_535] {
            var reply = Self.info
            reply[12] = watts.bitPattern
            #expect(SystemPowerSensor.read { _ in reply } == nil)
        }
        var reply = Self.info
        reply[12] = Float(12).bitPattern
        reply[10] = 0x84
        #expect(SystemPowerSensor.read { $0[7] == 0 ? Self.info : reply } == nil)
    }
}
