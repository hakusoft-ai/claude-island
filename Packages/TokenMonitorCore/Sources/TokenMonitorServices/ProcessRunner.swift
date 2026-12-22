import Foundation

public struct ProcessResult: Sendable, Equatable {
    public let status: Int32
    public let stdout: Data
    public let stderr: Data
    public let timedOut: Bool

    public init(status: Int32, stdout: Data = Data(), stderr: Data = Data(), timedOut: Bool = false) {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
    }

    public var stdoutText: String { String(decoding: stdout, as: UTF8.self) }
}

/// Every child process goes through this, so tests substitute a fake and the real `security`
/// and `claude` never run in tests. Secrets travel only on stdout/stdin, never in arguments.
public protocol ProcessRunning: Sendable {
    func run(
        _ executable: String, _ arguments: [String], environment: [String: String]?,
        stdin: Data?, timeout: TimeInterval
    ) async throws -> ProcessResult
}

public struct SystemProcessRunner: ProcessRunning {
    /// After a timeout: SIGTERM, then SIGKILL after this long, then give up waiting after this long again.
    let killGrace: TimeInterval
    public init(killGrace: TimeInterval = 1) { self.killGrace = killGrace }

    public func run(
        _ executable: String, _ arguments: [String], environment: [String: String]?,
        stdin: Data?, timeout: TimeInterval
    ) async throws -> ProcessResult {
        let job = ProcessJob(executable: executable, arguments: arguments, environment: environment, killGrace: killGrace)
        return try await withTaskCancellationHandler {
            try await job.start(stdin: stdin, timeout: timeout)
        } onCancel: {
            job.terminate()
        }
    }
}

/// Owns one `Process`. Output pipes are drained on background threads so a chatty child cannot
/// block on a full pipe; a grandchild holding the pipe open cannot hang us past 2 s after exit.
final class ProcessJob: @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private var output = Data()
    private var errors = Data()
    private var didTimeOut = false
    private var resumed = false
    private let killGrace: TimeInterval
    private var continuation: CheckedContinuation<ProcessResult, Error>?

    init(executable: String, arguments: [String], environment: [String: String]?, killGrace: TimeInterval = 1) {
        self.killGrace = killGrace
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
    }

    func start(stdin: Data?, timeout: TimeInterval) async throws -> ProcessResult {
        let outPipe = Pipe()
        let errPipe = Pipe()
        let inPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = stdin == nil ? FileHandle.nullDevice : inPipe
        let drained = DispatchGroup()
        drain(outPipe, isError: false, group: drained)
        drain(errPipe, isError: true, group: drained)
        return try await withCheckedThrowingContinuation { continuation in
            lock.lock(); self.continuation = continuation; lock.unlock()
            process.terminationHandler = { [self] finished in
                DispatchQueue.global().async {
                    _ = drained.wait(timeout: .now() + 2)
                    self.finish(.success(self.result(status: finished.terminationStatus)))
                }
            }
            do {
                try process.run()
            } catch {
                // D-61: nothing else holds the write ends, so closing them lets both drain threads reach EOF.
                try? outPipe.fileHandleForWriting.close()
                try? errPipe.fileHandleForWriting.close()
                finish(.failure(error))
                return
            }
            if let stdin {
                inPipe.fileHandleForWriting.write(stdin)
                try? inPipe.fileHandleForWriting.close()
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [self] in timeOut() }
        }
    }

    func terminate() {
        if process.isRunning { process.terminate() }
    }

    /// Resumes the caller exactly once, whichever of exit, launch failure or the timeout fallback comes first.
    private func finish(_ outcome: Result<ProcessResult, Error>) {
        lock.lock()
        guard !resumed, let continuation else { lock.unlock(); return }
        resumed = true
        self.continuation = nil
        lock.unlock()
        continuation.resume(with: outcome)
    }

    /// SIGTERM first. An interactive shell ignores it, and one stuck behind a macOS privacy prompt may not
    /// exit even on SIGKILL, so after two grace periods the caller gets a timed-out result regardless.
    private func timeOut() {
        lock.lock()
        let running = process.isRunning
        if running { didTimeOut = true }
        lock.unlock()
        guard running else { return }
        process.terminate()
        let pid = process.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + killGrace) { [self] in
            if process.isRunning { kill(pid, SIGKILL) }
            DispatchQueue.global().asyncAfter(deadline: .now() + killGrace) { [self] in
                finish(.success(result(status: -1)))
            }
        }
    }

    private func drain(_ pipe: Pipe, isError: Bool, group: DispatchGroup) {
        group.enter()
        DispatchQueue.global().async { [self] in
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            lock.lock()
            if isError { errors = data } else { output = data }
            lock.unlock()
            group.leave()
        }
    }

    private func result(status: Int32) -> ProcessResult {
        lock.lock()
        defer { lock.unlock() }
        return ProcessResult(status: status, stdout: output, stderr: errors, timedOut: didTimeOut)
    }
}
