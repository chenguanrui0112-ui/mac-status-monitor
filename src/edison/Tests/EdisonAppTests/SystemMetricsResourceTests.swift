import Darwin
import Testing

@testable import EdisonApp

@Suite("System metrics resources")
struct SystemMetricsResourceTests {
    @Test("Repeated CPU samples keep host send-right references balanced")
    func repeatedCPUSamplesBalanceHostPortReferences() {
        let provider = SystemMetricsProvider()
        let hostPort = mach_host_self()
        defer {
            _ = mach_port_deallocate(mach_task_self_, hostPort)
        }

        var referencesBefore: mach_port_urefs_t = 0
        let beforeResult = mach_port_get_refs(
            mach_task_self_,
            hostPort,
            MACH_PORT_RIGHT_SEND,
            &referencesBefore
        )
        #expect(beforeResult == KERN_SUCCESS)

        for _ in 0..<1_000 {
            _ = provider.readCPU()
        }

        var referencesAfter: mach_port_urefs_t = 0
        let afterResult = mach_port_get_refs(
            mach_task_self_,
            hostPort,
            MACH_PORT_RIGHT_SEND,
            &referencesAfter
        )
        #expect(afterResult == KERN_SUCCESS)
        #expect(referencesAfter == referencesBefore)
    }
}
