import Foundation
import Testing

@testable import EdisonApp

@Suite("Process runner", .serialized)
struct ProcessRunnerTests {
    @Test("stdout and stderr are drained together")
    func drainsBothStreams() async throws {
        let script = """
            i=0
            while [ "$i" -lt 2000 ]; do
              printf 'out-%04d\n' "$i"
              printf 'err-%04d\n' "$i" >&2
              i=$((i + 1))
            done
            """

        let result = try await ProcessRunner.run(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", script],
            timeout: 5,
            outputLimit: 128 * 1024
        )

        #expect(result.exitedNormally)
        #expect(result.terminationStatus == 0)
        #expect(String(decoding: result.standardOutput, as: UTF8.self).contains("out-1999"))
        #expect(String(decoding: result.standardError, as: UTF8.self).contains("err-1999"))
    }

    @Test("timeout terminates a blocked child")
    func timesOutBlockedChild() async {
        do {
            _ = try await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["5"],
                timeout: 0.1
            )
            Issue.record("Expected the child process to time out")
        } catch ProcessRunnerError.timedOut {
            // Expected.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("task cancellation reaches the child process")
    func cancellationStopsChild() async {
        let task = Task {
            try await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["5"],
                timeout: 10
            )
        }

        try? await Task<Never, Never>.sleep(nanoseconds: 50_000_000)
        task.cancel()

        do {
            _ = try await task.value
            Issue.record("Expected task cancellation")
        } catch is CancellationError {
            // Expected.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("oversized output is rejected after being fully drained")
    func rejectsOversizedOutput() async {
        do {
            _ = try await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/usr/bin/head"),
                arguments: ["-c", "4096", "/dev/zero"],
                timeout: 2,
                outputLimit: 1024
            )
            Issue.record("Expected output limit enforcement")
        } catch ProcessRunnerError.outputTooLarge {
            // Expected.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }
}
