import Darwin
import Foundation

struct ProcessRunnerResult: Sendable {
    let standardOutput: Data
    let standardError: Data
    let terminationStatus: Int32
    let exitedNormally: Bool
}

enum ProcessRunnerError: Error, Sendable {
    case launchFailed
    case timedOut
    case outputTooLarge
}

enum ProcessRunner {
    static func run(
        executableURL: URL,
        arguments: [String],
        timeout: TimeInterval,
        outputLimit: Int = 1_048_576
    ) async throws -> ProcessRunnerResult {
        let execution = ProcessExecution(
            executableURL: executableURL,
            arguments: arguments,
            timeout: min(max(timeout, 0.1), 60.0),
            outputLimit: max(outputLimit, 1)
        )

        let result = try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    do {
                        continuation.resume(returning: try execution.run())
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }, onCancel: {
            execution.cancel()
        })
        try Task.checkCancellation()
        return result
    }
}

private final class ProcessExecution: @unchecked Sendable {
    private let executableURL: URL
    private let arguments: [String]
    private let timeout: TimeInterval
    private let outputLimit: Int

    private let lock = NSLock()
    private var isCancelled = false
    private var process: Process?

    init(
        executableURL: URL,
        arguments: [String],
        timeout: TimeInterval,
        outputLimit: Int
    ) {
        self.executableURL = executableURL
        self.arguments = arguments
        self.timeout = timeout
        self.outputLimit = outputLimit
    }

    func run() throws -> ProcessRunnerResult {
        let process = Process()
        let standardOutput = Pipe()
        let standardError = Pipe()
        let outputBuffer = BoundedProcessBuffer(limit: outputLimit)
        let errorBuffer = BoundedProcessBuffer(limit: outputLimit)
        let termination = DispatchSemaphore(value: 0)
        let readers = DispatchGroup()

        process.executableURL = executableURL
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = standardOutput
        process.standardError = standardError
        process.terminationHandler = { _ in termination.signal() }

        guard register(process) else {
            throw CancellationError()
        }
        defer { unregister(process) }

        do {
            try process.run()
        } catch {
            throw ProcessRunnerError.launchFailed
        }

        // Process owns duplicated write descriptors after launch. Closing the
        // parent's copies lets both readers observe EOF when the child exits.
        standardOutput.fileHandleForWriting.closeFile()
        standardError.fileHandleForWriting.closeFile()
        drain(standardOutput.fileHandleForReading, into: outputBuffer, group: readers)
        drain(standardError.fileHandleForReading, into: errorBuffer, group: readers)

        if cancelled {
            stop(process, termination: termination)
            finishReaders(
                readers,
                handles: [standardOutput.fileHandleForReading, standardError.fileHandleForReading]
            )
            throw CancellationError()
        }

        let timedOut = termination.wait(timeout: .now() + timeout) == .timedOut
        if timedOut {
            stop(process, termination: termination)
        }

        finishReaders(
            readers,
            handles: [standardOutput.fileHandleForReading, standardError.fileHandleForReading]
        )

        if cancelled {
            throw CancellationError()
        }
        if timedOut {
            throw ProcessRunnerError.timedOut
        }
        guard !outputBuffer.didOverflow(), !errorBuffer.didOverflow() else {
            throw ProcessRunnerError.outputTooLarge
        }

        return ProcessRunnerResult(
            standardOutput: outputBuffer.value(),
            standardError: errorBuffer.value(),
            terminationStatus: process.terminationStatus,
            exitedNormally: process.terminationReason == .exit
        )
    }

    func cancel() {
        let activeProcess: Process?

        lock.lock()
        isCancelled = true
        activeProcess = process
        lock.unlock()

        guard let activeProcess, activeProcess.isRunning else { return }
        activeProcess.terminate()

        // Cancellation handlers must not block. Give SIGTERM a short grace
        // period, then guarantee progress with SIGKILL if the child ignores it.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.25) { [self] in
            killRegisteredProcessIfRunning()
        }
    }

    private func register(_ process: Process) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard !isCancelled else { return false }
        self.process = process
        return true
    }

    private func unregister(_ process: Process) {
        lock.lock()
        defer { lock.unlock() }

        guard self.process === process else { return }
        self.process = nil
    }

    private var cancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isCancelled
    }

    private func killRegisteredProcessIfRunning() {
        let activeProcess: Process?
        lock.lock()
        activeProcess = process
        lock.unlock()

        guard let activeProcess, activeProcess.isRunning else { return }
        Darwin.kill(activeProcess.processIdentifier, SIGKILL)
    }

    private func stop(_ process: Process, termination: DispatchSemaphore) {
        if process.isRunning {
            process.terminate()
        }
        if process.isRunning,
           termination.wait(timeout: .now() + 0.25) == .timedOut,
           process.isRunning {
            Darwin.kill(process.processIdentifier, SIGKILL)
            _ = termination.wait(timeout: .now() + 1.0)
        }
    }

    private func drain(
        _ handle: FileHandle,
        into buffer: BoundedProcessBuffer,
        group: DispatchGroup
    ) {
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            defer { group.leave() }

            while true {
                let chunk: Data
                do {
                    chunk = try handle.read(upToCount: 16_384) ?? Data()
                } catch {
                    return
                }
                guard !chunk.isEmpty else { return }
                buffer.append(chunk)
            }
        }
    }

    private func finishReaders(_ readers: DispatchGroup, handles: [FileHandle]) {
        if readers.wait(timeout: .now() + 1.0) == .timedOut {
            handles.forEach { $0.closeFile() }
            _ = readers.wait(timeout: .now() + 0.25)
        }
    }
}

private final class BoundedProcessBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private let limit: Int
    private var storage = Data()
    private var overflowed = false

    init(limit: Int) {
        self.limit = limit
    }

    func append(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }

        guard !overflowed else { return }
        guard data.count <= limit - storage.count else {
            overflowed = true
            storage.removeAll(keepingCapacity: false)
            return
        }
        storage.append(data)
    }

    func value() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func didOverflow() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return overflowed
    }
}
